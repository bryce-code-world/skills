import fs from 'node:fs';
import path from 'node:path';

const folder = '.distribution';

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

export function preferences(platform: string): Preferences {
  const file = folder + '/channels.json';
  const channels = readObject(file) ?? {};
  const sessions = new Set<string>();
  for (const [name, value] of Object.entries(channels)) {
    if (!['wechat','zhihu','csdn','juejin'].includes(name) || !value || typeof value !== 'object' || Array.isArray(value))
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
      const dir = path.resolve(entry.session_dir);
      const real = fs.existsSync(dir) ? fs.realpathSync(dir) : dir;
      const id = process.platform === 'win32' ? real.toLowerCase() : real;
      if (sessions.has(id)) throw new Error('Channels cannot share a browser session');
      sessions.add(id);
    }
  }
  return channels[platform] ?? {};
}
