# Joint Debugging and Escalation
# 联合调试与问题升级

## When to escalate / 何时升级

Escalate to a coordinator-led investigation (led by GPT or Gemini based on availability, with cross-review for high-risk issues) when any of the following applies.
出现以下任一情况时，升级为由协调者（GPT 或 Gemini 按可用额度主导，高风险问题安排交叉审查）负责的调查。

- GLM has made two unsuccessful attempts against the same root cause. / GLM 针对同一根因连续两次修复失败。
- The issue crosses platform, process, protocol, or data ownership boundaries. / 问题跨越平台、进程、协议或数据所有权边界。
- Official documentation is ambiguous, conflicting, or likely outdated. / 官方文档含糊、相互冲突或可能已经过时。
- A proposed fix risks data loss, permission escalation, security exposure, or sync corruption. / 修复方案可能造成数据丢失、权限扩大、安全暴露或同步损坏。
- The implementation contradicts an approved architecture or contract. / 实现与已批准架构或契约冲突。
- The same regression reappears after a purported fix. / 声称修复后相同回归问题再次出现。

## Mandatory stop condition / 强制停止条件

The implementation agent must stop the current approach as soon as it cannot make evidence-based progress, when the anti-loop threshold is reached, or when continuing could risk data, security, or architectural integrity. It must publish the current state to GitHub and request coordinator review (GPT and/or Gemini). It must not wait until the end of the feature or keep making speculative changes in private.
当实现 Agent 无法基于证据继续推进、达到防循环阈值，或继续操作可能危及数据、安全或架构完整性时，必须立即停止当前路线。必须将当前状态发布到 GitHub 并请求协调者（GPT 及/或 Gemini）审查。不得等到整个功能开发结束，也不得在私下继续进行猜测性修改。

## Investigation sequence / 调查顺序

1. **GLM freezes the current state.** Preserve the branch and record reproduction steps, logs, environment, attempted fixes, and exact failure.  
   **GLM 固定当前状态。** 保留分支并记录复现步骤、日志、环境、已尝试修复和准确失败表现。
2. **Primary coordinator root-cause review.** GPT or Gemini (per current quota allocation) inspects relevant repository code and docs, identifies assumptions, and proposes testable hypotheses.  
   **主导协调者根因审查。** 由 GPT 或 Gemini（按当前额度分配）检查相关仓库代码和文档，识别假设并提出可测试的推测。
3. **Cross-review when warranted.** For high-risk data, sync, or architectural issues, the peer coordinator (Gemini or GPT) investigates independently from the original evidence before reading the first conclusion when practical.  
   **必要时交叉审查。** 涉及高风险数据、同步或架构问题时，另一位平级协调者（Gemini 或 GPT）在条件允许时优先基于原始证据独立调查。
4. **Synthesize findings.** Publish agreements, disagreements, evidence strength, and one unified recommended next experiment or fix. Do not issue conflicting instructions to GLM.  
   **汇总调查结果。** 发布共识、分歧、证据强度，以及一份统一的推荐实验或修复方案。不得向 GLM 下发互斥指令。
5. **User decision if material.** Ask the user before changing scope, architecture, permissions, data handling, or external-service behavior.  
   **必要时由用户决策。** 变更范围、架构、权限、数据处理或外部服务行为前，必须询问用户。
6. **GLM executes one bounded experiment.** Change only what the selected hypothesis requires, then report exact results.  
   **GLM 执行单一、范围明确的实验。** 只修改验证选定假设所需的内容，并准确报告结果。
7. **Review and close the loop.** GPT and/or Gemini review the evidence and resulting changes. Update the Issue, tests, docs, and decision log where appropriate.  
   **审查并闭环。** GPT 及/或 Gemini 审查证据和最终修改。必要时更新 Issue、测试、文档和决策记录。

## Rules that prevent circular debate / 防止循环争论的规则

- Every hypothesis must have a falsifiable test. / 每个假设都必须配有可证伪的测试。
- Do not repeat a test without explaining what changed. / 未说明条件变化时，不得重复同一测试。
- Prefer the smallest experiment that separates competing explanations. / 优先选择能区分不同解释的最小实验。
- A model's confidence is not evidence. / 模型的信心不等于证据。
- If evidence is insufficient, state "Unable to determine" and request the missing artifact. / 证据不足时明确写出“无法判断”，并请求缺失材料。
- Stop when the next step requires user access, device interaction, credentials, or approval that the agents do not have. / 下一步需要 Agent 不具备的用户权限、设备操作、凭证或批准时，必须停止。

## Outcome / 调查结果

The final Issue update must state the confirmed root cause (or that it remains unknown), the selected fix, rejected alternatives and reasons, test evidence, remaining risks, and follow-up actions.
最终 Issue 更新必须说明已确认根因（或仍未知）、选定修复方案、被拒绝的替代方案及原因、测试证据、剩余风险和后续行动。
