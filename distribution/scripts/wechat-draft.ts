// Run with Bun. Rendering and uploads are delegated to baoyu-post-to-wechat.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { withSshTunnel } from './ssh-tunnel.ts';
import { preferences, wechatServer } from './preferences.ts';

const API = 'https://api.weixin.qq.com/cgi-bin/';
const hash = (value: string | Buffer) => createHash('sha256').update(value).digest('hex');
const read = (file: string) => fs.readFileSync(file, 'utf8');
const save = (file: string, value: unknown) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(value, null, 2) + '\n');
};

export function parseArgs(args: string[]) {
  const action = args.shift();
  if (!['check', 'prepare', 'upload', 'verify'].includes(action || '')) throw new Error('Action: check | prepare | upload | verify');
  const values: Record<string, string> = {};
  const allowed = ['input', 'cover', 'expected-app-id', 'account-name', 'skill-dir', 'theme', 'color', 'media-id', 'server-url'];
  while (args.length) {
    const key = args.shift()!.replace(/^--/, '');
    const value = args.shift();
    if (!allowed.includes(key) || !value || value.startsWith('--')) throw new Error('Unknown or incomplete option: ' + key);
    values[key] = value;
  }
  return { action: action!, values };
}

export async function apiCall(endpoint: string, payload: unknown, token?: string) {
  if (!['stable_token', 'draft/batchget', 'draft/get'].includes(endpoint)) throw new Error('Endpoint not allowed');
  let response: Response;
  try {
    response = await fetch(API + endpoint + (token ? '?access_token=' + encodeURIComponent(token) : ''), {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload), signal: AbortSignal.timeout(30000),
    });
  } catch { throw new Error('WeChat network request failed; no automatic retry'); }
  if (!response.ok) throw new Error('WeChat HTTP ' + response.status);
  const data = await response.json();
  if (data.errcode) throw new Error('WeChat API error ' + data.errcode);
  return data;
}

// Scan all pages so older same-title drafts also prevent a duplicate upload.
export async function findDrafts(call: (endpoint: string, payload: unknown) => Promise<any>, title: string) {
  const found: string[] = [];
  for (let offset = 0; ; offset += 20) {
    const data = await call('draft/batchget', { offset, count: 20, no_content: 1 });
    if (!Array.isArray(data.item) || !Number.isInteger(data.total_count)) throw new Error('Invalid draft list response');
    for (const item of data.item) {
      if (item.content?.news_item?.some((article: any) => article.title === title)) found.push(item.media_id);
    }
    if (offset + data.item.length >= data.total_count) return found;
    if (data.item.length === 0) throw new Error('Incomplete draft list; upload stopped');
  }
}

export function articleImages(source: string, dir: string) {
  const matches = [...source.matchAll(/^!\[[^\]\r\n]*\]\(([^()\r\n]+)\)\s*$/gm)];
  if (/<img\b|WECHATIMGPH_|^!\[[^\]]*\]\[/im.test(source) || matches.length !== (source.match(/!\[/g) || []).length || matches.length > 20)
    throw new Error('Use standalone Markdown images with local PNG/JPEG paths');
  return matches.map(([, file]) => {
    if (!/\.(png|jpe?g)$/i.test(file) || /[:\\]/.test(file) || path.isAbsolute(file)) throw new Error('Invalid image path');
    const full = fs.realpathSync(path.resolve(dir, file));
    const rel = path.relative(fs.realpathSync(dir), full);
    if (rel.startsWith('..') || path.isAbsolute(rel) || fs.statSync(full).size > 1024 * 1024)
      throw new Error('Image must be within article directory and at most 1 MiB');
    const bytes = fs.readFileSync(full);
    if (!/^(89504e470d0a1a0a|ffd8ff)/.test(bytes.subarray(0,8).toString('hex'))) throw new Error('Invalid PNG/JPEG');
    return { file, bytes };
  });
}

export function verifyImages(op: any, actual: any, count: number) {
  if (!op.thumb_media_id || op.thumb_media_id !== actual.thumb_media_id) throw new Error('Cover readback mismatch');
  const urls = [...String(actual.content).matchAll(/<img\b[^>]*?\s(?:data-)?src=["']([^"']+)["']/gi)].map(m => m[1]);
  const canonical = (src: string) => {
    const u = new URL(src.replace(/&amp;/g, '&'));
    if (!/^https?:$/.test(u.protocol) || u.host !== 'mmbiz.qpic.cn' || u.username || u.password) throw new Error('Unexpected image CDN');
    // draft/get rewrites the CDN size suffix from original (0) to 640.
    return u.pathname.replace(/\/(?:0|640)$/, '/0');
  };
  if (count !== urls.length || count !== op.image_urls?.length || urls.some((u,i) => canonical(u) !== canonical(op.image_urls[i])))
    throw new Error('Image readback order or count mismatch');
  return count;
}

export function verifyArticle(expected: any, actual: any) {
  if (!actual || actual.title !== expected.title) throw new Error('Readback title mismatch');
  if (!actual.thumb_media_id) throw new Error('Readback cover missing');
  // Compare content, order, and emphasis, allowing platform whitespace changes.
  const normalize = (text: string) => text.replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, '');
  const text = (html: string) => normalize(html.replace(/<[^>]+>/g, ''));
  if (text(actual.content) !== text(expected.content)) throw new Error('Readback body mismatch');
  const tags = (html: string, tag: string) => [...html.matchAll(new RegExp('<' + tag + '\\b', 'gi'))].length;
  for (const tag of ['img', 'strong', 'h2', 'h3']) {
    if (tags(actual.content, tag) !== tags(expected.content, tag)) throw new Error('Readback structure mismatch: ' + tag);
  }
  if (expected.digest && actual.digest !== expected.digest) throw new Error('Readback digest mismatch');
  if ((actual.author || '') !== (expected.author || '')) throw new Error('Readback author mismatch');
  return { title: true, body: true, cover: true, structure: true, digest: true };
}

// Baoyu removes the first h1 OR h2. Supply a disposable h1 when
// front matter carries the title and the first heading is a section.
export function headingPlan(source: string) {
  const head = source.match(/^\uFEFF?---[ \t]*\r?\n[\s\S]*?\r?\n---[ \t]*\r?\n/)?.[0] || '';
  const body = source.slice(head.length);
  const plain = body.replace(/^(```+|~~~+)[^\n]*\n[\s\S]*?^\1\s*$/gm, '');
  const sections = [...plain.matchAll(/^##[ \t]+(.+)$/gm)].map(m => m[1].trim());
  const first = plain.match(/^#{1,2}[ \t]+/m)?.[0];
  return { sections, markdown: first?.startsWith('##') ? head + '\n# DistributionTitle\n\n' + body : source };
}

export function checkSections(sections: string[], content: string) {
  const actual = [...content.matchAll(/<h2\b[^>]*>([\s\S]*?)<\/h2>/gi)].map(m => m[1]);
  const clean = (s: string) => s.replace(/<[^>]*>/g,'').replace(/&amp;/g,'&').replace(/&nbsp;/g,' ')
    .replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/[\s*_`]/g,'');
  if (actual.length !== sections.length || actual.some((h,i) => {
    const title = sections[i].replace(/\[([^\]]+)\]\([^)]+\)/g,'$1');
    return !clean(h).includes(clean(title));
  }) || content.includes('DistributionTitle')) throw new Error('Source and rendered section headings differ');
}

export function reserveReceipt(file: string, value: unknown) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(value, null, 2) + '\n', { flag: 'wx' });
}

function runBaoyu(skill: string, script: string, args: string[]) {
  const child = spawnSync(process.execPath, [path.join(skill, 'scripts', script), ...args], {
    encoding: 'utf8', timeout: 180000, maxBuffer: 8 * 1024 * 1024,
  });
  if (child.status !== 0) throw new Error('Baoyu ' + script + ' failed (exit ' + child.status + '); raw output withheld to protect credentials');
  try { return JSON.parse(child.stdout); } catch { throw new Error('Baoyu returned invalid JSON; check receipt before retrying'); }
}

export function articleTitle(source: string) {
  const lines = source.replace(/^\uFEFF/, '').split(/\r?\n/);
  const fields = new Map<string, string>();
  if (lines[0].trimEnd() === '---') {
    const end = lines.findIndex((s, i) => i > 0 && s.trimEnd() === '---');
    if (end < 0) throw new Error('Unclosed front matter');
    for (const line of lines.splice(0, end + 1)) {
      const match = line.match(/^\s*(title|platform)\s*:\s*(.*)$/);
      if (!match) continue;
      if (fields.has(match[1])) throw new Error('Duplicate ' + match[1]);
      fields.set(match[1], match[2].trim().replace(/^(["'])(.*)\1$/, '$2').trim());
    }
  }
  if (fields.has('platform') && fields.get('platform') !== 'wechat') throw new Error('Article platform mismatch');
  const body = lines.join('\n');
  const headings = [...body.matchAll(/^#[ \t]+(.+)$/gm)];
  const heading = headings[0]?.[1].trim();
  const title = fields.get('title') ?? heading;
  if (!title || headings.length > 1 || (heading && heading !== title)) throw new Error('Missing or conflicting article title');
  if (Array.from(title).length > 32) throw new Error('WeChat draft title exceeds 32 characters');
  if (!body.replace(/^#[ \t]+.*$/gm, '').trim()) throw new Error('Article body is empty');
  return title;
}

export async function main(args: string[]) {
  console.log(JSON.stringify(await runWechat(args)));
}

export async function runWechat(args: string[], prefs = preferences('wechat')) {
  const parsed = parseArgs([...args]);
  const { action, values: v } = parsed;
  if (prefs.account && v['account-name'] && prefs.account !== v['account-name'])
    throw new Error('Configured WeChat account mismatch');
  if (prefs.expected_app_id && v['expected-app-id'] && prefs.expected_app_id !== v['expected-app-id'])
    throw new Error('Configured WeChat AppID mismatch');
  if (prefs.account) v['account-name'] = prefs.account;
  if (prefs.expected_app_id) v['expected-app-id'] = prefs.expected_app_id;
  const serverConfig = action === 'prepare' ? {} : wechatServer();
  if (prefs.require_server && action !== 'prepare' && !serverConfig.ssh_host && !serverConfig.base_url &&
      !v['server-url'] && !process.env.WECHAT_DRAFT_SERVER_URL) throw new Error('Required WeChat server is not configured');
  if (action !== 'prepare' && serverConfig.ssh_host && !v['server-url'] && !process.env.WECHAT_DRAFT_SERVER_URL) {
    return withSshTunnel({ host: serverConfig.ssh_host, remotePort: serverConfig.remote_port },
      baseURL => execute(parsed, { ...serverConfig, base_url: baseURL }));
  }
  return execute(parsed, serverConfig);
}

async function execute({ action, values: v }: ReturnType<typeof parseArgs>, serverConfig: Record<string, any>) {
  const serverURL = v['server-url'] || process.env.WECHAT_DRAFT_SERVER_URL || serverConfig.base_url;
  const serverKey = process.env.WECHAT_DRAFT_SERVICE_KEY || serverConfig.api_key;
  const expectedAppId = v['expected-app-id'] || serverConfig.expected_app_id;
  const remote = async (route: string, payload?: unknown, idempotencyKey?: string) => {
    const base = new URL(serverURL);
    if (base.username || base.password || base.search || base.hash || (base.protocol !== 'https:' && !(base.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(base.hostname)))) throw new Error('Server URL requires HTTPS or an SSH loopback tunnel');
    if (!serverKey || serverKey.length < 32) throw new Error('Configure the service key locally');
    let response: Response;
    try {
      response = await fetch(new URL(route, base), { method: payload ? 'POST' : 'GET',
        headers: { Authorization: 'Bearer ' + serverKey, 'Content-Type': 'application/json', ...(idempotencyKey ? { 'Idempotency-Key': idempotencyKey } : {}) },
        body: payload ? JSON.stringify(payload) : undefined, signal: AbortSignal.timeout(180000) });
    } catch { throw new Error('Draft service unreachable; check the SSH tunnel before retrying'); }
    const data = await response.json();
    if (!response.ok) throw new Error('Draft service HTTP ' + response.status + ' (' + String(data.error || 'request_failed').replace(/[^a-zA-Z0-9_]/g, '') + ')');
    return data;
  };
  const skill = path.resolve(v['skill-dir'] || path.join(process.env.CODEX_HOME || path.join(os.homedir(), '.codex'), 'skills', 'baoyu-post-to-wechat'));
  if (!fs.existsSync(path.join(skill, 'SKILL.md'))) throw new Error('Install the documented Baoyu skill first');
  const config = await import(pathToFileURL(path.join(skill, 'scripts', 'wechat-extend-config.ts')).href);
  const account = config.resolveAccount(config.loadWechatExtendConfig());
  if (account.default_publish_method && account.default_publish_method !== 'api') throw new Error('This adapter requires local API mode');
  let creds: any;
  try { creds = config.loadCredentials(account); } catch { /* Local rendering does not need credentials. */ }
  if (action === 'check') {
    if (serverURL) {
      const info = await remote('/v1/account');
      return { baoyu: true, backend: 'server', body_images: !!info.body_images, credentials: info.credentials_ready, expected_account: !!expectedAppId && info.app_id === expectedAppId };
    }
    return { baoyu: true, credentials: !!creds, expected_account: !!expectedAppId && creds?.appId === expectedAppId };
  }
  if (!v.input) throw new Error('--input is required');
  const input = path.resolve(v.input);
  const source = read(input);
  const title = articleTitle(source);
  if (!v.cover || !fs.existsSync(path.resolve(v.cover))) throw new Error('--cover must be an existing local image');
  const cover = path.resolve(v.cover);
  const images = articleImages(source, path.dirname(input));
  if (images.length && action !== 'prepare' && !serverURL) throw new Error('Body images require the private draft server');
  const key = hash(input).slice(0, 16);
  const root = path.join(process.cwd(), '.baoyu-skills', 'distribution');
  const previewPath = path.join(root, 'previews', key + '.html');
  const receiptPath = path.join(root, 'receipts', key + '.json');
  const sourceHash = images.length ? hash(source + images.map(i => hash(i.bytes)).join('')) : hash(source), coverHash = hash(fs.readFileSync(cover));
  const receipt = fs.existsSync(receiptPath) ? JSON.parse(read(receiptPath)) : undefined;
  if (action === 'upload' && receipt) throw new Error('Receipt already exists (' + receipt.status + '); use verify, never blind retry');

  const plan = headingPlan(source);
  let staging: string | undefined;
  let rendered: any;
  try {
    let renderInput = input;
    if (plan.markdown !== source) {
      staging = fs.mkdtempSync(path.join(os.tmpdir(), 'distribution-heading-'));
      renderInput = path.join(staging, path.basename(input));
      for (const { file, bytes } of images) {
        const target = path.resolve(staging, file);
        if (!target.startsWith(staging + path.sep)) throw new Error('Image outside staging area');
        fs.mkdirSync(path.dirname(target), { recursive: true });
        fs.writeFileSync(target, bytes);
      }
      fs.writeFileSync(renderInput, plan.markdown, { flag: 'wx' });
    }
    rendered = runBaoyu(skill, 'md-to-wechat.ts', [renderInput, '--theme', v.theme || 'simple', '--color', v.color || 'black']);
    const html = read(rendered.htmlPath);
    fs.mkdirSync(path.dirname(previewPath), { recursive: true });
    fs.writeFileSync(previewPath, html);
  } finally {
    if (staging) fs.rmSync(staging, { recursive: true });
    // Only the directory returned by this invocation is owned by this operation.
    if (rendered?.htmlPath) {
      const owned = path.dirname(path.resolve(rendered.htmlPath));
      if (path.dirname(owned) !== path.resolve(os.tmpdir()) || !path.basename(owned).startsWith('wechat-article-images-')) throw new Error('Unexpected renderer temporary path; retained');
      fs.rmSync(owned, { recursive: true });
    }
  }
  const html = read(previewPath);
  const content = html.match(/<div id="output">([\s\S]*?)<\/div>\s*<\/body>/)?.[1]?.trim()
    || html.match(/<body[^>]*>([\s\S]*?)<\/body>/i)?.[1]?.trim() || html;
  checkSections(plan.sections, content);
  const slots = content.match(/WECHATIMGPH_\d+/g) || [];
  if (/<img\b/i.test(content) || (rendered.contentImages || []).length !== images.length || slots.length !== images.length ||
      images.some((img,i) => slots[i] !== 'WECHATIMGPH_' + (i+1) || rendered.contentImages[i].originalPath !== img.file))
    throw new Error('Image placeholder mismatch');
  const preview = (body: string) => body.replace(/WECHATIMGPH_(\d+)/g, (_,n) => {
    const bytes = images[Number(n)-1].bytes;
    return '<img style="width:100%;height:auto" src="data:image/' + (bytes[0] === 137 ? 'png' : 'jpeg') + ';base64,' + bytes.toString('base64') + '">';
  });
  if (images.length) fs.writeFileSync(previewPath, preview(html));
  const expected = { title, digest: rendered.summary, author: rendered.author || account.default_author || '', content: preview(content) };
  if (action === 'prepare') {
    return { status: 'prepared', images: images.length, title, summary: rendered.summary, preview: previewPath, credentials_ready: !!creds };
  }
  if (serverURL) {
    const info = await remote('/v1/account');
    if (!expectedAppId || info.app_id !== expectedAppId) throw new Error('Server AppID does not match the confirmed target account');
    if (!info.credentials_ready) throw new Error('Server WECHAT_APP_SECRET is not configured');
    if (!v['account-name']) throw new Error('--account-name must be confirmed in the official backend');
    if (receipt && (receipt.app_id !== expectedAppId || receipt.source_hash !== sourceHash || receipt.cover_hash !== coverHash || receipt.html_hash !== hash(content))) throw new Error('Source/account/cover/layout differs from saved receipt; manual review required');
    if (images.length && !info.body_images) throw new Error('Update the draft server for image support');
    const payload = { ...(images.length ? { images_base64: images.map(i => i.bytes.toString('base64')) } : {}), app_id: expectedAppId, title, digest: rendered.summary || '', author: expected.author, content, cover_base64: fs.readFileSync(cover).toString('base64'), need_open_comment: account.need_open_comment, only_fans_can_comment: account.only_fans_can_comment };
    if (Buffer.byteLength(JSON.stringify(payload)) > 15 * 1024 * 1024) throw new Error('Draft exceeds 15 MiB request limit');
    const operationKey = action === 'verify' && receipt?.operation_key ? receipt.operation_key : hash(JSON.stringify(payload));
    let mediaId = v['media-id'] || receipt?.media_id;
    if (receipt?.media_id && v['media-id'] && receipt.media_id !== v['media-id']) throw new Error('Media ID differs from saved receipt');
    if (action === 'upload') {
      reserveReceipt(receiptPath, { status: 'unknown', app_id: expectedAppId, title, source_hash: sourceHash, cover_hash: coverHash, html_hash: hash(content), operation_key: operationKey });
      const result = await remote('/v1/drafts', payload, operationKey);
      mediaId = result.media_id;
      if (!mediaId) throw new Error('Server upload outcome unknown; verify the operation before retrying');
      save(receiptPath, { status: 'draft_saved', app_id: expectedAppId, title, media_id: mediaId, source_hash: sourceHash, cover_hash: coverHash, html_hash: hash(content), operation_key: operationKey });
    }
    if (!mediaId) mediaId = (await remote('/v1/operations/' + operationKey)).media_id;
    if (!mediaId) throw new Error('Server outcome unknown; inspect the account draft box');
    const draft = await remote('/v1/drafts/' + encodeURIComponent(mediaId));
    if (draft.news_item?.length !== 1) throw new Error('Expected a single-article draft');
    const checks: any = verifyArticle(expected, draft.news_item[0]);
    if (images.length) {
      const op = await remote('/v1/operations/' + operationKey);
      if (op.media_id !== mediaId) throw new Error('Operation draft mismatch');
      checks.body_images = verifyImages(op, draft.news_item[0], images.length);
    }
    const readbackPath = path.join(root, 'previews', key + '-readback.html');
    fs.writeFileSync(readbackPath, draft.news_item[0].content.replace(/(<img\b[^>]*?\s)data-src=/gi, '$1src='));
    save(receiptPath, { status: 'draft_saved', app_id: expectedAppId, account: v['account-name'], title, media_id: mediaId, source_hash: sourceHash, cover_hash: coverHash, html_hash: hash(content), operation_key: operationKey, api_readback: checks, backend: 'server', time: new Date().toISOString() });
    return { status: 'draft_saved', backend: 'server', api_readback: checks, media_id: mediaId, title, preview: readbackPath, visual_verification: 'pending' };
  }
  if (!creds) throw new Error('Missing credentials: configure .baoyu-skills/.env locally; never paste secrets into chat');
  if (!v['expected-app-id'] || creds.appId !== v['expected-app-id']) throw new Error('AppID does not match the confirmed target account');
  if (!v['account-name']) throw new Error('--account-name must be confirmed in the official backend');
  if (receipt && (receipt.app_id !== creds.appId || receipt.source_hash !== sourceHash || receipt.cover_hash !== coverHash || receipt.html_hash !== hash(content))) throw new Error('Source/account/cover/layout differs from saved receipt; manual review required');
  const tokenData = await apiCall('stable_token', { grant_type: 'client_credential', appid: creds.appId, secret: creds.appSecret, force_refresh: false });
  if (!tokenData.access_token) throw new Error('No API token returned');
  const call = (endpoint: string, payload: unknown) => apiCall(endpoint, payload, tokenData.access_token);
  let mediaId = v['media-id'] || receipt?.media_id;
  if (receipt?.media_id && v['media-id'] && receipt.media_id !== v['media-id']) throw new Error('Media ID differs from saved receipt');
  if (action === 'upload') {
    const matches = await findDrafts(call, title);
    if (matches.length) throw new Error('Same-title draft exists; inspect it and use verify with its media ID');
    const pending: any = { status: 'unknown', app_id: creds.appId, account: v['account-name'], title, source_hash: sourceHash, cover_hash: coverHash, html_hash: hash(content), time: new Date().toISOString() };
    // Reserve before invoking upstream, so a crash cannot cause an automatic duplicate.
    reserveReceipt(receiptPath, pending);
    const result = runBaoyu(skill, 'wechat-api.ts', [previewPath, '--title', title, '--summary', rendered.summary || '', '--cover', cover, '--theme', v.theme || 'simple', ...(expected.author ? ['--author', expected.author] : [])]);
    if (!result.success || !result.media_id) throw new Error('Upload outcome unknown; inspect drafts before any retry');
    mediaId = result.media_id;
    save(receiptPath, { ...pending, status: 'draft_saved', media_id: mediaId });
  }
  if (!mediaId) throw new Error('verify requires a receipt or --media-id');
  const draft = await call('draft/get', { media_id: mediaId });
  if (draft.news_item?.length !== 1) throw new Error('Expected a single-article draft');
  const checks = verifyArticle(expected, draft.news_item[0]);
  const readbackPath = path.join(root, 'previews', key + '-readback.html');
  fs.writeFileSync(readbackPath, draft.news_item[0].content);
  save(receiptPath, { ...(receipt || {}), status: 'draft_saved', app_id: creds.appId, account: v['account-name'], title, media_id: mediaId, source_hash: sourceHash, cover_hash: coverHash, html_hash: hash(content), api_readback: checks, time: new Date().toISOString() });
  return { status: 'draft_saved', api_readback: checks, media_id: mediaId, title, preview: readbackPath, visual_verification: 'pending', receipt: receiptPath };
}

if (import.meta.main) main(process.argv.slice(2)).catch(error => {
  console.error(error instanceof Error ? error.message : 'Draft operation failed');
  process.exitCode = 1;
});
