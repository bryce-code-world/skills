import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';

const folder = '.distribution';
const file = folder + '/channels.json';

function readObject(file: string) {
  try {
    const data = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
    if (data && typeof data === 'object' && !Array.isArray(data)) return data;
  } catch (error: any) {
    if (error?.code === 'ENOENT') return undefined;
  }
  // A parser error can include private file contents.
  throw new Error('Invalid ' + file);
}

export function wechatServer() {
  return readObject(folder + '/wechat-server.json') ?? readObject('.baoyu-skills/server.json') ?? {};
}

type Preferences = {
  account?: string;
  via?: 'api' | 'browser';
  default_action?: 'check' | 'draft';
  session_dir?: string;
  expected_app_id?: string;
  require_server?: boolean;
};

// Validate even when the leaf does not exist: a parent junction can redirect Chrome.
export function sessionPath(platform: string, value: string) {
  const dir = path.resolve(value);
  const root = path.resolve(folder, 'sessions', platform);
  const relative = path.relative(root, dir);
  const invalid = 'Browser session must stay in .distribution/sessions/' + platform;
  if (relative && (relative === '..' || relative.startsWith('..' + path.sep) || path.isAbsolute(relative)))
    throw new Error(invalid);
  let current = process.cwd();
  for (const part of path.relative(current, dir).split(path.sep)) {
    if (process.platform === 'win32' && /:|[. ]$/.test(part)) throw new Error(invalid);
    current = path.join(current, part);
    const stat = fs.lstatSync(current, { throwIfNoEntry: false });
    if (stat && (stat.isSymbolicLink() || !stat.isDirectory())) throw new Error(invalid);
  }
  return dir;
}

function validate(channels: Record<string, Preferences>) {
  for (const [name, value] of Object.entries(channels)) {
    if (!['wechat','zhihu','csdn','juejin','xiaohongshu'].includes(name) || !value || typeof value !== 'object' || Array.isArray(value))
      throw new Error('Invalid channel in ' + file);
    const entry = value as Preferences;
    const fields = ['account','via','session_dir','default_action'];
    if (name === 'wechat') fields.push('expected_app_id','require_server');
    for (const [key, item] of Object.entries(entry)) {
      if (!fields.includes(key) || (key === 'require_server' ? typeof item !== 'boolean'
        : typeof item !== 'string' || !item.trim() || item.trim() !== item || /[\r\n\0]/.test(item)))
        throw new Error('Invalid preference for ' + name);
    }
    if (entry.via && entry.via !== 'browser' && !(name === 'wechat' && entry.via === 'api'))
      throw new Error('Unsupported channel route');
    if (entry.default_action && !['check', 'draft'].includes(entry.default_action))
      throw new Error('Only check or draft can be a default');
    if (entry.expected_app_id && !entry.account) throw new Error('WeChat AppID requires a matching account');
    if (entry.session_dir) {
      if (!entry.account) throw new Error('Confirm account before binding a browser session');
      sessionPath(name, entry.session_dir);
    }
  }
}

function load(): Record<string, Preferences> {
  const channels = readObject(file) ?? {};
  validate(channels);
  return channels;
}

export function preferences(platform: string): Preferences {
  return load()[platform] ?? {};
}

function checkPaths() {
  for (const name of [folder, file, '.gitignore']) {
    const stat = fs.lstatSync(name, { throwIfNoEntry: false });
    if (stat && (name === folder ? !stat.isDirectory() : !stat.isFile() || stat.nlink !== 1))
      throw new Error('Unsafe configuration path: ' + name);
  }
}

function protectDirectory(writing: boolean) {
  const prior = fs.existsSync('.gitignore') ? fs.readFileSync('.gitignore', 'utf8') : '';
  const pattern = '/.distribution/';
  const listed = prior.split(/\r?\n/).includes(pattern);
  if (!writing && listed) return;
  let dir = process.cwd();
  while (!fs.existsSync(path.join(dir, '.git')) && dir !== path.dirname(dir)) dir = path.dirname(dir);
  const inGit = fs.existsSync(path.join(dir, '.git'));
  const git = (...args: string[]) => spawnSync('git', args, { encoding: 'utf8', windowsHide: true });
  if (inGit) {
    const tracked = git('ls-files', '--', folder);
    if (tracked.status !== 0 || tracked.stdout) throw new Error('Check tracked files under .distribution before setup');
  }
  if (!listed) {
    const prefix = prior && !prior.endsWith('\n') ? '\n' : '';
    fs.appendFileSync('.gitignore', prefix + pattern + '\n');
  }
  if (inGit && git('check-ignore','-q',folder + '/').status !== 0) throw new Error('Could not protect channel settings');
}

// One writer per project. Re-read under the lock so two channels cannot erase each other.
export function initialize(platform: string, additions: Preferences = {}, useServerId = false, transientBrowser = false,
  cliInstalled = !!Bun.which('playwright-cli')) {
  checkPaths();
  const before = load();
  const current = before[platform] ?? {};
  const via = transientBrowser ? 'browser' : additions.via ?? current.via ?? (platform === 'wechat' ? 'api' : 'browser');
  // A one-off browser task must not change a configured API default.
  if (current.via) delete additions.via;
  if (additions.session_dir && !(additions.account ?? current.account))
    throw new Error('Confirm account before binding a browser session');
  const server = platform === 'wechat' && via === 'api' ? wechatServer() : {};
  const transport = process.env.WECHAT_DRAFT_SERVER_URL && platform === 'wechat' && via === 'api'
    ? 'url' : server.ssh_host ? 'ssh' : server.base_url ? 'url' : undefined;
  if (useServerId) {
    if (!server.expected_app_id || additions.expected_app_id) throw new Error('Confirm a single server AppID');
    additions.expected_app_id = server.expected_app_id;
  }
  if (server.expected_app_id && (additions.expected_app_id ?? current.expected_app_id) &&
      server.expected_app_id !== (additions.expected_app_id ?? current.expected_app_id))
    throw new Error('Configured server AppID mismatch');
  const merge = (entry: Preferences = {}) => {
    for (const [key, value] of Object.entries(additions)) {
      if (Object.hasOwn(entry, key) && entry[key as keyof Preferences] !== value)
        throw new Error('Existing preference conflicts with ' + key);
    }
    return { ...entry, ...additions };
  };
  const merged = merge(current);
  const writing = !before[platform] || Object.keys(merged).length !== Object.keys(current).length;
  if (writing) {
    validate({ ...before, [platform]: merged });
    protectDirectory(true);
    if (!fs.existsSync(folder)) fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
    const lock = folder + '/channels.lock';
    const temp = folder + '/' + randomUUID() + '.tmp';
    const fd = fs.openSync(lock, 'wx', 0o600);
    try {
      const channels = load();
      const entry = merge(channels[platform]);
      if (!channels[platform]) {
        entry.default_action ??= 'check';
        if (platform !== 'wechat') entry.via = 'browser';
      }
      if (transport) entry.require_server ??= true;
      channels[platform] = entry;
      validate(channels);
      fs.writeFileSync(temp, JSON.stringify(channels, null, 2) + '\n', { flag: 'wx', mode: 0o600 });
      fs.renameSync(temp, file);
    } finally {
      fs.closeSync(fd);
      fs.unlinkSync(lock);
      fs.rmSync(temp, { force: true });
    }
  } else protectDirectory(false);
  const prefs = writing ? preferences(platform) : current;
  const missing = prefs.account ? [] : ['account'];
  let suggested: string | undefined;
  if (via === 'browser' && cliInstalled && !prefs.session_dir) {
    missing.push('session_dir');
    suggested = path.join(folder, 'sessions', platform);
  }
  if (via === 'api' && !prefs.expected_app_id) missing.push('expected_app_id');
  if (via === 'api' && prefs.require_server && !transport) missing.push('server');
  return { platform, via, account: prefs.account, default_action: prefs.default_action ?? 'check',
    missing, server: transport, server_app_id_available: !!server.expected_app_id,
    adapter: via === 'browser' ? 'publisher_' + platform : undefined, suggested_session_dir: suggested };
}

// Publication state contains private manuscript metadata. Never write it into tracked paths.
export function protectLedger(file: string) {
  checkPaths();
  protectDirectory(true);
  fs.mkdirSync(folder, { recursive:true, mode:0o700 });
  for (const suffix of ['', '-journal', '-wal', '-shm']) {
    const stat = fs.lstatSync(file + suffix, {throwIfNoEntry:false});
    if (stat && (!stat.isFile() || stat.nlink !== 1)) throw new Error('Unsafe publication database path');
  }
}
