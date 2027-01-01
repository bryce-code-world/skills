# 依赖与更新

本 Skill 的访谈、候选识别、资料维护和上下文生成没有外部运行时强依赖。

确定性存储优先使用系统原生适配器：Windows PowerShell 5.1 及以上，或 POSIX `sh` 和系统基础工具。日常建档和访谈不要求安装 Python。第 4 和第 5 版由平台原生脚本执行，Python 入口转交 Windows PowerShell 或 `/bin/sh`。可选的[迁移和手工核对](reader.md)、旧版操作与开发测试使用 Python 3.8 及以上标准库。POSIX 端使用系统 awk、iconv、find、mktemp 和 SHA-256 工具（sha256sum、shasum 或 openssl 之一）。缺少必要工具时停写并使用具备这些工具的受支持环境。

开发回归使用 Python 标准库 unittest。运行 `python -B -m unittest discover -s tests -v`，可设置 `HELLO_TEST_ADAPTER=ps1` 或 `sh` 在对应平台直接验证原生入口。测试只使用临时安装和虚构资料。

## 2.0.2 安装与交接

[发布清单](package.json)列出完整安装文件。升级只替换清单内的代码、模板和说明，保留安装目录下的 `.hello/`。安装不自动建档或开启 Hook。

1. 原设备停止写入和测试队列。按[存储协议](profile-store-contract.md)执行 `validate`，若有未完成事务先在原安装中恢复。记录资料包、主体和资料版本。
2. 将完整资料包复制到私有新目录，保留原包作回退点。不要携带安装绑定、临时任务或授权。禁止两端同时编辑副本。
3. 在新安装核对清单、主体与版本，经本人确认后用 `bind --root <新目录> --confirmed` 绑定，再执行 `validate`。用 `resume` 续访，用 `asof` 核对同一天的状态与证据。换 AI 时按[上下文协议](context-contract.md)提供最少背景。
4. 回退前停写，保留新副本并核对两边差异。确认后重新绑定原包，复查版本和进度。回退不会合并两边数据。旧版旁路迁移的 `rollback` 另见[档案协议](journal.md)。

## 离线复验

在独立安装根目录运行 `python -B -m unittest discover -s tests -v`。交接用例默认交替使用当前平台原生脚本和 Python。Windows 设置 `HELLO_TEST_WSL` 为已安装的 Ubuntu 发行版名后运行 `python -B -m unittest discover -s tests -p test_release.py -v`，可让 PowerShell、WSL Shell 与 Python 交叉读写同一临时包。未设置时不能据此宣称完成跨系统实测。可选辅助工具同样需要原生适配器完成校验和事务。

Windows Codex 的 [session 与 stage](hooks.md) 是本人另行授权的会话入口，后台队列仅限虚构资料的隔离验证。

Windows PowerShell 会话、POSIX 下的 mawk 与 gawk、[真实模型行为](behavior-cases.md#会话模型盲测)分别报告结果。

跳过、工具故障和未跑的平台单独列出。Windows 上的 Git Bash 不能替代 Linux 或 macOS 实测。

## 更新检查

本地版本读取 [release.json](release.json)。更新检查状态与其他 Bryce Skills 共用：`SKILL_DEPENDENCY_HOME/state.json`、`CODEX_HOME/skill-dependencies/state.json`，或用户主目录 `.codex/skill-dependencies/state.json`。

同一 Skill 距离上次检查或尝试不足 24 小时时跳过联网。到期时读取：

```text
https://raw.githubusercontent.com/bryce-code-world/skills/main/hello/references/release.json
```

检查失败或发现新版本时继续当前任务，只在交付时报告。更新必须由用户确认，不自动覆盖 Skill 或个人资料。
