# Agent Ecosystem and Approval Model
# Agent 生态与审批模型

## 1. Orchestration model / 协作编排模型

The user selects one primary Agent as the coordinator. The coordinator interprets requests, creates plans, proposes specialist delegation, tracks progress, checks outputs, handles failures, and reports a consolidated result.  
用户选择一个主 Agent 作为协调者。主 Agent 负责理解请求、制定计划、提出专业 Agent 委派建议、跟踪进度、检查输出、处理失败，并向用户汇总结果。

**Approval mode is mandatory:** before the coordinator invokes another agent to perform a task, it must ask the user and receive explicit permission. The coordinator cannot treat silence, prior unrelated approval, or an agent's own recommendation as consent.  
**必须采用审批模式：** 主 Agent 在调用其他 Agent 执行任务前，必须先询问用户并获得明确许可。不得将用户沉默、此前无关事项的批准，或其他 Agent 自身的建议视为授权。

## 2. Candidate agents / 候选 Agent

| Agent | Intended role / 预期角色 | Status / 状态 |
|---|---|---|
| OpenClaw | Personal assistant, memory, scheduling, automation / 个人助理、记忆、日程与自动化 | First integration candidate / 首个接入候选 |
| DeepSeek Harness (DSH) | Alternative agent/runtime integration / 备用 Agent 与运行时集成 | Planned adapter / 计划中的适配器 |
| Codex | Software engineering, repository changes, tests / 软件工程、仓库修改与测试 | Planned adapter / 计划中的适配器 |
| Xiaoyi Work | HarmonyOS-side office/document/work assistance / HarmonyOS 侧的办公、文档与工作辅助 | Capability/API verification required / 需要验证能力与 API |

No provider should be assumed to support every capability. Each adapter must publish a capability manifest and report unsupported operations honestly.  
不得假设任何 Provider 都支持全部能力。每个适配器都必须提供能力清单，并如实报告不支持的操作。

## 3. Coordinator responsibilities / 主协调 Agent 的职责

- Understand user intent and preserve relevant conversation context.  
  理解用户意图并保留相关对话上下文。
- Convert requests into structured plans and task proposals.  
  将用户请求转化为结构化计划和任务提案。
- Explain which agent is proposed, why, and what data it will receive.  
  说明拟调用哪个 Agent、调用原因，以及将向其提供哪些数据。
- Request approval before delegation.  
  委派任务前请求用户批准。
- Pass only the minimum context and permissions needed.  
  只传递完成任务所需的最少上下文和权限。
- Track queued/running/succeeded/failed/cancelled states.  
  跟踪排队中、运行中、成功、失败和已取消等状态。
- Handle timeouts and retries without duplicate side effects.  
  处理超时和重试，同时避免重复产生副作用。
- Validate returned artifacts and reconcile them with GNX state.  
  验证返回的产物，并与 GNX 当前状态进行协调。
- Present results, uncertainties, and required user decisions.  
  向用户展示结果、不确定因素和仍需用户决定的事项。

## 4. Adapter contract (conceptual) / 适配器接口（概念设计）

A provider adapter should normalize:  
Provider 适配器应统一处理以下能力：

- Provider identity and capabilities  
  Provider 身份与能力
- Session creation and lookup  
  会话创建与查询
- Message submission  
  消息提交
- Streaming message/event updates  
  消息和事件的流式更新
- Attachment references  
  附件引用
- Task status and result artifacts  
  任务状态与结果产物
- Cancellation and timeout behavior  
  取消操作与超时行为
- Error classification and retry hints  
  错误分类与重试建议

The adapter must preserve provider-specific IDs and metadata without leaking provider internals into core domain models.  
适配器必须保留 Provider 特有的 ID 和元数据，但不得让 Provider 内部实现细节泄漏到 GNX 核心领域模型中。

## 5. Approval lifecycle / 审批生命周期

```text
User request
   ↓
Coordinator plan
   ↓
Delegation proposal (agent, purpose, context, requested permissions)
   ↓
User approval ── no → cancelled / revise proposal
   │ yes
   ▼
Execute through adapter
   ↓
Validate result
   ↓
Present result and proposed workspace mutations
   ↓
User approval for consequential mutations
   ↓
Commit to canonical GNX data
```

The flow above distinguishes approval to delegate from approval to change workspace data.  
上述流程明确区分了“批准委派任务”和“批准修改工作空间数据”。

Approval to delegate is not automatically approval to modify calendar records, overwrite files, send messages, or publish content. Those actions may require separate approval depending on their impact and the user's configured policy.  
批准委派任务，并不自动代表批准修改日历记录、覆盖文件、发送消息或发布内容。根据操作影响和用户设置的策略，这些行为可能需要单独审批。

## 6. Idempotency and duplicate prevention / 幂等性与重复操作防护

Every delegated task and side-effecting operation should have a stable operation ID/idempotency key. Retries must query or resume the existing operation where possible rather than create duplicates. Provider timeouts must be treated as an unknown outcome until reconciled.  
每个委派任务和会产生副作用的操作都应拥有稳定的 Operation ID/幂等键。重试时应尽可能查询或恢复已有操作，而不是重新创建任务。Provider 超时后的结果在完成核对前必须视为未知，不能直接假定操作失败。

## 7. Xiaoyi Work integration caution / 小艺 Work 集成注意事项

A user-visible ability to hand work between Huawei devices does not prove that third-party applications can remotely create arbitrary Xiaoyi Work tasks or invoke its execution engine. Verify official APIs, permissions, A2A/Agent capabilities, and supported deployment paths before implementation. Until then, treat file/task handoff as an exploratory integration, not a guaranteed remote-control feature.  
用户能够在华为设备之间流转工作，并不代表第三方应用就能远程创建任意小艺 Work 任务，或直接调用其执行引擎。实施前必须验证官方 API、权限、A2A/Agent 能力和受支持的部署方式。在完成验证之前，应将文件/任务交接视为探索性集成，而不是已确定可用的远程控制功能。

## 8. Data ownership / 数据所有权

GNX owns calendar events, tasks, file metadata, approvals, and audit records. Provider-owned chat histories remain with their providers unless the user explicitly imports them. Agent switching must not orphan GNX workspace records.  
GNX 负责管理日历事件、任务、文件元数据、审批和审计记录。除非用户明确导入，否则由 Provider 管理的聊天历史仍归各自 Provider 管理。切换 Agent 不得导致 GNX 工作空间记录丢失或失去关联。

## 9. Hybrid Hub + Outbound Device Runner / 中枢统一会话与端侧出站 Runner（远期规划）

> **Status / 状态**：2026-12-29 brainstorm recorded; deferred until after the personal-edition OpenClaw baseline ([OPENCLAW_INTEGRATION_PLAN.md](OPENCLAW_INTEGRATION_PLAN.md)).  
> 2026-12-29 头脑风暴留档；暂缓实施，个人版仍优先跑稳 OpenClaw 基线。

To support multiple local Agent CLIs (OpenClaw, Codex, DeepSeek Harness, Antigravity, and future custom/subscription harnesses) across HarmonyOS tablets, personal Mac/Windows PCs, and multi-tenant enterprise/subscription Sync servers without hosting user credentials on the server, GNX targets a **hybrid split**:  
为了在鸿蒙平板、个人 Mac/Windows 电脑、以及企业/订阅版多租户 Sync 服务器之间同时接入多种本地 Agent（OpenClaw、Codex、DeepSeek Harness、Antigravity 及未来自研/订阅 Harness），且**不在服务器端托管用户的第三方登录态**，GNX 采用**混合拆分架构**：

```mermaid
flowchart LR
    subgraph Devices["User Execution Devices / 用户执行端（自带登录态）"]
        PC["Mac / Windows + Outbound Runner\n(OpenClaw / Codex / DSH / Antigravity)"]
    end
    subgraph Hub["Sync Hub / 同步中枢（私有 / 企业 / 订阅）"]
        Bus["Shared Session Log + Task Queue\n(+ optional subscription gnx_agent)"]
    end
    subgraph Light["Light Clients / 轻客户端（不装 CLI）"]
        Fold["HarmonyOS Tablet / Fold S"]
    end

    Fold -- "Send / @agent" --> Bus
    PC -- "Outbound SSE/WS claim & report" --> Bus
    Bus -. "Shared transcript context" .-> Fold
```

- **Execution stays on user devices / 执行留在用户自己的设备**：Users install only the Agent CLIs they want (Codex, DSH, Antigravity, local OpenClaw) on their own Mac or Windows machines, keeping logins, quotas, and local repo access strictly local.  
  用户只需在自己的 Mac / Windows 上安装所需 CLI，登录态、额度与本地仓库权限全部留在端侧，企业/订阅服务器无需替用户托管账号或承担高配算力。
- **Light clients stay capable / 轻端无负担调用**：HarmonyOS clients (such as Fold S) do not need to run Agent CLIs locally; as long as the user's Mac/Windows Runner is online, the tablet can invoke those Agents through the Sync hub.  
  鸿蒙平板等轻端无需安装 CLI；只要用户自己的 Mac/Windows 执行端在线，就能经由 Sync 中枢远程调用并接收流式输出。
- **Sync Hub owns shared transcripts / 中枢统一存共享会话**：All Runners post normalized turns (`{ sessionId, agentId, role, content, artifacts, status }`) to the Sync hub's unified session store. Cross-agent visibility ("letting agents read each other's history") works by having the hub inject the selected transcript/summary into the next target Agent's context, without requiring native coupling between third-party tools.  
  所有 Runner 将回复标准化回传至中枢统一会话表；跨 Agent “互相看记录”由中枢按需打包上下文/摘要喂给目标 Agent 实现，无需强耦合各家内部存储。
- **Outbound connection for NAT friendliness / 主动出站长连接**：Runners connect outward (SSE/WebSocket) to the Sync hub to claim jobs and stream results back, avoiding inbound port forwarding behind home or corporate NATs. `GNX Sync.app` (and the future Windows companion) acts as the natural Runner host.  
  Runner 主动向外连接 Sync 领单与回传，无需在家庭或企业内网开端口映射；`GNX Sync.app`（及未来 Windows 端）即为天然的 Runner 宿主。
- **Offline graceful queuing / 离线优雅排队**：If the target device Runner is offline, tasks remain marked `offline` / `queued` in the hub and resume automatically on reconnect, reusing idempotency keys from Section 6.  
  目标执行端离线时，任务在中枢保持 `offline` / `queued` 状态，上线后自动续跑，并沿用第 6 节的幂等键机制防止重复执行。
