# Communication Protocol
# 沟通协议

## GitHub is the only shared channel / GitHub 是唯一共享沟通渠道

All collaboration between GPT, Gemini, and GLM must be written to this repository. Do not assume another model can see your chat, tool history, hidden context, or local notes. If another role needs information, link or quote the relevant repository artifact.
GPT、Gemini 与 GLM 之间的所有协作都必须写入本仓库。不得假设其他模型能看到你的聊天记录、工具历史、隐藏上下文或本地笔记。若其他角色需要某项信息，应链接或引用对应的仓库记录。

Use the following locations:
使用以下位置：

- **GitHub Issues:** tasks, bugs, blockers, questions, and work requests. / **GitHub Issues：** 任务、Bug、阻塞、问题和工作请求。
- **Issue comments:** progress updates, clarifying questions, handoffs, and discussion. / **Issue 评论：** 进度更新、澄清问题、交接和讨论。
- **Pull Requests:** code changes, implementation summaries, and review requests. / **Pull Requests：** 代码修改、实现总结和审查请求。
- **PR review comments:** precise code-level findings and requested changes. / **PR 审查评论：** 精确到代码位置的审查发现和修改要求。
- **`ai-collaboration/`:** stable role definitions, process rules, and reusable templates. / **`ai-collaboration/`：** 稳定的角色定义、流程规则和可复用模板。
- **`docs/DECISIONS.md`:** user-confirmed project decisions only. / **`docs/DECISIONS.md`：** 仅记录用户确认的项目决策。
- **`knowledge/`:** supporting research and durable technical findings, not the active task queue. / **`knowledge/`：** 补充研究与长期有效的技术发现，不作为活动任务队列。

## Required message format / 必需消息格式

Every substantial collaboration entry must begin with:
每条重要协作记录必须以以下信息开头：

- **Role:** GPT / Gemini / GLM 5.3 / Human. / **角色：** GPT / Gemini / GLM 5.3 / 人类。
- **Type:** Proposal / Review / Implementation / Blocker / Handoff / Decision Request. / **类型：** 提案 / 审查 / 实现 / 阻塞 / 交接 / 决策请求。
- **Status:** Draft / Proposed / Needs Review / Blocked / Verified / Accepted. / **状态：** 草稿 / 待提案 / 待审查 / 已阻塞 / 已验证 / 已接受。
- **Related:** Issue, PR, commit, file, or test references. / **关联项：** Issue、PR、commit、文件或测试引用。

State what is known, what is inferred, what remains unknown, and what action is needed. Avoid vague statements such as "it should work" or "probably fixed".
说明已知事实、推断内容、仍未知事项以及需要采取的行动。避免使用“应该可以”“大概修好了”等模糊表述。

## Handoff rule / 交接规则

A handoff is complete only when the receiving role can continue using repository information alone. Include the current state, exact files/paths, commands already run, outputs, remaining risks, and the next requested action.
只有接收方能够仅凭仓库信息继续工作，交接才算完成。交接内容必须包含当前状态、准确文件路径、已执行命令、执行结果、剩余风险和下一步请求。

## No private-channel dependency / 不依赖私有渠道

Private model chats may be used to think, but they are not project records. Do not refer to "what GPT told me elsewhere" or "Gemini already knows". Copy the actionable conclusion into GitHub first.
模型私有聊天可以用于思考，但不能作为项目记录。不得使用“GPT 在别处告诉我”或“Gemini 已经知道”等表述。必须先把可执行结论写入 GitHub。

## Conflict handling / 冲突处理

When two roles disagree, neither should silently overwrite the other's position. Record both arguments, evidence (code, data flow, architecture, or minimal reproduction), trade-offs, and the unresolved question in the same Issue or PR. GPT and Gemini work through technical disagreements on evidence; the user decides material product or architecture questions.
当两个角色意见不一致时，任何一方都不得静默覆盖另一方的观点。应在同一个 Issue 或 PR 中记录双方论据、证据（代码、数据流、架构或最小复现）、权衡和未解决问题。GPT 与 Gemini 基于证据讨论技术分歧；涉及重要产品或架构的问题由用户决定。

## Daily checkpoint and review request / 每日检查点与审查请求

The implementation role must publish a GitHub checkpoint at the end of every development day and explicitly request review from the assigned coordinator(s) (GPT and/or Gemini) on the linked Issue or PR. A review request must identify the commit/PR, summarize the changes, disclose test status and known limitations, and ask concrete questions. The assigned reviewer(s) must leave findings in that same GitHub discussion so the implementation role can pick them up next session.
实现角色必须在每个开发日结束时发布 GitHub 检查点，并在关联 Issue 或 PR 中明确请求当轮负责的协调者（GPT 及/或 Gemini）审查。审查请求必须指出 commit/PR、总结修改、披露测试状态和已知限制，并提出具体问题。负责审查的协调者必须在同一 GitHub 讨论中留下审查意见，供实现角色下一次工作时处理。

A request is not a completed review. Record a reviewer as Pending until that reviewer posts findings or explicitly states that the submitted scope was reviewed. If a task is handled by one coordinator due to quota allocation, mark the other as Delegated rather than Reviewed. Silence is never approval.
发出请求不代表审查已经完成。在审查者发布审查发现或明确说明已审查所提交范围之前，其状态必须保持 Pending。若因额度分工仅由一方协调审查，另一方应标为 Delegated 而非 Reviewed。沉默绝不代表批准。

## Security / 安全

Never post secrets, access tokens, private keys, passwords, personal data, or unredacted sensitive logs. Redact credentials and use placeholders. Do not grant one agent access to another agent's credentials.
不得发布密钥、访问令牌、私钥、密码、个人数据或未经脱敏的敏感日志。必须脱敏凭证并使用占位符。不得让某个 Agent 获取另一个 Agent 的凭证。

## Current reviewer availability / 当前审查者可用状态

GPT and Gemini are peer co-coordinators and reviewers with dynamic task allocation based on quota and context capacity; high-risk changes prioritize cross-review by both. Never report a review as completed without an actual GitHub review/comment record.
GPT 与 Gemini 为平级协同协调者与审查者，根据可用额度与上下文容量动态分配审查任务；高风险变更优先安排双方交叉审查。没有实际 GitHub 审查/评论记录时，不得报告审查已完成。

Use `ai-collaboration/WEEKLY_REVIEW_POLICY.md` for the current review matrix and merge gate. Use `ai-collaboration/FILE_MANAGEMENT_POLICY.md` for repository paths and upload handling.
当前审查矩阵和合并关口见 `ai-collaboration/WEEKLY_REVIEW_POLICY.md`。仓库路径和上传文件处理规则见 `ai-collaboration/FILE_MANAGEMENT_POLICY.md`。
