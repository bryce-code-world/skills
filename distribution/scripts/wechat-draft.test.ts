import { test, expect } from 'bun:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { dispatch } from './dispatch';
import { apiCall, findDrafts, main, parseArgs, reserveReceipt, verifyArticle } from './wechat-draft';

test('only explicit draft actions/options are accepted', () => {
  expect(() => parseArgs(['publish'])).toThrow();
  expect(() => parseArgs(['upload', '--remote', 'host'])).toThrow();
  expect(() => parseArgs(['upload', '--input'])).toThrow();
  expect(parseArgs(['prepare', '--input', 'a.md']).action).toBe('prepare');
});

test('duplicate protection scans older pages and fails on truncated lists', async () => {
  const offsets: number[] = [];
  const found = await findDrafts(async (_, payload: any) => {
    offsets.push(payload.offset);
    return { total_count: 21, item: payload.offset === 0
      ? Array.from({ length: 20 }, () => ({ content: { news_item: [{ title: 'other' }] } }))
      : [{ media_id: 'older', content: { news_item: [{ title: 'target' }] } }] };
  }, 'target');
  expect(offsets).toEqual([0, 20]);
  expect(found).toEqual(['older']);
  await expect(findDrafts(async () => ({ total_count: 2, item: [] }), 'x')).rejects.toThrow();
});

test('readback checks all text in order, emphasis, metadata, and cover', () => {
  const expected = { title: 'Title', digest: 'Summary', content: '<p>First</p><p><strong>Last</strong></p>' };
  const actual = { ...expected, thumb_media_id: 'cover' };
  expect(verifyArticle(expected, actual).body).toBe(true);
  for (const change of [{ title: 'wrong' }, { digest: 'wrong' }, { thumb_media_id: '' },
    { content: '<p>First</p><p>Last</p>' }, { content: '<p><strong>Last</strong></p><p>First</p>' }]) {
    expect(() => verifyArticle(expected, { ...actual, ...change })).toThrow();
  }
});

test('receipt reservation prevents a repeated or concurrent submission', () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'distribution-test-'));
  try {
    const file = path.join(directory, 'receipt.json');
    reserveReceipt(file, { status: 'unknown' });
    expect(() => reserveReceipt(file, {})).toThrow();
    expect(JSON.parse(fs.readFileSync(file, 'utf8')).status).toBe('unknown');
  } finally { fs.rmSync(directory, { recursive: true }); }
});

test('API errors do not expose credentials and publishing endpoints are refused', async () => {
  const previous = globalThis.fetch;
  globalThis.fetch = (async () => Response.json({ errcode: 40164, errmsg: 'secret-value' })) as typeof fetch;
  try {
    await expect(apiCall('stable_token', {})).rejects.toThrow('WeChat API error 40164');
    await expect(apiCall('freepublish/submit', {})).rejects.toThrow('Endpoint not allowed');
  } finally { globalThis.fetch = previous; }
});

test('offline end-to-end draft upload/readback and repeated upload refusal', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'distribution-test-'));
  const previousCwd = process.cwd(), previousFetch = globalThis.fetch, previousLog = console.log;
  const endpoints: string[] = [], logs: string[] = [];
  try {
    process.chdir(directory);
    fs.mkdirSync('skill/scripts', { recursive: true });
    fs.writeFileSync('skill/SKILL.md', 'test skill');
    fs.writeFileSync('article.md', '# Title\n\nFirst **Last**\n');
    fs.writeFileSync('cover.png', 'test cover');
    fs.writeFileSync('skill/scripts/wechat-extend-config.ts', `
      import fs from 'node:fs';
      export const loadWechatExtendConfig = () => ({});
      export const resolveAccount = () => ({default_publish_method:'api',default_author:'Author',need_open_comment:fs.existsSync('.comments')?1:0});
      export const loadCredentials = () => ({appId:'test-account',appSecret:'not-a-real-secret'});
    `);
    const html = '<p>First <strong>Last</strong></p>';
    fs.writeFileSync('skill/scripts/md-to-wechat.ts', `
      import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
      const dir=fs.mkdtempSync(path.join(os.tmpdir(),'wechat-article-images-'));
      const htmlPath=path.join(dir,'temp-article.html'); fs.writeFileSync(htmlPath,${JSON.stringify(html)});
      console.log(JSON.stringify({htmlPath,summary:'Summary',contentImages:[]}));
    `);
    fs.writeFileSync('skill/scripts/wechat-api.ts', `console.log(JSON.stringify({success:true,media_id:'test-draft'}));`);
    globalThis.fetch = (async (url: any) => {
      const endpoint = new URL(url).pathname.split('/cgi-bin/')[1];
      endpoints.push(endpoint);
      if (endpoint === 'stable_token') return Response.json({ access_token: 'test-token' });
      if (endpoint === 'draft/batchget') return Response.json({ total_count: 0, item: [] });
      if (endpoint === 'draft/get') return Response.json({ news_item: [{ title: 'Title', author: 'Author', digest: 'Summary', content: html, thumb_media_id: 'cover' }] });
      throw new Error('Unexpected endpoint');
    }) as typeof fetch;
    console.log = value => { logs.push(String(value)); };
    const args = ['--input', path.resolve('article.md'), '--cover', path.resolve('cover.png'), '--expected-app-id', 'test-account', '--account-name', 'Test', '--skill-dir', path.resolve('skill')];
    await expect(main(['upload', ...args.map(x => x === 'test-account' ? 'wrong-account' : x)])).rejects.toThrow('AppID does not match');
    expect(endpoints).toHaveLength(0);
    await main(['upload', ...args]);
    expect(endpoints).toEqual(['stable_token', 'draft/batchget', 'draft/get']);
    expect(JSON.parse(logs.at(-1)!).api_readback.body).toBe(true);
    expect(logs.join('')).not.toContain('not-a-real-secret');
    await expect(main(['upload', ...args])).rejects.toThrow('Receipt already exists');
    expect(fs.readFileSync('article.md', 'utf8')).toBe('# Title\n\nFirst **Last**\n');
    fs.writeFileSync('article-server.md', '---\nplatform: wechat\ntitle: "Title"\n---\n\nFirst **Last**\n');
    fs.mkdirSync('.baoyu-skills', { recursive: true });
    fs.writeFileSync('.baoyu-skills/server.json', JSON.stringify({ base_url: 'http://127.0.0.1:18873', api_key: 'a'.repeat(64), expected_app_id: 'test-account' }));
    const serverCalls: string[] = [];
    let initialOperationKey = '';
    globalThis.fetch = (async (url: any, init: any) => {
      const route = new URL(url).pathname; serverCalls.push(route);
      expect(init.headers.Authorization).toBe('Bearer ' + 'a'.repeat(64));
      if (route === '/v1/account') return Response.json({ app_id: 'test-account', credentials_ready: true });
      if (route === '/v1/drafts') {
        expect(JSON.parse(init.body).content).toBe(html);
        expect(JSON.parse(init.body).author).toBe('Author');
        expect(init.headers['Idempotency-Key']).toMatch(/^[a-f0-9]{64}$/);
        initialOperationKey = init.headers['Idempotency-Key'];
        expect(init.body).not.toContain('not-a-real-secret');
        return Response.json({ media_id: 'server-draft' });
      }
      if (route === '/v1/drafts/server-draft') return Response.json({ news_item: [{ title: 'Title', author: 'Author', digest: 'Summary', content: html, thumb_media_id: 'cover' }] });
      if (route === '/v1/operations/' + initialOperationKey) return Response.json({ media_id: 'server-draft' });
      throw new Error('Unexpected remote route');
    }) as typeof fetch;
    const serverArgs = args.map(x => x === path.resolve('article.md') ? path.resolve('article-server.md') : x);
    fs.mkdirSync('.distribution');
    fs.writeFileSync('.distribution/channels.json', JSON.stringify({ wechat: {
      via: 'api', account: 'Test', expected_app_id: 'test-account', default_action: 'draft', require_server: true,
    } }));
    const draft = ['wechat', 'default', '--accepted', '--authorized', 'draft', ...serverArgs.slice(0,4), ...serverArgs.slice(8)];
    await expect(dispatch([...draft,'--account-name','Other'])).rejects.toThrow('account');
    await expect(dispatch([...draft,'--expected-app-id','wrong'])).rejects.toThrow('AppID');
    expect(serverCalls).toHaveLength(0);
    expect((await dispatch(['wechat','check','--skill-dir',path.resolve('skill')])).expected_account).toBe(true);
    serverCalls.length = 0;
    fs.renameSync('.baoyu-skills/server.json', '.distribution/wechat-server.json');
    const result = await dispatch(draft);
    expect(serverCalls).toEqual(['/v1/account', '/v1/drafts', '/v1/drafts/server-draft']);
    expect(result.backend).toBe('server');
    expect(result.status).toBe('draft_saved');
    expect(result.visual_verification).toBe('pending');
    await expect(dispatch(draft)).rejects.toThrow('Receipt already exists');
    const receiptsDir = path.join('.baoyu-skills', 'distribution', 'receipts');
    const serverReceipt = fs.readdirSync(receiptsDir).map(name => path.join(receiptsDir, name)).find(file => JSON.parse(fs.readFileSync(file, 'utf8')).media_id === 'server-draft')!;
    const saved = JSON.parse(fs.readFileSync(serverReceipt, 'utf8')); delete saved.media_id; saved.status = 'unknown';
    fs.writeFileSync(serverReceipt, JSON.stringify(saved)); fs.writeFileSync('.comments', '1');
    expect((await dispatch(['wechat', 'verify', ...serverArgs])).api_readback.body).toBe(true);
    expect(serverCalls.at(-2)).toBe('/v1/operations/' + initialOperationKey);
    expect(serverCalls.filter(route => route === '/v1/drafts')).toHaveLength(1);
    const callsBeforePrepare = serverCalls.length;
    fs.unlinkSync('.distribution/wechat-server.json');
    await expect(dispatch(['wechat','check','--skill-dir',path.resolve('skill')])).rejects.toThrow('server');
    await expect(main(['upload', ...args])).rejects.toThrow('server');
    await expect(main(['upload', ...args.map(x => x === 'Test' ? 'Other' : x)])).rejects.toThrow('account');
    fs.writeFileSync('.baoyu-skills/server.json', JSON.stringify({ ssh_host: '-oInvalidHost', api_key: 'a'.repeat(64), expected_app_id: 'test-account' }));
    await main(['prepare', ...args]);
    expect(JSON.parse(logs.at(-1)!).status).toBe('prepared');
    expect(serverCalls).toHaveLength(callsBeforePrepare);
    await expect(main(['check'])).rejects.toThrow('Invalid SSH');
  } finally {
    process.chdir(previousCwd); globalThis.fetch = previousFetch; console.log = previousLog;
    fs.rmSync(directory, { recursive: true });
  }
}, 30000);
