# GNX × OpenClaw 接入与双人设跨设备架构规划

> **状态**：已确认方向，暂缓开工（先不改代码；待 PR #62 收尾后按分期推进）  
> **记录日期**：2026-12-25

---

## 1. 优先级与范围决策

- **当前唯一接入目标**：优先只接 **OpenClaw**，暂不接入其他第三方 raw LLM API（如通用 `openai_compat` 直连）。
- **自研 Harness（`gnx_agent`）**：继续延后，待云端订阅阶段再开放。
- **核心目标**：在 GNX 的 Agent 页面和在 QQ 里安排工作任务，体感与结果完全一致——**安排完打开 Fold S，任务就已经同步做好**。

---

## 2. 现有可复用底座

仓库已提前铺好大部分基础结构：

- **`backend/agent/config.js` & `backend/agent/providers.js`**：已注册 `mock` / `openclaw` 两种 Provider，支持通过 OpenAI 兼容的 `POST /v1/chat/completions` 进行 SSE 流式转发，且已包含 `openclaw.gatewayUrl`、`gatewayToken`、`agentId` 字段。
- **`backend/platform/routes.js`**：已挂载 `GET /agent/providers`、`GET /agent/config`、`POST /agent/config`（宿主 Token 鉴权）。
- **`apps/harmonyos7/entry/src/main/ets/net/AgentClient.ets`**：`RemoteTaskRecord` 已预留 `byAgent: boolean` 与 `origin: string` 字段，可直接标识 Agent 创建的任务/日程，并已打通 `/agent/tasks` 与 `/agent/tasks/ops`。
- **`apps/harmonyos7/entry/src/main/ets/pages/AgentPage.ets`**：已跑通会话列表、新建/切换与流式气泡展示（注：第 108 行重连已有会话时 `this.providerName = 'mock'` 为硬编码，后续需一并修复）。

---

## 3. 双人设与记忆隔离（OpenClaw 多 Agent 分工）

不混用单一聊天记忆，而是直接复用 OpenClaw 的多 Agent 机制做物理隔离：

| Agent ID | 定位 | 记忆 / 人设 | 渠道与权限 |
| --- | --- | --- | --- |
| `main` | 日常人设 | 保留日常对话、个人偏好与私人记忆 | 绑定 QQ 等日常渠道；涉及工作任务时转派给 `gnx-work` |
| `gnx-work` | **GNX 纯工作人设** | 独立 workspace、`SOUL.md`、`MEMORY.md`，仅存工作上下文 | GNX Agent 页直连；唯一持有 GNX 写入工具/MCP 权限的 Agent |

### 关键交互约定
- **在 GNX 里安排**：GNX Sync 直接请求 `agentId: "gnx-work"`，对话与记忆严格限定在纯工作人设内。
- **在 QQ 里安排**：`main` 识别到工作/任务/日程安排后，内部转派给 `gnx-work` 执行；`gnx-work` 写入 GNX Sync 后把执行结果回传 QQ。
- **结果落地与审批边界**：
  - 新建任务/日程可直接写入 `/agent/tasks` 并标记 `byAgent: true`（打开 Fold S 即可直接看到，且可识别来源）；
  - 读操作（搜笔记、查日程、查文件）默认放开；
  - 破坏性/覆盖性操作（删除、覆写现有重要记录等）遵循 `docs/AGENT_ECOSYSTEM.md` 与 `D-019`，走提案审批确认后再落库。

---

## 4. 跨设备双向通信与最小权限模型

设计上**不假设 OpenClaw 与 GNX Sync 部署在同一台设备**（不写死 `127.0.0.1`），双方统一通过 HTTP(S) + Bearer Token 双向通信：

```mermaid
flowchart LR
    QQ["QQ 渠道"] --> Main["OpenClaw: main (日常人设)"]
    Main -- "内部转派" --> Work["OpenClaw: gnx-work (纯工作人设)"]
    Fold["Fold S / GNX"] -- "只连 Sync" --> Sync["GNX Sync 后端"]
    Sync -- "① gatewayUrl + gatewayToken" --> Work
    Work -- "② syncUrl + scoped agentToken" --> Sync
```

### 4.1 两把独立钥匙（最小权限）
- **去程（Sync → OpenClaw）**：Sync 保存 `gatewayUrl` + `gatewayToken` + `agentId: "gnx-work"`，仅由宿主 Sync 代理访问，**Fold S 不直连 OpenClaw**，避免高权限 Gateway Token 下发到客户端。
- **回程（`gnx-work` → Sync）**：`gnx-work` 挂载的 GNX MCP Server / Skill 使用一把**独立受限的 `agentToken`**，仅允许读写任务/日程/笔记及只读查询文件库，禁止访问 `/agent/config`、工作区管理或批量删除接口。

### 4.2 离线兜底
- **Sync 暂时关机/离线**：`gnx-work` 侧 MCP/Skill 将写操作暂存本地 Outbox 重试队列，在 QQ 提示“已暂存，等 Sync 在线后自动同步到 Fold S”；恢复连通后自动补推。
- **OpenClaw 暂时离线**：Fold S 本地数据与 Sync 同步按 `D-019` 离线优先照常可用，仅 Agent 页面提示 Agent 节点离线。

### 4.3 跨渠道轻量入站契约与幂等约定（Issue #71 评审定案，2027-01-03）
- **职责边界**：个人版阶段 QQ Bot 渠道接入、日常闲聊与意图转派继续由 OpenClaw 承接，**GNX Sync 不自建 QQ Bot Adapter 或独立 Message Gateway**；GNX 仅暴露受限 `agentToken` 保护的轻量入站契约。
- **跨渠道共享策略**：字段预留 `sharePolicy: 'tasks_only' | 'isolated' | 'linked'`，**近期仅实现并生效 `tasks_only`**——只共享 `taskId`、`title`、`status`、进度、结构化结果摘要与用户明确授权的产物引用；默认**禁止**混入 QQ 原始聊天记录、未授权附件、日常闲聊与 OpenClaw `main` 记忆。
- **双层防重与原子落盘**：
  1. 入口层采用复合幂等键 **`(sourceChannel, botId, externalMessageId)`**，在 `workspaces/<wid>/agent_tasks.json` 内维护逻辑独立的 `ingressReceipts` 字典（`{ workspaceId, taskId, status, responseSnapshot, receivedAt, expiresAt }`，单文件 `tmp + rename` 原子写盘，按窗口/TTL 自动裁剪）；重复投递直接返回既有 `taskId` 与状态，绝不重复建任务。
  2. 业务写入层继续复用 `/agent/tasks/ops` 的 `opId` 幂等窗口与乐观锁 `baseRev`。
- **最小来源元数据（`sourceMeta`）红线**：
  - **必存**：`sourceChannel`、`botId`、`externalMessageId`、`chatType ('dm' | 'group')`、`delegatedBy`、`receivedAt`；
  - **严禁存**：QQ 原始正文/上下文、原始 Webhook payload、昵称/头像/群成员列表、平台 Token；核心业务实体（`Project` / `Schedule` / `Note`）仅保留 `origin` 与 `taskId`。

---

## 5. 网络连通三层路线

| 场景 | 方案 | 说明 |
| --- | --- | --- |
| **同一局域网（默认首选）** | 内网 IP / mDNS | 零额外依赖、上手最简单，不引入私有组网工具（不使用 Tailscale / ZeroTier / WireGuard）。 |
| **跨地区自部署（进阶）** | **HTTPS + Lucky 反代** | 直接复用现有 `lucky/` 能力。公网暴露必须开启 **HTTPS + 强 Token**，回连 Sync 强制使用受限 `agentToken`。 |
| **免折腾兜底（未来）** | **订阅服务器 + 订阅 Harness（`gnx_agent`）** | 面向不想自建网络/反代的用户，开箱即用。 |

---

## 6. 开工前待核对事项 & 分期实施计划

### 开工前核对
1. 确认目标 OpenClaw 配置已开启 `gateway.http.endpoints.chatCompletions.enabled = true`。
2. 核对目标 OpenClaw 版本的会话路由头：`backend/agent/providers.js` 当前发送 `x-openclaw-session`，需确认是否应切换或兼容 `x-openclaw-session-key` / `x-openclaw-agent-id`。
3. 确定 `gnx-work` 在 QQ 转派回来时的 GNX 提示形式（是否展示 `byAgent` 角标/轻通知）。

### 分期清单
- **Phase 1 — OpenClaw 基础聊天闭环**
  - Mac Sync 增加 OpenClaw 配置界面（`gatewayUrl` / `gatewayToken` / `agentId`）；
  - 修复 `AgentPage.ets` 重连会话时 `providerName = 'mock'` 硬编码；
  - 后端 `sessions` 持久化落盘（避免重启丢失）；
  - 补齐会话标题/重命名/删除、停止生成、复制回复与基础 Markdown 渲染。
- **Phase 2 — 跨通道干活（QQ ⇄ Fold S）**
  - 后端新增受限 `agentToken` 鉴权作用域；
  - 提供轻量 GNX MCP Server / Skill（供 `gnx-work` 调用任务/日程/笔记/文件接口，内置离线 Outbox 重试）；
  - 验证 OpenClaw `main → gnx-work` 转派链路与 Fold S `byAgent` 同步呈现。
- **Phase 3 — 审批与多模态联动**
  - 高危写操作提案与审批卡片 UI；
  - Agent 页支持 `@` 引用笔记、文件与录音附件；
  - 接通 `NoteAudioSection` 预留的会议录音转文字流程。
