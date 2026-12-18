---
name: distribution
description: "将已验收的成稿投递到微信公众号、知乎、CSDN 或掘金。用于渠道预检、预填、保存或核验草稿、明确授权的公开发布和渠道追踪。支持宝玉排版、微信草稿 API 与已批准的浏览器适配器。不负责创作、改写或制作素材。"
---

# 分发

一次处理一个平台、一个账号和一个动作。多平台分别核验、分别记录。

## 1. 确定本次任务

- 只检查能力用 `check`，本地排版用 `prepare`，核验已有对象用 `verify`。这些动作都不向平台写入。
- 写入前确认目标平台、账号、成稿、素材和本次授权。Broadcast 包按 `platform` 和 `05-验收报告.md` 核对，其他来源接受等价验收依据。有阻塞、缺素材或需要改写时退回上游。只做平台必要的格式映射。
- `fill` 只预填，`draft` 只存草稿，`publish` 需明确公开授权。覆盖、删除、跨账号、预约、群发等须各自授权。遇到歧义先停止写入，按[交付契约](references/delivery-contract.md)核对。

## 2. 执行

在项目根目录用 Bun 运行 [dispatch.ts](scripts/dispatch.ts)。平台为 `wechat`、`zhihu`、`csdn`、`juejin`。分发前自动执行 `<平台> init`，按[本机偏好](references/preferences.md)补齐本次所需的 `missing` 项。已有配置直接复用，不重复询问。先查当前任务和已批准的渠道能力，仍缺信息才一次问清，保存后继续原任务。仅查看配置用 `plan`。偏好不代表写入授权。

```text
bun <skill>/scripts/dispatch.ts <平台> <动作> [参数]
bun <skill>/scripts/dispatch.ts wechat draft --input <稿件> --cover <封面> --accepted --authorized draft
```

- 微信纯文字草稿默认走 [API](references/wechat-api.md)。未配置账号时补 `--account-name` 和 `--expected-app-id`。脚本负责宝玉排版、账号检查、查重、上传和读回。API 不支持发布。缺凭据或调用失败时不自动切换写入方式。
- 其他平台及明确选择的微信浏览器任务按[浏览器操作](references/browser-operation.md)执行。微信带正文图、预填或公开发布需指定 `--via browser`。按返回的 `guide` 只读目标渠道规则，使用已批准的适配器完成页面操作。没有 Bun 时浏览器路线保留[原生入口](references/payload-preparation.md)。
- `browser_required` 表示等待浏览器操作。登录、验证码和风控由用户完成。禁止读取或输出凭据、擅自安装工具或绕过平台限制。

## 3. 核验与记录

- 同一动作只提交一次。结果不明先查原对象或回执，无法确认就报 `unknown`，不盲重试。排版不合格保留原草稿，获准后修正同一对象。
- [微信 API 读回](references/platform-wechat.md)只到 `draft_saved`。各平台都要重新打开草稿核验真实渲染，公开发布核验公开页面。用[证据判定](references/delivery-contract.md#状态证据)确定状态。
- 只读检查只汇报发现。发生外部操作后，在发布包根目录按[交付契约](references/delivery-contract.md)记录 `07-分发报告.md`，按[追踪契约](references/tracking-contract.md)维护 `08-渠道追踪.md`。报告已证实的结果、异常和需要用户接手的事项。
