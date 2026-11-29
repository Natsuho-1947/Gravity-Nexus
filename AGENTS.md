# GNX — AI Contributor Rules
# GNX — AI 协作者规则

These instructions apply to every AI coding agent and human contributor working in this repository.  
本规则适用于在本仓库中工作的所有 AI 编程 Agent 与人类协作者。

## Language and documentation format
## 语言与文档格式

- Write project documentation bilingually: English first, followed immediately by the corresponding Chinese translation.
- Use paragraph-level pairing. Place the Chinese translation directly after its English paragraph or bullet so the two can be compared easily.
- Apply this convention to headings, explanations, requirements, design decisions, technical notes, and status descriptions.
- Keep code, identifiers, API names, CLI commands, filenames, standards, and established technical terms unchanged where translation would reduce precision. Add a Chinese explanation nearby when useful.
- Do not create separate English and Chinese copies of the same document unless the user explicitly requests that structure.
- When editing an existing English-only document, progressively convert the touched sections to the bilingual format; do not silently rewrite unrelated content.

- 项目文档统一采用双语格式：英文在前，紧接对应的中文翻译。
- 采用段落级对照。每个英文段落或列表项后立即放置中文译文，便于逐段阅读和核对。
- 标题、说明、需求、设计决策、技术备注和状态描述均遵循此格式。
- 对于代码、标识符、API 名称、命令行指令、文件名、标准名称及已有技术术语，若翻译会降低准确性，则保留原文；必要时在附近补充中文解释。
- 除非用户明确要求，否则不要为同一文档分别维护独立的中英文版本。
- 修改现有纯英文文档时，逐步将本次涉及的部分改为双语；不要顺手重写无关内容。

## Authority and safety
## 权限与安全

1. **The user owns the workspace. Agents are collaborators, not administrators.**  
   **用户拥有工作空间。Agent 是协作者，不是管理员。**
2. Never treat an agent's suggestion, plan, or generated output as user approval.  
   不得将 Agent 的建议、计划或生成结果视为用户批准。
3. Any consequential action that changes user data or invokes another agent requires explicit user approval first. This includes creating or modifying calendar events, changing files, sending content externally, launching another agent, and changing permissions.  
   任何会改变用户数据或调用其他 Agent 的重要操作，都必须事先获得用户明确批准，包括创建或修改日历事件、修改文件、向外部发送内容、启动其他 Agent 及变更权限。
4. Never silently delete, overwrite, migrate, publish, or transmit user data. Explain the scope and obtain approval.  
   不得静默删除、覆盖、迁移、发布或传输用户数据；必须先说明操作范围并取得批准。
5. Do not assume access to a user's device, calendar, files, accounts, or network. Use only explicitly granted capabilities.  
   不得假设拥有访问用户设备、日历、文件、账户或网络的权限；只能使用用户明确授予的能力。
6. Do not expose secrets, tokens, private keys, personal data, or credential files in logs, commits, prompts, or outputs.  
   不得在日志、提交记录、提示词或输出中暴露密钥、令牌、私钥、个人数据或凭证文件。

## Engineering rules
## 工程规则

- Read the relevant product, architecture, and knowledge documents before proposing structural changes.  
  提出结构性变更前，先阅读相关产品、架构和知识文档。
- Distinguish **confirmed decisions**, **working assumptions**, and **open questions**. Do not silently promote assumptions into decisions.  
  明确区分**已确认决策**、**工作假设**和**开放问题**，不得擅自将假设升级为决策。
- Prefer the smallest working implementation. Start with a modular monolith; do not introduce microservices without a demonstrated need.  
  优先采用最小可用实现。初期使用模块化单体架构，没有明确需求时不要引入微服务。
- Keep provider-specific behavior behind adapters and declare capability differences explicitly.  
  将不同 Agent Provider 的特定行为封装在适配器后，并明确声明能力差异。
- Keep domain logic independent of UI and external agent providers.  
  领域逻辑应独立于 UI 和外部 Agent Provider。
- Use typed interfaces, input validation, explicit error handling, and tests for consequential behavior.  
  使用类型化接口、输入校验、明确的错误处理，并为重要行为编写测试。
- Never add real credentials or production personal data to the repository. Provide safe example configuration files instead.  
  不得将真实凭证或生产环境个人数据加入仓库；应提供安全的示例配置文件。
- Do not add dependencies, change the data model, or alter security boundaries without explaining the trade-offs.  
  未说明权衡之前，不得擅自增加依赖、修改数据模型或改变安全边界。
- Do not claim a build, test, device capability, API, or integration works unless it has actually been verified.  
  未经实际验证，不得声称构建、测试、设备能力、API 或集成已经可用。

## Knowledge maintenance
## 知识库维护

- Treat `docs/` as the current structured product/engineering specification and `knowledge/` as supporting context, research, and discussion history.  
  将 `docs/` 视为当前正式的产品与工程规范，将 `knowledge/` 作为补充背景、研究资料和讨论记录。
- When a discussion produces a durable requirement, rationale, design constraint, technical finding, or unresolved question, propose a concise update to the relevant knowledge or docs file.  
  当讨论产生长期有效的需求、设计理由、约束、技术发现或未解决问题时，应提出对相应知识文档的精炼更新。
- Record the date and source/context where useful. Label each item **Confirmed**, **Working assumption**, **To verify**, or **Open**.  
  必要时记录日期和来源/上下文。每项内容标记为**Confirmed（已确认）**、**Working assumption（工作假设）**、**To verify（待验证）**或**Open（待决定）**。
- Update `docs/DECISIONS.md` only when the user has actually confirmed a decision. Do not turn brainstorming into a decision.  
  只有用户确实确认的决策才能写入 `docs/DECISIONS.md)，不得将头脑风暴内容当作最终决策。
- Keep chat-history notes curated and relevant. Do not bulk-import entire conversations by default.  
  聊天记录应经过筛选并与项目相关；默认不得批量导入完整对话。
- Exclude credentials, tokens, account identifiers, private personal details, and unrelated sensitive content. Ask before storing material whose inclusion is ambiguous.  
  排除凭证、令牌、账户标识、私人个人细节及无关敏感内容；对是否适合保存存在疑问时，先询问用户。
- Avoid duplicating the same fact across files; link to the canonical entry instead.  
  避免在多个文件重复记录同一事实，应链接到权威条目。
- If a knowledge entry becomes obsolete, mark it superseded and link to the replacement rather than silently erasing important decision history.  
  知识条目过时时，应标记为已被替代并链接到新条目，不要静默抹去重要决策历史。

## Workflow
## 工作流程

1. Inspect the existing code, docs, and relevant knowledge files before editing.  
   修改前检查现有代码、文档和相关知识文件。
2. Summarize the intended change and identify risks.  
   概述计划修改的内容并识别风险。
3. For changes affecting data, permissions, agent execution, synchronization, or external services, request user approval before execution.  
   对影响数据、权限、Agent 执行、同步或外部服务的变更，执行前必须征求用户批准。
4. Make focused changes and preserve unrelated work.  
   只进行聚焦修改，并保留无关的现有工作。
5. Run relevant checks when the environment supports them; report exactly what ran and what did not.  
   环境支持时运行相关检查，并如实报告已运行和未运行的检查。
6. Summarize changed files, behavior, tests, limitations, and any follow-up decisions.  
   总结变更文件、行为、测试、限制及后续待决事项。

## Product invariants
## 产品不变量

- GNX owns canonical workspace records; agent conversation history remains with its provider unless explicitly imported.  
  GNX 拥有工作空间的权威数据记录；除非用户明确导入，否则 Agent 对话历史仍由各自 Provider 管理。
- The user can inspect and manually edit workspace data.  
  用户可以查看并手动编辑工作空间数据。
- Agents work through scoped APIs, not unrestricted filesystem or database access.  
  Agent 通过受限范围的 API 工作，不得拥有不受限制的文件系统或数据库访问权限。
- Important agent-proposed changes enter a review/approval state before becoming committed records.  
  Agent 提出的重要变更必须先进入审核/待批准状态，获批后才能成为正式记录。
- User edits must be reflected in the canonical state; agents must not rely on stale private copies.  
  用户的编辑必须反映到权威状态中；Agent 不得依赖过期的私有副本。
- Every mutation should carry provenance and a version for conflict detection.  
  每次数据变更都应携带来源信息和版本号，以支持冲突检测。

## Current project stage
## 当前项目阶段

This repository is a multi-platform monorepo. The HarmonyOS 7 application and its build configuration belong under `harmonyos7/`; the macOS application belongs under `mac/`. Shared backend services, API contracts, product specifications, and knowledge stay at the repository root unless a later confirmed architecture decision changes that boundary.  
本仓库采用多平台 monorepo。HarmonyOS 7 应用及其构建配置统一放在 `harmonyos7/`；macOS 应用放在 `mac/`。共享后端服务、API 契约、产品规范和知识库保留在仓库根目录，除非后续有明确确认的架构决策调整这一边界。
