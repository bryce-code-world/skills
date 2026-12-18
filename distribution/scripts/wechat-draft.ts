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

export function verifyArticle(expected: any, actual: any) {
  if (!actual || actual.title !== expected.title) throw new Error('Readback title mismatch');
  if (!actual.thumb_media_id) throw new Error('Readback cover missing');
  // Compare content, order, and emphasis, allowing platform whitespace changes.
  const normalize = (text: string) => text.replace(/\s+/g, '');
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
      return { baoyu: true, backend: 'server', credentials: info.credentials_ready, expected_account: !!expectedAppId && info.app_id === expectedAppId };
    }
    return { baoyu: true, credentials: !!creds, expected_account: !!expectedAppId && creds?.appId === expectedAppId };
  }
  if (!v.input) throw new Error('--input is required');
  const input = path.resolve(v.input);
  const source = read(input);
  const title = articleTitle(source);
  if (!v.cover || !fs.existsSync(path.resolve(v.cover))) throw new Error('--cover must be an existing local image');
  const cover = path.resolve(v.cover);
  // This first integration covers text articles. Image captions retain the existing browser route.
  if (/!\[[^\]]*\]\(|<img\b/i.test(source)) throw new Error('Body images require the existing platform payload/caption workflow');
  const key = hash(input).slice(0, 16);
  const root = path.join(process.cwd(), '.baoyu-skills', 'distribution');
  const previewPath = path.join(root, 'previews', key + '.html');
  const receiptPath = path.join(root, 'receipts', key + '.json');
  const sourceHash = hash(source), coverHash = hash(fs.readFileSync(cover));
  const receipt = fs.existsSync(receiptPath) ? JSON.parse(read(receiptPath)) : undefined;
  if (action === 'upload' && receipt) throw new Error('Receipt already exists (' + receipt.status + '); use verify, never blind retry');

  let rendered: any;
  try {
    rendered = runBaoyu(skill, 'md-to-wechat.ts', [input, '--theme', v.theme || 'simple', '--color', v.color || 'black']);
    const html = read(rendered.htmlPath);
    fs.mkdirSync(path.dirname(previewPath), { recursive: true });
    fs.writeFileSync(previewPath, html);
  } finally {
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
  const expected = { title, digest: rendered.summary, author: rendered.author || account.default_author || '', content };
  if (rendered.contentImages?.length || /WECHATIMGPH_/.test(content)) throw new Error('Unexpected image placeholder');
  if (action === 'prepare') {
    return { status: 'prepared', title, summary: rendered.summary, preview: previewPath, credentials_ready: !!creds };
  }
  if (serverURL) {
    const info = await remote('/v1/account');
    if (!expectedAppId || info.app_id !== expectedAppId) throw new Error('Server AppID does not match the confirmed target account');
    if (!info.credentials_ready) throw new Error('Server WECHAT_APP_SECRET is not configured');
    if (!v['account-name']) throw new Error('--account-name must be confirmed in the official backend');
    if (receipt && (receipt.app_id !== expectedAppId || receipt.source_hash !== sourceHash || receipt.cover_hash !== coverHash || receipt.html_hash !== hash(content))) throw new Error('Source/account/cover/layout differs from saved receipt; manual review required');
    const payload = { app_id: expectedAppId, title, digest: rendered.summary || '', author: expected.author, content, cover_base64: fs.readFileSync(cover).toString('base64'), need_open_comment: account.need_open_comment, only_fans_can_comment: account.only_fans_can_comment };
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
    const checks = verifyArticle(expected, draft.news_item[0]);
    const readbackPath = path.join(root, 'previews', key + '-readback.html');
    fs.writeFileSync(readbackPath, draft.news_item[0].content);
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
