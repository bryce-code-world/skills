import path from 'node:path';
import { sessionPath } from './preferences';
import { randomUUID } from 'node:crypto';

const entry = {
  wechat: 'https://mp.weixin.qq.com/',
  zhihu: 'https://www.zhihu.com/creator',
  csdn: 'https://mp.csdn.net/',
  juejin: 'https://juejin.cn/creator',
  xiaohongshu: 'https://creator.xiaohongshu.com/publish/publish',
};

// The host can see its own browser tools. Bun can only discover the local CLI.
export function browserPlan(platform: keyof typeof entry, profile?: string, installed = !!Bun.which('playwright-cli')) {
  const url = entry[platform];
  const session = 'dist-' + platform + '-' + randomUUID().slice(0, 8);
  return {
    entry_url: url,
    browser_order: installed ? ['playwright-cli', 'in-app', 'host'] : ['in-app', 'host'],
    playwright: installed && profile ? {
      session,
      output_dir: path.resolve('.distribution', 'artifacts', session),
      open_args: ['-s=' + session, 'open', url, '--browser=chrome', '--profile=' + sessionPath(platform, profile)],
    } : undefined,
  };
}
