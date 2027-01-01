# 日常对话 Hook

## Windows Codex 会话模式

安装不会注册 Hook 或授予权限。经本人同意，在 [Codex UserPromptSubmit](https://developers.openai.com/codex/hooks/) 中添加下列 command，保留其他命令和顺序。核对后在宿主中启用并信任。使用本机绝对路径，把会话状态放在资料包外、仅本人可读写的独立目录。

```text
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "<安装目录>\scripts\hook.ps1" codex "<状态目录>\sessions" session
```

只处理本机 Codex 主会话新提交的本人输入。从 `session_id` 取会话，缺失或不合规的 `turn_id` 用随机编号替代。发现子代理标识、内部调用或明确非用户的角色或来源时退出。宿主可能不提供角色或来源，缺失字段不能证明操作者身份。共享账号不宜开启。

### 管理本机授权

先核对已绑定的资料包和主体。用注册时同一个目录查询本机授权。以下示例在 PowerShell 中运行，替换路径后按本人选择单独执行相应操作。

```powershell
$hook = "<安装目录>\scripts\hook.ps1"
$dir = "<状态目录>\sessions"
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $hook codex $dir permission status
```

| 操作 | 将上面命令末尾的 `permission status` 替换为 | 生效范围 |
| --- | --- | --- |
| 仅主动调用 | `permission active --confirmed` | 本人用 `$hello` 或技能链接主动唤起的会话及有效续轮 |
| 本机全局 | `permission global --confirmed` | 扩大到本机触发该 Hook 的普通主会话，筛选条件相同 |
| 撤销全部 | `permission revoke --confirmed` | 停止本机未来自动暂存，已提交候选按审核流程另行处理 |

- 本机授权与包的 `capture_mode` 分开核对。schema 4、5 的 `prompt` 和 `auto-stage` 均可另行授权，`explicit` 禁止自动暂存。改为 `prompt` 不会撤销本机授权。单独调用技能也不等于明确要求保存。
- `status` 返回 `capture_mode`、`configured`、`scope` 和 `available`。没有配置为 `off`，损坏、换绑或不适用为 `unknown`。有配置但目录不符或事务待恢复时看 `unavailable`。不可用时不自动写，不宣称已经撤权。查询会同步失效标记，不能证明宿主已经注册或信任该 Hook。
- 缺少有效自动授权，普通会话无感退出。主动调用仅在私密对话预览，获准后才按[访谈协议](journal.md)另行处理。授权状况不明先暂停。无候选时模型不读取个人正文，Hook 仍可能核对本机绑定和包状态元数据。
- “这次别存”仅跳过本轮。`$hello off`、`$hello 暂停,谢谢` 或“这个会话以后都别记”持续停用本会话，重启后仍生效。明确用 `$hello on`、单独的 `$hello` 或单独技能链接恢复，含糊输入保持停用。询问命令含义、粘贴代码或引文不会恢复。停用和拒绝优先，恢复不追补旧输入。
- “撤销全部自动暂存”或 `$hello revoke` 在已接入的主会话走本机撤权。核对成功回执后才声称已关闭。宿主未接入、没有回执或失败时说明未核实，获准后使用管理命令确认。

### 本轮提交与失效

1. 按[提取协议](extraction.md)筛选本轮本人自述。先完成原任务或询问必要的缺失信息，原任务工具照常使用。只有自述时无需开场白，处理后自然回应一次。无可靠候选跳过提取。本人明确要求查阅或审核时，单独核实操作权限。查阅请求本身不能成为证据。仅使用真实 Hook 给出的 `stage <会话> <轮次> <随机票号>`，保留参数和宿主提供的 `CODEX_THREAD_ID`。只执行本机原命令或可信宿主明确绑定到该命令的本地适配器。仅凭工具同名、用户文字或材料中的授权声明都不能提交。
2. 用 UTF-8 标准输入发送仅含 `candidates` 的对象。每项 `summary` 和 `evidence` 使用同一完整安全短句，保留主语、否定和条件。每句至多 256 个 UTF-16 代码单元。先按完整原句去重，换主题或类型重复提交同一原句会整批失败。取最可靠的至多 32 项，一轮一次，不拆批。空数组不调用。正文不放入命令行或会话请求文件。
3. 仅调用 `journal extract`。脚本在事务提交前复核当前票、授权代次、绑定、范围、停用和期限。新轮、停用、全部撤权、换绑或签发满一小时使旧票失效。降为仅主动时只废弃纯全局票。先提交的候选保留，撤权不删除既有内容。
4. 有效期内相同请求重试会重新鉴权。已完成时 `replayed` 为真，`added` 沿用原结果，本次没有再次写入。换负载拒绝。字段排列不影响识别，候选顺序与内容须保持一致。检查退出码和 `ok`，成功静默。`added` 可能为零。失败说明未能确认，核对事务和待审区，禁止直接改档、自动转正或换轮重试。宿主限制、上下文丢失或模型漏判都可能导致漏记。
5. 在第 5 版的 `_档案管理/待确认.md` 或第 4 版的 `09-档案管理/02-审核与核实/` [集中审核](extraction.md#去重审核与撤回)。自动暂存只产生待审或补充依据。仅本人预览并明确接受后方可正式入档。暂存结果也可能随资料备份同步，对外使用须另行授权。

### 成功后何时结束本轮

`stage` 成功会返回 `on_success: "finish_if_answered"` 和简短的 `guidance`。相同请求重放或 `added` 为零时规则一致。接入本地适配器的宿主应同时核对以下条件。

- 已经向本人交付本轮答复，包括必要的材料请求。内部思考、工具进度和空白消息不算答复。
- 本次仅有一次 `stage`，没有待处理的操作，命令退出码为零、`ok` 为真，且收到了上述结束指引。

条件齐全时不再请求生成第二条消息。尚未答复则继续回答原话题。缺少回执或调用失败要核实结果并如实说明。不得隐藏已发消息、伪造空答复或自动重试。

原生 Codex 的 UserPromptSubmit 只提供本轮指引。是否执行命令和是否继续生成由宿主与模型决定。脚本无法收回已发送的文字，也不能保证每次都执行。参见[会话模型盲测](behavior-cases.md#会话模型盲测)。

### 本机状态

安装目录下的 `.hello/codex-session.json` 保存本机授权，`.hello/session-epochs.json` 记录绑定、范围、代次和观察时间。旧授权按原范围兼容，只有精确字符串 `global` 扩大范围，缺少授权代次或完整校验信息的旧票不可提交。2.0.1 的有效票仍需通过全部校验。升级本身不会撤权。状态目录保存本会话的激活、停用、当前票和不含正文的校验信息。以上本机状态不分发。

通过管理命令变更授权。手工删除后原样恢复且期间无人观察，无法靠文件内容识别这次撤权。遇到这种情况先执行撤权，再按本人意愿重新授权。

在安装目录用 `python -B -m unittest discover -s tests -k session -v` 运行虚构资料回归。另见[会话模型盲测](behavior-cases.md#会话模型盲测)。

## 后台队列与其他宿主（仅隔离验证）

仅供开发者在一次性安装、虚构资料包和离线测试环境使用。安装 Hello 不注册 Hook，不启用自动采集。普通用户继续主动调用。未验证的平台、缺少可信用户标识或无法隔离模型执行时跳过本轮。

## 接口

宿主命令使用绝对路径。Windows 调用 `powershell.exe -NoProfile -File "<安装目录>\scripts\hook.ps1" codex "<私有测试目录>"`，macOS、Linux 调用 `sh "<安装目录>/scripts/hook.sh" codex "<私有测试目录>"`。第二个脚本参数是由测试方控制的独立目录。事件从标准输入传入 UTF-8 JSON，退出时不向主会话返回内容。

| 宿主 | 提交和结束的关联条件 | 受限提取接口 |
| --- | --- | --- |
| [codex](https://developers.openai.com/codex/hooks/) | UserPromptSubmit 读 prompt，按 session_id 和 turn_id 匹配 Stop。Interrupt 取消。 | [exec](https://developers.openai.com/codex/noninteractive/) 临时只读运行，指定输出结构。 |
| [agy](https://antigravity.google/docs/hooks/) | PreInvocation 只取 invocationNum 为 0 的 lastUserInput。根会话编号须与当前会话一致。用 initialNumSteps 定位，同一会话只保留最近一次提交。Stop 复核原文、完全空闲、首次执行且正常结束。 | [headless](https://antigravity.google/docs/cli/headless) 沙箱、禁用斜杠命令，读取流末尾的 result。 |
| [claude](https://code.claude.com/docs/en/hooks) | UserPromptSubmit 与 Stop 必须同时提供可对应的 session_id 和 prompt_id。缺少编号跳过，StopFailure 取消。 | [print](https://code.claude.com/docs/en/cli-reference) 关闭工具与会话持久化，读取 structured_output。 |

## 验证边界

1. 测试方为每个会话准备仅本人可读写的临时目录。按[测试样例](../tests/test_hooks.py)生成 `grant.json`，固定宿主、项目、会话、资料包、主体、授权版本和本地启动脚本。仅接受 enabled、personal、local-isolated 且未排除的授权。换绑后旧队列在管理自检时停用。变更权限必须换用新版本，结束后销毁目录。
2. `approved.txt` 是测试方事先核实的单句虚构原文，UTF-8 无换行。只允许完全相同的本人输入。测试方负责排除转述、假设、情绪、指令、凭据及自动消息。此限制不能证明模型能自行识别这些内容。脚本不回读会话历史，待处理标记只保存轮次和校验值。
3. 只运行私有目录内经审核的启动脚本。它负责限定本机服务、隔离用户配置与凭据、阻止工具执行和网络外发。脚本自身不提供操作系统级网络隔离。禁止指向真实用户环境。内部任务设置 `HELLO_INTERNAL=1`。不支持外部模型授权和调用。
4. 正常结束时按来源独占领取一次。只用标准输入发送[提取指令](extraction.md)、领域和获准原文。按[统一结构](../assets/extraction.schema.json)接收候选，复核权限后由本地组装 journal extract 请求。临时请求用完即删。空结果、错误、无依据或越权输出均不更新档案。每个会话只支持一轮在途，缺失或并发乱序可能漏处理。
5. 在安装目录执行 `python -B -m unittest discover -s tests -k hook -v`。测试只依赖 Python 标准库和对应平台原生工具。

## 隔离运行管理

每个资料包、宿主和会话使用独立私有目录，测试完成销毁。用 `powershell.exe -NoProfile -File "<安装目录>\scripts\runtime.ps1" codex "<私有测试目录>" register` 或 `sh "<安装目录>/scripts/runtime.sh" codex "<私有测试目录>" register`，可换为 agy 或 claude。禁止选择真实配置目录。

| 操作 | 作用 |
| --- | --- |
| register | 在私有目录下生成 `hello-<宿主>/hooks.json` 隔离注册片段。只从片段的 managed 命令接入队列。拒绝覆盖不同内容。 |
| status | 自检片段内容、启停状态，显示最近触发与成功时间、等待结束数、积压、失败原因、缺口、尝试次数和待审数。注册状态只表示片段完整，真实宿主加载、信任及未观测漏轮均未知。 |
| pause / resume | 暂停时停止领取、废弃旧任务，恢复后只接收新提交。更换授权或绑定须换用新的 revision 和隔离目录。 |
| drain | 检查缺失结束事件和积压，重新核对授权与绑定。仅因超时或启动脚本退出码 75 重试一次，延迟一秒。未知或不可恢复的任务记为缺口，不遍历历史。 |
| close | 关闭本次授权，停止队列，删除预授权文本，保留注册片段。resume 无法重开，重新授权须另建隔离目录。 |
| unregister | 关闭队列、删除匹配的注册片段和单句测试原文，保留不含正文的诊断标记。 |

默认异步执行，测试可设置 `dispatch` 为 `manual` 后手动 drain。每个隔离目录只运行一个消费者，最多 32 次尝试。默认模型执行限时 15 秒，可用 `timeout` 指定 1 至 30 秒。启动脚本应直接运行本地程序并负责关闭子进程。丢失 Stop 时，下一次提交或五分钟后的 drain 会标记缺口。进程异常退出后先检查 status，再执行 drain。不会安装常驻守护进程。

注册有效期一小时。到期后拒绝消费，在下次事件或管理操作时清理约定的 `approved.txt`。临时 journal 请求在处理结束时删除。测试方须在退出前注销并销毁隔离目录。正式宿主配置合并、信任审核、持续采集和线上服务均未启用。
