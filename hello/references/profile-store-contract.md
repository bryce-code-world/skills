# 个人资料存储协议

## 一、适配器与根目录

三个适配器必须遵守同一行为契约：Windows PowerShell 5.1+ 使用 `scripts/profile_store.ps1`，POSIX 系统使用 `scripts/profile_store.sh`，后备使用 Python 3.8+ 的 `scripts/profile_store.py`。PowerShell 和 Shell 不得调用 Python 或 Node.js。

### 2.0.0 新建与绑定（schema 5）

新安装默认按[本人可读的资料包](reader.md)建档。已绑定的第 4 版仍可读写，不会自动升级。两版共用以下绑定和身份约束。第 5 版的 `rebuild-index` 拒绝摘要差异。改动先走手工核对或正式更正，索引丢失时从可验证副本恢复。

### 兼容旧版新建与绑定（schema 4）

安装目录的 `.hello/config.json` 记录 `config_version=1`、绝对路径 `profile_root`、`package_id` 和 `subject_id`。首次使用先展示路径、范围并取得本人确认。命令中的 `--confirmed` 不能代替授权。所有写操作必须显式提供非空 `--root`。仅绑定的读取可省略路径。权限不足或锁冲突时停止，不自动换目录。

| 操作 | 行为 |
| --- | --- |
| `init --schema 4 --root <path> --confirmed` | 未绑定时仅在空目录或新目录创建资料包。重复调用核对原包，不覆盖。已有未绑定包用 bind |
| `bind --root <path> --confirmed` | 新设备先经本人确认资料包。已有绑定只允许同一资料包、同一主体换路径。完整校验成功后原子替换配置 |
| `status`、`resolve-root` | 只读本机配置、清单和状态，核对编号和版本。不代表完整性检查通过 |
| `validate` | 核对目录、必需文件、文本编码、管理数据和文件摘要。错误包含对应路径 |
| `rebuild-index --root <path> --confirmed` | 核对身份、路径和结构后按现有文件重建索引。先查明差异，禁止用重建掩盖损坏 |

[目录定义](../assets/directory-schema.json)列出标准路径、职责、扩展范围与动态后缀。新增分类先取得本人确认，在定义中登记并同步验证，再创建实际目录。模板按定义生成四份入口、九个一级目录和必要管理文件，内容分类按需创建。包内清单、状态和相对路径文件索引分别位于 `09-档案管理/04-资料包管理/` 的 `manifest.json`、`state.json`、`索引/files.json`。索引只用于变更检测，不证明资料真实，也不保存正文。普通 Markdown 使用 UTF-8、LF。机器文件使用 UTF-8 原文、非负整数及对象，避免在路径中使用控制符、双引号或反斜杠。

升级时只覆盖分发文件，保留本机 `.hello/`。重装前另行保留配置或重装后重新绑定。关联只切换路径，不复制、删除或迁移数据。失败后保留原配置，遇到未完成的初始化先检查现场，不能在非空目录强行重试。

### 0.8.0 访谈、续访与旁路迁移（schema 4）

按[访谈与档案更新协议](journal.md)使用 `journal`。候选审核、正式写入、来源撤回、迁移与恢复共享同一套版本和事务规则。只有 `status`、`resolve-root` 属于轻量元数据查询。

### 0.9.0 深度访谈（schema 4）

新建包从[主题覆盖矩阵](../assets/profile-templates/target-package/主题覆盖矩阵.md)初始化。通过 `journal` 核对[访谈进度](journal.md)、[覆盖证据](coverage.md)和[认知探索](exploration.md)。`status` 仍只核对元数据，不推断覆盖状态。

### 0.9.1 个人变化日志（schema 4）

[按日回看与变化审核](journal.md#个人变化与按日回看)沿用同一资料包事务。目录定义中的 `change_log` 为可选路径，初始化和读取旧包均不补建。首次确认变化时与版本、有效期、待审清单、导航、档案更新日志和索引一起提交。未完成事务先恢复。同名文件缺少生成标记时拒绝覆盖。启用后请在各设备使用支持变化日志的版本。

### 0.9.2 统一提取（schema 4）

[提取协议](extraction.md)使用同一处置索引保存来源标识、文件摘要、证据和补充关系。材料原件按引用使用。待确认清单只展示待审项，缺口与冲突写入同目录的 `未知与冲突.md`。所有写入端需升级到支持这些字段的版本，避免旧写入端丢失依据。

### 旧版协议

以下命令与规则适用于原有资料包。schema 3 继续使用 [target-protocol.md](target-protocol.md)，schema 1/2 仅作迁移输入。旧版只读探针可在没有绑定且无显式目录时使用 `HELLO_HOME`。不得将旧版访谈、候选、事务或迁移命令用于 schema 4。

状态文件和事务标记的键名按大小写不敏感规则判重；因此保留未知键时，只有不与保留键或其他未知键形成大小写变体的键才会被保留。这样可避免 PowerShell、Python 和 POSIX 适配器对同一份状态产生不同解释。

## 二、旧版命令

```text
resolve-root [--root <path>]
validate [--root <path>]
status [--root <path>]
configure [--capture-mode auto-stage|prompt|explicit] [--next-review-at <ISO-8601|none>] [--review-stage baseline|first-review|stable] --confirmed --root <path>
record-disclosure [--capture-mode auto-stage|prompt|explicit] --confirmed --root <path>
diff --input <candidate-profile.md> [--root <path>]
stage --input <candidate.md> [--kind <kind>] [--source <source>] --confirmed --root <path>
apply --input <candidate-profile.md> --summary-input <summary.md> --expected-version <n> --confirmed --root <path> [--simulate-failure]
record-turn --session-id <yyyy-mm-dd...> --turn-id <id> --input <turn.md> --progress-input <progress.md> --expected-progress-version <n> --confirmed --root <path> [--simulate-failure]
withdraw --id <candidate-id> --confirmed --root <path>
recover --confirmed --root <path>
target-validate --root <target-root>
migrate-plan --root <source-root> --target <target-draft> [--migration-id <id>] [--confirmed]
migrate-apply --root <source-root> --target <target-draft> --destination <formal-target> --expected-version <n> --expected-progress-version <n> --confirmed
rebuild-index --root <target-root> --confirmed
switch-layout --root <canonical-root> --target <formal-target> --expected-version <n> --expected-progress-version <n> --confirmed
rollback-layout --root <canonical-root> --migration-id <id> --confirmed
resolve-candidate --id <candidate-id> --disposition accepted|corrected|merged|rejected|withdrawn|expired --reason <text> [--merge-target <entity-id>] --confirmed --root <path>
self-test
```

目标命令的 marker、来源指纹、锁、事务、双读和回退要求见 [target-protocol.md](target-protocol.md)。

目标命令只接受 `layout=target-draft|target`；草稿可使用 `schema_version=target-draft-0.1`，正式包必须使用 `schema_version=3`。兼容命令发现目标 marker 时必须转入目标分支或明确失败，不能按 schema 2 猜测写入。目标实体的状态仍由条目自身保存；迁移切换只改变活动布局，不把 `draft` 自动改成 `confirmed`。`migrate-plan` 默认只读；只有明确带 `--confirmed` 的创建便捷调用才允许为不存在的目标建立草稿骨架。

整个协议中的 `init`、`bind`、`configure`、`record-disclosure`、`stage`、`apply`、`record-turn`、`withdraw`、`recover` 都要求 `--confirmed`。它只防误调用，不能替代用户授权。适配器无法知道宿主是否真的向用户展示了策略或披露是否已过期；但在非 `explicit` 模式，`stage` 会拒绝缺少合法 ISO 8601 UTC `last_capture_disclosed_at` 或 `last_capture_disclosed_mode` 不匹配当前 `capture_mode` 的状态，`explicit` 模式不要求披露回执。隐式发现的披露闸门仍由 `hello`/宿主流程负责，未完成披露时不得调用 `stage`，不能把命令护栏误当成知情证明。`--simulate-failure` 仅供三套适配器的隔离故障注入和 `self-test` 使用：在 `apply` 或 `record-turn` 写完状态后故意失败并验证回滚，生产流程不得传入。

命令行采用严格长选项语法：选项名必须完整匹配（不接受缩写），值必须作为紧随其后的独立参数，值选项和 `--confirmed` 不得重复；`--name=value`、裸 `--` 和未知选项均失败。`--expected-version` 与 `--expected-progress-version` 只接受规范正十进制整数 `[1-9][0-9]*`，不接受 `0`、前导零或带符号形式。Windows PowerShell 可能在脚本收到参数前拦截裸 `--` 并输出宿主错误；调用方应避免传入该终止符，若需验证失败 JSON，应通过能把参数原样传入脚本的包装器执行。

所有会写资料的公开命令（包括 `configure`、`record-disclosure`、`stage`、`apply`、`record-turn`、`withdraw` 和 `recover`，以及会创建空间的 `init`）必须先获取该资料根目录专属的进程间锁。锁采用不可覆盖的创建语义；检测到同一根目录已有锁时返回可行动的 busy 错误，调用方可在锁释放后重试，不能抢占或删除未知锁。

## 三、状态与兼容

正式资料根写入 schema 3；schema 2/1 只作为一次性迁移输入读取，迁移完成后不再作为日常运行状态。未知键必须保留在迁移快照中。

```text
layout=target
layout_version=1
schema_version=3
migration_id=<stable migration id>
package_id=<stable package id>
subject_id=<stable subject id>
profile_version=<canonical positive integer [1-9][0-9]*>
progress_version=<canonical positive integer [1-9][0-9]*>
capture_mode=auto-stage|prompt|explicit
created_at=<ISO 8601 UTC>
updated_at=<ISO 8601 UTC>
last_confirmed_at=<empty or ISO 8601 UTC>
next_review_at=<empty or ISO 8601 UTC>
review_stage=baseline|first-review|stable
last_interview_at=<empty or ISO 8601 UTC>
last_session_id=<empty or session id>
last_turn_id=<empty or turn id>
last_capture_disclosed_at=<empty or ISO 8601 UTC; latest recorded disclosure after status was shown>
last_capture_disclosed_mode=<empty or auto-stage|prompt|explicit; mode recorded with the latest disclosure>
```

新空间的 `capture_mode` 是 `prompt`。进入 `first-review` 时必须同时给出 `next_review_at`；`apply` 不自动改变维护阶段。

## 四、结构校验

`validate` 不只检查文件存在，还必须检查：

- 状态字段、枚举、正整数版本与未完成事务标记。
- 主档案唯一标题、唯一版本元数据、唯一最近确认时间、全部规定章节，以及主档案版本与状态一致。
- 访谈进度唯一标题、全部规定章节；schema 2 下必须有唯一进度版本并与状态一致。
- 档案和进度中的版本元数据也必须使用规范正十进制 `[1-9][0-9]*`，避免不同适配器把前导零解释成不同版本。
- 待确认候选编号不重复。
- 当前主档案版本在迭代日志中存在，版本编号不重复且按升序排列。
- 适配器能够读取权限时，私密目录不得向组或其他用户开放，私密文件不得有组或其他用户权限。

结构无效时禁止权威写入。`diff` 必须对顺序敏感；仅重排内容也应显示差异。

## 五、写入语义

### 候选

兼容 schema 2 的 `stage` 只写 `待确认信息.md`，候选编号唯一；`kind` 和 `source` 的换行压缩为空格。目标 P1 协议还要为每条候选保存主题、时间、敏感级别、用途范围和完整处置状态；在三套适配器升级前，不能把兼容字段当成这些目标字段已经落盘。`withdraw` 把候选块移到 `.trash/candidates/`，不直接擦除；移动后的块保留候选 ID 和原始处置上下文，便于人工追溯。当前兼容 schema 2 没有独立的机器化拒绝/合并 tombstone 或权威条目删除命令，不能声称已实现完整候选审计；目标 P1 应增加带处置时间、原因、替代/合并 ID 的候选状态索引。候选不得因暂存而成为权威事实。

### 权威档案

`apply` 必须：

1. 校验预期版本、完整主档案结构和真实内容变化。
2. 要求摘要中各有一条：触发原因、信息来源、更新类型、更新位置、更新摘要、用户确认状态、执行工具。
3. 把旧主档案保存到 `历史版本/` 与 `.backups/profile/`。
4. 在同一可恢复事务中更新主档案、迭代日志和状态。
5. 写后严格校验成功才清除事务标记。

旧 `apply` 只用于一次性迁移输入；正式目标布局明确拒绝单文件差异写入。权威 Claim/Event/Decision 的逐条确认、撤回、隐藏、删除和派生失效必须由目标实体事务完成。

允许的摘要更新类型是：新增、状态变化、事实纠正、解释变化、假设验证、撤回隐藏。

### 访谈轮次

正式目标布局中，`record-turn` 只写不可变原始轮次、目标进度游标和相关事务元数据；实体确认、撤回和聚合索引更新必须走目标实体事务，不能回退写旧单文件。

每轮写入：

```text
原始访谈/<year>/<session-id>/<turn-id>.md
访谈进度.md
.hello-state
```

原始轮次文件不可覆盖；`session-id + turn-id` 是幂等键。相同键已成功写入时返回 `idempotent: true`，其他碰撞失败。进度使用独立乐观锁 `expected-progress-version`，不消耗主档案版本。

### 候选处置

`resolve-candidate` 只处理用户已经逐条决定的候选。它把原候选块移入 `.trash/candidates/`，并以 `候选处置索引.json` 记录 `candidate_id`、`disposition`、`reason`、可选 `merge_target`、处置时间和归档路径；待确认区、索引和 `.hello-state` 在同一可恢复事务中更新。重复调用同一候选返回幂等结果。该命令不改变权威条目的 `draft`/`confirmed` 状态。

## 六、事务与恢复

`apply` 和 `record-turn` 在写正式文件前创建 `.hello-transaction`，并在 `.backups/transactions/` 保存恢复所需副本。任何中途错误应先自动回滚；无法完成时保留事务标记，下一次写入必须停止并要求 `recover`。成功提交并通过写后校验后删除本次事务副本；`recover` 必须先按标记恢复已知目标、在仍保留标记和副本时完成写后校验，只有校验成功才清理本次副本和标记；校验失败时必须保留它们以便重试。

隔离恢复测试建议：在系统临时目录构造虚构资料空间和中断标记，分别覆盖合法标记、缺失副本、路径越界、重复键及无 `=` 坏行。坏标记或缺副本时，`recover --confirmed --root <隔离根目录>` 应返回退出码 `2`，且标记、副本和正式文件都保留，不能因校验失败而静默清理；合法标记恢复并通过 `validate --root <隔离根目录>` 后才删除本次标记/副本。每套适配器都应独立运行这些夹具，并在测试结束确认临时目录已删除。

事务标记 `.hello-transaction` 必须以不可覆盖的原子 `CreateNew`/独占创建语义建立；发现已有标记时不得截断、替换或把新事务叠加其上。PowerShell 使用等价的 `CreateNew`，Python 使用独占创建，POSIX 使用等价的 `O_EXCL`/noclobber 语义；三套适配器都应在竞争时返回 busy/中断事务错误并保留原标记。

### 会话终止

一个 `session_id` 在以下任一条件命中时终止：跨自然日、跨设备、连续超过 50 轮，或用户明确表示结束本次访谈。自然日当前按适配器使用的 UTC 日期判定，用户本地时区边界尚待验证；跨设备和用户显式结束依赖宿主传入或记录，现有适配器没有统一输入/终止状态，尚未在适配器层验证。适配器能确定的条件由 `record-turn` 检查。命中后 `record-turn` 仍可保存当前轮次，但返回 `new_session_required: true`、原因列表和“请开启新会话”的提示；适配器本身只负责提示，不记录终止状态或阻止下一次调用，宿主必须阻止复用已终止的会话编号并传入新的 `session_id`。

初始化和临时文件使用最小权限：POSIX 新目录 `0700`、新文件 `0600`；Windows 依赖当前用户 ACL，不擅自扩大继承权限。`init` 不覆盖已有文件。

## 七、输出与退出码

JSON 中所有版本字段（包括 `profile_version`、`progress_version`、`old_version` 及其嵌套/结果字段）统一序列化为规范十进制字符串，而不是 JSON number；调用方应按字符串规则比较，不能依赖语言的数值精度或自动类型转换。

除 `diff` 外，输出 UTF-8 JSON，至少包含 `ok`、`command`，涉及资料空间时包含 `root`。失败包含可行动的 `error`。

命令行解析失败（未知命令、未知选项、缺少参数或参数类型错误）也属于失败：三个适配器都应在标准输出给出一条 UTF-8 JSON，`ok=false`、`command` 为已识别的首个命令（尚未识别命令时为空字符串）并包含 `error`，退出码为 `2`；不得把解析器 usage/traceback 当作唯一结果。错误文字和选项枚举可保留适配器原生措辞，不要求逐字一致。交互式 `--help` 展示和 `diff` 的纯文本输出是有意例外。

`status` 成功输出除 `capture_mode` 外，还必须包含：

- `capture_strategy`：当前采集策略的人类可读名称（仅显式 / 提示确认 / 自动暂存）；
- `last_capture_disclosed_at`（兼容字段名）：最近一次在展示 `status` 后由 `record-disclosure --confirmed --root <已授权目录>` 留下的知情审计时间。只有 `record-disclosure` 更新此字段；`configure` 只改变采集策略、维护阶段或回访日期，不得把策略变更当成实际披露。空值表示尚未有受控记录，过期时间不能替代本次披露。
- `last_capture_disclosed_mode`：上述最近一次披露所对应的采集模式；适配器用它与当前 `capture_mode` 做匹配校验。策略变化后旧模式回执不再满足非 `explicit` 的 `stage` 门禁。

Skill 在读取 `status` 后必须实际向用户披露上述字段；披露完成且用户确认理解后调用 `record-disclosure --confirmed --root <已授权目录>`（可带 `--capture-mode`，适配器会校验它仍是当前策略）。用户不记得或时间过期时暂停暂存并重新确认策略，不能把旧时间戳当成本次知情证明。

基线收口字段也必须可核查：`baseline_required_remaining`（基线必答项数组）、`baseline_closure_blocked`（仍有必答项时为 `true`）、`baseline_split_unknown`（旧 schema 1 或缺少固定分组时为 `true`）和 `long_term_backlog`（可长期补充项数组）。兼容 schema 2 仅根据《访谈进度》两个固定子标题下的清单计算，并不读取目标包覆盖矩阵的冲突、`declined` 或 `not_applicable` 状态；目标 P1 `status` 才合并这些状态。缺少任一子标题时应返回 `baseline_split_unknown=true` 和 `legacy-unclassified` 占位项并保持阻塞，不能把空结果解释为已收口。

| 退出码 | 含义 |
|---:|---|
| 0 | 命令成功 |
| 1 | `validate` 或 `status` 发现资料空间无效 |
| 2 | 参数、确认、版本、输入、事务或文件操作失败 |

## 八、自测

每个适配器的 `self-test` 只能使用隔离临时目录和虚构数据，至少覆盖中文与空格路径、幂等初始化、确认护栏、UTF-8+LF 输出、严格校验、命令行未知命令/选项的 JSON 失败契约、候选暂存与撤回、知情审计及策略不匹配拒绝、顺序敏感差异、无实质变化拒绝、版本冲突、事务回滚、坏事务标记保留、轮次幂等、显式基线完成和最终校验。不得接触真实用户空间。
