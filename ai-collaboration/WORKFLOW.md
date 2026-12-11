# Development Workflow
# 开发工作流程

## 1. Intake / 任务接收

Create or locate a GitHub Issue before starting non-trivial work. The Issue must state the problem or goal, scope, acceptance criteria, constraints, and known context. Use the templates in `templates/`.
开始非简单工作前，先创建或定位 GitHub Issue。Issue 必须说明问题或目标、范围、验收标准、约束和已知背景。使用 `templates/` 中的模板。

## 2. Triage and planning / 分诊与计划

The active coordinator (GPT or Gemini based on available quota) reviews the request against the current product brief, architecture, roadmap, and decision log, proposes a bounded implementation plan, and identifies risks, dependencies, and open questions. If the task changes architecture, data contracts, permissions, sync behavior, or security boundaries, both GPT and Gemini should cross-review the proposal and the user must approve it before implementation.
当前负责的协调者（GPT 或 Gemini，按可用额度分配）对照当前产品简介、系统架构、路线图和决策记录审查需求，提出范围明确的实施计划，并识别风险、依赖和待解决问题。若任务涉及架构、数据契约、权限、同步行为或安全边界变更，应由 GPT 与 Gemini 交叉审查提案，且用户必须在实现前批准。

## 3. Cross-review & independent challenge / 交叉审查与独立质疑

For high-risk changes (core data models, migrations, deletion/recovery, sync protocols, conflict resolution, security/privacy, or cross-platform architecture) or when requested, the peer coordinator (Gemini or GPT) reads the Issue and linked repository documents independently before reading the first conclusion when practical, reporting correctness risks, overlooked edge cases, alternative approaches, and evidence. Routine low-risk tasks may proceed with single-coordinator planning and review so quota constraints do not block progress. Unresolved disagreements must remain visible and be resolved by technical evidence or user decision.
涉及高风险变更（核心数据模型、迁移、删除与恢复机制、同步协议、冲突解决、安全/隐私或跨端架构）或确有必要时，另一位平级协调者（Gemini 或 GPT）在条件允许时先独立阅读 Issue 与关联仓库文档再看对方结论，报告正确性风险、遗漏边界情况、替代方案和证据。常规低风险任务可由单方协调者完成规划与审查，避免受额度限制阻塞。未解决的分歧必须公开记录，并依据技术证据或用户决定处理。

## 4. Decision gate / 决策关口

GPT and Gemini consolidate the proposal and cross-review into one unified, conflict-free plan before handing it to GLM. The user must explicitly approve material changes involving product scope, architecture, permissions, user data, synchronization semantics, external services, or release behavior. Record confirmed decisions in `docs/DECISIONS.md`; do not record unconfirmed proposals there.
GPT 与 Gemini 在向 GLM 下发任务前，将提案和交叉审查整合为一份统一、无互斥指令的计划。涉及产品范围、架构、权限、用户数据、同步语义、外部服务或发布行为的重大变更，必须由用户明确批准。确认后的决策写入 `docs/DECISIONS.md`；未确认提案不得写入其中。

## 5. Implementation / 实现

GLM implements the approved scope in a focused branch. Before editing, inspect relevant code, instructions, and tests. Keep changes small, preserve unrelated work, follow existing patterns, and add or update tests for behavior changes. If implementation reveals a false assumption or infeasible constraint, stop and report evidence instead of silently changing the design.
GLM 在独立分支中实现已批准的范围。修改前检查相关代码、指令和测试。保持修改聚焦，保留无关工作，遵循现有模式，并为行为变更新增或更新测试。如果实现发现假设错误或约束不可行，应停止并报告证据，不得静默改变设计。

## 6. Verification / 验证

Run the most relevant available checks: formatting, static analysis, unit tests, integration tests, build, and device tests where possible. Report exact commands and outcomes. Separate "not run", "failed", and "passed". Never claim device compatibility based only on source inspection.
执行当前环境可用且最相关的检查：格式化、静态分析、单元测试、集成测试、构建，以及条件允许时的真机测试。报告准确命令和结果。明确区分“未运行”“失败”和“通过”。不得仅凭源码检查宣称设备兼容。

## 7. Pull request and review / Pull Request 与审查

GLM opens a focused PR linked to the Issue using its authorized repository access. The PR must include scope, design summary, changed paths, tests and results, risks, screenshots/logs where useful, and any follow-up work. GPT and/or Gemini review scope, correctness, and architectural consistency (prioritizing dual cross-review on high-risk changes). GLM addresses findings and updates the implementation report.
GLM 使用获授权的仓库权限创建聚焦 PR，并关联对应 Issue。PR 必须包含修改范围、设计摘要、变更路径、测试及结果、风险、必要的截图或日志，以及后续工作。GPT 及/或 Gemini 审查范围、正确性与架构一致性（高风险变更优先安排双重交叉审查）。GLM 处理审查意见并更新实现报告。

## 8. Merge and close / 合并与关闭

The user or an explicitly authorized maintainer controls merge and release decisions. GLM may create and update branches, commits, Issues, and PRs within the granted repository permissions, but must never approve or merge its own PR unless the user separately grants that authority for a specific task. Do not merge merely because an AI review says "approve". Close the Issue only when acceptance criteria are met or the user explicitly decides otherwise.
合并和发布由用户或明确授权的维护者控制。GLM 可以在授予的仓库权限范围内创建和更新分支、提交、Issues 和 PR，但除非用户针对某项具体任务另行授权，否则不得批准或合并自己的 PR。不得仅因 AI 审查给出“Approve”就自动合并。只有满足验收标准，或用户明确作出其他决定时，才能关闭 Issue。

## Definition of done / 完成定义

A task is done only when:
任务只有满足以下条件才算完成：

- Acceptance criteria are met or deviations are explicitly accepted. / 满足验收标准，或偏差已明确获接受。
- Relevant checks are reported accurately. / 已准确报告相关检查结果。
- Documentation and contracts are updated where necessary. / 必要时已更新文档和契约。
- Known limitations and follow-up tasks are recorded. / 已记录已知限制和后续任务。
- Handoff information is sufficient for another contributor to continue. / 交接信息足以让其他协作者继续工作。

## 9. Mandatory blocker escalation / 强制阻塞升级

When GLM cannot make reliable progress, encounters an unresolved technical issue, reaches the anti-loop threshold, or discovers that the approved plan is infeasible, it must stop the current approach. It must not continue speculative edits or silently switch to a materially different design. Create or update a GitHub Issue using `templates/BUG_REPORT.md`, preserve the working branch and a clean checkpoint, upload relevant code changes and redacted evidence, and explicitly request coordinator investigation (GPT and/or Gemini). Resume the disputed approach only after the findings and next experiment are recorded in GitHub.
当 GLM 无法可靠推进、遇到未解决的技术问题、达到防循环阈值，或发现已批准方案不可行时，必须停止当前路线。不得继续猜测性修改，也不得静默切换到实质不同的设计。使用 `templates/BUG_REPORT.md` 创建或更新 GitHub Issue，保留工作分支和干净检查点，上传相关代码修改及脱敏证据，并明确请求协调者（GPT 及/或 Gemini）调查。只有在调查结论和下一步实验写入 GitHub 后，才能恢复存在争议的路线。

Stopping does not mean discarding work. Commit or otherwise preserve the smallest reproducible state on a clearly named branch; never force-push over shared work or upload secrets, credentials, private user data, or unredacted logs.
停止不代表丢弃工作。应在名称清晰的分支上提交或以其他方式保留最小可复现状态；不得强制推送覆盖共享工作，也不得上传密钥、凭证、用户隐私数据或未经脱敏的日志。

## 10. Mandatory daily wrap-up / 强制每日收尾

At the end of every day in which development work was performed, GLM must complete the following before signing off:
每个实际开展开发工作的日期结束前，GLM 必须完成以下事项后才能结束工作：

1. Save all intended work to a named Git branch and push it to GitHub. If the work is incomplete, keep it as a draft/WIP PR or a clearly labelled checkpoint; do not merge unfinished work.  
   将所有计划保留的工作保存到命名明确的 Git 分支并推送至 GitHub。如果工作尚未完成，应保留为 Draft/WIP PR 或明确标记的检查点；不得合并未完成工作。
2. Update the relevant Issue/PR with completed work, current state, changed paths, test commands and results, known defects, blockers, and next steps.  
   更新相关 Issue/PR，说明已完成工作、当前状态、变更路径、测试命令与结果、已知缺陷、阻塞和下一步计划。
3. Complete `templates/DAILY_WRAPUP_REPORT.md` and commit it to the same branch or attach it to the relevant PR/Issue.  
   填写 `templates/DAILY_WRAPUP_REPORT.md`，并提交到同一分支，或附在相关 PR/Issue 中。
4. Explicitly request review from the active coordinator(s) (GPT and/or Gemini, matching current quota allocation and task risk). Link the exact commit/PR and list the questions each reviewer should answer.  
   明确请求当轮负责的协调者（GPT 及/或 Gemini，结合当前额度分工与任务风险）审查。必须链接准确的 commit/PR，并列出希望审查者回答的问题。
5. Do not treat silence or the absence of review comments as approval. Record pending reviews and carry them into the next work session.  
   不得将无人回复或没有审查评论视为批准。记录尚未完成的审查，并带入下一次工作时段。

If no code changed, still publish a short daily note when meaningful investigation, decisions, or blockers occurred. Do not create empty commits or meaningless reports merely to satisfy the routine.
如果当天没有代码变更，但发生了有价值的调查、决策或阻塞，仍应发布简短的每日记录。不得为了完成流程而创建空提交或无意义报告。

## 11. Review response and next-day restart / 审查响应与次日恢复

The assigned coordinator(s) (GPT and/or Gemini) must review the linked daily checkpoint and leave findings on the same PR or Issue. GLM must read all reviews that are actually requested and posted before continuing related work, address findings or explain disagreements with evidence, and update the report. At the next session, every contributor starts from the latest GitHub state—not from assumptions about prior chat context.
当轮负责的协调者（GPT 及/或 Gemini）必须审查每日检查点，并在同一个 PR 或 Issue 中留下发现。GLM 必须在继续相关工作前阅读所有实际请求且已发布的审查意见，处理发现，或以证据解释分歧，并更新报告。下一次工作开始时，所有协作者都必须以 GitHub 最新状态为准，不得依赖对先前聊天上下文的猜测。

## 12. Current review configuration / 当前审查配置

GPT and Gemini are peer co-coordinators and reviewers dynamically assigned by available quota and task risk. Routine changes may be reviewed by either coordinator; high-risk changes prioritize cross-review by both. Never claim that either coordinator reviewed work unless a review is actually recorded on GitHub.
GPT 与 Gemini 为平级协同协调者与审查者，按可用额度与任务风险动态分工。常规变更可由任一方审查；高风险变更优先安排双方交叉审查。除非 GitHub 上确实存在审查记录，否则不得声称任一方已审查工作。

The user is the final authority for merge and release. Coordinator review is not merge approval.
用户拥有最终合并和发布决定权。协调者审查不等于合并批准。

## 13. Protected main and file placement / 主分支保护与文件放置

All non-trivial work must be committed to a named feature/fix/docs branch and submitted through a focused PR. Never push directly to main or merge without explicit user authorization. The PR is the pending-review area; do not create a separate pending/incoming folder or copy files into one. Keep every file at its canonical repository path.
所有非简单工作必须提交到命名明确的 feature/fix/docs 分支，并通过聚焦的 PR 提交。绝不得直接推送 main，也不得未经用户明确授权合并。PR 就是待审查区；不得创建单独的 pending/incoming 文件夹，也不得将文件复制进去。每个文件都应保留在仓库权威路径。

Before creating or moving files, follow ai-collaboration/FILE_MANAGEMENT_POLICY.md. For main protection, review windows, review states, and merge gates, follow ai-collaboration/WEEKLY_REVIEW_POLICY.md.
创建或移动文件前，遵循 ai-collaboration/FILE_MANAGEMENT_POLICY.md。主分支保护、审查窗口、审查状态和合并关口遵循 ai-collaboration/WEEKLY_REVIEW_POLICY.md.
