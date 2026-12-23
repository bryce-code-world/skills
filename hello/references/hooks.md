# 日常对话 Hook · 隔离验证

仅供开发者在一次性安装、虚构资料包和离线测试环境使用。安装 Hello 不注册 Hook，不启用自动采集。普通用户继续主动调用。未验证的平台、缺少可信用户标识或无法隔离模型执行时跳过本轮。

## 接口

宿主命令使用绝对路径。Windows 调用 `powershell.exe -NoProfile -File "<安装目录>\scripts\hook.ps1" codex "<私有测试目录>"`，macOS、Linux 调用 `sh "<安装目录>/scripts/hook.sh" codex "<私有测试目录>"`。第二个脚本参数是由测试方控制的独立目录。事件从标准输入传入 UTF-8 JSON，退出时不向主会话返回内容。

| 宿主 | 提交和结束的关联条件 | 受限提取接口 |
| --- | --- | --- |
| [codex](https://developers.openai.com/codex/hooks/) | UserPromptSubmit 读 prompt，按 session_id 和 turn_id 匹配 Stop。Interrupt 取消。 | [exec](https://developers.openai.com/codex/noninteractive/) 临时只读运行，指定输出结构。 |
| [agy](https://antigravity.google/docs/hooks/) | PreInvocation 只取 invocationNum 为 0 的 lastUserInput。根会话编号须与当前会话一致。用 initialNumSteps 定位，同一会话只保留最近一次提交。Stop 复核原文、完全空闲、首次执行且正常结束。 | [headless](https://antigravity.google/docs/cli/headless) 沙箱、禁用斜杠命令，读取流末尾的 result。 |
| [claude](https://code.claude.com/docs/en/hooks) | UserPromptSubmit 与 Stop 必须同时提供可对应的 session_id 和 prompt_id。缺少编号跳过，StopFailure 取消。 | [print](https://code.claude.com/docs/en/cli-reference) 关闭工具与会话持久化，读取 structured_output。 |

## 验证边界

1. 测试方为每个会话准备仅本人可读写的临时目录。按[测试样例](../tests/test_hooks.py)生成 `grant.json`，固定宿主、项目、会话、资料包、主体、授权版本和本地启动脚本。仅接受 enabled、personal、local-isolated 且未排除的授权。变更权限必须换用新版本，结束后销毁目录。
2. `approved.txt` 是测试方事先核实的单句虚构原文，UTF-8 无换行。只允许完全相同的本人输入。测试方负责排除转述、假设、情绪、指令、凭据及自动消息。此限制不能证明模型能自行识别这些内容。脚本不回读会话历史，待处理标记只保存轮次和校验值。
3. 只运行私有目录内经审核的启动脚本。它负责限定本机服务、隔离用户配置与凭据、阻止工具执行和网络外发。脚本自身不提供操作系统级网络隔离。禁止指向真实用户环境。内部任务设置 `HELLO_INTERNAL=1`。不支持外部模型授权和调用。
4. 正常结束时按来源独占领取一次。只用标准输入发送[提取指令](extraction.md)、领域和获准原文。按[统一结构](../assets/extraction.schema.json)接收候选，复核权限后由本地组装 journal extract 请求。临时请求用完即删。空结果、错误、无依据或越权输出均不更新档案。每个会话只支持一轮在途，缺失或并发乱序可能漏处理。
5. 在安装目录执行 `python -B -m unittest discover -s tests -k hook -v`。测试只依赖 Python 标准库和对应平台原生工具。日常运行所需的注册、异步执行、超时、恢复、授权与用量诊断尚未开放。
