# API Contracts
# API 契约

Canonical API definitions, request/response schemas, error envelopes, and compatibility rules for all GNX platforms (HarmonyOS, macOS) and the backend. The prototype prose in `backend/API_CONTRACT.md` remains the reference for the **currently deployed** v0.2.x behavior; the documents here are the canonical contracts that supersede it as they are implemented and validated.

权威 API 定义、请求/响应 Schema、错误封装与兼容性规则，供 GNX 全平台（HarmonyOS、macOS）与后端共同使用。`backend/API_CONTRACT.md` 中的原型文档仍是**当前已部署** v0.2.x 行为的参考；此处的契约文档在实现并验证后取代它。

## Documents / 文档索引

| Document / 文档 | Scope / 范围 | Status / 状态 |
|---|---|---|
| [workspace-api.md](workspace-api.md) | Transport conventions, auth, error envelope, health & workspace status / 传输约定、鉴权、错误封装、健康与工作空间状态 | v1 — deployed / 已部署 |
| [agent-hub.md](agent-hub.md) | Sessions, messages, SSE event stream / 会话、消息、SSE 事件流 | v1 — deployed / 已部署 |
| [task-sync.md](task-sync.md) | Revision-aware task synchronization, idempotency, conflict detection / 版本感知任务同步、幂等、冲突检测 | v0.3 — design + in implementation / 设计定稿、实施中 |

## Conventions / 通用约定

- **Transport**: HTTP/1.1+, JSON bodies (`Content-Type: application/json`), UTF-8. SSE (`text/event-stream`) for streaming.
  **传输**：HTTP/1.1+，JSON 报文（`Content-Type: application/json`），UTF-8 编码。流式场景用 SSE（`text/event-stream`）。
- **Base URL**: client configuration value, never hardcoded. Prototype default `http://127.0.0.1:8765`.
  **Base URL**：客户端配置项，禁止硬编码。原型默认 `http://127.0.0.1:8765`。
- **Auth**: `Authorization: Bearer <token>` on every endpoint except `GET /health`. The prototype token is a placeholder; real device pairing comes later.
  **鉴权**：除 `GET /health` 外所有接口要求 `Authorization: Bearer <token>`。原型 token 为占位符，正式设备配对后续实现。
- **Error envelope** (uniform on all non-2xx responses):
  **错误封装**（所有非 2xx 响应统一）：
  ```json
  { "error": { "code": "<UPPER_SNAKE>", "message": "<human readable>" } }
  ```
- **Timestamps**: ISO 8601 UTC. **Identifiers**: opaque strings, treat as case-sensitive, never parse structure out of them.
  **时间戳**：ISO 8601 UTC。**标识符**：不透明字符串，大小写敏感，不得解析其内部结构。
- **Tolerant reader**: consumers MUST ignore unknown fields and unknown event types. Producers MUST NOT change the meaning of existing fields.
  **宽容读取**：消费方必须忽略未知字段与未知事件类型。生产方不得改变既有字段语义。

## Compatibility rules / 兼容性规则

1. Additive changes (new optional fields, new endpoints, new event types) do not bump the contract major version.
   新增可选字段、新增接口、新增事件类型属增量变更，不升契约主版本。
2. Removing or renaming fields, changing types, or changing semantics is a breaking change: bump the major version and keep a migration note in the affected document.
   删除/改名字段、改类型、改语义均属破坏性变更：升主版本，并在受影响文档中留迁移说明。
3. Deprecated endpoints are marked in the contract and kept for at least one minor cycle before removal.
   被废弃的接口在契约中标注，至少保留一个小版本周期后再移除。
4. Each platform maps canonical JSON shapes to its native types; canonical semantics (provenance, revision, audit fields) must be preserved across serialization (see `docs/MONOREPO_STRUCTURE.md` §4).
   各平台将权威 JSON 结构映射为本地类型；序列化过程必须保留权威语义（来源、版本、审计字段）（见 `docs/MONOREPO_STRUCTURE.md` 第 4 节）。
