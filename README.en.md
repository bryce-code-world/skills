<div align="center">

[中文](./README.md) · **English**

# ⚡ Bryce Skills

Practical skills built for collaboration between a person and AI.

</div>

Each skill starts from a real personal workflow and is then refined into reusable, open instructions.

This repository follows the standard `SKILL.md` directory structure. See the [Skill design and acceptance criteria (in Chinese)](./DESIGN.md).

## Skills

| Skill | Purpose |
|---|---|
| [ai-multi-media-kit](./ai-multi-media-kit/SKILL.md) | Create or revise editable videos with a built-in Remotion starter; load enterprise review, batch production, and authorized distribution only when needed. |
| [Hello](./hello/SKILL.md) | Maintain a personal profile through ongoing interviews, review changes against evidence, and resume on another device. |
| [Eagle Eye](./eagle-eye/SKILL.md) | Find and verify timely AI topics for a target audience, with evidence-backed original angles. |
| [Lightning](./lightning/SKILL.md) | Reshape internal documents for fast human reading and clear AI action without losing critical information. |
| [Architecture](./architecture/SKILL.md) | Turn confirmed architecture facts into a trustworthy, clear, offline single-file HTML architecture diagram. |
| [Backend Development](./backend-development/SKILL.md) | Use the business domain as the control plane for backend requirements, modeling, protocols, implementation, review, and acceptance. |
| [Visual Cognitive Learning](./visual-cognitive-learning/SKILL.md) | Translate a clear source document into a guided, offline single-file HTML learning model that ends with the whole picture. |
| [Learning Coach](./learn-everything-cn/SKILL.md) | Build adaptive Chinese courses from goals, stages, evidence, and knowledge freshness. |
| [Life Direction Explorer](./life-direction-explorer/SKILL.md) | Help individuals explore, compare, validate, and review long-term directions with compounding, ownership, health, and systemization in view. |
| [Writing Style](./writing-style/SKILL.md) | Extract, manage, select, and apply a stable, recognizable writing voice. |
| [Broadcast](./broadcast/SKILL.md) | Identify the content task, material boundaries, and platform archetypes before turning an internal source into four platform-native articles. |
| [Distribution](./distribution/SKILL.md) | Deliver accepted articles, verify the final state, and register channel objects and public URLs. |
| [Skill Release Auditor](./skill-release-auditor/SKILL.md) | Verify a published skill's remote source, structure, release consistency, isolated installation, Codex discovery, and trigger boundaries. |

## Installation

Ask an agent that supports `SKILL.md` to install:

```text
Install this skill:
https://github.com/bryce-code-world/skills/tree/main/lightning
```

You can also copy the `lightning` directory into your local skills directory.

For Hello, replace the link or directory name with `hello`.

For Eagle Eye, replace the link or directory name with `eagle-eye`.

For Architecture, replace the link or directory name with `architecture`.

For Backend Development, replace the link or directory name with `backend-development`.

For Visual Cognitive Learning, replace the link or directory name with `visual-cognitive-learning`.

For Learning Coach, replace the link or directory name with `learn-everything-cn`.

For Life Direction Explorer, replace the link or directory name with `life-direction-explorer`.

For Writing Style, replace the link or directory name with `writing-style`.

For Broadcast, replace the link or directory name with `broadcast`.

For Distribution, replace the link or directory name with `distribution`.

For Skill Release Auditor, replace the link or directory name with `skill-release-auditor`.

The thirteen skills can be installed independently. Except for the allowlisted dependencies below, business skills do not install missing capabilities at runtime; add or update skills through the source repository, a plugin, or an explicit user-requested installation flow.

Architecture automatically installs only the allowlisted dependencies declared in its `dependencies.md`, and only when the current task needs them. Unknown or changed sources, unverifiable versions, and dependency updates are never installed automatically.

Learning Coach runs independently without another teaching skill, Python, plugin, or MCP. Fast-changing topics require web verification only when the goal depends on current practice.

Broadcast, Writing Style, and Distribution do not perform 24-hour update checks at runtime.

Every skill release must also bump the semantic version in its `references/release.json`.

## Hello

Use it for:

- Building a personal context baseline through phased interviews.
- Detecting durable personal experiences and real-life changes in ordinary conversations, prompting before staging by default with explicit opt-in for automatic staging.
- Reviewing candidates and updating a traceable profile package; the panorama file is an aggregate index in the target layout, while compatibility spaces retain the root legacy profile.
- Generating the minimum necessary background for a new AI or a specific task.

Candidates go only to a pending area by default. They cannot enter the authoritative profile without item-by-item review and confirmation.

To prevent a probe or dropped argument from writing to the wrong personal space, every storage command that changes a profile must receive an explicit authorized `--root`; `HELLO_HOME` is only a fallback for read-only probes.

Implicit discovery in ordinary conversations works only when the host invokes the skill through a per-turn Hook and allows implicit invocation; installing `hello` does not provide background scanning or cross-conversation access. Version 1.3.0 supports [cross-platform handoff and rollback](hello/references/dependencies.md) as well as [follow-ups and scoped briefs](hello/references/journal.md#持续回访与授权输出). The optional [Codex session hook for Windows](hello/references/hooks.md) can automatically stage candidates for later review either across locally authorized sessions by default or only after explicit activation. Use `$hello off` to opt out of a session and `$hello on` to resume. Confirmation is required before acceptance. Background processing remains limited to isolated tests. Hello supports [evidence-based candidate extraction](hello/references/extraction.md) and [personal change history and date-based recall](hello/references/journal.md#个人变化与按日回看). Hello supports [adaptive interviews](hello/references/interview-method.md), [reflection across experiences](hello/references/exploration.md), and [coverage tracking](hello/references/coverage.md) across 17 topics and 31 domains. It supports [resuming interviews, reviewing individual changes, correcting or withdrawing records, and isolated migration](hello/references/journal.md) for schema 4. Preserve the installation's `.hello/` on upgrade. Existing data is never migrated automatically. See the [storage contract](hello/references/profile-store-contract.md).

Example:

```text
Use $hello to build my personal context profile through an ongoing interview.
```

## Eagle Eye

Use it for:

- Finding recent AI events that deserve a target audience's attention.
- Loading the AI direction first, then querying shared research, patent, open-source, policy, company, people, and public-attention sources.
- Clustering duplicate coverage and verifying original sources.
- Separating current attention from emerging attention potential.
- Using a target-audience attention model instead of a single public-heat score.
- Comparing the write-worthiness of candidate events.
- Developing an evidence-backed angle that adds reader value.
- Checking existing coverage, counter-evidence, and topic expiry online.
- Using healthy Agent Reach channels as an optional acquisition layer when already installed.

Eagle Eye currently includes the AI direction. Direction configuration, the global shared source catalog, and five target-audience attention profiles are maintained separately. Eagle Eye reads sources without owning their long-term maintenance. Topic cards are written first for the person choosing what to write: even when the eventual article targets specialists, someone new to the subject should understand in one pass what happened, who it affects, and what question is worth writing about. It stops at verified topics and does not continue into internal or public article writing. Research does not start and files are not created until the user confirms the delivery directory. Each run collects up to three topics in one dated file, and reruns for the same topic on the same day replace that day's file.

Example:

```text
Use $eagle-eye to find up to three AI topics from the last seven days that are worth writing about for AI developers, each with an original angle, and explain them in plain language in today's file under a directory I confirm.
```

## Lightning

Use it for:

- Creating, editing, restructuring, or reviewing internal documents.
- Analysis reports, design proposals, review reports, and task briefs.
- Turning raw notes or knowledge-base material into clear documents.
- Preparing task context that both you and AI can understand quickly.

Do not use it for news, blogs, papers, marketing copy, literary writing, or author-style imitation.

Core principle:

> Preserve every critical fact, then present the content in the easiest form to understand.

Example:

```text
Use $lightning to restructure this internal document.
```

## Architecture

Use it for:

- Enterprise product blueprints, platform capability maps, and business-to-technology architecture diagrams.
- Layered systems, microservices, AI platforms, and data platforms.
- Dense blueprints with cross-cutting sidebars, external dependencies, data planes, or infrastructure layers.
- Interactive architecture models only when progressive exploration, evolution, or path focus improves understanding.

The input should contain confirmed components, groups, relationships, and boundaries. Architecture first builds an internal diagram brief, then routes to the appropriate static layout, visual learning, or frontend design capability while enforcing offline icons, stable canvases, precise connectors, and browser validation.

The output is one HTML file that opens directly through `file://`. Reference images guide visual direction only and never become architecture facts.

Example:

```text
Use $architecture to turn this enterprise AI platform design into a trustworthy, clear, offline single-file HTML architecture diagram.
```

## Visual Cognitive Learning

Use it for:

- Turning SOPs, business processes, state machines, and solution formation into guided learning models.
- Showing how a complex subject evolved from a simple starting point into its current form.
- Making formula parameters, causal propagation, physical mechanisms, and layered relationships observable and operable.
- Guiding readers from one local question at a time to a final view of the whole relationship.

The input should already be a clear source document. The output is one HTML file that opens offline. Interaction is added only when it improves understanding, and the skill does not invent facts or mechanisms missing from the source.

Example:

```text
Use $visual-cognitive-learning to turn this software development SOP into an offline single-file HTML that teaches the flow step by step and reveals the whole process at the end.
```

## Backend Development

Use it for:

- Establishing an initial business model from requirements, code, data, protocols, and business context;
- Driving requirement facts, confirmation, business and data models, end-to-end flows, and cross-client alignment;
- Planning and executing AI-assisted backend development, independent review, acceptance, and bug feedback;
- Migrating or normalizing existing business-domain documentation into a durable control plane.

It does not replace human business decisions, and it does not treat document existence or migration completion as proof that the business design or code is correct.

Example:

```text
Use $backend-development to continue this backend domain from requirement facts through implementation design and acceptance preparation.
```

## Life Direction Explorer

Use it for:

- Exploring fields and life directions worth investing in over a long horizon;
- Building an external candidate pool from demand, payment, value chains, and ownership before personal matching;
- Validating directions with evidence, counter-arguments, and low-cost experiments instead of chasing short-term hype;
- Checking compounding assets, health and energy boundaries, value density, systemization, and the ability to step away from repetitive delivery;
- Separating a validation opportunity or cash-flow stage from a direction worth long-term accumulation.

It requires a user-selected persistent research workspace and grows that workspace only as the research advances. It is not an enterprise intelligence platform, an automatic investment tool, or a substitute for decisions about quitting, borrowing, or concentrated risk.

Example:

```text
Use $life-direction-explorer to scan external directions worth accumulating over the next decade, then match them against my health boundaries and sustainable way of working.
```

## Learning Coach

Use it for:

- Turning a topic into a progressive learning path with a course map.
- Teaching from a PDF, paper, book chapter, URL, local document, or codebase one lesson at a time.
- Routing to recognition, understanding, mastery, fluency, or creation outcomes.
- Building micro, standard, or deep Chinese learning workspaces based on real scope.
- Building graded evidence through recall, practice, hints, correction, transfer, and real work.
- Revalidating fast-changing topics and reshaping stale learning paths when resuming.
- Teaching naturally in Chinese while preserving precise source terms.
- Keeping ongoing turns in session and consolidating progress only at durable checkpoints instead of creating files and delivery noise every turn.

Every formal topic requires a user-selected parent directory. The skill creates a Chinese topic subdirectory beneath it and expands the workspace only when needed. Without that directory, it may clarify the goal but does not create course assets.

Example:

```text
Use $learn-everything-cn to assess my baseline and help me master Go concurrency. Store the course under E:\Learning and ask one question at a time.
```

## Writing Style

Use it for:

- Extracting your own or another author's high-level style from conversations or writing samples.
- Managing multiple named personal profiles and one default profile.
- Selecting a main style and scene-appropriate tone.
- Applying style and checking consistency across platforms.

It does not silently learn or change profiles, impersonate reference authors, invent experiences, or alter facts for style.

Example:

```text
Use $writing-style to extract my personal style from these articles. Show the candidate profile and wait for confirmation before saving it.
```

## Broadcast

Use it for:

- Selecting one global content task, recording usable and forbidden source material, and choosing one evidence-backed archetype per platform.
- Declaring the audience cognition level before writing, then separating recognizable terms from shared concepts and concepts that still need explanation.
- Using simple shared language for general audiences, establishing meaning before introducing necessary technical terms.
- Engineering the title, cover, opening, body, and ending separately, then having an independent reader run all five gates plus an unseen transfer task.
- Creating standard WeChat articles, standalone Zhihu articles, CSDN technical articles, or Juejin technical articles.
- Having every platform read the same internal source and concise broadcast brief directly, never another platform draft.
- Applying a developer-content eligibility gate before generating CSDN or Juejin versions.
- Keeping only necessary, sanitized code blocks with environment and result context in CSDN and Juejin articles.
- Keeping WeChat personal and directory-free by default, strengthening reasoning on Zhihu, technical closure on CSDN, and engineering trade-offs on Juejin without overriding the content profile.
- Applying a restrained editorial visual system and handing real-draft layout criteria to Distribution for verification.
- Generating a title-aligned entry cover for each platform and shared body infographics only when they improve understanding.
- Handing accepted release packages to `$distribution` when delivery is explicitly requested, without managing accounts, browsers, or publication state inside Broadcast.

It preserves facts, viewpoints, conditions, and uncertainty. By default, it does not connect accounts, save drafts, or publish anything.

Use `canvas-design` when conceptual visuals or platform covers need it, and `imagegen` only when an established direction requires realistic or complex bitmap assets. Prefer native editable graphics for precise infographics instead of introducing another skill.

Example:

```text
Use $broadcast to identify the content task, material boundaries, and platform archetypes in this complete internal source, then derive the audience gap and target effect before creating and validating WeChat, Zhihu, CSDN, and Juejin articles.
```

## Distribution

Use it for:

- Checking the target platform, account, accepted article, assets, and current authorization.
- Prefilling accepted WeChat, Zhihu, CSDN, and Juejin articles or [Xiaohongshu image notes](distribution/references/platform-xiaohongshu.md), and saving drafts where supported.
- Using headless Playwright CLI with a dedicated profile first, then the agent's in-app browser, then the host browser.
- Publishing only after explicit authorization and verifying the result from the draft list or public page.
- Distinguishing filled, draft-saved, draft-verified, published, and publish-verified states.
- Maintaining channel objects and canonical public URLs in the article package for later data tracking.
- Loading only the selected channel module while keeping authorization and state handling shared.

Distribution does not rewrite content or automatically install browser tools, MCP servers, plugins, or runtimes. When browser control is unavailable, it preserves the local release package for manual delivery.

Example:

```text
Use $distribution to save this accepted WeChat release package to the specified account's draft box, reopen it to verify the title, body, cover, and mobile layout, and do not publish it.
```

## Skill Release Auditor

Use it for:

- Checking whether a single-skill or multi-skill GitHub repository is fully published.
- Pinning a branch or tag to a commit before validating structure and version consistency.
- Testing direct retrieval or `npx skills add` inside an operating-system temporary directory.
- Separating files on disk from real Codex discovery and trigger behavior.
- Reporting failures, blockers, skipped checks, and temporary-resource cleanup accurately.

The auditor provides native Windows PowerShell 5.1+ and macOS POSIX `sh` scripts without requiring Python.

Frontmatter is checked against a built-in two-field subset.
It requires no Python, Node.js, or external YAML tool and never downloads a program for structure validation.

By default, it reports in the current conversation. It neither creates a report file nor modifies or republishes the checked skill.

Example:

```text
Use $skill-release-auditor to check this GitHub skill release and report all six layers plus anything that remains unverified.
```

## License

[MIT](./LICENSE)
