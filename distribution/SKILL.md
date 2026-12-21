---
name: distribution
description: "分发已验收的小红书图文笔记、微信公众号、知乎、CSDN 和掘金文章。支持渠道预检、预填、草稿、授权发布、防重复提交、审核复查、失败恢复和公开页核验。支持 Playwright CLI 无头浏览器、Agent 内置浏览器、宿主浏览器及微信草稿 API。不负责创作、改写、制作素材或采集运营数据。"
---

# 分发

一次处理一个平台、一个账号和一个动作。多平台分别核验、分别记录。

## 1. 确定本次任务

- 只检查能力用 `check`，本地排版用 `prepare`，核验已有对象用 `verify`。这些动作都不向平台写入。
- 写入前确认目标平台、账号、成稿、素材和本次授权。Broadcast 包按 `platform` 和 `05-验收报告.md` 核对，其他来源接受等价验收依据。有阻塞、缺素材或需要改写时退回上游。只做平台必要的格式映射。
- `fill` 只预填，`draft` 只存草稿，`publish` 需明确公开授权。覆盖、删除、跨账号、预约、群发等须各自授权。遇到歧义先停止写入，按[交付契约](references/delivery-contract.md)核对。

## 2. 执行

在项目根目录用 Bun 运行 [dispatch.ts](scripts/dispatch.ts)。平台为 `wechat`、`zhihu`、`csdn`、`juejin`、`xiaohongshu`（简写 `xhs`）。分发前自动执行 `<平台> init`，按[本机偏好](references/preferences.md)补齐本次所需的 `missing` 项。已有配置直接复用，只问无法确定的缺项，保存后继续原任务。仅查看配置用 `plan`。偏好不代表写入授权。

```text
bun <skill>/scripts/dispatch.ts <平台> <动作> [参数]
bun <skill>/scripts/dispatch.ts wechat draft --input <稿件> --cover <封面> --accepted --authorized draft
```

- 微信草稿默认走 [API](references/wechat-api.md)。未配置账号时补 `--account-name` 和 `--expected-app-id`。脚本负责宝玉排版、账号检查、查重、上传和读回。API 不支持发布。缺凭据或调用失败时不自动切换写入方式。
- [小红书图文](references/platform-xiaohongshu.md)使用有序图片和纯文本笔记。独立浏览器会话统一保存到项目的 `.distribution/sessions/<平台>/`。已有本地草稿继续使用原浏览器。所有浏览器任务按[浏览器操作](references/browser-operation.md)及返回的 `guide` 执行，依次选择无头 Playwright CLI、Agent 内置浏览器、宿主浏览器。微信正文图使用私有草稿服务，见微信 API 说明。微信预填或公开发布指定 `--via browser`。
- [CSDN](references/platform-csdn.md) 和 [掘金](references/platform-juejin.md) 存稿时按各站流程上传独立封面，重开同一草稿核验。入口含「发布」时先确认它只展开设置。CSDN 营销退回按[原文复审流程](references/platform-csdn.md#审核退回与原文复审)处理。
- `browser_required` 表示等待浏览器操作。登录、验证码和风控由用户完成。禁止读取或输出凭据、擅自安装工具或绕过平台限制。

## 3. 发布结果闭环

正式发布或追踪已有发布时，先读[发布与复查](references/publication.md)。每个渠道独立执行，某站待审不妨碍其余已授权渠道。

1. 先用 `track list`、发布包追踪表和同账号后台查重。已有提交或人工发表只接管核验。新发布调用一次 `publish`，保存返回的 `attempt.id`。返回 `verify_only` 时禁止提交。收到载荷仍须核对目标和授权。
2. 提交后立即用 `track record` 登记该次回执。遇到待审或结果不明，主动运行 `track watch` 或 `track wait` 复查循环。只查原对象，不补点发布。中断后恢复原记录。
3. 明确失败先查原因。人工接管、授权修订、重新提交分别处理。后台已发布后核验规范公开页；一站一行回答是否成功、发布在哪里、未完成原因和下一步。

## 4. 核验与记录

- 同一动作只提交一次。结果不明先查原对象或回执，无法确认就报 `unknown`，不盲重试。排版不合格保留原草稿，获准后修正同一对象。
- [微信 API 读回](references/platform-wechat.md)只到 `draft_saved`。各平台都要重新打开草稿核验真实渲染，公开发布核验公开页面。用[证据判定](references/delivery-contract.md#状态证据)确定状态。
- 普通只读检查只汇报发现。执行发布、恢复追踪或更新核验结果后，在发布包根目录按[交付契约](references/delivery-contract.md)记录 `07-分发报告.md`，按[追踪契约](references/tracking-contract.md)维护 `08-渠道追踪.md`。报告已证实的结果、异常和需要用户接手的事项。
