import { afterEach, beforeEach, expect, test } from 'bun:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { dispatch, outcome } from './dispatch';
import { articleTitle } from './wechat-draft';
import { browserPlan } from './browser';

// Tests must not pick up the caller's channel accounts or server configuration.
let previous: string, workspace: string;
beforeEach(() => {
  previous = process.cwd();
  workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'dispatch-project-'));
  process.chdir(workspace);
});
afterEach(() => {
  process.chdir(previous);
  fs.rmSync(workspace, { recursive: true });
});

const config = '.distribution/channels.json';
const readConfig = () => JSON.parse(fs.readFileSync(config, 'utf8'));

test('CLI is headless with an isolated profile, then in-app and host browsers are candidates', async () => {
  const dir = path.resolve('.distribution/sessions/xiaohongshu');
  const cli = browserPlan('xiaohongshu', dir, true);
  expect(cli.browser_order).toEqual(['playwright-cli','in-app','host']);
  expect(cli.playwright?.open_args).toContain('--profile=' + dir);
  expect(cli.playwright?.open_args).not.toContain('--headed');
  expect(cli.playwright?.open_args).toContain('https://creator.xiaohongshu.com/publish/publish');
  expect(browserPlan('zhihu', undefined, true).playwright).toBeUndefined();
  const alt = browserPlan('xiaohongshu', dir, false);
  expect(alt.browser_order).toEqual(['in-app','host']);
  expect(alt.playwright).toBeUndefined();
  const init = await dispatch(['xhs','init'], false);
  expect(init.missing).toEqual(['account']);
  expect(init.suggested_session_dir).toBeUndefined();
  expect(init.browser_order).toEqual(['in-app','host']);
});

test('Xiaohongshu image notes preserve order, text and topics, with no publish side effect', async () => {
  const first = await dispatch(['xhs','init'], true);
  expect(first.platform).toBe('xiaohongshu');
  expect(first.suggested_session_dir).toBe(path.join('.distribution','sessions','xiaohongshu'));
  await dispatch(['xiaohongshu','init','--account-name','Writer','--session-dir',first.suggested_session_dir]);
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=','base64');
  for (const name of ['第二张.png','first image.png']) fs.writeFileSync(name, png);
  const note = '---\nplatform: xiaohongshu\ntitle: 我的笔记\nimages:\n  - first image.png\n  - 第二张.png\ntopics: [摄影, 城市]\n---\n第一段\n\n第二段🌈\n';
  fs.writeFileSync('note.md',note);
  const args = ['--input','note.md','--accepted','--authorized','draft'];
  await expect(dispatch(['xhs','publish',...args])).rejects.toThrow('authorized');
  await expect(dispatch(['xhs','draft',...args,'--via','api'])).rejects.toThrow('Unsupported');
  const result = await dispatch(['xhs','draft',...args]);
  try {
    expect(result.stage).toBe('browser_required');
    expect(result.status).toBeUndefined();
    expect(result.guide).toBe('references/platform-xiaohongshu.md');
    const data = JSON.parse(fs.readFileSync(result.manifest,'utf8'));
    expect(data.images).toEqual([path.resolve('first image.png'),path.resolve('第二张.png')]);
    expect(data.cover).toBe(data.images[0]);
    expect(data.topics).toEqual(['摄影','城市']);
    expect(data.body).toBe('第一段\n\n第二段🌈');
    expect(data.title).toBe('我的笔记');
    expect(fs.existsSync(result.session_dir)).toBe(false);
  } finally { fs.rmSync(path.dirname(result.manifest),{recursive:true}); }
  fs.writeFileSync('fake.png','not an image');
  for (const bad of [note.replace('xiaohongshu','zhihu'), note.replace('第二张.png','absent.png'),
    note.replace('第二张.png','fake.png'), note.replace('images:', 'cover: 第二张.png\nimages:'),
    note.replace('images:', 'cover: ' + JSON.stringify(path.resolve('first image.png')) + '\nimages:'),
    note.replace('第二张.png','../private.png'), note.replace('第二张.png','first image.png'),
    note.replace(/images:[\s\S]*?topics:/,'images: []\ntopics:'), note.replace('第一段\n\n第二段🌈','')]) {
    fs.writeFileSync('note.md',bad);
    await expect(dispatch(['xhs','prepare','--input','note.md'])).rejects.toThrow();
  }
  const url = 'https://www.xiaohongshu.com/explore/0123456789abcdef01234567';
  expect((await dispatch(['xhs','result','publish','public-match',url])).status).toBe('publish_verified');
  await expect(dispatch(['xhs','result','publish','public-match',url+'?xsec_token=x'])).rejects.toThrow();
});

test('first use initializes only this platform and remembers confirmed fields across invocations', async () => {
  fs.writeFileSync('.gitignore', 'existing');
  await dispatch(['zhihu','plan']);
  await dispatch(['zhihu','result','draft','submitted']);
  expect(fs.existsSync(config)).toBe(false);
  fs.mkdirSync('自媒体文章/渠道登录缓存/zhihu', { recursive: true });
  const first = await dispatch(['zhihu','init'], true);
  expect(first.missing).toEqual(['account','session_dir']);
  expect(first.suggested_session_dir).toBe(path.join('.distribution','sessions','zhihu'));
  expect(Object.keys(readConfig())).toEqual(['zhihu']);
  expect(fs.readFileSync('.gitignore','utf8')).toBe('existing\n/.distribution/\n');
  const partial = await dispatch(['zhihu','init','--account-name','Writer'], true);
  expect(partial.missing).toEqual(['session_dir']);
  await dispatch(['zhihu','init','--session-dir',first.suggested_session_dir]);
  const content = fs.readFileSync(config,'utf8');
  fs.utimesSync(config, 1000000000, 1000000000);
  expect((await dispatch(['zhihu','init'])).missing).toEqual([]);
  expect((await dispatch(['zhihu','verify'])).account).toBe('Writer');
  expect(fs.statSync(config).mtimeMs).toBe(1000000000000);
  await expect(dispatch(['zhihu','init','--account-name','Other'])).rejects.toThrow();
  expect(fs.readFileSync(config,'utf8')).toBe(content);
  await dispatch(['csdn','check']);
  expect(Object.keys(readConfig())).toEqual(['zhihu','csdn']);
  expect(readConfig().zhihu.account).toBe('Writer');
  expect(fs.existsSync('.distribution/sessions/csdn')).toBe(false);
  expect(fs.readFileSync('.gitignore','utf8')).toBe('existing\n/.distribution/\n');
}, 15000);

test('server discovery uses existing settings without copying credentials or authorizing upload', async () => {
  await dispatch(['wechat','init']);
  fs.mkdirSync('.baoyu-skills');
  fs.writeFileSync('.baoyu-skills/server.json', JSON.stringify({ssh_host:'demo',expected_app_id:'demo-id',api_key:'private-example'}));
  const first = await dispatch(['wechat','init']);
  expect(first.server).toBe('ssh');
  expect(first.server_app_id_available).toBe(true);
  expect(first.missing).toEqual(['account','expected_app_id']);
  const ready = await dispatch(['wechat','init','--account-name','News','--use-server-app-id']);
  expect(ready.missing).toEqual([]);
  expect(readConfig().wechat.expected_app_id).toBe('demo-id');
  expect(readConfig().wechat.require_server).toBe(true);
  expect(JSON.stringify([first,ready,readConfig()])).not.toContain('private-example');
  await expect(dispatch(['wechat','draft','--accepted','--input','a.md'])).rejects.toThrow('authorized');
});

test('first use protects files in Git and does not replace corrupt or tracked settings', async () => {
  const git = (...args: string[]) => execFileSync('git',args,{encoding:'utf8'});
  git('init','-q');
  fs.writeFileSync('.gitignore','/.distribution/channels.json\n');
  await dispatch(['juejin','init']);
  expect(git('check-ignore',config).trim()).toBe(config);
  expect(git('check-ignore','.distribution/wechat-server.json').trim()).toBe('.distribution/wechat-server.json');
  git('add','-f',config);
  const old = fs.readFileSync(config,'utf8');
  await expect(dispatch(['csdn','init'])).rejects.toThrow('tracked');
  expect(fs.readFileSync(config,'utf8')).toBe(old);
  fs.writeFileSync(config,'{broken');
  await expect(dispatch(['wechat','init'])).rejects.toThrow('Invalid');
  expect(fs.readFileSync(config,'utf8')).toBe('{broken');
}, 30000);

test('one-off browser checks do not load server secrets or bind an unknown session', async () => {
  fs.mkdirSync('.distribution');
  fs.writeFileSync('.distribution/wechat-server.json', '{bad');
  await dispatch(['wechat','check','--via','browser']);
  expect((await dispatch(['wechat','plan'])).via).toBe('api');
  await expect(dispatch(['zhihu','init','--session-dir','test'])).rejects.toThrow('account');
  expect(readConfig().zhihu).toBeUndefined();
});

test('profiles stay within the project and platform even when old directories exist', async () => {
  fs.mkdirSync('自媒体文章/browser-sessions/csdn', { recursive: true });
  const first = await dispatch(['csdn','init','--account-name','Writer'], true);
  const root = path.join('.distribution','sessions','csdn');
  expect(first.suggested_session_dir).toBe(root);
  for (const dir of ['自媒体文章/browser-sessions/csdn','sessions/csdn','.distribution/sessions',
    '.distribution/sessions/zhihu',path.join(root,'..','..','outside'),path.resolve('../external')]) {
    await expect(dispatch(['csdn','init','--session-dir',dir], true)).rejects.toThrow('session');
    expect(readConfig().csdn.session_dir).toBeUndefined();
  }
  const account = path.resolve(root,'writer');
  await dispatch(['csdn','init','--session-dir',account], true);
  expect((await dispatch(['csdn','check'], true)).playwright.open_args).toContain('--profile=' + account);
  fs.mkdirSync('outside');
  fs.symlinkSync(path.resolve('outside'), '.distribution/sessions', process.platform === 'win32' ? 'junction' : 'dir');
  await expect(dispatch(['csdn','verify'], true)).rejects.toThrow('session');
  expect(fs.readdirSync('outside')).toEqual([]);
});

test('project preferences select the channel without granting permission or sharing sessions', async () => {
  fs.mkdirSync('.distribution');
  const set = (channels: unknown) => fs.writeFileSync('.distribution/channels.json', JSON.stringify(channels));
  const zhihu = { account: 'Writer', via: 'browser', default_action: 'draft', session_dir: '.distribution/sessions/zhihu' };
  set({ zhihu, wechat: { via: 'browser', account: 'News' } });
  expect((await dispatch(['zhihu','plan'])).default_action).toBe('draft');
  expect((await dispatch(['wechat','check'])).adapter).toBe('publisher_wechat');
  expect((await dispatch(['zhihu','verify'])).session_dir).toBe(path.resolve('.distribution/sessions/zhihu'));
  expect(fs.existsSync('sessions')).toBe(false);
  expect((await dispatch(['zhihu','verify','--account-name','Other'])).session_dir).toBeUndefined();
  expect((await dispatch(['juejin','check'])).account).toBeUndefined();
  await expect(dispatch(['zhihu','default','--accepted','--input','article.md'])).rejects.toThrow('authorized');
  set({ zhihu, csdn: { ...zhihu, session_dir: './.distribution/sessions/zhihu' } });
  await expect(dispatch(['zhihu','check'])).rejects.toThrow('session');
  set({ zhihu: { ...zhihu, default_action: 'publish' } });
  await expect(dispatch(['zhihu','default'])).rejects.toThrow();
  set({ wechat: { expected_app_id: 'unbound' } });
  await expect(dispatch(['wechat','plan'])).rejects.toThrow('account');
  fs.writeFileSync('.distribution/channels.json', '{"fake_private_value"');
  await expect(dispatch(['zhihu','check'])).rejects.toThrow(/^Invalid .distribution\/channels.json$/);
});

test('rejects ambiguous or unapproved operations before any backend runs', async () => {
  for (const args of [
    ['other', 'check'], ['wechat', 'upload'], ['wechat', 'publish'], ['wechat', 'fill'],
    ['csdn', 'check', '--via', 'api'], ['wechat', 'draft', '--account-name', 'A'],
    ['zhihu', 'publish', '--accepted', '--authorized', 'draft', '--account-name', 'A'],
    ['wechat', 'draft', '--authorized', 'draft', '--account-name', 'A'],
    ['wechat', 'draft', '--authorized', 'draft', '--authorized', 'publish'],
    ['wechat', 'draft', '--accepted', '--authorized', 'draft', '--media-id', 'x'],
  ]) await expect(dispatch(args)).rejects.toThrow();
  await expect(dispatch(['wechat','draft','--accepted','--authorized','draft','--account-name','A',
    '--input','a.md','--cover','a.png'])).rejects.toThrow('--expected-app-id');
});

test('browser routes only prepare payloads, independent of external accounts', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), '渠道 test-'));
  try {
    const file = path.join(root, '稿件.md');
    fs.writeFileSync(path.join(root, 'cover.png'), 'image');
    for (const platform of ['zhihu', 'csdn', 'juejin', 'wechat']) {
      const via = platform === 'wechat' ? ['--via','browser'] : [];
      const check = await dispatch([platform, 'check', ...via]);
      expect(check.adapter).toBe('publisher_' + platform);
      expect(check.manifest).toBeUndefined();
      fs.writeFileSync(file, '---\nplatform: ' + platform + '\ntitle: Article\ncover: cover.png\n---\n\nFirst paragraph.\n');
      const action = platform === 'csdn' ? 'publish' : 'draft';
      const result = await dispatch([platform, action, ...via, '--accepted', '--authorized', action,
        '--account-name', 'Test', '--input', file]);
      try {
        expect(result.stage).toBe('browser_required');
        expect(result.status).toBeUndefined();
        const manifest = JSON.parse(fs.readFileSync(result.manifest, 'utf8'));
        expect(manifest.platform).toBe(platform);
        expect(fs.readFileSync(manifest.body_markdown, 'utf8').trim()).toBe('First paragraph.');
      } finally { fs.rmSync(path.dirname(result.manifest), { recursive: true }); }
    }
    await expect(dispatch(['zhihu', 'prepare', '--input', file])).rejects.toThrow();
    fs.writeFileSync(file, '---\nplatform: zhihu\ntitle: Draft\n---\nBody\n');
    await expect(dispatch(['zhihu','draft','--input',file,'--account-name','A','--accepted','--authorized','draft'])).rejects.toThrow('cover');
  } finally { fs.rmSync(root, { recursive: true }); }
}, 30000);

test('article checks need no private configuration or Baoyu installation', () => {
  expect(articleTitle('# Article\n\ntitle: in body')).toBe('Article');
  expect(articleTitle('\uFEFF---\r\nplatform: wechat\r\ntitle: "Title"\r\n---\r\nBody')).toBe('Title');
  for (const src of ['# Only title', '---\nplatform: zhihu\ntitle: T\n---\nBody',
    '---\ntitle: T\ntitle: U\n---\nBody', '# A\nText\n# B', '---\ntitle: Missing close\n']) {
    expect(() => articleTitle(src)).toThrow();
  }
});

test('CSDN review attempts and technical draft readback use separate evidence', async () => {
  const result = async (platform: string, action: string, facts: string, ...url: string[]) =>
    (await dispatch([platform, 'result', action, facts, ...url])).status;
  for (const channel of ['csdn', 'juejin']) {
    expect(await result(channel, 'draft', 'saved,reopened,readback')).toBe('draft_saved');
    expect(await result(channel, 'draft', 'reopened,readback,rendered')).toBe('draft_verified');
  }
  expect(await result('csdn', 'publish', 'submitted')).toBe('unknown');
  expect(await result('csdn', 'publish', 'failed')).toBe('failed');
  expect(await result('csdn', 'publish', 'published')).toBe('published');
  expect(await result('csdn', 'publish', 'public-match', 'https://blog.csdn.net/example/article/details/123')).toBe('publish_verified');
  expect(fs.existsSync(config)).toBe(false);
});

test('evidence limits the status and never treats an editor URL as public', () => {
  expect(outcome('draft', ['submitted'])).toBe('unknown');
  expect(outcome('draft', ['saved','readback'])).toBe('draft_saved');
  expect(outcome('draft', ['reopened','readback'])).toBe('draft_saved');
  expect(outcome('draft', ['reopened','readback','rendered'])).toBe('draft_verified');
  expect(outcome('publish', ['published'])).toBe('published');
  expect(outcome('publish', ['published','public-match'])).toBe('published');
  expect(outcome('publish', ['public-match'], 'https://zhuanlan.zhihu.com/p/123', 'zhihu')).toBe('publish_verified');
  expect(() => outcome('draft', ['published'])).toThrow();
  for (const url of ['https://mp.weixin.qq.com/cgi-bin/edit?token=x','https://evil.example/p/1','https://zhuanlan.zhihu.com/p/123?token=x'])
    expect(() => outcome('publish', ['public-match'], url, 'zhihu')).toThrow();
});
