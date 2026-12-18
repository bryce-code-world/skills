# 本机渠道偏好

从项目根目录运行 `bun <skill>/scripts/dispatch.ts <平台> plan`，只读账号、路线、默认动作和配置状态。它不会打开浏览器、连接服务器或输出密钥与会话目录。

## 私有目录

每台设备在项目根目录维护自己的 `.distribution/`，先将 `/.distribution/` 加入项目的 `.gitignore`。不要在 Skill 源码中填写个人信息。下面是 `channels.json` 示例，仅配置已经核实的账号。没有偏好的平台可省略。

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
  "juejin": { "via": "browser" }
}
```

SSH 别名、端口、服务密钥和服务对应的 AppID 单独放在同目录的 [wechat-server.json](../server/README.md#连接)。已有旧文件可原样移动，未迁移时兼容 `.baoyu-skills/server.json`。两处不合并。宝玉本地凭据、排版配置、历史回执和预览位置沿用原路径。

## 使用

- `default` 执行配置的 `default_action`，只允许 `check` 或 `draft`，缺省为 `check`。明确指定动作时按本次指令执行。即使默认保存草稿也需实际验收和用户授权，传入 `--accepted --authorized draft`。配置不能授权公开发布。
- 微信默认 `api`，其余平台只支持 `browser`。明确选择的 `--via` 优先。微信 API 使用成对的账号和 AppID，命令行与预设冲突时停止。服务器模式设置 `require_server: true`，缺少服务入口时停止，避免误用本机直连。旧微信命令也检查该限制。独立直连无需服务文件。
- `session_dir` 指向已确认的专用浏览器目录，可以是绝对路径或相对项目根的路径。四个平台不得共用目录。脚本只把路径交给宿主，不创建登录态。显式切换浏览器账号时不沿用默认会话。真实登录和隔离检查遵循[浏览器操作](browser-operation.md)。
- 使用原生脚本而没有 Bun 时，由宿主按以上偏好核对目标与动作，再执行[原生准备](payload-preparation.md)。不要把私有配置复制到报告、日志或聊天中。
