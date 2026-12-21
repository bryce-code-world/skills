# 本机渠道偏好

## 首次使用

由 Skill 从项目根目录运行 `bun <skill>/scripts/dispatch.ts <平台> init`。只为当前平台建立条目，自动保护 `.distribution/` 并保留其他平台。默认动作沿用 `check`。用户只要求查看、排版或判定结果时分别用 `plan`、`prepare`、`result`，无需先初始化。

1. 若 `missing` 为空，直接执行原任务。账号、路径已确认就复用，执行时照常核对实际账号。调用一次的参数不自动变成长期默认值。
2. 只补原任务需要的缺项。优先从用户本次指令、已确认的项目设置和工具可见信息确定，剩余问题一次询问。仅检查能力不要求先填完账号。首次遇到明确指定的微信浏览器路线时，`init` 和后续动作均带 `--via browser`。已有默认路线不会因此被替换。
3. 用同一 `init` 命令传入已确认字段。没有新增字段时不改写渠道文件。若与已保存值冲突，停止变更，按原任务核对目标。切换账号的一次性操作不要写入默认配置。完成后接着执行原任务，无需用户重发指令。

| 缺项 | 发现与保存 |
| --- | --- |
| `account` | 用 `--account-name <已确认账号>`，不从文件名推断。 |
| `expected_app_id` | 已确认该账号对应当前私有服务且 `server_app_id_available` 为真时用 `--use-server-app-id`，否则用 `--expected-app-id <已确认AppID>`。可同账号一起传入。 |
| `server` | 按[微信连接说明](../server/README.md#连接)恢复已指定服务。`server` 为 `ssh` 或 `url` 只表示已发现入口，运行 `check` 核对。沿用已绑定的 SSH 别名，不猜测其他主机或向用户索取密钥正文。 |
| `session_dir` | 仅对需要持久化目录的后端补齐。Playwright CLI 优先复用已确认目录，新会话只使用 `.distribution/sessions/<平台>/`。按[浏览器操作](browser-operation.md)确认后用 `--session-dir <目录>` 绑定账号。内置浏览器和宿主浏览器使用自己的登录态，无需为它们设置 CLI 目录。 |

`init` 在本地完成，不安装工具、不创建登录态、不调用平台。配置损坏、被跟踪或锁冲突时，保留原件并报告。无服务配置的微信 API 仍可使用[本地直连](wechat-api.md)。没有 Bun 时保留原生浏览器流程。

## 私有目录

每台设备在项目根目录维护自己的 `.distribution/`。`init` 自动补充 `/.distribution/` 忽略规则。下面的 `channels.json` 仅供核对字段，无需手工创建。

```json
{
  "wechat": {
    "account": "公众号名称",
    "expected_app_id": "已核实的公众号 AppID",
    "via": "api",
    "require_server": true,
    "default_action": "draft",
    "session_dir": ".distribution/sessions/wechat"
  },
  "zhihu": {
    "account": "知乎账号",
    "via": "browser",
    "default_action": "draft",
    "session_dir": ".distribution/sessions/zhihu"
  },
  "csdn": { "via": "browser" },
  "juejin": { "via": "browser" },
  "xiaohongshu": { "via": "browser", "account": "笔记账号", "session_dir": ".distribution/sessions/xiaohongshu" }
}
```

SSH 别名、端口、服务密钥和服务对应的 AppID 单独放在同目录的 [wechat-server.json](../server/README.md#连接)。已有旧文件可原样移动，未迁移时兼容 `.baoyu-skills/server.json`。两处不合并。宝玉本地凭据、排版配置、历史回执和预览位置沿用原路径。

## 使用

- `default` 执行配置的 `default_action`，只允许 `check` 或 `draft`，缺省为 `check`。明确指定动作时按本次指令执行。即使默认保存草稿也需实际验收和用户授权，传入 `--accepted --authorized draft`。配置不能授权公开发布。
- 微信默认 `api`，其余平台只支持 `browser`。明确选择的 `--via` 优先。微信 API 使用成对的账号和 AppID，命令行与预设冲突时停止。服务器模式设置 `require_server: true`，缺少服务入口时停止，避免误用本机直连。旧微信命令也检查该限制。独立直连无需服务文件。
- `session_dir` 指向已确认的专用浏览器目录，必须位于项目根下的 `.distribution/sessions/<平台>/` 或其账号子目录。可使用解析到该范围的绝对路径或项目相对路径。拒绝外部目录和符号链接、目录联接。旧配置需要在本地更正路径，脚本不会搜寻旧目录或搬运登录数据。不同平台、账号不得共用目录。脚本只把路径交给执行工具，登录态由浏览器自己保存。显式切换浏览器账号时不沿用默认会话。真实登录和隔离检查遵循[浏览器操作](browser-operation.md)。
- 使用原生脚本而没有 Bun 时，由宿主按以上偏好核对目标与动作，再执行[原生准备](payload-preparation.md)。不要把私有配置复制到报告、日志或聊天中。
