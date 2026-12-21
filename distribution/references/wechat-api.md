# 微信 API 草稿：复用宝玉

本入口只创建和核验草稿，不包含正式发布、群发、删除或重置密钥的命令。用户必须已明确授权稿件、公众号和保存草稿。第一次先核对真实后台中的草稿及素材权限。

## 已核对依赖与初始化入口

- 上游：[JimLiu/baoyu-skills](https://github.com/JimLiu/baoyu-skills)，MIT；核对日期 2026-12-18，约 28.5k Stars。
- 固定源码：`bf1ff076e25f8da4a339eb1c8cf03361fea5ea4c`，`baoyu-post-to-wechat` 1.118.2。
- 复用 `scripts/md-to-wechat.ts` 与 `scripts/wechat-api.ts`，不复制或修改上游源码。图文分支由私有服务负责素材与草稿 API。
- 上游未关闭问题 #197 涉及浏览器编辑器可靠性，#241 涉及 HTML 图片路径；私有服务使用独立的图片上传流程。
- Bun 1.4.5；依赖按上游 `scripts/bun.lock` 执行 `bun install --frozen-lockfile --ignore-scripts`，不升级锁文件。

当前宿主默认从 `$CODEX_HOME/skills/baoyu-post-to-wechat`（未设置时为 `~/.codex/skills/baoyu-post-to-wechat`）发现；其他宿主显式传 `--skill-dir`。缺失时，只有在用户已授权接入/安装后，才使用宿主 `skill-installer` 的 GitHub 安装入口，固定上述 repo、path 和 ref；不能自动换源。安装后的 Skill 可在下一轮被宿主发现，当前轮可直接核对并调用已安装脚本。

## 本地配置

需要多地复用固定出口时，按[私有草稿服务](../server/README.md)配置 `.distribution/wechat-server.json`。宝玉排版留在本地，AppSecret 只放服务器。`check/upload/verify` 自动建立和释放 SSH 隧道，`prepare` 不连接 SSH。下面的本地直连方式仍可单独使用。

凭据由用户写入项目 `.baoyu-skills/.env`，或上游支持的用户级文件/进程环境。项目 `.baoyu-skills/` 必须被 Git 整目录忽略。Agent 只检查是否完整，不输出内容：

```dotenv
WECHAT_APP_ID=<目标公众号 AppID>
WECHAT_APP_SECRET=<用户本机配置>
```

位置：微信开发者平台 → 我的业务 → 公众号 → 目标账号 → 基础信息 → 开发密钥。已有 AppSecret 通常需查找原保存值；不得替用户重置或冻结。IP 白名单由用户核对调用机器出口 IP，出现 `40164` 时报告阻塞，不擅自改变名单。

项目 `.baoyu-skills/baoyu-post-to-wechat/EXTEND.md` 设 `default_publish_method: api`。排版默认 `simple`、`black`；未指定作者时留空，评论默认按官方 API 的关闭状态，用户另有要求时显式设置。配置是项目局部的实现选择，不要求用户重复选择已确认的投递方法。

## 使用

从项目根目录使用 `bun <distribution>/scripts/dispatch.ts wechat <动作>`。下列旧入口仍可用，参数沿用原名。统一入口将 `upload` 改称 `draft`，从[本机偏好](preferences.md)读取目标，未配置时传入已确认的 `--expected-app-id` 和 `--account-name`。另需 `--accepted --authorized draft`，分别表示已核对上游验收与本次保存授权。仅 `verify` 可带 `--media-id`。账号名用于记录，AppID 用于比对实际目标。

```powershell
npx --yes bun <distribution>/scripts/wechat-draft.ts check --expected-app-id <AppID>
npx --yes bun <distribution>/scripts/wechat-draft.ts prepare --input <article.md> --cover <cover.png>
npx --yes bun <distribution>/scripts/wechat-draft.ts upload --input <article.md> --cover <cover.png> --expected-app-id <AppID> --account-name <账号名>
npx --yes bun <distribution>/scripts/wechat-draft.ts verify --input <article.md> --cover <cover.png> --expected-app-id <AppID> --account-name <账号名>
```

`check` 本地直连时离线检查，服务器模式只读请求账号信息。`credentials` 与 `expected_account` 都为真才表示配置匹配，不代表微信接口权限已验证。`prepare` 用宝玉生成 HTML 和摘要，不调用微信 API。Windows 下直接使用当前 Bun 可执行文件运行宝玉渲染入口，避免上游 Markdown 上传路径内嵌 `spawnSync("npx")` 的平台差异；上传消费宝玉生成的 HTML，正文仍由宝玉转换。

`upload` 必须经过以下步骤：校验目标 AppID → 官方稳定凭证 → 分页查询全部草稿并检查同标题 → 排他创建持久化回执 → 私有服务或本地直连上传素材并新增草稿一次 → `draft/get` 读回，比较完整正文顺序、标题、摘要、强调/标题/图片数量和封面存在性。上游原始输出不转发，避免错误信息泄露密钥。入口没有发布动作，也没有可配置 API 主机。

本地预览和回执存入忽略的 `.baoyu-skills/distribution/`，按输入文件绝对路径哈希定位。回执绑定账号、源稿、封面与 HTML 哈希；任何变化需人工审查。回执为 `unknown` 或已有 `media_id` 时禁止再次 `upload`。遇到超时或未知结果，先查询后台，再用 `verify --media-id <安全内容ID>` 恢复；不自动删回执或重发。

宝玉渲染器返回的本次临时目录在同一流程 `finally` 清理；持久化预览和回执属于已登记的本机运行产物，不是凭据通用存储，不提交到 Git。程序仅在进程内使用凭据与 access token，不保存或回显，不读取浏览器 Cookie。

## 验收与记录

API 比对通过只报告 `draft_saved` 加 `api_readback`。随后使用已批准的浏览器会话，从草稿箱重新打开同一账号、同一标题的文章，检查封面、正文全文、首尾、加粗、手机宽度字号/行距和横向溢出。完成真实渲染核验后才能在分发报告和渠道追踪表记 `draft_verified`。平台返回的临时 URL 不保存到报告。

按 `delivery-contract.md` 和 `tracking-contract.md` 在文章目录维护 `07-分发报告.md`、`08-渠道追踪.md`。缺少密钥时只交付本地准备结果，不创建虚假渠道对象。

```powershell
npx --yes bun test <distribution>/scripts/wechat-draft.test.ts
```

官方依据：[获取草稿详情](https://developers.weixin.qq.com/doc/subscription/api/draftbox/draftmanage/api_getdraft.html)、[获取草稿列表](https://developers.weixin.qq.com/doc/subscription/api/draftbox/draftmanage/api_draft_batchget.html)、[新增草稿](https://developers.weixin.qq.com/doc/subscription/api/draftbox/draftmanage/api_draft_add.html)、[发布权限](https://developers.weixin.qq.com/doc/subscription/guide/product/publish.html)。

## 公众号正文图片

本地 prepare 生成内嵌图片的预览。图文写入要求私有服务 check 返回 body_images 为真。每张图片独占一行，使用稿件目录内的 Markdown 相对路径，图注紧跟图片。最多 20 张 PNG/JPEG，每张最多 1 MiB，含封面的 JSON 请求上限 15 MiB。直接连接微信时限文字正文和封面。

服务查重后按顺序上传正文图，再上传封面、创建一次草稿。verify 核对本地图片摘要、草稿正文、图片数量和 CDN 路径顺序及封面素材标识。图片内容或排版变化后停止自动复用。结果不明先查回执和原草稿，禁止直接重投。

标题不超过 32 个字符。微信可能把封面居中裁成 1280 × 544，排版时在 2.35:1 画面内留足上下边距。读回时兼容 data-src 和 /640 缩放地址，仍逐张核对原始图片标识。

标题仅在 front matter 中且正文以二级标题分节时，临时副本补入仅供渲染器移除的一级标题。排版后按源稿检查二级标题的数量和顺序，避免误删第一个小标题。原稿不变。旧稿修正须核实目标和授权，禁止直接重投。
