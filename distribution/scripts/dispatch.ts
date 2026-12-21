// Run from the project root with Bun. Browser adapters live in the host.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { parseArgs } from 'node:util';
import { runWechat } from './wechat-draft.ts';
import { initialize, preferences } from './preferences.ts';
import { browserPlan } from './browser.ts';
import { prepareNote } from './xiaohongshu.ts';

import { publicArticle, outcome, type Platform } from './evidence';
import { reserve, summary } from './publication';
import { track } from './review';
export { outcome };

function prepareBrowser(platform: Platform, input: string, requireCover: boolean) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'distribution-'));
  try {
    const manifest = path.join(dir, 'manifest.json');
    if (platform === 'xiaohongshu') return prepareNote(input, manifest);
    const win = process.platform === 'win32';
    const script = path.join(import.meta.dir, 'prepare_article');
    const args = win
      ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script + '.ps1', '-Platform', platform, '-InputPath', input, '-OutputDirectory', dir]
      : [script + '.sh', '--platform', platform, '--input', input, '--output', dir];
    const result = spawnSync(win ? 'powershell.exe' : 'sh', args, { windowsHide: true, encoding: 'utf8' });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error('Native preparation failed: ' + result.stderr.trim().split('\n')[0]);
    const data = JSON.parse(fs.readFileSync(manifest, 'utf8'));
    if (data.platform !== platform || !data.title?.trim() || (requireCover && (!data.cover || !fs.statSync(data.cover).isFile())))
      throw new Error('Check platform, title and cover in front matter');
    return manifest;
  } catch (error) {
    fs.rmSync(dir, { recursive: true, force: true });
    throw error;
  }
}

export async function dispatch(args: string[], cliInstalled?: boolean): Promise<Record<string, any>> {
  const [name, requested, ...options] = args;
  const target = name === 'xhs' ? 'xiaohongshu' : name;
  if (!Object.hasOwn(publicArticle, target)) throw new Error('Platform: ' + Object.keys(publicArticle).join(' | '));
  const platform = target as Platform;
  // Local result classification never loads credentials or calls a backend.
  if (requested === 'result') {
    const [operation, observations, url] = options;
    if (!observations || options.length > 3) throw new Error('result <action> <comma-separated evidence> [public-url]');
    return { platform, action: operation, status: outcome(operation, observations.split(','), url, platform), url };
  }
  if (requested === 'track') return track(platform, options);
  const prefs = preferences(platform);
  const route = prefs.via ?? (platform === 'wechat' ? 'api' : 'browser');
  const fallback = prefs.default_action ?? 'check';
  if (requested === 'plan') {
    if (options.length) throw new Error('plan takes no options');
    return { platform, via: route, account: prefs.account, default_action: fallback,
      session_configured: !!prefs.session_dir, require_server: !!prefs.require_server };
  }
  const action = requested === 'default' ? fallback : requested;
  const base = { platform, action };
  if (!['init', 'check', 'prepare', 'fill', 'draft', 'publish', 'verify'].includes(action))
    throw new Error('Action: init | plan | default | check | prepare | fill | draft | publish | verify | result | track');
  const write = ['fill', 'draft', 'publish'].includes(action);
  const apiFields = ['expected-app-id', 'skill-dir', 'cover', 'theme', 'color', 'media-id'];
  const forwardedFields = ['account-name', 'input', ...apiFields];
  const fields = action === 'init' ? ['via', 'account-name', 'expected-app-id', 'session-dir'] : ['via', 'authorized', ...(action === 'publish' ? ['retry-of'] : []), ...forwardedFields];
  const { values: v, tokens } = parseArgs({ args: options, tokens: true, options: {
    ...Object.fromEntries(fields.map(name => [name, { type: 'string' }])),
    [action === 'init' ? 'use-server-app-id' : 'accepted']: { type: 'boolean' },
  } });
  const seen = new Set<string>();
  for (const token of tokens) {
    if (token.kind !== 'option' || seen.has(token.name) || token.value?.trim() === '') throw new Error('Duplicate or invalid option');
    seen.add(token.name);
  }
  const via = v.via ?? route;
  const account = v['account-name'] ?? prefs.account;
  if (via !== 'browser' && !(via === 'api' && platform === 'wechat' && !['fill','publish'].includes(action)))
    throw new Error('Unsupported route. Browser operations require a confirmed browser workflow.');
  if (action === 'init') {
    const setup = initialize(platform, {
      ...(v.via && { via }),
      ...(v['account-name'] && { account: String(v['account-name']) }),
      ...(v['expected-app-id'] && { expected_app_id: String(v['expected-app-id']) }),
      ...(v['session-dir'] && { session_dir: String(v['session-dir']) }),
    }, !!v['use-server-app-id'], false, cliInstalled);
    return setup.via === 'browser' ? { ...setup, ...browserPlan(platform, undefined, cliInstalled) } : setup;
  }
  if (write && (!account || !v.accepted || v.authorized !== action))
    throw new Error('Requires confirmed --account-name, --accepted and --authorized matching the action');
  if (!write && (v.accepted || v.authorized)) throw new Error('Read-only actions take no write approval');
  if (action === 'verify' && !account) throw new Error('Confirm --account-name for verification');
  if ((write || action === 'prepare') && !v.input) throw new Error('Missing --input');
  if (via === 'browser') {
    if (apiFields.some(key => seen.has(key))) throw new Error('Browser route uses front matter, not API parameters');
    if (action !== 'prepare' && !Object.keys(prefs).length) initialize(platform, {}, false, true);
    const manifest = write || action === 'prepare' ? prepareBrowser(platform, path.resolve(String(v.input)), write) : undefined;
    let attempt;
    if (action === 'publish' && manifest) {
      try {
        const data = JSON.parse(fs.readFileSync(manifest,'utf8'));
        const decision = reserve(platform, String(account), String(v.input), data.title, v['retry-of'] as string | undefined);
        attempt = summary(decision.attempt);
        if (!decision.created) {
          fs.rmSync(path.dirname(manifest), { recursive:true });
          return { ...base, stage:'verify_only', submit_allowed:false, attempt, guide:'references/publication.md' };
        }
      } catch (error) {
        fs.rmSync(path.dirname(manifest), { recursive:true, force:true });
        throw error;
      }
    }
    const profile = prefs.session_dir && account && account === prefs.account && action !== 'prepare'
      ? path.resolve(prefs.session_dir) : undefined;
    return { ...base, stage: action === 'prepare' ? 'prepared' : 'browser_required',
      ...(attempt ? { attempt, tracking_guide:'references/publication.md' } : {}),
      account, adapter: 'publisher_' + platform, manifest,
      session_dir: profile,
      ...(action === 'prepare' ? {} : browserPlan(platform, profile, cliInstalled)),
      guide: 'references/platform-' + platform + '.md' };
  }
  if (v['media-id'] && action !== 'verify') throw new Error('--media-id is for verify only');
  if (action === 'draft' && !v['expected-app-id'] && !prefs.expected_app_id)
    throw new Error('Confirm --expected-app-id before uploading');
  if (action !== 'prepare' && !Object.keys(prefs).length) initialize(platform);
  const forwarded = forwardedFields.filter(key => seen.has(key))
    .flatMap(key => ['--' + key, String(v[key])]);
  const result = await runWechat([action === 'draft' ? 'upload' : action, ...forwarded], prefs);
  return { ...base, ...result };
}

if (import.meta.main) dispatch(process.argv.slice(2)).then(result => {
  console.log(JSON.stringify(result));
}).catch(error => {
  console.error(error instanceof Error ? error.message : 'Dispatch failed');
  process.exitCode = 1;
});
