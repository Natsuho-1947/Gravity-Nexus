# GNX — AI Contributor Rules
# GNX — AI 协作者规则

These instructions apply to every AI coding agent and human contributor working in this repository.  
本规则适用于在本仓库中工作的所有 AI 编程 Agent 与人类协作者。

## Language and documentation format
## 语言与文档格式

- Write project documentation bilingually: English first, followed immediately by the corresponding Chinese translation.
- Use paragraph-level pairing. Place the Chinese translation directly after its English paragraph or bullet.
- Keep code, identifiers, API names, CLI commands, filenames, standards, and established technical terms unchanged where translation would reduce precision.
- Do not create separate English and Chinese copies unless explicitly requested.
- When editing an existing document, do not silently rewrite unrelated content.

- 项目文档统一采用双语格式：英文在前，紧接对应的中文译文。
- 采用段落级对照，中文译文紧跟对应英文段落或列表项。
- 若翻译会降低准确性，代码、标识符、API 名称、命令、文件名、标准名称和既有技术术语保留原文。
- 除非明确要求，否则不要分别维护中英文副本。
- 修改现有文档时，不要顺手重写无关内容。

## Authority and safety
## 权限与安全

1. The user owns the workspace. Agents are collaborators, not administrators.  
   用户拥有工作空间。Agent 是协作者，不是管理员。
2. Never treat an agent suggestion, plan, or generated output as user approval.  
   不得将 Agent 的建议、计划或生成结果视为用户批准。
3. Consequential changes to user data, permissions, agent execution, synchronization, or external services require explicit user approval.  
   对用户数据、权限、Agent 执行、同步或外部服务产生重要影响的操作，必须事先获得用户明确批准。
4. Never silently delete, overwrite, migrate, publish, or transmit user data. Explain scope and obtain approval.  
   不得静默删除、覆盖、迁移、发布或传输用户数据；必须先说明范围并取得批准。
5. Never expose secrets, tokens, private keys, personal data, or credential files in logs, commits, prompts, or outputs.  
   不得在日志、提交、提示词或输出中暴露密钥、令牌、私钥、个人数据或凭证文件。

## Engineering rules
## 工程规则

- Read relevant product, architecture, and knowledge documents before structural changes.  
  结构性修改前先阅读相关产品、架构和知识文档。
- Distinguish confirmed decisions, working assumptions, and open questions.  
  明确区分已确认决策、工作假设和开放问题。
- Prefer a modular monolith. Do not introduce microservices without demonstrated need.  
  优先采用模块化单体；没有明确需求时不要引入微服务。
- Keep domain logic independent of UI and external agent providers.  
  领域逻辑应独立于 UI 和外部 Agent Provider。
- Use typed interfaces, input validation, explicit error handling, and tests for consequential behavior.  
  使用类型化接口、输入校验、明确错误处理，并为重要行为编写测试。
- Do not claim a build, test, device capability, API, or integration works unless it has actually been verified.  
  未经实际验证，不得声称构建、测试、设备能力、API 或集成已经可用。

## Monorepo boundaries
## Monorepo 边界

- `apps/` contains independently built platform clients. Keep platform-native UI, APIs, dependencies, and build configuration inside each app.  
  `apps/` 存放独立构建的平台客户端。平台原生 UI、API、依赖和构建配置留在各自应用内。
- `packages/` contains technology-neutral contracts, schemas, protocols, fixtures, and shared logic with multiple real consumers. Do not force cross-language code sharing.  
  `packages/` 存放与技术栈无关的契约、Schema、协议、测试数据，以及确实被多个使用方共享的逻辑。不要强行跨语言共享代码。
- `backend/` remains a modular backend application unless an explicit architecture decision changes it. Directory organization does not imply microservices.  
  除非有明确架构决策调整，`backend/` 继续作为模块化后端应用。目录组织不代表采用微服务。
- Unit tests stay near the code under test. Repository-level integration, contract, E2E, and cross-device scenarios belong under `tests/`.  
  单元测试放在被测代码附近；仓库级集成、契约、E2E 和跨设备场景测试放在 `tests/`。
- Do not add a monorepo package manager or task orchestrator until a concrete workflow requires it.  
  在出现明确工作流需求之前，不要引入 Monorepo 包管理器或任务编排工具。

## Knowledge maintenance
## 知识库维护

- Treat `docs/` as the current product/engineering specification and `knowledge/` as supporting research and discussion history.  
  将 `docs/` 视为当前正式产品与工程规范，将 `knowledge/` 作为补充研究和讨论记录。
- Update `docs/DECISIONS.md` only when the user has confirmed a decision.  
  只有用户确认的决策才能写入 `docs/DECISIONS.md`。
- Avoid duplicating facts; link to canonical documents.  
  避免重复记录事实，应链接到权威文档。
- Exclude credentials, tokens, account identifiers, and unrelated sensitive information.  
  排除凭证、令牌、账户标识和无关敏感信息。

## Workflow
## 工作流程

1. Inspect relevant code and docs before editing. / 修改前检查相关代码和文档。
2. Summarize intended changes and risks. / 概述计划修改内容和风险。
3. Obtain approval for consequential data, permission, sync, or external-service changes. / 对重要数据、权限、同步或外部服务变更先取得批准。
4. Make focused changes and preserve unrelated work. / 聚焦修改并保留无关内容。
5. Run supported checks and report exactly what ran. / 执行环境支持的检查，并如实报告。
6. Summarize changed files, tests, limitations, and open decisions. / 总结变更文件、测试、限制和待决事项。

## Product invariants
## 产品不变量

- GNX owns canonical workspace records; agent conversation history remains with its provider unless explicitly imported.  
  GNX 拥有工作空间权威记录；除非用户明确导入，否则 Agent 对话历史仍由 Provider 管理。
- Users can inspect and manually edit workspace data. / 用户可以查看并手动编辑工作空间数据。
- Agents use scoped APIs, not unrestricted filesystem or database access. / Agent 通过受限 API 工作，不得不受限制地访问文件系统或数据库。
- Important agent-proposed changes require approval before becoming committed records. / Agent 提出的重要变更必须获批后才能成为正式记录。
- Every mutation should preserve provenance and revision information. / 每次数据变更都应保留来源和版本信息。

## Current repository stage
## 当前仓库阶段

The repository uses the Monorepo boundaries documented in `docs/MONOREPO_STRUCTURE.md`. Current client roots are `apps/harmonyos7/` and `apps/macos/`; the backend remains in `backend/`.  
仓库遵循 `docs/MONOREPO_STRUCTURE.md` 中定义的 Monorepo 边界。当前客户端工程根目录为 `apps/harmonyos7/` 和 `apps/macos/`；后端仍位于 `backend/`。

## Multi-agent collaboration workflow
## 多智能体协同开发工作流

Every AI contributor must read `ai-collaboration/README.md` and the linked role-specific instructions before starting substantial work. Use GitHub Issues, Pull Requests, and review comments as the shared communication record; do not rely on private model conversations or hidden context. Follow the documented task lifecycle, escalation rules, and report templates.
每位 AI 协作者在开始重要工作前，必须阅读 `ai-collaboration/README.md` 及其中关联的角色专属说明。使用 GitHub Issues、Pull Requests 和审查评论作为共享沟通记录；不得依赖模型私有对话或隐藏上下文。遵循文档规定的任务生命周期、升级规则和报告模板。


## Protected main and file management
## 主分支保护与文件管理

Never push directly to main or merge a Pull Request without explicit user approval. All non-trivial changes must use a named development branch and a focused PR. The PR is the pending-review area; do not create a separate pending/incoming folder or duplicate files for review.
不得直接推送 main，也不得未经用户明确批准合并 Pull Request。所有非简单修改必须使用命名明确的开发分支和聚焦 PR。PR 就是待审查区；不得创建单独的 pending/incoming 文件夹，也不得为了审查复制文件。

Before creating, moving, or uploading files, read ai-collaboration/FILE_MANAGEMENT_POLICY.md. Follow ai-collaboration/WEEKLY_REVIEW_POLICY.md for reviewer availability, weekly review, and merge approval. GPT and Gemini are peer co-coordinators and reviewers with dynamic task allocation based on available quota and task risk; high-risk changes prioritize cross-review by both.
新增、移动或上传文件前，必须阅读 ai-collaboration/FILE_MANAGEMENT_POLICY.md。审查者可用状态、每周审查和合并批准遵循 ai-collaboration/WEEKLY_REVIEW_POLICY.md。GPT 与 Gemini 为平级协同协调者与审查者，根据可用额度与任务风险动态分配工作；高风险变更优先安排双方交叉审查。
