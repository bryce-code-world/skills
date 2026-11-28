# 依赖与更新

只在检查本 Skill 更新，或当前任务实际需要底层能力时读取本文件。

## 一、运行规则

1. 以当前 Agent 暴露的 Skill 列表判断可调用性；普通源码目录存在不等于已经安装。
2. 只准备当前主绘图路径实际需要的依赖，不预装整组能力。
3. 白名单依赖缺失时，从本文件声明的可信来源准备；不询问用户已经明确授权的依赖安装。
4. 使用系统 `skill-installer` 或等价安全安装器；候选内容校验通过后再进入目标目录。
5. 来源未知、来源变化、版本无法核验、安装失败或目标已有冲突内容时不强行覆盖，执行对应降级。
6. 隔离规则源不进入 Agent 的 Skill 自动发现目录；普通 Skill 安装后若当前会话仍不可发现，本轮降级并说明下一轮可用。
7. 自动安装只授权准备依赖，不授权自动更新、覆盖脏源码、上传、发布或其他外部操作。

## 二、安装位置

普通 Skill 安装到当前环境的用户级 Skill 目录。

架构绘图规则源采用隔离安装，避免把上游包注册为第二个 `architecture` Skill，也避免与本 Skill 冲突：

```text
设置 SKILL_DEPENDENCY_HOME：
  <SKILL_DEPENDENCY_HOME>/sources/markdown-viewer-architecture-rule-source

否则设置 CODEX_HOME：
  <CODEX_HOME>/skill-dependencies/sources/markdown-viewer-architecture-rule-source

否则：
  <用户主目录>/.codex/skill-dependencies/sources/markdown-viewer-architecture-rule-source
```

安装器必须使用独立 `--dest` 和 `--name`。隔离目录只存放上游规则资料，不加入 Skill 自动发现路径。

## 三、白名单依赖

| 依赖 | 触发条件 | 可信来源与基线 | 失败降级 |
|---|---|---|---|
| `documd-visuals` 架构规则源 | 静态分层、分域、侧栏、嵌套网格、页面式架构图与复杂连接器 | [上游包](https://github.com/markdown-viewer/skills/tree/main/documd-visuals)，安装包路径 `documd-visuals/`；本次核验并安装的 Git commit：`2672b6920f6c055caf72a916b414ede62ecbfc2e`（2026-11-24） | 使用本 Skill 的 `enterprise-blueprint.md` 与 `routing.md` 完成确定部分；不声称拥有上游模板能力 |
| `visual-cognitive-learning` | 架构演化、逐层探索或路径聚焦确实需要交互 | `https://github.com/bryce-code-world/skills/tree/main/visual-cognitive-learning`，读取其 `release.json` | 静态表达仍满足任务时降级为静态蓝图，否则停止交互产物 |
| `frontend-design` | 用户明确要求品牌化、视觉定向或去模板化 | `https://github.com/anthropics/skills/tree/main/skills/frontend-design`，`main` | 使用本 Skill 的企业蓝图默认视觉规则 |
| `lightning` | 输入零散、冲突或缺少清晰内容内核 | `https://github.com/bryce-code-world/skills/tree/main/lightning`，读取其 `release.json` | 建立最小事实清单；关键事实仍不清楚时停止对应绘制 |

### documd-visuals 的使用边界

- 只按需读取 `SKILL.md`、`goals/system-architecture.md`、`engines/html-css.md)、`styles/palette.md)、选定主题和架构示例；不加载与当前架构无关的图表或文档模板。
- 上游 HTML/CSS 示例面向 docu.md 文档渲染器。本 Skill 只借鉴架构布局、视觉层级、配色和连接器规则；最终产物仍必须遵守本 Skill 的单文件、离线、可直接通过 `file://` 打开的 HTML 契约。
- 不为单文件 HTML 架构图安装 docu.md 浏览器扩展或 `@markdown-viewer/documd` CLI；CLI 属于可选导出/验证能力，不是当前产物的运行依赖。
- 白皮书、研究报告类架构图优先选用 Editorial 主题：暖白底、深色正文、低饱和分层色和克制的蓝色强调。其他场景根据阅读介质选择主题。
- 上游包采用 CC-BY-4.0。当前仅将其作为本地设计规则参考；若未来复制或再分发上游包本身，应保留许可证与所需署名。

隔离规则源安装命令（使用系统 Skill Installer）：

```powershell
python <skill-installer>/scripts/install-skill-from-github.py `
  --url https://github.com/markdown-viewer/skills/tree/2672b6920f6c055caf72a916b414ede62ecbfc2e/documd-visuals `
  --dest <CODEX_HOME>/skill-dependencies/sources `
  --name markdown-viewer-architecture-rule-source
```

上游规则源没有独立的 `release.json`，因此以已核验的 Git commit SHA 固定版本。需要升级时，先检查上游变更与许可证，再更新隔离目录和本文件中的 SHA；不得仅因 `main` 前进就自动覆盖。

## 四、自身更新

本地版本读取 [release.json](release.json)。状态依次保存到：

```text
<SKILL_DEPENDENCY_HOME>/state.json
<CODEX_HOME>/skill-dependencies/state.json
<用户主目录>/.codex/skill-dependencies/state.json
```

每次触发时：

1. 距离 `architecture` 上次检查或尝试不足 24 小时时跳过联网。
2. 到期时读取 `https://raw.githubusercontent.com/bryce-code-world/skills/main/architecture/references/release.json`。
3. 检查失败、版本相同或发现新版本时都继续当前任务。
4. 发现新版本时只在交付时报告，等待用户确认后再更新。
5. 安装目录是链接或 Junction 时不替换链接；源码仓库存在未提交修改、冲突或无法快进时不自动更新。

无法取得可靠版本时，不声称已经是最新版。
