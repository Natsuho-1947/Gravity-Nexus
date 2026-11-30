# Gugu (Gugu-web): What GNX Should and Should Not Learn / 咕咕项目对 GNX 的借鉴清单

> Source: `knowledge/GUGU_HARMONYOS_ANALYSIS.md` (2026-11-30 assessment, including the 2.0 `Ningxue/n2-node-webui` branch update).
> 来源：`knowledge/GUGU_HARMONYOS_ANALYSIS.md`（2026-11-30 评估报告，含 2.0 `Ningxue/n2-node-webui` 分支重大更新）。

**Premise.** GNX is client-authoritative: the HarmonyOS client owns the data, the backend stays a thin sync registry, agents (OpenClaw etc.) and file storage are third-party services. Gugu is the opposite shape: a heavy server-side agent platform. We therefore borrow **protocol, contract, and security patterns** — never the architecture.
**前提。** GNX 是客户端主导：鸿蒙端持有数据权威，后端保持薄同步注册表，Agent（OpenClaw 等）与文件存储均为第三方服务。咕咕形态相反：重服务端 Agent 平台。因此我们只借鉴**协议、契约与安全模式**——绝不照搬架构。

---

## 1. Adopt / 要学的（按路线图落点排序）

### 1.1 SSE Agent protocol design → Phase 3 agent integration
Event taxonomy with correlation ids: `run_id / round_id / tool_call_id / seq` for ordering and association; event types `token / tool_call_start / tool_call_result / interaction_required / error / done`.
带关联 ID 的事件分类学：`run_id / round_id / tool_call_id / seq` 用于排序关联；事件类型 `token / tool_call_start / tool_call_result / interaction_required / error / done`。

**The single most valuable pattern: generation tasks run independently of the HTTP connection** — after the client disconnects the task continues; on reconnect the client first receives a snapshot replay, then subscribes to subsequent events. Apply verbatim to OpenClaw long-running tasks: the client only manages snapshot + resume, never holds a mandatory long connection.
**最值钱的一条：生成任务独立于 HTTP 连接运行**——客户端断开后任务继续；重连时先补发快照，再订阅后续事件。接 OpenClaw 长任务时照搬：客户端只管快照+续流，不持有必须保持的长连接。

Also: keep the live-resource update stream (their `live-event-v1`) **separate** from the chat token stream. When GNX later adds multi-device realtime, registry-change notifications get their own channel instead of being mixed into the agent conversation stream.
另外：资源实时更新流（他们的 `live-event-v1`）与对话 token 流**分离**。GNX 未来做实时多端时，registry 变更通知独立成流，不混进 Agent 对话流。

### 1.2 `interaction_required` approval protocol → Phase 3 approval chain
Dangerous-operation confirmation is a dedicated event carrying options plus a **one-time short-lived token** that the client sends back with its choice (anti-replay). GNX's approval UI can be simpler, but the one-time token detail is worth keeping.
危险操作确认是独立事件，携带选项和**一次性短期 token**，客户端回传选择时附带（防重放）。GNX 的审批 UI 可以更简单，但"一次性 token"这个细节值得保留。

### 1.3 Contracts as code → D-021 ⑤ and `packages/api-contracts/`
Gugu 2.0 replaced generated OpenAPI JSON with explicit TS contract packages (`desktop-contracts`); the assessment notes TS contracts convert more naturally to an ArkTS interface layer. Turn GNX's task-sync v0.3 spec into real TS type packages plus contract tests; when integrating churning third-party APIs (OpenClaw), **freeze on a specific commit** and guard with contract tests against drift.
咕咕 2.0 用显式 TS 契约包（`desktop-contracts`）取代生成的 OpenAPI JSON；评估指出 TS 契约更适合转 ArkTS 接口层。把 GNX 的 task-sync v0.3 落成真正的 TS 类型包 + 契约测试；接入活跃变更的第三方 API（OpenClaw）时**冻结在特定提交**，用契约测试防漂移。

### 1.4 Secret storage → hard requirement for third-party agent API keys
Never store agent API keys or auth tokens in plaintext preferences/PersistentStorage. Use `@ohos.security.asset` (or HUKS-encrypted files). Device id and similar non-secrets may stay in PersistentStorage; keys may not.
Agent API Key 与鉴权 token 绝不明文存 preferences/PersistentStorage。用 `@ohos.security.asset`（或 HUKS 加密落盘）。deviceId 等非机密可留在 PersistentStorage，密钥不行。

### 1.5 Agent observability (LoopScope idea) → extend the activity timeline
Record agent tool-call traces, durations, and token costs into the audit timeline. `ActivityEvent.actor='agent'` is already reserved in the GNX audit schema — this is the GNX-shaped LoopScope.
把 Agent 工具调用轨迹、耗时、token 消耗记入审计时间线。GNX 审计 Schema 已预留 `ActivityEvent.actor='agent'`——这就是 GNX 版的 LoopScope。

### 1.6 One-time handshake code → future device authorization
For auth handoff between native shell and web (Gugu's case) or between GNX devices (a new Mac client joining the workspace), a one-time handshake code is cleaner than credential injection.
原生壳与 Web 之间（咕咕场景）或 GNX 设备之间（新 Mac 端加入工作区）的鉴权交接，一次性握手码比凭据注入干净。

---

## 2. Validates our direction / 印证方向

- **Host-injected storage (their PG/SQLite dual-track) ≈ GNX peer clients.** Under the task-sync protocol the HarmonyOS and macOS clients are already symmetric peers with data authority on the device; their "one core, host injects storage" design converges on the same idea from the server side.
  **宿主注入存储（他们的 PG/SQLite 双轨）≈ GNX 对等客户端。** 在 task-sync 协议下鸿蒙端与 macOS 端本就是对等端、数据权威在端上；他们"一套 Core、宿主注入存储"的设计从服务端方向收敛到了同一点。
- **Their roadmap explicitly plans mobile "view project progress and schedule anytime"** — independent validation of GNX's product positioning (personal workbench + agent on mobile).
  **他们的 roadmap 明确规划手机端"随时查看项目进展和日程安排"**——GNX 的产品定位（移动端个人工作台 + Agent）被独立验证。

---

## 3. Do NOT adopt / 不学的

- **Heavy backend (Agent Loop / RAG / sandbox server-side).** Contradicts client-authority. GNX's backend stays a thin registry; agents run as third-party services.
  **重后端（Agent Loop / RAG / 沙盒在服务端）。** 与客户端主导相反。GNX 后端保持薄注册表；Agent 以第三方服务形态运行。
- **Electron sidecar local backend.** No Node runtime on HarmonyOS, and offline is already solved by offline-first + Outbox — no local server process needed.
  **Electron sidecar 本地后端。** 鸿蒙无 Node 运行时；离线问题已被"离线优先 + Outbox"解决——不需要本地服务进程。
- **Hybrid Web shell.** GNX pages are structured data (projects/tasks/calendar/notes) with no Gugu-style heavy web interactions (infinite canvas, Mermaid, Office preview). Stay fully native; only consider a single-point `Web` component if file preview ever needs it.
  **混合 Web 壳。** GNX 页面全是结构化数据（项目/任务/日历/笔记），没有咕咕那种重 Web 交互页（无限画布、Mermaid、Office 预览）。保持全原生；仅当文件预览确有需要时单点考虑 `Web` 组件。

---

## 4. Action mapping / 落点一览

| Item | GNX touchpoint | When |
|---|---|---|
| 1.1 SSE protocol (snapshot+resume, id correlation, stream separation) | OpenClawProvider / Agent 对话协议 | Phase 3 |
| 1.2 `interaction_required` + one-time token | Agent 审批链路 | Phase 3 |
| 1.3 TS contract packages + freeze/test practice | `packages/api-contracts/` 落地 | D-021 ⑤ 顺手做 |
| 1.4 `@ohos.security.asset` for keys | OpenClaw API Key 存储 | Phase 2 接真 Provider 时 |
| 1.5 Agent traces into audit timeline | `actor='agent'` 事件扩展 | Phase 3 |
| 1.6 Handshake code | 设备授权（Mac 端加入） | 需要时 |

Status: **Confirmed** by user (2026-11-30): record adopt/avoid list for future development; work resumes 2026-12-01 with D-021 ⑤.
状态：用户已确认（2026-11-30）：记录借鉴与规避清单供后续开发；2026-12-01 从 D-021 ⑤ 开工。
