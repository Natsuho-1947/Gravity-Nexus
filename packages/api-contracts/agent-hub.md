# Agent Hub API — Sessions, Messages, SSE
# Agent Hub API — 会话、消息、SSE

Contract version: **1.0** (deployed since backend v0.2.0-phase2).
契约版本：**1.0**（自后端 v0.2.0-phase2 起部署）。

All endpoints require Bearer auth (see [README.md](README.md)). All responses are JSON unless marked as SSE.
所有接口需 Bearer 鉴权（见 [README.md](README.md)）。除标注 SSE 外，响应均为 JSON。

## Model / 模型

- **Session / 会话**: `{ sessionId, title, provider, createdAt }`. Owned by the hub; in-memory in the prototype.
  由 Hub 持有；原型阶段存内存。
- **Message / 消息**: `{ id, role: "user" | "assistant", content, status: "complete" | "streaming" | "failed", createdAt }`.
- **Provider adapter / Provider 适配器**: produces SSE events only; never touches transport, session storage, or delivery. Registered:
  - `mock`: zero-dependency built-in stub (active by default when no OpenClaw gateway is configured).
  - `openclaw`: self-hosted OpenClaw gateway (`gatewayUrl` / `GNX_OPENCLAW_URL`, `gatewayToken` / `GNX_OPENCLAW_TOKEN`, `agentId`), always free (`entitlements.openClaw`), currently the sole active AI Agent integration path.
  - Note: Built-in `gnx_agent` (GNX Harness) is intentionally deferred until core cloud/sync features finish; requesting `gnx_agent` returns `501 HARNESS_NOT_READY`.
  只产出 SSE 事件，不接触传输、会话存储与分发。当前仅开放：`mock`（无外部模型兜底）、`openclaw`（自托管 OpenClaw 网关）；自研 Harness（`gnx_agent`）留待基础云端能力完成后补齐。

## Endpoints / 接口

### `GET /agent/providers` — provider availability / 查询已注册 Agent 引擎

Response `200`:
```json
{
  "defaultProvider": "mock",
  "harnessReady": false,
  "providers": [
    {
      "id": "mock",
      "capabilities": ["chat", "streaming"],
      "configured": true,
      "allowedByPlan": true
    },
    {
      "id": "openclaw",
      "capabilities": ["chat", "streaming", "memory", "self_hosted", "harness"],
      "configured": false,
      "allowedByPlan": true
    }
  ]
}
```

### `GET /agent/config` & `POST /agent/config` — host OpenClaw configuration / 宿主 OpenClaw 配置

Requires `host_token` (`403 HOST_ADMIN_ONLY` for non-host `signed_license` tokens). Secret `openclaw.gatewayToken` is stored locally (`agent_config.json`, `0600`) and always redacted in responses (`hasToken` boolean). `POST` accepts partial updates for `defaultProvider`, `openclaw`, and optional `keepExistingSecrets: true`.

### `POST /agent/sessions` — create session / 创建会话

Request: `{}` (optional `title: string`, `provider?: "mock" | "openclaw"`). Requesting `gnx_agent` returns `501 HARNESS_NOT_READY`; unknown provider returns `400 INVALID_PROVIDER`. Precondition checks on `POST /agent/sessions/:id/messages` may return `503 AGENT_NOT_CONFIGURED`. 响应 `201`:
```json
{ "sessionId": "sess_xxx", "provider": "mock", "createdAt": "2026-11-28T09:00:00.000Z" }
```

### `GET /agent/sessions` — list sessions / 会话列表

Response `200`:
```json
{ "sessions": [ { "sessionId", "title", "provider", "createdAt", "messageCount", "taskState" } ] }
```
`taskState`: `idle | queued | running | succeeded | failed`. Ordered by creation (oldest first); clients sort for display.
按创建顺序返回（旧在前）；展示排序由客户端负责。

### `GET /agent/sessions/{id}/messages` — history / 消息历史

Response `200`: `{ "messages": [ … ] }`. Errors: `404 SESSION_NOT_FOUND`.

### `POST /agent/sessions/{id}/messages` — send message / 发送消息

Request: `{ "content": "text" }`. Response `202` (accepted; the reply streams on the SSE channel / 已受理；回复经 SSE 流下发):
```json
{ "userMessageId": "msg_xxx", "assistantMessageId": "msg_yyy", "taskState": "queued" }
```
Errors:
- `400 INVALID_MESSAGE` — `content` missing/empty / 缺失或为空
- `404 SESSION_NOT_FOUND`
- `409 TASK_IN_PROGRESS` — one in-flight message per session; prevents duplicate side effects from blind retries / 每会话同时只处理一条消息，防止盲目重试造成重复副作用

### `GET /agent/sessions/{id}/events` — SSE stream / SSE 事件流

`Content-Type: text/event-stream`. Keep-alive comment ping every 15s; client retry hint `retry: 2000`. One open stream per session: second concurrent stream gets `409 STREAM_ALREADY_OPEN`.
每 15 秒心跳注释；客户端重连提示 `retry: 2000`。每会话仅允许一条打开的流：并发第二条返回 `409 STREAM_ALREADY_OPEN`。

Event payloads (`data:` lines) / 事件负载：
```json
{ "type": "task.update", "taskState": "queued | running | succeeded | failed" }
{ "type": "message.delta", "text": "…" }
{ "type": "message.completed", "messageId": "msg_yyy" }
{ "type": "message.failed", "messageId": "msg_yyy" }
{ "type": "error", "code": "PROVIDER_ERROR | PROVIDER_TIMEOUT", "message": "…" }
```

## Failure & delivery semantics / 失败与分发语义

1. Provider timeout (20s) or throw → hub emits `error` + `task.update{failed}` + `message.failed`, and releases the busy flag exactly once. Retrying is safe: the failed attempt left no unrecorded side effects.
   Provider 超时（20 秒）或抛错 → Hub 依次发出 `error`、`task.update{failed}`、`message.failed`，且只释放一次忙标记。重试安全：失败的尝试不会留下未记录的副作用。
2. Events emitted while no stream is connected are queued and flushed on the next connect — a reconnecting client does not miss deltas.
   无流连接期间的事件先排队，下次连接后补发——重连的客户端不会丢失增量。
3. Chat content never leaves the session boundary (DECISIONS D-020): it is not synced to task registries, exports, or cross-channel OpenClaw conversations.
   聊天内容不越出会话边界（DECISIONS D-020）：不同步到任务登记表、导出物或 OpenClaw 跨通道会话。
