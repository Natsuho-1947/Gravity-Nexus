# Protected Main and Weekly Integration Policy
# 主分支保护与每周集成规范

This policy defines how work moves from development branches into main. Main must remain a stable, reviewable project baseline while implementation continues independently.
本规范定义开发分支如何进入 main。main 必须始终保持为稳定、可审查的项目基线，同时允许各项开发独立推进。

## 1. Branch roles / 分支职责

- main is the protected integration baseline and contains only changes that passed required review and were explicitly approved for merge by the user.
  main 是受保护的集成基线，只包含通过必要审查并经用户明确批准合并的变更。
- Feature, fix, and documentation branches contain unmerged work. Use names such as feature/<scope>, fix/<scope>, and docs/<scope>.
  Feature、fix 和文档分支存放尚未合并的工作。使用 feature/<scope>、fix/<scope> 和 docs/<scope> 等清晰命名。
- Pull Requests are the pending-review queue. Keep files at their real intended paths; do not copy them into a separate pending folder.
  Pull Request 是待审查队列。文件保留在真实目标路径，不得复制到单独的待合并目录。

## 2. Main protection / 主分支保护

No contributor or AI agent may push directly to main, force-push it, delete it, or merge its own PR without explicit user authorization.
任何协作者或 AI Agent 均不得直接推送到 main、强制推送、删除主分支，或在没有用户明确授权时自行合并 PR。

All changes enter main through a PR. The user is the final merge authority. AI review approval informs the user's decision but never replaces it.
所有变更必须通过 PR 进入 main。用户拥有最终合并权。AI 审查通过只是用户决策的参考，不能代替用户批准。

## 3. Current review team / 当前审查团队

The active team consists of GPT + Gemini (peer co-coordinators and reviewers) + GLM 5.3 + the user:
当前有效协作团队为 GPT + Gemini（平级协同协调者与审查者）+ GLM 5.3 + 用户：

- GPT and Gemini share architecture coordination, planning, and review duties dynamically based on available quota and task complexity, with no fixed master/subordinate hierarchy (see `docs/AI_COLLABORATION_HANDOFF.md`).
  GPT 与 Gemini 根据双方可用额度与任务复杂度动态分担架构协调、规划与审查职责，不设固定主从关系（见 `docs/AI_COLLABORATION_HANDOFF.md`）。
- GLM 5.3 implements approved tasks, reports exact verification results, and responds to findings. GLM must not approve its own work.
  GLM 5.3 实现已批准任务，报告准确验证结果并处理审查意见。GLM 不得批准自己的工作。
- The user reviews the outcome and explicitly decides whether to merge.
  用户检查结果，并明确决定是否合并。

Never claim either coordinator reviewed a change without an actual review record on GitHub. High-risk changes prioritize cross-review by both GPT and Gemini; routine low-risk changes may be reviewed by whichever coordinator has available quota so progress is not blocked unnecessarily.
除非 GitHub 上存在实际审查记录，否则不得声称任一协调者已审查某项变更。高风险变更优先安排 GPT 与 Gemini 交叉审查；常规低风险变更可由当前额度充足的协调者独立完成审查，避免无谓阻塞。

## 4. Risk-based review / 按风险分级审查

- Routine documentation, formatting, UI tweaks, and isolated low-risk fixes: reviewed by either GPT or Gemini (depending on quota/context availability).
  常规文档、格式整理、普通 UI 调整和独立低风险修复：由 GPT 或 Gemini 中额度充足的一方完成审查即可。
- User-visible feature changes: GPT or Gemini review (cross-review when needed) and explicit user merge approval required.
  影响用户可见行为的功能变更：需经 GPT 或 Gemini 审查（必要时交叉审查）及用户明确合并批准。
- Core data models, migrations, deletion/recovery, synchronization protocols, conflict resolution, security/privacy, or cross-platform architecture: prioritize dual cross-review by GPT and Gemini, plus mandatory explicit user approval. Pause implementation for unresolved design questions.
  涉及核心数据模型、迁移、删除与恢复机制、同步协议、冲突解决、安全与隐私或跨端架构：优先安排 GPT 与 Gemini 双重交叉审查，并必须取得用户明确批准。设计问题未解决前暂停实现。

## 5. Weekly review window / 每周审查窗口

Maintain a weekly review window on a day selected by the user. It is a coordination checkpoint, not a requirement to batch unrelated work into one large PR.
每周在用户选定的日期进行一次审查。它是协同检查点，不意味着把无关工作打包成一个大型 PR。

Before the window, contributors must:
审查窗口前，协作者必须：

1. Push intended work to named branches. / 将计划保留的工作推送到命名分支。
2. Open/update one focused PR per logical task and link its Issue. / 每项逻辑任务创建/更新一个聚焦 PR，并关联 Issue。
3. Update implementation and daily/weekly reports. / 更新实现报告及每日/每周报告。
4. State exact build/test/device verification results and known limitations. / 说明准确的构建、测试、设备验证结果和已知限制。
5. Mark incomplete work Draft/WIP; never present unfinished work as merge-ready. / 未完成工作标记为 Draft/WIP，不得伪装成可合并状态。

## 6. Review states and merge gate / 审查状态与合并关口

Track each role separately:
每个角色的审查状态必须分别记录：

| Reviewer | State |
|---|---|
| GPT | Pending / Reviewed / Changes requested / Delegated to Gemini |
| Gemini | Pending / Reviewed / Changes requested / Delegated to GPT |
| User | Pending / Approved to merge / Rejected |

| 审查者 | 状态 |
|---|---|
| GPT | 待审查 / 已审查 / 要求修改 / 已分工给 Gemini |
| Gemini | 待审查 / 已审查 / 要求修改 / 已分工给 GPT |
| 用户 | 待决定 / 批准合并 / 拒绝 |

A PR is merge-ready only after required checks have run, the required coordinator review (GPT, Gemini, or cross-review for high-risk PRs) is completed, blocking findings are resolved or explicitly accepted by the user, and the user has approved the merge. Silence is not approval.
只有在必要检查已运行、所需协调者审查（GPT、Gemini，或高风险 PR 的双重交叉审查）已完成、阻塞性问题已解决或经用户明确接受，并且用户批准合并后，PR 才可合并。沉默不代表批准。

Merge focused PRs individually. A PR that misses the weekly window remains open for the next window; do not force a weekly mega-merge.
逐个合并聚焦 PR。错过本周窗口的 PR 保持打开并进入下一轮；不得强行进行每周大型批量合并。

## 7. After merge / 合并后

After merge, update linked Issues and relevant specifications, record user-confirmed durable decisions in docs/DECISIONS.md, and base the next development branch on the latest main.
合并后更新关联 Issue 和相关规范，将用户确认的长期决策记录到 docs/DECISIONS.md，并确保下一条开发分支基于最新 main。

Do not delete a branch until its PR is merged or explicitly abandoned and the user no longer needs it for traceability.
PR 合并或明确放弃且用户不再需要该分支追溯之前，不得删除分支。
