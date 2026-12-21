# 浏览器操作与恢复

`via: browser` 表示通过网页完成操作。微信 API 草稿独立执行，缺少密钥时不得自行换成网页写入。按[本机偏好](preferences.md)执行初始化，只核对目标渠道。微信浏览器任务显式加 `--via browser`。

## 选择执行工具

续办已有草稿前先查分发报告中的浏览器记录。浏览器本地草稿必须使用原浏览器和原配置文件，找不到时停下核实，不在新会话重建。保留原浏览器登录数据。报告仅记浏览器类型与草稿范围，不记本机路径、令牌或会话标识。新任务需要可持久化的项目会话时仅使用下述 CLI，无法使用时明确说明限制，不把内置或宿主浏览器当作项目会话。

`dispatch.ts` 生成载荷与操作参数。看到 `browser_required` 后由 Agent 实际执行下列步骤。以返回的 `browser_order` 为候选顺序，结合任务所需的打开、快照、输入、本地文件上传和核验能力选择。工具名和连接成功都不能证明已登录或已投递。

1. **playwright-cli**。优先用本机 CLI 打开独立无头 Chrome。脚本检测可执行文件，执行前用 `playwright-cli --version`、`playwright-cli open --help` 核实运行时和 `--profile` 支持。缺失或启动不可用才用下一项，不自动安装。
2. **in-app**。使用 Agent 内置浏览器，如 Codex 的应用内浏览器。通过当前宿主提供的工具读取页面、填写和上传。先核实是否支持本次动作所需的本地文件选择及回读。使用内置浏览器自己的登录态，不能声称已加载 CLI 的 Profile。
3. **host**。最后才连接宿主浏览器，优先操作独立的后台标签页。核对当前账号，不抢焦点、不复制日常浏览器数据。已批准的 `publisher_<平台>` 或 Playwright MCP 可作为宿主浏览器控制工具，按实际 schema 核对。返回的 `adapter` 仅是兼容工具名，不改变优先级。

不可用指工具缺失、运行时无法启动或缺少本次所需能力。未登录、账号不符、Profile 被占用、验证码、风控和操作结果不明均不是切换理由。开始填充、上传或提交后禁止切换工具重做。用户明确指定的工具或已有本地草稿所在的会话优先。

## Playwright CLI 持久化

- 先核对 `session_dir` 仅属于当前平台和账号。已有确认记录直接复用，首次使用新目录时以 `suggested_session_dir` 为建议，说明用途和隔离范围，确认后通过 `init --account-name <账号> --session-dir <目录>` 绑定。仅允许项目内的 `.distribution/sessions/<平台>/` 或其账号子目录。不同账号使用不同子目录。仅使用本人已确认的专用 Profile，不指向日常 Chrome 目录。不得复制、导出或打印 Cookie、令牌、密码、二维码或验证码。
- 运行 `check` 或目标动作后取得 `playwright`。如果未返回启动参数，先核对 CLI 可用性和会话绑定。先检查目录可写、未被占用且受项目忽略规则保护，再创建本次 `output_dir`。每次命令在项目根目录设置进程级 `PLAYWRIGHT_MCP_OUTPUT_DIR` 为该绝对路径，按参数数组调用，不把内容拼成 Shell 命令。Windows 可以使用 PowerShell 数组展开。
- 打开前用 `playwright-cli list` 检查会话。将 `playwright.open_args` 原样传入 CLI，其中含唯一会话名、官方入口、Chrome 与 `--profile`。默认无头。用同一个 `-s=<session>` 执行 `snapshot`、`click`、`fill`、`upload` 和回读。按实时页面定位，每次跳转后重新读取。不要重复打开已有任务的会话。
- 第一次或登录过期时，由本人在原浏览器完成验证。CLI 需要可见窗口时仅关闭本次会话，按用户确认的登录操作用相同 Profile 加 `--headed` 重开。登录后关闭登录窗口，再以同一 Profile 无头打开核对页面账号。目录由浏览器管理，不读取登录文件。内置或宿主浏览器按对应工具的交接方式完成登录。
- 结束时只关闭本次创建的会话，清理本次临时输出。保留持久化目录，不调用全局关闭、清空数据或强制解锁。公开文档见 [Playwright CLI](https://github.com/microsoft/playwright-cli)。

## 核验与投递

1. 初始化状态从 `capability_unchecked` 开始。缺组件记 `bootstrap_required`，待确认 CLI 目录记 `session_path_pending_user`，待本人验证记 `bootstrap_waiting_user`。登录后复查工具和账号，确认后记 `capability_ready`。全部不可用时记 `bootstrap_blocked`，保留本地包并给出人工步骤。安装或变更环境只用批准入口且须明确授权。
2. 按 `entry_url` 打开官方后台，核对账号和本次动作。`check` 只读，`verify` 查原对象，均不新建。`prepare` 只生成载荷，不打开网页。投递前在同账号草稿和内容列表查重，无法区分同名候选时停止。
3. 复用本次清单与同一浏览器会话。若此前仅执行 `check`，现在运行一次目标动作生成清单，忽略新返回的启动参数，沿用原会话和输出目录。写入动作加 `--input <稿件> --accepted --authorized <同一动作>`，未配置账号时加 `--account-name <账号>`。按 `guide` 核对编辑器。四种长文按[原生载荷](payload-preparation.md)处理，[小红书](platform-xiaohongshu.md)按图组处理。缺 Bun 时长文可用原生脚本和同一工具顺序，按目标平台读取 [微信](platform-wechat.md)、[知乎](platform-zhihu.md)、[CSDN](platform-csdn.md)或[掘金](platform-juejin.md)规则。
4. 回读标题、正文和全部必要字段。`fill` 不主动保存，`draft` 只保存一次，`publish` 核对明确公开授权和按钮实际含义再提交一次。不得用其他动作替代。重新打开目标核验真实渲染，按[状态证据](delivery-contract.md#状态证据)记录。失败或不明时先查原对象，禁止盲重试。修正草稿须获准并使用同一对象。
5. 清理本次载荷目录。报告不含会话路径、敏感截图、后台临时地址或凭据。
