# File Management and Repository Placement Policy
# 文件管理与仓库路径规范

This policy tells contributors where to place files, when to update existing files, and how to package changes for review. It applies to GLM 5.3, GPT, Gemini, human contributors, and future developers.
本规范说明文件应放置的位置、何时更新现有文件，以及如何整理变更以供审查。适用于 GLM 5.3、GPT、Gemini、人类协作者及未来开发者。

## 1. Inspect before creating / 创建前先检查

Before adding files or directories, inspect the current repository tree, AGENTS.md, docs/MONOREPO_STRUCTURE.md, and the nearest module documentation. Search for an existing canonical file to update instead of creating a duplicate.
新增文件或目录前，必须检查当前仓库目录树、AGENTS.md、docs/MONOREPO_STRUCTURE.md 以及最近的模块文档。先搜索是否已有应当更新的权威文件，避免创建重复文件。

Do not invent top-level directories, rename established directories, or reorganize modules without an approved Issue/PR plan. If the actual tree conflicts with documentation, stop and report the discrepancy instead of guessing.
未经批准的 Issue/PR 计划，不得擅自创建顶层目录、重命名既有目录或重组模块。如果实际目录树与文档冲突，应停止并报告差异，不得猜测。

## 2. Canonical placement / 权威文件放置位置

| Content | Canonical location | Rule |
|---|---|---|
| HarmonyOS client | apps/harmonyos7/ | Platform UI, APIs, resources, build configuration |
| macOS client | apps/macos/ | Platform UI, APIs, resources, build configuration |
| Backend | backend/ | Modular backend unless an approved decision changes this |
| Shared contracts/schemas | packages/ | Technology-neutral contracts or genuinely shared logic |
| Repository integration/E2E tests | tests/ | Unit tests stay near the code under test |
| Product/engineering specifications | docs/ | Current approved specifications |
| Supporting research/history | knowledge/ | Durable findings, not the active task queue |
| AI collaboration rules/templates | ai-collaboration/ | Roles, process, handoffs, report templates |
| Images/design assets | Existing platform/module resource or design-doc location | Follow the consumer module convention; no generic dump folder |

| 内容 | 权威位置 | 规则 |
|---|---|---|
| 鸿蒙客户端 | apps/harmonyos7/ | 平台 UI、API、资源和构建配置 |
| macOS 客户端 | apps/macos/ | 平台 UI、API、资源和构建配置 |
| 后端 | backend/ | 除非有已批准决策，否则保持模块化后端 |
| 共享契约/Schema | packages/ | 与技术栈无关的契约或确实共享的逻辑 |
| 仓库级集成/E2E 测试 | tests/ | 单元测试放在被测代码附近 |
| 产品/工程规范 | docs/ | 当前有效且已批准的规范 |
| 补充研究/历史记录 | knowledge/ | 长期有效结论，不作为活动任务队列 |
| AI 协作规则/模板 | ai-collaboration/ | 角色、流程、交接和报告模板 |
| 图片/设计资源 | 现有平台/模块资源目录或设计文档目录 | 遵循使用方模块规范，不建立随意堆放目录 |

## 3. Update or create / 更新还是新建

Prefer updating the existing canonical document when new information belongs to the same topic and lifecycle. Create a new file only when it has a distinct purpose, owner, lifecycle, or a structure that materially benefits from separation.
当新内容属于同一主题且生命周期一致时，优先更新现有权威文档。只有当内容具有独立目的、责任归属、生命周期，或结构上确实需要拆分时，才创建新文件。

Search for duplicates before creating specifications, reports, or indexes. Link new canonical documents from the relevant parent README or index. Do not create new/final/final2/latest copies as a substitute for version control.
创建规范、报告或索引前先搜索重复文件。新的权威文档应从相关上级 README 或索引添加链接。不得用 new/final/final2/latest 等副本代替版本控制。

## 4. Naming and documentation / 命名与文档

Use clear, stable, descriptive names and follow the containing module convention. Project/workflow documentation must be bilingual: English first, immediately followed by the corresponding Chinese paragraph or bullet. Do not create separate language copies unless requested.
使用清晰、稳定、描述性强的名称，并遵循所在模块惯例。项目/工作流文档必须双语：英文在前，紧接对应中文段落或列表。除非用户要求，否则不要分别创建不同语言副本。

Do not rename or move files merely for cosmetic cleanup. Include impact analysis and tests for moves/renames because they may break imports, build configuration, links, tools, or external references.
不得仅为目录美观而重命名或移动文件。移动/重命名可能破坏导入、构建配置、链接、工具或外部引用，必须在 PR 中提供影响分析和测试。

## 5. Generated files, uploads, and assets / 生成文件、上传文件与资源

Do not commit build outputs, caches, temporary exports, local IDE state, dependency folders, secrets, credentials, or machine-specific files unless the repository explicitly tracks them. Check .gitignore before adding generated content.
除非仓库明确要求跟踪，否则不得提交构建产物、缓存、临时导出文件、本地 IDE 状态、依赖目录、密钥、凭证或机器专属文件。添加生成内容前先检查 .gitignore。

For user-provided uploads, identify the file type, intended consumer, and whether the repository needs the source, an optimized runtime asset, or only a reference. Preserve originals when required. Never silently convert, compress, overwrite, or discard source assets. Record licenses and provenance when relevant.
对于用户上传的文件，先确认文件类型、使用方，以及仓库需要源文件、优化后的运行时资源还是仅需引用。必要时保留原件。不得静默转换、压缩、覆盖或丢弃源资源。适用时记录许可和来源。

Never upload secrets, personal data, private keys, access tokens, passwords, or unredacted logs. Review staged changes before committing.
绝不上传密钥、个人数据、私钥、访问令牌、密码或未经脱敏的日志。提交前必须检查暂存变更。

## 6. Required change packaging / 变更打包要求

Every non-trivial change must use a named feature/fix/docs branch and a Pull Request. Keep each PR focused on one logical task. Preserve the real intended repository paths; the PR itself is the pending-review area. Do not create parallel pending/incoming/to-merge/待合并 source folders or copy files into them.
每项非简单修改都必须使用命名明确的 feature/fix/docs 分支和 Pull Request。每个 PR 聚焦一个逻辑任务。保留文件真实的目标路径；PR 本身就是待审查区。不得创建平行的 pending/incoming/to-merge/待合并源码目录，也不得把文件复制到这些目录。

Each PR must list its Issue, purpose, changed paths, added/moved/deleted files, tests and exact outcomes, useful screenshots/assets, compatibility impact, limitations, and rollback considerations.
每个 PR 必须列出关联 Issue、修改目的、变更路径、新增/移动/删除文件、测试及准确结果、必要截图/资源、兼容性影响、限制和回滚考虑。

## 7. Before every commit / 每次提交前

- Run git status --short and identify every changed/untracked file. / 运行 git status --short，识别所有修改和未跟踪文件。
- Review git diff --stat and the full diff for accidental or unrelated changes. / 检查 git diff --stat 和完整 diff，排除意外或无关修改。
- Check for secrets, credentials, local paths, generated files, and unexpectedly large binaries. / 检查密钥、凭证、本地路径、生成文件和异常大型二进制文件。
- Confirm every new file has a justified canonical path and is linked from an appropriate index when needed. / 确认每个新文件都有合理权威路径，并在必要时从适当索引添加链接。
- Confirm bilingual documentation and repository conventions are followed. / 确认遵循双语文档和仓库规范。

If a file location or ownership is unclear, do not guess. Ask GPT for a placement recommendation; obtain user approval if repository architecture or established boundaries would change.
如果文件位置或归属不明确，不得猜测。应向 GPT 请求路径建议；如果会改变仓库架构或既定边界，必须取得用户批准。

## 8. Authority / 决策权限

This policy does not authorize any AI to change product architecture, repository boundaries, public APIs, data contracts, or security rules. Such changes require a proposal, review, and explicit user approval.
本规范不授权任何 AI 修改产品架构、仓库边界、公共 API、数据契约或安全规则。此类变更必须经过提案、审查和用户明确批准。
