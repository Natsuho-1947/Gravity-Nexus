# GNX Multi-Agent Development Workflow
# GNX 多智能体协同开发工作流

This directory defines the repository-based collaboration protocol for GPT, Gemini, GLM 5.3, and future AI contributors. GitHub is the shared source of truth: agents coordinate through committed documents, Issues, Pull Requests, and review comments—not through private chat histories.
本目录定义 GPT、Gemini、GLM 5.3 及未来 AI 协作者的仓库协作规范。GitHub 是唯一共享事实来源：各 Agent 通过已提交文档、Issues、Pull Requests 和审查评论协作，而不依赖彼此的私有聊天记录。

## Start here / 从这里开始

Every AI joining GNX must read these documents in order:
每个新加入 GNX 的 AI 都必须按顺序阅读以下文档：

1. [Communication protocol](COMMUNICATION_PROTOCOL.md) — where and how to communicate. / 沟通协议——在哪里沟通、如何沟通。
2. [Workflow](WORKFLOW.md) — task lifecycle and handoffs. / 工作流程——任务生命周期与交接方式。
3. [Role: GPT](roles/GPT.md) — co-coordinator for architecture, planning, and review. / GPT 职责——平级协同协调：架构、规划与审查。
4. [Role: Gemini](roles/GEMINI.md) — co-coordinator for architecture, independent review, and research. / Gemini 职责——平级协同协调：架构、独立审查与调研。
5. [Role: GLM](roles/GLM.md) — implementation and verification. / GLM 职责——开发实现与验证。
6. [Joint debugging](JOINT_DEBUGGING.md) — escalation when work is stuck. / 联合攻坚——开发受阻时的升级机制。
7. [Templates](templates/) — required report formats. / 模板——标准报告格式。
8. [Daily wrap-up report](templates/DAILY_WRAPUP_REPORT.md) — mandatory end-of-day handoff and review request. / 每日收尾报告——强制每日交接与审查请求。
9. [File management policy](FILE_MANAGEMENT_POLICY.md) — canonical file paths and upload rules. / 文件管理规范——权威文件路径与上传规则。
10. [Weekly review policy](WEEKLY_REVIEW_POLICY.md) — protected main, current reviewer availability, and merge gates. / 每周审查规范——主分支保护、当前审查者状态与合并关口。

## Directory map / 目录结构

```text
ai-collaboration/
├── README.md
├── COMMUNICATION_PROTOCOL.md
├── WORKFLOW.md
├── JOINT_DEBUGGING.md
├── FILE_MANAGEMENT_POLICY.md
├── WEEKLY_REVIEW_POLICY.md
├── roles/
│   ├── GPT.md
│   ├── GEMINI.md
│   └── GLM.md
└── templates/
    ├── BUG_REPORT.md
    ├── TECHNICAL_PROPOSAL.md
    ├── REVIEW_REPORT.md
    └── IMPLEMENTATION_REPORT.md
```

## Non-negotiable principles / 不可违反的原则

- The user is the product owner and final authority. AI roles are advisory or execution roles delegated by the user.  
  用户是产品所有者和最终决策者。AI 角色仅承担用户授予的顾问或执行职责。
- GPT and Gemini serve as peer co-coordinators for architecture, planning, and review with no fixed hierarchy; GLM implements approved work. No model is infallible.  
  GPT 与 Gemini 作为平级协同协调者共同负责架构、规划与审查，不设固定主从关系；GLM 负责实现已批准的工作。任何模型都不是绝对正确的。
- GitHub records are the shared memory. If a decision, task, blocker, or handoff is not recorded, other agents must treat it as unknown.  
  GitHub 记录是共享记忆。未记录在 GitHub 中的决策、任务、阻塞或交接，其他 Agent 必须视为未知。
- Do not treat a proposal, review, or AI-generated plan as user approval.  
  不得将提案、审查意见或 AI 生成的计划视为用户批准。
- Keep changes focused. Do not overwrite another contributor's work or rewrite unrelated files.  
  修改必须聚焦。不得覆盖其他协作者的工作，也不得重写无关文件。
- Technical claims require evidence. Distinguish verified facts, assumptions, hypotheses, and unknowns.  
  技术结论必须有依据。明确区分已验证事实、假设、推测和未知事项。

## Authority and decision model / 权限与决策模型

The user has final authority over product scope, priorities, permissions, data handling, releases, and material architecture changes. GPT may publish a recommended technical direction, but must label it as a recommendation until the user confirms it. Gemini provides an independent review, not a competing command chain. GLM may reject an implementation path when repository evidence, toolchain constraints, or tests show it is infeasible; it must document the evidence and propose alternatives.
用户对产品范围、优先级、权限、数据处理、发布和重大架构变更拥有最终决定权。GPT 可以提出推荐技术路线，但在用户确认前必须标记为建议。Gemini 提供独立审查，不构成另一条指挥链。若仓库证据、工具链限制或测试证明某实现路线不可行，GLM 可以拒绝该路线，但必须记录证据并提出替代方案。

Only user-confirmed decisions belong in `docs/DECISIONS.md`. Until then, record proposals and review outcomes under the relevant Issue or Pull Request, clearly marked **Proposed / 待确认**.
只有用户确认的决策才能进入 `docs/DECISIONS.md`。在确认之前，应将提案和审查结果记录在对应 Issue 或 Pull Request 中，并明确标记为 **Proposed / 待确认**。

## Current operating roles / 当前角色

| Role | Primary responsibility | Must not |
|---|---|---|
| GPT | Peer co-coordinator for architecture, planning, synthesis, decision records, and review | Claim user approval, merge PRs, override without evidence, or invent test results |
| Gemini | Peer co-coordinator for architecture, planning, independent review, and research | Claim user approval, merge PRs, override without evidence, or invent test results |
| GLM 5.3 | Code implementation, debugging, tests, implementation reports | Expand scope or alter approved architecture without review |

| 角色 | 主要职责 | 不得执行 |
|---|---|---|
| GPT | 平级协同协调：架构协调、计划制定、意见汇总、决策记录与审查 | 冒充用户批准、擅自合并 PR、无依据推翻他人结论或编造测试结果 |
| Gemini | 平级协同协调：架构协调、计划制定、独立审查与技术调研 | 冒充用户批准、擅自合并 PR、无依据推翻他人结论或编造测试结果 |
| GLM 5.3 | 代码实现、调试、测试、实现报告 | 未经审查扩大范围或改变已批准架构 |

## Bilingual documentation / 双语文档

New workflow documentation must follow the repository rule: English first, immediately followed by the corresponding Chinese translation. Keep both semantically aligned.
新增工作流文档必须遵守仓库规范：英文在前，紧接对应中文翻译。两种语言必须保持语义一致。


## Current operating phase / 当前运行阶段

The active team is GPT + Gemini (peer co-coordinators, dynamically allocated by quota and task risk) + GLM 5.3 + the user. Routine tasks may be coordinated and reviewed by whichever coordinator has capacity; high-risk changes prioritize dual cross-review by both GPT and Gemini. See `docs/AI_COLLABORATION_HANDOFF.md`.
当前团队为 GPT + Gemini（平级协同协调者，按可用额度与任务风险动态分工）+ GLM 5.3 + 用户。常规任务可由当前额度充足的一方独立协调与审查；高风险变更优先安排 GPT 与 Gemini 双重交叉审查。详见 `docs/AI_COLLABORATION_HANDOFF.md`。
