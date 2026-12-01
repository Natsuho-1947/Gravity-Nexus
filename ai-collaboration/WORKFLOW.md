# Development Workflow
# 开发工作流程

## 1. Intake / 任务接收

Create or locate a GitHub Issue before starting non-trivial work. The Issue must state the problem or goal, scope, acceptance criteria, constraints, and known context. Use the templates in `templates/`.
开始非简单工作前，先创建或定位 GitHub Issue。Issue 必须说明问题或目标、范围、验收标准、约束和已知背景。使用 `templates/` 中的模板。

## 2. Triage and planning / 分诊与计划

GPT reviews the request against the current product brief, architecture, roadmap, and decision log. GPT proposes a bounded implementation plan and identifies risks, dependencies, and open questions. If the task changes architecture, data contracts, permissions, sync behavior, or security boundaries, request an independent Gemini review before implementation.
GPT 对照当前产品简介、系统架构、路线图和决策记录审查需求。GPT 提出范围明确的实施计划，并识别风险、依赖和待解决问题。若任务涉及架构、数据契约、权限、同步行为或安全边界变更，应在实现前请求 Gemini 独立审查。

## 3. Independent review / 独立审查

Gemini reads the Issue and linked repository documents, then analyzes the proposal independently before reading GPT's conclusion when practical. Gemini reports correctness risks, overlooked edge cases, alternative approaches, and evidence. Review is advisory; unresolved disagreements must remain visible.
Gemini 阅读 Issue 和关联仓库文档，并尽可能先独立分析提案，再查看 GPT 的结论。Gemini 报告正确性风险、遗漏边界情况、替代方案和证据。审查仅提供建议；未解决的分歧必须保留并公开记录。

## 4. Decision gate / 决策关口

GPT consolidates the proposal and review into one recommended plan. The user must explicitly approve material changes involving product scope, architecture, permissions, user data, synchronization semantics, external services, or release behavior. Record confirmed decisions in `docs/DECISIONS.md`; do not record unconfirmed proposals there.
GPT 将提案和审查结果整合为一份推荐计划。涉及产品范围、架构、权限、用户数据、同步语义、外部服务或发布行为的重大变更，必须由用户明确批准。确认后的决策写入 `docs/DECISIONS.md`；未确认提案不得写入其中。

## 5. Implementation / 实现

GLM implements the approved scope in a focused branch. Before editing, inspect relevant code, instructions, and tests. Keep changes small, preserve unrelated work, follow existing patterns, and add or update tests for behavior changes. If implementation reveals a false assumption or infeasible constraint, stop and report evidence instead of silently changing the design.
GLM 在独立分支中实现已批准的范围。修改前检查相关代码、指令和测试。保持修改聚焦，保留无关工作，遵循现有模式，并为行为变更新增或更新测试。如果实现发现假设错误或约束不可行，应停止并报告证据，不得静默改变设计。

## 6. Verification / 验证

Run the most relevant available checks: formatting, static analysis, unit tests, integration tests, build, and device tests where possible. Report exact commands and outcomes. Separate "not run", "failed", and "passed". Never claim device compatibility based only on source inspection.
执行当前环境可用且最相关的检查：格式化、静态分析、单元测试、集成测试、构建，以及条件允许时的真机测试。报告准确命令和结果。明确区分“未运行”“失败”和“通过”。不得仅凭源码检查宣称设备兼容。

## 7. Pull request and review / Pull Request 与审查

Open a PR linked to the Issue. The PR must include scope, design summary, changed paths, tests and results, risks, screenshots/logs where useful, and any follow-up work. GPT reviews scope and architectural consistency; Gemini independently reviews high-risk or complex changes; GLM addresses findings and updates the implementation report.
创建关联 Issue 的 PR。PR 必须包含修改范围、设计摘要、变更路径、测试及结果、风险、必要的截图或日志，以及后续工作。GPT 审查范围和架构一致性；高风险或复杂修改由 Gemini 独立审查；GLM 处理审查意见并更新实现报告。

## 8. Merge and close / 合并与关闭

The user or an explicitly authorized maintainer controls merge and release decisions. Do not merge merely because an AI review says "approve". Close the Issue only when acceptance criteria are met or the user explicitly decides otherwise.
合并和发布由用户或明确授权的维护者控制。不得仅因 AI 审查给出“Approve”就自动合并。只有满足验收标准，或用户明确作出其他决定时，才能关闭 Issue。

## Definition of done / 完成定义

A task is done only when:
任务只有满足以下条件才算完成：

- Acceptance criteria are met or deviations are explicitly accepted. / 满足验收标准，或偏差已明确获接受。
- Relevant checks are reported accurately. / 已准确报告相关检查结果。
- Documentation and contracts are updated where necessary. / 必要时已更新文档和契约。
- Known limitations and follow-up tasks are recorded. / 已记录已知限制和后续任务。
- Handoff information is sufficient for another contributor to continue. / 交接信息足以让其他协作者继续工作。
