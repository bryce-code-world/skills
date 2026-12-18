import { afterEach, beforeEach, expect, test } from 'bun:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { dispatch, outcome } from './dispatch';
import { articleTitle } from './wechat-draft';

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

test('project preferences select the channel without granting permission or sharing sessions', async () => {
  fs.mkdirSync('.distribution');
  const set = (channels: unknown) => fs.writeFileSync('.distribution/channels.json', JSON.stringify(channels));
  const zhihu = { account: 'Writer', via: 'browser', default_action: 'draft', session_dir: 'sessions/zhihu' };
  set({ zhihu, wechat: { via: 'browser', account: 'News' } });
  expect((await dispatch(['zhihu','plan'])).default_action).toBe('draft');
  expect((await dispatch(['wechat','check'])).adapter).toBe('publisher_wechat');
  expect((await dispatch(['zhihu','verify'])).session_dir).toBe(path.resolve('sessions/zhihu'));
  expect(fs.existsSync('sessions')).toBe(false);
  expect((await dispatch(['zhihu','verify','--account-name','Other'])).session_dir).toBeUndefined();
  expect((await dispatch(['juejin','check'])).account).toBeUndefined();
  await expect(dispatch(['zhihu','default','--accepted','--input','article.md'])).rejects.toThrow('authorized');
  set({ zhihu, csdn: { ...zhihu, session_dir: './sessions/zhihu' } });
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
