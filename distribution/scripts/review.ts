import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { parseArgs } from 'node:util';
import type { Platform } from './evidence';
import { lookup, queue, record, reserve, summary, watch, type Attempt } from './publication';
import { preferences } from './preferences';

const lists = {
  csdn: 'https://mp.csdn.net/mp_blog/manage/article',
  juejin: 'https://juejin.cn/creator/content/article/essays',
  zhihu: 'https://www.zhihu.com/creator/manage/creation',
  xiaohongshu: 'https://creator.xiaohongshu.com/new/note-manager',
  wechat: 'https://mp.weixin.qq.com/cgi-bin/appmsg',
};

// This function is serialized into the already open CLI session. No editor actions,
// response interception, cookies, raw page dumps or analytics fields.
export async function inspectList(page: any, policy: Record<string,string>) {
  const clean = (v:string) => v.normalize('NFKC').replace(/\s+/g,' ').trim();
  const onList = () => {
    const u = new URL(page.url());
    return u.origin + u.pathname === policy.list;
  };
  if (!onList()) return 'manual';
  await page.goto(page.url(), {waitUntil:'domcontentloaded',timeout:20000});
  if (!onList()) return 'login';
  const identity = page.locator('css=' + policy.identity);
  const row = page.locator('css=' + policy.row).filter({has:page.getByText(policy.title,{exact:true})});
  try {
    await identity.first().waitFor({state:'visible',timeout:8000});
    if (await identity.count() !== 1 || clean(await identity.innerText()) !== clean(policy.account)) return 'manual';
    await row.first().waitFor({state:'visible',timeout:8000});
    if (await row.count() !== 1) return 'manual';
    if (await identity.count() !== 1 || clean(await identity.innerText()) !== clean(policy.account)) return 'manual';
    const label = row.locator('css=' + policy.label);
    if (await label.count() !== 1 || !await label.isVisible()) return 'manual';
    const text = clean(await label.innerText());
    if (/^(审核中|待审核|正在审核中|审核中,请耐心等待|发布成功!正在审核中)$/.test(text)) return 'reviewing';
    if (/^(审核未通过|未通过|审核不通过|审核失败|已退回)$/.test(text)) return 'rejected';
    if (/^(已发布|已发表|发布成功)$/.test(text)) return 'published';
    return 'manual';
  } catch { return 'uncertain'; }
}

export function probeSource(a:Attempt, identity:string, row:string, label:string) {
  if ([identity,row,label].some(s=>!s || s.length>160 || /[\r\n\0]|>>/.test(s)))
    throw new Error('Provide three scoped CSS selectors');
  const policy = { list:lists[a.platform], title:a.title, account:a.account, identity,row,label };
  return 'async page => (' + inspectList.toString() + ')(page,' + JSON.stringify(policy) + ')';
}

function probe(a:Attempt, session:string, source:string) {
  if (!new RegExp('^dist-' + a.platform + '-[a-f0-9]{8}$').test(session))
    throw new Error('Use the dedicated channel list session');
  const cli = Bun.which('playwright-cli');
  if (!cli) throw new Error('Use track wait and the current browser');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(),'dist-review-'));
  try {
    fs.writeFileSync(path.join(dir,'review.js'),source,{mode:0o600});
    // Keep the same cwd as the host CLI session. No shell or dynamic command text.
    const args = ['-s='+session,'run-code','--filename='+path.join(dir,'review.js')];
    let executable = cli;
    if (process.platform === 'win32' && /\.cmd$/i.test(cli)) {
      const entry = path.join(path.dirname(cli),'node_modules','@playwright','cli','playwright-cli.js');
      const node = Bun.which('node');
      if (!node || !fs.existsSync(entry)) throw new Error('Use track wait for this CLI installation');
      executable = node;
      args.unshift(entry);
    }
    const proc = spawnSync(executable, args,
      {encoding:'utf8',windowsHide:true,timeout:50000,env:{...process.env,PLAYWRIGHT_MCP_OUTPUT_DIR:dir}});
    if (proc.error || proc.status !== 0) throw new Error('CLI unavailable; use track wait');
    const result = /^### Result\r?\n"(reviewing|rejected|published|uncertain|manual|login)"\r?$/m.exec(proc.stdout);
    return result?.[1] ?? 'manual';
  } finally { fs.rmSync(dir,{recursive:true,force:true}); }
}

export async function track(platform:Platform, args:string[]) {
  const [op,id,...rest] = args;
  if (op === 'list' && !id) return {platform, attempts:fs.existsSync('.distribution/publication.sqlite') ? queue(platform) : []};
  if (op === 'adopt') {
    const {values:v} = parseArgs({args:args.slice(1),options:{input:{type:'string'},title:{type:'string'},'account-name':{type:'string'}}});
    const account = v['account-name'] ?? preferences(platform).account;
    if (!account || !v.input || !v.title) throw new Error('adopt --input <file> --title <title> requires account');
    const r = reserve(platform,account,v.input,v.title,undefined,true);
    return {stage:'verify_only',submit_allowed:false,attempt:summary(r.attempt)};
  }
  if (!id) throw new Error('track list | adopt | show | record | wait | watch');
  const a = lookup(platform,id);
  if (op === 'show' && !rest.length) return summary(a);
  if (op === 'record' && rest.length >= 1 && rest.length <= 2)
    return summary(record(a,rest[0],rest[1],Date.now(),a.due !== null));
  if (op === 'wait' && !rest.length) {
    if (a.due !== null) await Bun.sleep(Math.max(0,a.due-Date.now()));
    const current = lookup(platform,id);
    return { ...summary(current), inspect_now:current.due !== null && current.due <= Date.now(),submit_allowed:false };
  }
  if (op === 'watch' && rest.length === 4) {
    const [session,identity,row,label] = rest;
    if (preferences(platform).account !== a.account) throw new Error('Check configured account');
    const source = probeSource(a,identity,row,label);
    return summary(await watch(a,async current=>probe(current,session,source)));
  }
  throw new Error('track show ID | record ID EVENT [URL] | wait ID | watch ID SESSION IDENTITY ROW LABEL');
}
