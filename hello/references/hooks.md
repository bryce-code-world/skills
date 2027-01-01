# 日常对话 Hook

## Windows Codex 会话模式

安装不自动注册。经本人同意后，在 Codex 的 `UserPromptSubmit` 中添加 command，保留其他命令和顺序。使用绝对路径，示例中的两个目录分别指安装位置与当前用户专用的本机状态目录。

```text
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "<安装目录>\scripts\hook.ps1" codex "<状态目录>\sessions" session
```

核对命令并在 Codex 中启用、信任。在全局模式下，新会话及已有会话从下一条输入起默认识别，无需主动调用。发送 `$hello off` 停止当前会话，清除待写轮次并留下空的停用标记，恢复同一会话时仍生效。以 `$hello on`、`$hello` 或 Hello 技能链接开头可重新开启。其他会话不受影响。

### 开启自动暂存

默认仅预览。本人明确授权后，在本机安装目录的 `.hello/codex-session.json` 设置 `mode` 为 `auto-stage`，`sessions` 为注册命令中的绝对状态目录，`root`、`package_id`、`subject_id` 分别取已核实的 `.hello/config.json` 中的 `profile_root`、`package_id`、`subject_id`。不分发此文件。不改变资料包其他入口的策略。`explicit` 策略不启用。撤销所有自动暂存权限时删除本机授权文件。

仅在本人授权本机全部普通会话后，增加 `"scope": "global"`。删除该字段即恢复仅主动调用的模式，纯全局模式产生的旧轮次随即失效。旧配置升级不自动扩大授权。全局范围只包括本机触发 UserPromptSubmit 的 Codex 主会话，不覆盖子代理、其他宿主或历史输入。共享账号无法自动区分操作者，不宜启用。

提交事件只在状态目录保留最新轮次、随机盐、短句校验值、绑定标识和有效期。由当前会话模型按[提取协议](extraction.md)筛选本轮明确、长期、非敏感的本人自述。可关注经历、价值观、认知变化、习惯和稳定偏好。排除第三方、引用、代码、推测、工作指令、临时情绪、自动消息和拒绝保存的内容。无可靠候选不执行写入。无需额外模型或后台服务。

收到自动暂存指引时，使用该指引给出的 `stage` 命令。以 UTF-8 标准输入提交仅含 `candidates` 的 JSON 对象，禁止把原文放入参数。每项 `evidence` 须为去掉调用前缀后，按 `。！？；` 或换行切分、去除两端空白的完整短句，最长 256 字符。保留原文条件和否定，混有隐私或不宜保存的内容则跳过。`subject` 只用简短主题名。会话由 `CODEX_THREAD_ID` 核对。一次提交所有可靠候选，下一轮、关闭或超过一小时后，旧请求失效。

脚本仅组装 `journal extract`，私有临时请求用后删除。核对退出码和 `ok`，失败时明确告知，禁止直接改档。成功无需逐条打断。受限环境无法执行、上下文丢失或模型漏判可能导致漏记。启用后不追溯历史。第 5 版清单在 `_档案管理/待确认.md`，处置索引在 `_档案管理/系统/资料包/`。第 4 版保留 `09-档案管理/02-审核与核实/`。请按[集中审核流程](extraction.md#去重审核与撤回)处理，明确确认后才允许正式入档。资料包若在版本库内，暂存结果也可能随资料备份同步。

运行 `python -B -m unittest discover -s tests -k codex_session -v` 验证会话隔离、暂存、去重与关闭。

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
