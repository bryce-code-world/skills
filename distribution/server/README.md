# 私有公众号草稿接口

宝玉在调用端将 Markdown 转为 HTML；此服务在固定出口服务器上保存微信密钥，集中调用官方 API 上传封面、创建草稿、查询列表和读回。支持单个公众号的文字及图文草稿，不提供正式发表、群发、删除或通用代理。

Go 1.23 标准库实现，无第三方依赖。使用 `go test -race ./...`、`go vet ./...` 验证；Windows 调用端可运行：

```powershell
powershell -NoProfile -File ../scripts/deploy-wechat-server.ps1 -SshHost <SSH别名> -AppId <目标AppID>
```

入口构建 Linux amd64 静态程序，首次安装到 `/opt/wechat-draft-service/`，由 `wechat-drafts.service` 托管。仅允许更新带 `.managed-by-distribution` 标记的同名部署，保留上一版二进制，不覆盖已有密钥。服务器暂存文件和调用端构建目录在本次流程内清理。部署需要用户已授权的 root SSH；不安装服务器运行时、不修改 Nginx 或防火墙。

## 配置

`/etc/wechat-drafts.env` 是 root 所有的 0600 文件。首次安装会自动生成独立服务访问密钥，微信 AppSecret 保持空值，由用户在服务器编辑：

```dotenv
WECHAT_APP_ID=<目标公众号AppID>
WECHAT_APP_SECRET=<用户在服务器配置>
WECHAT_SERVICE_KEY=<安装时随机生成，保留已有值>
```

配置后运行 `systemctl restart wechat-drafts.service`。将该服务器**实际公网出口 IP**追加到微信开发者平台的 API IP 白名单，不移除其他有效 IP。AppSecret 不需要分发到各调用端，不从网页或浏览器登录态提取，不在聊天中传递。

## 连接

服务固定监听服务器 `127.0.0.1:8873`，本机和其他受信任设备通过 SSH 隧道复用。按[本机偏好](../references/preferences.md)先将项目根目录下的 `.distribution/` 加入 Git 忽略规则，再在 `.distribution/wechat-server.json` 配置自动连接。没有新文件时兼容旧路径 `.baoyu-skills/server.json`。

```json
{
  "ssh_host": "<已配置的SSH别名>",
  "remote_port": 8873,
  "api_key": "<通过可信SSH获得的服务访问密钥，不是AppSecret>",
  "expected_app_id": "<目标公众号AppID>"
}
```

此后直接运行 Distribution 的 `check/upload/verify`，会自动使用当前 OpenSSH 配置建立后台隧道，分配动态回环端口，调用服务并在成功或失败后关闭本次 SSH 进程。`prepare` 只做本地排版，不连接 SSH。各次调用独立，不占用固定本机端口，也不关闭用户已有连接。

自动模式由本进程持续持有回环监听端口，通过自建 `ssh -W` 标准输入/输出转发 TCP，避免先释放端口再绑定的窗口。明确禁用 SSH 自行后台化、ControlMaster/ControlPersist 复用及配置内的额外转发；每次任务最多并发 4 条连接/SSH，连接超时 10 秒，空闲上限 190 秒。收尾先关闭本次 socket，再关闭监听与自建子进程，不触碰其他 SSH 会话。

首次需在该设备配置 SSH 权限及可信主机密钥，确认 `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes <SSH别名> true` 可成功。自动连接禁止交互式密码及主机确认，不自动修改 known_hosts，不输出 SSH 原始错误或密钥。连接失败会停止业务请求，不自动重新上传草稿。

如果需要自己维护已有隧道，也可手动运行：

```sh
ssh -NT -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -L 127.0.0.1:18873:127.0.0.1:8873 <SSH别名>
```

并在配置中仅使用已有入口地址（省略 `ssh_host`）：

```json
{
  "base_url": "http://127.0.0.1:18873",
  "api_key": "<通过可信SSH获得的服务访问密钥，不是AppSecret>",
  "expected_app_id": "<目标公众号AppID>"
}
```

`wechat-draft.ts` 自动发现该文件。显式 `--server-url` 或 `WECHAT_DRAFT_SERVER_URL` 优先于自动隧道，适合已有连接或 HTTPS 入口；服务密钥可通过 `WECHAT_DRAFT_SERVICE_KEY` 覆盖。服务 URL 只接受 HTTPS 或回环地址的 HTTP。此安装不建立公网 HTTPS 路由；其他设备需自己的 SSH 权限和服务访问密钥。

## 接口

除健康检查外，均要求 `Authorization: Bearer <服务访问密钥>`。响应不返回微信 access token 或 AppSecret，不开启 CORS。

| 接口 | 用途 |
| --- | --- |
| `GET /healthz` | 进程状态与凭据是否完整；不调用微信 |
| `GET /v1/account` | 核对目标 AppID 与凭据完整性 |
| `GET /v1/drafts?offset=0` | 官方草稿列表，每页 20 项 |
| `GET /v1/drafts/{media_id}` | 官方草稿读回 |
| `GET /v1/operations/{key}` | 超时后查询持久化回执 |
| `POST /v1/drafts` | 上传封面、新增草稿、读回；不正式发表 |

创建草稿必须提供 64 位小写十六进制 `Idempotency-Key`。JSON 字段为 `app_id`、`title`、`digest`、`author`（可选）、`content`（宝玉生成的 HTML）、`cover_base64`（PNG/JPEG 字节的 Base64）、`need_open_comment`、`only_fans_can_comment`（默认均为 0）。请求体最大 15MiB，封面最大 10MiB，其余长度按官方草稿约束检查，拒绝脚本、iframe 和正文图片。

服务对同账号新增串行化，先分页检查同标题草稿，再上传封面。发起 `draft/add` 前把 `unknown` 回执持久化到 `/var/lib/wechat-drafts/`；成功后原子记录内容 ID。同一个操作键、相同载荷重试只读回已有草稿；键相同但内容变化会拒绝。结果未知时拒绝再次新增，应先检查后台；跨设备重复文章也由同标题检查保护。

`draft_saved` 及 API 读回不等于真实排版验收。仍须按 Distribution 契约，从后台重新打开文章核对，之后才可记 `draft_verified`。服务仅保存操作哈希、状态和内容 ID，不保存源稿、封面、微信凭据或 Token 到回执。稳定 Token 在进程内使用，沿用官方普通模式，不强制刷新。错误仅返回安全代码，`wechat_error_40164` 表示白名单未匹配，`wechat_error_40125` 表示密钥无效。

## 正文图协议

GET /v1/account 的 body_images 标识图文能力。POST /v1/drafts 可传 images_base64 字符串数组，content 使用从 WECHATIMGPH_1 开始的连续占位符，每个仅一次。禁止直接传 img 标签。服务使用 media/uploadimg 获取微信图片地址，按顺序嵌入正文。操作回执额外返回 image_urls 和 thumb_media_id 供内部比对，不能写进公开报告。限制见 [微信 API](../references/wechat-api.md)。
