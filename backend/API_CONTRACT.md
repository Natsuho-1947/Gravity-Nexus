# GNX Workspace API Contract (Prototype v0.2)
# GNX Workspace API 契约（原型 v0.2）

> **Superseded / 已被取代**: canonical contracts now live in [`packages/api-contracts/`](../packages/api-contracts/) (workspace-api, agent-hub, task-sync v0.3). This file remains as the reference for the currently deployed v0.2.x prototype behavior and will be retired once v0.3 lands.
> **权威契约已迁移**至 [`packages/api-contracts/`](../packages/api-contracts/)（workspace-api、agent-hub、task-sync v0.3）。本文件仅作为当前已部署 v0.2.x 原型行为的参考，v0.3 落地后退役。

Status: **Working assumption** — this contract covers the Phase 1 prototype only. It will be superseded by the full workspace API design.
状态：**Working assumption（工作假设）**——本契约仅覆盖 Phase 1 原型，后续将被完整的工作空间 API 设计取代。

## Conventions / 通用约定

- Base URL is a client configuration value. Prototype default: `http://127.0.0.1:8765`. Never hardcode it.
  Base URL 属于客户端配置项。原型默认值：`http://127.0.0.1:8765`，不得硬编码。
- All responses are JSON with `Content-Type: application/json`.
  所有响应均为 JSON，`Content-Type: application/json`。
- Authenticated endpoints require `Authorization: Bearer <token>`. The prototype token is a placeholder, not a real credential. Real device pairing comes later.
  需鉴权的接口要求 `Authorization: Bearer <token>`。原型 token 仅为占位符，不是真实凭证。正式的设备配对机制后续实现。
- Errors use a uniform envelope: `{ "error": { "code": "<UPPER_SNAKE>", "message": "<human readable>" } }`.
  错误统一封装为：`{ "error": { "code": "<大写蛇形>", "message": "<可读信息>" } }`。
- Every data response carries `version` (API contract version) and `serverTime` (ISO 8601 UTC). Mutations will additionally carry provenance and record versions in later phases.
  每个数据响应都携带 `version`（API 契约版本）与 `serverTime`（ISO 8601 UTC）。后续阶段的数据变更还将携带来源与记录版本号。

## Endpoints / 接口

### `GET /health` — unauthenticated liveness probe / 无需鉴权的存活探测

Response `200`:
```json
{ "status": "ok" }
```

### `GET /workspace/status` — workspace summary / 工作空间概要

Requires Bearer auth. Requires Bearer 鉴权。

Response `200`:
```json
{
  "workspaceName": "Gravity Nexus",
  "version": "0.1.0-phase1",
  "phase": "phase1-prototype",
  "serverTime": "2026-11-28T08:00:00.000Z"
}
```

Errors: `401 UNAUTHORIZED` (bad/missing token), `404 NOT_FOUND` (unknown path), `405 METHOD_NOT_ALLOWED`.
错误：`401 UNAUTHORIZED`（token 缺失或错误）、`404 NOT_FOUND`（未知路径）、`405 METHOD_NOT_ALLOWED`。

## Client display requirements / 客户端展示要求

The Phase 1 Home page shows: connection state (connecting / online / offline), `workspaceName`, `phase`, and `serverTime`. Tapping the status card retries the request.
Phase 1 首页展示：连接状态（connecting / online / offline）、`workspaceName`、`phase` 与 `serverTime`。点击状态卡片可重试请求。

---

## Phase 2 — Agent Hub (Prototype v0.2) / Agent Hub（原型 v0.2）

### Model / 模型

- **Session**: a conversation owned by the hub. `sessionId`, `provider`, `createdAt`, in-memory.
  **会话**：由 Hub 持有的对话。含 `sessionId`、`provider`、`createdAt`，内存存储。
- **Message**: `id`, `role` (`user` | `assistant`), `content`, `status` (`complete` | `streaming` | `failed`), `createdAt`.
  **消息**：含 `id`、`role`、`content`、`status`、`createdAt`。
- **Provider adapter**: produces SSE events only; never touches transport, sessions storage or delivery. Registered: `mock` (active) and `openclaw` (stub until backend reaches Mac mini).
  **Provider 适配器**：只产出 SSE 事件，不接触传输、会话存储与分发。已注册：`mock`（当前启用）与 `openclaw`（占位，待后端迁移 Mac mini 后接入）。

### Endpoints / 接口

All require Bearer auth. 以下接口均需 Bearer 鉴权。

#### `POST /agent/sessions` — create session / 创建会话

Request: `{}` (optional `title`).
Response `201`:
```json
{ "sessionId": "sess_xxx", "provider": "mock", "createdAt": "2026-11-28T09:00:00.000Z" }
```

#### `GET /agent/sessions` — list sessions / 会话列表

Response `200`: `{ "sessions": [ { "sessionId", "provider", "createdAt", "messageCount", "taskState" } ] }`

#### `GET /agent/sessions/{id}/messages` — message history / 消息历史

Response `200`: `{ "messages": [ { "id", "role", "content", "status", "createdAt" } ] }`
Errors: `404 SESSION_NOT_FOUND`.

#### `POST /agent/sessions/{id}/messages` — send message / 发送消息

Request: `{ "content": "text" }`.
Response `202` (accepted; the reply streams on the SSE channel):
```json
{ "userMessageId": "msg_xxx", "assistantMessageId": "msg_yyy", "taskState": "queued" }
```
Errors: `400 INVALID_MESSAGE`, `404 SESSION_NOT_FOUND`, `409 TASK_IN_PROGRESS` (one in-flight message per session — prevents duplicate side effects from blind retries / 每会话同时只处理一条消息，防止盲目重试造成重复副作用).

#### `GET /agent/sessions/{id}/events` — SSE event stream / SSE 事件流

`Content-Type: text/event-stream`, keep-alive ping every 15s, client retry hint 2s. One open stream per session (`409 STREAM_ALREADY_OPEN`).
事件流类型为 `text/event-stream`，每 15 秒心跳，客户端重连提示 2 秒。每会话仅允许一条打开的流（`409 STREAM_ALREADY_OPEN`）。

Event payloads (`data:` lines) / 事件负载：
```json
{ "type": "task.update", "taskState": "queued | running | succeeded | failed" }
{ "type": "message.delta", "text": "…" }
{ "type": "message.completed", "messageId": "msg_yyy" }
{ "type": "message.failed", "messageId": "msg_yyy" }
{ "type": "error", "code": "PROVIDER_ERROR | PROVIDER_TIMEOUT", "message": "…" }
```

### Failure semantics / 失败语义

- Provider timeout (20s) or throw → hub emits `error` + `task.update{failed}` + `message.failed`, releases the busy flag exactly once. The client may retry by sending a new message; the old attempt produced no unrecorded side effects.
  Provider 超时（20 秒）或抛错时，Hub 依次发出 `error`、`task.update{failed}`、`message.failed`，且只释放一次忙标记。客户端可重新发消息重试；旧尝试不会留下未记录的副作用。
- Events emitted while no SSE stream is connected are queued and flushed on the next connect, so a reconnecting client does not miss deltas.
  无流连接期间产生的事件会先排队，待下次连接建立后补发，重连的客户端不会丢失增量。

---

## v0.2.2 — Agent task registry / Agent 任务登记

Status: **Working assumption** — the client pushes its full task/project list so the agent knows the user's plan. The GNX client remains the canonical owner of this data (DECISIONS D-019); the registry is a backend mirror for agent context, file-persisted since v0.2.2 so it survives server restarts.
状态：**工作假设**——客户端全量推送自己的任务/项目清单，让 Agent 感知用户的工作安排。数据权威归 GNX 客户端（DECISIONS D-019）；本登记表是供 Agent 保持上下文的后端镜像，自 v0.2.2 起落盘持久化，服务重启不丢。

Semantics / 语义：

- **Full replacement, last-write-wins.** Every `POST` replaces the entire registry; there is no per-item update. The client fires this on every local save (fire-and-forget; silent failure does not block local writes).
  **全量替换，后写覆盖。** 每次 `POST` 整体替换登记表，无单条更新。客户端每次本地保存都会触发（fire-and-forget，同步失败静默、不阻塞本地写入）。
- **File-persisted mirror.** The registry is persisted to `backend/data/tasks.json` (atomic write via temp file + rename) and restored on server start. It is a mirror, not the source of truth — the client stays canonical (D-019).
  **落盘镜像。** 登记表持久化到 `backend/data/tasks.json`（临时文件 + rename 原子写），服务启动时恢复。它是镜像而非权威数据源——权威在客户端（D-019）。
- Task objects are the client's Project model serialized as-is: `id`, `name`, `desc`, `color`, `startDate`, `endDate`, `byAgent`, `cc` (string[]), `ccSent` (string[]), `hidden`, `done`, `doneAt` (Issue #4 completion state). The server does not validate or transform fields — it is a registry, not a source of truth. For the revision-aware `/agent/tasks/ops` protocol and the `done`/`doneAt` field-evolution compatibility rule (payloads lacking both fields preserve the stored completion state), see the canonical contract `packages/api-contracts/task-sync.md` §2/§4.
  任务对象即客户端 Project 模型原样序列化：`id`、`name`、`desc`、`color`、`startDate`、`endDate`、`byAgent`、`cc`（string[]）、`ccSent`（string[]）、`hidden`、`done`、`doneAt`（Issue #4 完成状态）。服务端不校验、不转换字段——它是登记表，不是权威数据源。版本感知的 `/agent/tasks/ops` 协议及 `done`/`doneAt` 字段演进兼容规则（载荷同时缺失两字段时保留既有完成态）见权威契约 `packages/api-contracts/task-sync.md` 第 2/4 节。

### `POST /agent/tasks` — full-sync tasks / 全量同步任务

Requires Bearer auth. 需 Bearer 鉴权。

Request (body limit 64KB / 请求体上限 64KB):
```json
{ "tasks": [ { "id": "p-1", "name": "...", "desc": "", "color": "#B8860B",
  "startDate": "2026-11-24", "endDate": "2026-12-05", "byAgent": true,
  "cc": ["王总"], "ccSent": ["王总"], "hidden": false } ] }
```

Response `200`:
```json
{ "ok": true, "count": 3, "syncedAt": "2026-11-28T09:30:00.000Z" }
```

Errors: `401 UNAUTHORIZED`, `405 METHOD_NOT_ALLOWED`, `413 BODY_TOO_LARGE` (body exceeds 64KB; malformed JSON is tolerated and results in an empty registry / JSON 解析失败按空清单处理).
错误：`401 UNAUTHORIZED`、`405 METHOD_NOT_ALLOWED`、`413 BODY_TOO_LARGE`（超 64KB；JSON 解析失败按空清单处理）。

**Deprecated (task-sync v0.3, §6 of the canonical contract)** — kept only for undiscovered v0.2-era clients during the transition; the HarmonyOS client writes exclusively via `POST /agent/tasks/ops`. Completion-state protection (Issue #4): a task whose payload carries neither `done` nor `doneAt` keeps the stored completion state of the previous record with the same `id`, so an old client full-syncing cannot wipe `done: true`. Known limitation: full replacement forces `deleted: false` on every record (v0.2 had no tombstones), so legacy full-syncs must not run against a v0.3 registry containing tombstones.
**已废弃（task-sync v0.3，权威契约第 6 节）**——仅为过渡期可能存在的 v0.2 旧客户端保留；鸿蒙客户端上行只走 `POST /agent/tasks/ops`。完成态保护（Issue #4）：载荷同时不含 `done` 与 `doneAt` 的任务保留同 `id` 既有记录的完成态，旧客户端全量同步不会清掉 `done: true`。已知限制：全量替换对每条记录强制 `deleted: false`（v0.2 无墓碑），旧客户端不得对含墓碑的 v0.3 登记表做全量同步。

### `GET /agent/tasks` — read the synced registry / 读取已同步的登记表

Requires Bearer auth. 需 Bearer 鉴权。

Response `200`:
```json
{ "tasks": [ … ], "syncedAt": "2026-11-28T09:30:00.000Z" }
```

`syncedAt` is `null` if nothing has ever been synced (the persisted file also carries it across restarts).
`syncedAt` 若从未同步过则为 `null`（落盘文件会带着它跨重启保留）。

## Phase 4 Slice 1 — Storage Node prototype (`/files`) / Storage Node 原型（`/files`）

Mounted from `backend/storage/` (deliberately decoupled from the task registry so it can later move to a standalone Storage Node). All endpoints require `Authorization: Bearer <token>` and use the shared error envelope `{ "error": { "code", "message" } }`.
由 `backend/storage/` 挂载（与任务登记表刻意解耦，后续可整体拆成独立 Storage Node）。全部接口需 `Authorization: Bearer <token>`，错误统一 `{ "error": { "code", "message" } }`。

Layout / 存储布局：`<dataDir>/files/<id>.bin`（临时文件 + atomic rename）与 `<dataDir>/files-index.json`。默认上限 16MB（`GNX_STORAGE_MAX_BYTES` 可覆盖）。

### `GET /files` — list metadata / 文件元数据列表

`200 { "files": [ { "id", "name", "size", "mimeType", "sha256", "rev", "createdAt", "updatedAt" } ] }`（按 `updatedAt` 倒序）。

### `POST /files` — upload a new file / 新建文件

Headers: `Content-Type`（MIME）、`X-File-Name`（展示名）、`X-File-Sha256`（可选，客户端算好的 SHA-256，必须与服务端一致）。
非 ASCII 文件名推荐同时发送 `X-File-Name-Encoding: uri`，此时 `X-File-Name` 为 `encodeURIComponent` 结果，服务端解码后落库；解码失败返回 `400 INVALID_NAME`。不带该头时按原样使用（兼容直接 `curl`）。
Body: raw bytes. 原始字节。
- `201` 返回元数据；`413 BODY_TOO_LARGE` 超限；`400 HASH_MISMATCH` 哈希不一致（不落盘）；`400 INVALID_NAME`。

### `PUT /files/:id/content` — update content / 更新内容

Headers: `X-Base-Rev`（必填，等于当前 `rev`）、`X-File-Sha256`（可选）、`X-File-Name` / `Content-Type`（可选，缺省保留原值）。
- `200` 返回新元数据（`rev + 1`）；`409 REV_CONFLICT` 版本不匹配；`404 NOT_FOUND`；`413 BODY_TOO_LARGE`；`400 HASH_MISMATCH`。

### `GET /files/:id/content` — download raw bytes / 下载原始字节

`200` raw bytes；响应头 `Content-Length`、`X-File-Sha256`、`X-File-Rev`、`X-File-Id`。`404 NOT_FOUND`。

### `DELETE /files/:id` — delete file + metadata / 删除文件与元数据

`200 { "ok": true, "id": "..." }`；`404 NOT_FOUND`。

**Path safety / 路径安全**：`id` 必须匹配 `^[A-Za-z0-9_-]{1,64}$`，`..`、`/` 等非法 id（含 URL 编码后解码出的结果）一律 `400 INVALID_ID`；落盘路径只使用服务端生成的 id。

## Phase 4 Slice 2 — Chunked upload, resume, versions / 分块上传、断点续传与版本

### 分块上传会话 / Chunked upload sessions（`<STORAGE_DIR>/uploads/<uploadId>/`，重启可恢复）

- `POST /files/uploads`（JSON）：`{ name, mimeType, totalSize, chunkSize, expectedSha256?, fileId?, baseRev? }`
  → `201 { uploadId, chunkSize, totalChunks, uploadedIndices: [] }`；`totalSize` 上限由 `GNX_STORAGE_CHUNK_MAX_BYTES`（默认 64MB）控制，`chunkSize` ≤ 8MB；`fileId + baseRev` 表示更新已有文件（`baseRev` 的最终校验发生在 complete）。
- `GET /files/uploads/:uploadId` → `{ uploadId, chunkSize, totalChunks, uploadedIndices, totalSize }`（断点续传查询）。
- `PUT /files/uploads/:uploadId/chunks/:index`（raw bytes；可选 `X-Chunk-Sha256`）→ `200 { uploadedIndices }`；重复上传同一分片幂等；分片长度/索引/哈希不合法分别返回 `400 INVALID_CHUNK` / `400 HASH_MISMATCH` / `413 BODY_TOO_LARGE`。
- `POST /files/uploads/:uploadId/complete` → 校验齐备（否则 `400 INCOMPLETE_UPLOAD`）→ 流式拼装 + 全量 SHA-256 校验（不符 `400 HASH_MISMATCH`，不污染正式文件）→ `baseRev` 冲突 `409 REV_CONFLICT` → 原子落库并清理会话目录；成功 `201` 返回文件元数据。
- `DELETE /files/uploads/:uploadId` → `200 { ok: true }` 取消并清理未完成会话。

### 版本历史 / Version history

- 更新（`PUT /files/:id/content` 或分块 complete 且 rev 递增）时，旧字节归档到 `<STORAGE_DIR>/versions/<id>/v<rev>.bin`，索引保留最近 **10** 个版本。
- `GET /files/:id/versions` → `{ versions: [ { rev, size, sha256, updatedAt } ] }`（新→旧）。
- `GET /files/:id/versions/:rev/content` → 原始字节 + `Content-Length` / `X-File-Sha256` / `X-File-Rev` / `X-File-Id`。
- `DELETE /files/:id` 同时清理该文件的全部历史版本目录。
