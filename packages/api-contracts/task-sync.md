# Task Sync API — Revision-Aware Synchronization
# 任务同步 API — 版本感知同步

Contract version: **0.3** — design finalized, backend/client implementation in progress (D-021 step ②, see `docs/SYNC_AND_AUDIT_SPEC.md`).
契约版本：**0.3** — 设计定稿，后端/客户端实施中（D-021 第②步，见 `docs/SYNC_AND_AUDIT_SPEC.md`）。

Supersedes the v0.2.2 "full replacement, last-write-wins" semantics of `POST /agent/tasks` (now deprecated, see §Legacy endpoint).
取代 v0.2.2 `POST /agent/tasks` 的「全量替换、后写覆盖」语义（该接口已废弃，见「废弃接口」一节）。

## 1. Principles / 原则

1. **Client-canonical (D-019)**: the GNX client persists workspace records canonically; the backend registry is a mirror the agent reads for context, plus the entry point for agent→client proposals.
   **客户端权威（D-019）**：GNX 客户端权威持久化工作空间记录；后端登记表是供 Agent 读取上下文的镜像，也是 Agent→客户端 提案的下发入口。
2. **Offline-first**: local edits are persisted locally before any sync is attempted. Sync failure never blocks or reverts local writes.
   **离线优先**：本地修改先落盘，再尝试同步。同步失败绝不阻塞或回滚本地写入。
3. **Revision decides, never timestamps**: an operation applies only when the stored record's `revision` equals the operation's `baseRev`. Clock skew is never a conflict input.
   **版本判定，绝不用时间戳**：仅当服务端记录的 `revision` 等于操作的 `baseRev` 时才应用。时钟偏差永不参与冲突判定。
4. **Idempotent delivery**: every operation carries a unique `opId`; the server remembers processed ids and answers duplicates without re-applying. Retries are always safe.
   **幂等投递**：每个操作携带唯一 `opId`；服务端记住已处理的 id，对重复投递不重复应用。重试永远安全。
5. **Explicit conflicts**: when revisions do not line up, the server answers `conflict` with the current record. Clients surface this to the user (keep local / use incoming / merge / decide later) — never silently overwrite (SYNC_AND_AUDIT_SPEC §3).
   **显式冲突**：版本对不上时服务端返回 `conflict` 及当前记录。客户端必须交由用户处理（保留本地/采用远端/手动合并/稍后处理）——绝不静默覆盖（SYNC_AND_AUDIT_SPEC 第 3 节）。

## 2. Task record / 任务记录

Every task in the registry carries provenance fields alongside user data. Canonical shape (unknown-field-tolerant):
登记表中每条任务在业务字段外携带来源字段。权威结构（宽容未知字段）：

```json
{
  "id": "p-1",
  "name": "…", "desc": "…", "color": "#B8860B",
  "startDate": "2026-11-24", "endDate": "2026-12-05",
  "byAgent": false, "cc": ["王总"], "ccSent": ["王总"], "hidden": false,
  "done": false, "doneAt": "",
  "revision": 3,
  "origin": "user",
  "lastModifiedBy": "user",
  "updatedAt": "2026-11-29T12:00:00.000Z",
  "deleted": false
}
```

- `revision`: integer ≥ 1, +1 on every accepted change. The only conflict-resolution input.
  整数 ≥ 1，每次被接受的变更 +1。唯一的冲突判定依据。
- `origin`: who created the record — `user | agent | system`. Distinct from `lastModifiedBy` (who changed it last): a user-created schedule rescheduled by the agent keeps `origin: "user"`.
  记录创建者。区别于 `lastModifiedBy`（最后修改者）：用户建的日程被 Agent 改期，`origin` 仍为 `"user"`。
- `deleted`: tombstone flag. Deleted records stay in the registry as tombstones so other devices can detect "deleted remotely" conflicts; pruned by the retention policy (SYNC_AND_AUDIT_SPEC step ⑥).
  墓碑标记。删除的记录以墓碑形式留在登记表中，让其他设备能检测「远端已删除」冲突；由留存策略清理（SYNC_AND_AUDIT_SPEC 第⑥步）。
- `updatedAt`: display only. `byAgent`/`cc`/`ccSent`/`hidden`/`done`/`doneAt`: business fields, synced as data.
  仅用于展示。`byAgent`/`cc`/`ccSent`/`hidden`/`done`/`doneAt` 为业务字段，按数据同步。
- `done`/`doneAt` (Issue #4): user-set completion state + timestamp (display only). **Field-evolution compatibility rule**: an older client that predates a newly added field uploads payloads without it. The server preserves the stored value of such fields when the incoming payload carries neither `done` nor `doneAt`; the client likewise keeps its local value when a remote record lacks `done`. A payload that carries `done` (boolean) is authoritative, including an explicit `false`.
  `done`/`doneAt`（Issue #4）：用户设置的完成状态与时间戳（仅展示）。**字段演进兼容规则**：不支持新字段的旧客户端上传的载荷不含该字段。载荷同时不含 `done` 与 `doneAt` 时，服务端保留既有记录的完成态；客户端对缺少 `done` 的远端记录同样保留本地值。载荷携带 `done`（布尔）即以载荷为准，显式 `false` 亦然。
- **Malformed/partial record tolerance (client-side normalization)**: remote JSON is untrusted input. When importing a remote record, a missing or wrong-typed core string field (`name`/`desc`/`color`/`startDate`/`endDate`/`updatedAt`) never propagates `undefined` into local state: on first import the class defaults apply; when adopting into an existing local record an absent field keeps the local value. Date formatters treat non-conforming values as raw text instead of throwing. Rationale: a `undefined` reaching `formatShort` (which splits the date string) is a JS crash (exit 254, `reason=Js Error`), i.e. one malformed record must not crash-loop the client.
  **畸形/部分记录容错（客户端归一化）**：远端 JSON 不受本地类型约束。导入远端记录时，核心字符串字段（`name`/`desc`/`color`/`startDate`/`endDate`/`updatedAt`）缺失或类型不符都不得把 `undefined` 带进本地状态：首次导入按类默认值兜底；采纳进既有本地记录时缺失字段保留本地值。日期格式化对不合规格式按原样文本处理而非抛错。动机：`undefined` 流入 `formatShort`（对日期串做 split）即 JS 崩溃（exit 254，`reason=Js Error`）——单条畸形记录不得使客户端陷入崩溃循环。

## 3. Registry state / 登记表状态

- `registryRev`: monotonic integer, +1 on every accepted operation. Persisted with the registry; never reset.
  单调递增整数，每次接受的操�作 +1。随登记表落盘，绝不重置。
- `syncedAt`: ISO timestamp of the last accepted change (display only).
  最近一次接受变更的时间戳（仅展示）。
- `processedOpIds`: bounded set of recently processed operation ids (idempotency window, last 500; older duplicates simply re-apply if their `baseRev` still matches — harmless because revision checks make re-application a no-op conflict).
  最近已处理操作 id 的有界集合（幂等窗口，最近 500 条；更早的重复 id 若 `baseRev` 仍匹配则重放也无害——版本检查使其成为无效果的冲突）。

## 4. `POST /agent/tasks/ops` — submit operations / 提交操作

Requires Bearer auth. Body limit 64KB. 需 Bearer 鉴权，请求体上限 64KB。

Request / 请求:
```json
{
  "deviceId": "4f0e…",
  "ops": [
    { "opId": "9a1b…", "opType": "upsert", "entityId": "p-1",
      "baseRev": 2, "newRev": 3, "actor": "user",
      "createdAt": "2026-11-29T12:00:00.000Z",
      "payload": { "id": "p-1", "name": "…", "revision": 3, "origin": "user", "…": "…" } },
    { "opId": "8c2d…", "opType": "delete", "entityId": "p-2",
      "baseRev": 5, "newRev": 6, "actor": "user",
      "createdAt": "2026-11-29T12:01:00.000Z", "payload": null }
  ]
}
```

Per-op validation and outcome / 逐条校验与结果:

| Condition / 条件 | Result / 结果 |
|---|---|
| `opId` already processed / 已处理过 | `duplicate` — no re-apply / 不重复应用 |
| Malformed op (bad `opType`, missing `entityId`/`opId`/`baseRev`) / 结构非法 | `invalid` — skipped, batch continues / 跳过，其余照常 |
| `upsert`, no stored record, `baseRev == 0` / 无记录且 baseRev 为 0 | `applied` — record created with `newRev` / 以 newRev 创建 |
| `upsert`, stored `revision == baseRev` / 记录版本等于 baseRev | `applied` — record replaced, `revision := newRev` / 替换记录，版本置为 newRev |
| `upsert`, stored `revision != baseRev` / 版本不匹配 | `conflict` — response carries `currentRev` + `currentRecord` / 返回当前版本与当前记录 |
| `delete`, stored `revision == baseRev` | `applied` — tombstone with `revision := newRev`, `deleted: true` / 置墓碑 |
| `delete`, stored `revision != baseRev` | `conflict` |

`payload` is the complete task record for `upsert` (including its provenance fields); `null`/omitted for `delete`. The server stores it as-is after revision bookkeeping, with one compatibility exception: when the payload carries neither `done` nor `doneAt`, the stored completion state is preserved (see §2 field-evolution rule) — it is a mirror, not a validator (D-019).
`payload` 为 `upsert` 的完整任务记录（含来源字段）；`delete` 时为 `null` 或省略。版本记账后服务端原样存储，仅一处兼容例外：载荷同时不含 `done` 与 `doneAt` 时保留既有完成态（见第 2 节字段演进规则）——它是镜像，不做业务校验（D-019）。

Response `200` — one result per op, same order:
```json
{
  "results": [
    { "opId": "9a1b…", "status": "applied", "entityId": "p-1", "revision": 3 },
    { "opId": "8c2d…", "status": "conflict", "entityId": "p-2", "revision": 7,
      "currentRecord": { "id": "p-2", "revision": 7, "…": "…" } }
  ],
  "registryRev": 42
}
```

Errors: `401 UNAUTHORIZED`, `405 METHOD_NOT_ALLOWED`, `413 BODY_TOO_LARGE`. An empty `ops` array is valid and returns an empty `results` array (useful as a cheap `registryRev` poll).
错误：`401`、`405`、`413`。空 `ops` 数组合法，返回空 `results`（可当作廉价的 `registryRev` 轮询）。

## 5. `GET /agent/tasks` — read the registry / 读取登记表

Requires Bearer auth. 需 Bearer 鉴权。

Response `200`:
```json
{
  "tasks": [ { "id": "p-1", "revision": 3, "deleted": false, "…": "…" } ],
  "registryRev": 42,
  "syncedAt": "2026-11-29T12:01:00.000Z"
}
```

Includes tombstones (`deleted: true`) so clients can detect remote deletions during down-sync. `registryRev` lets a client skip processing when nothing changed remotely.
包含墓碑（`deleted: true`），让客户端在下行同步时能发现远端删除。`registryRev` 让客户端在远端无变化时跳过处理。

## 6. Legacy endpoint / 废弃接口

`POST /agent/tasks` (v0.2.2 full replacement) is **deprecated as of contract 0.3**. During the transition it keeps working with two protections: (a) records keep their carried `revision` (or default to 1) and `registryRev` increments once; (b) **completion-state protection (Issue #4)** — a task whose incoming payload carries neither `done` nor `doneAt` keeps the stored `done`/`doneAt` of the previous record with the same `id` (same field-evolution rule as `/ops`, so an old client full-syncing cannot wipe completion state).
`POST /agent/tasks`（v0.2.2 全量替换）**自契约 0.3 起废弃**。过渡期保持可用，并带两项保护：（一）记录保留所携带的 `revision`（缺省为 1），`registryRev` 加一；（二）**完成态保护（Issue #4）**——载荷同时不含 `done` 与 `doneAt` 的任务，保留同 `id` 既有记录的完成态（与 `/ops` 同一字段演进规则，旧客户端全量同步不会清掉完成状态）。

**Compatibility boundary / 兼容边界**: the HarmonyOS client (contract 0.3) no longer writes this endpoint — its codebase contains zero calls to `POST /agent/tasks` (up-sync goes exclusively through `POST /agent/tasks/ops`; down-sync through `GET /agent/tasks`). The endpoint is kept only for undiscovered v0.2-era clients during the transition window and will be removed once the macOS client confirms it is off this path. Known limitation: full replacement does not understand v0.3 tombstones — every replaced record is forced `deleted: false`, so a legacy full-sync against a registry containing tombstones would resurrect them server-side. Legacy clients therefore must not full-sync against a v0.3 registry; use `/ops` instead.
**兼容边界**：鸿蒙客户端（契约 0.3）已不再写该接口——代码库中对 `POST /agent/tasks` 的调用为零（上行全部走 `POST /agent/tasks/ops`，下行走 `GET /agent/tasks`）。接口仅为过渡期可能存在的 v0.2 旧客户端保留，待 macOS 客户端确认脱离后移除。已知限制：全量替换不理解 v0.3 墓碑——每条被替换的记录都会被强制 `deleted: false`，旧客户端在含墓碑的登记表上全量同步会把墓碑在服务端复活。因此旧客户端不得对 v0.3 登记表做全量同步，应改用 `/ops`。

## 7. Client algorithm / 客户端算法

Up-sync (outbox drain) / 上行（发件箱投递）:
1. Every local mutation appends an op (with fresh `opId`, `baseRev` = pre-change revision, `newRev` = post-change revision) to a persistent local outbox. Offline-safe by construction.
   每次本地修改向持久化发件箱追加一条操作（新 `opId`、`baseRev`=改前版本、`newRev`=改后版本）。天然离线安全。
2. Drain: `POST /agent/tasks/ops` with the pending batch. Remove ops answered `applied`/`duplicate` from the outbox. Mark the entity **conflicted** on `conflict` and keep the op quarantined until the user resolves (step ③ UI: keep local / use incoming / merge / decide later).
   投递：批量提交待发操作。`applied`/`duplicate` 的操作出队。`conflict` 的操作隔离保留，实体标记为冲突态，等用户处理（第③步 UI：保留本地/采用远端/合并/稍后处理）。

Down-sync (agent→client, D-019: client persists canonically) / 下行（Agent→客户端，客户端权威入库）:
1. On app start (and before exposing agent-assigned work), `GET /agent/tasks`; compare `registryRev` to the last seen value to skip unchanged pulls.
   应用启动时（以及展示 Agent 分配的工作前）拉取；对比上次见到的 `registryRev`，无变化则跳过。
2. Per task / 逐条合并:
   - No local record → import as-is (`origin: "agent"` records become locally canonical; tombstones are ignored).
     本地无记录 → 原样导入（`origin: "agent"` 的记录自此成为本地权威；墓碑忽略）。
   - Local `revision` ≥ remote, or pending local ops exist → keep local; the pending op will reconcile via up-sync.
     本地版本 ≥ 远端、或发件箱有该实体的待发操作 → 保留本地，待发操作会在上行时对账。
    - Remote `revision` > local, no pending ops → take remote (record + audit locally). Records from an older peer that lack newly added fields (e.g. no `done`) keep the local value for those fields (§2 field-evolution rule).
      远端版本更高且无待发操作 → 采用远端（入库并记审计）。旧客户端记录缺少新字段（如无 `done`）时，这些字段保留本地值（第 2 节字段演进规则）。
   - Remote is a tombstone of a record the client still holds → treat as a deletion proposal, surface for user confirmation.
     远端是本地仍持有记录的墓碑 → 视为删除提案，交用户确认。
3. User direct edits always outrank unapproved agent proposals on conflicting fields (SYNC_AND_AUDIT_SPEC §4).
     冲突字段上，用户的直接编辑始终优先于未批准的 Agent 提案（SYNC_AND_AUDIT_SPEC 第 4 节）。
4. Immediately after a down-sync that imported or adopted records, the client re-runs its overdue inspection (Issue #4 system event `overdue`: actor `system`, dedup key `id|endDate`, done projects skipped) — a server-imported already-overdue task gets its audit event in the same launch, without an app restart. Runtime date edits trigger the same inspection (per local mutation), so a deadline moved into the past is audited immediately.
   下行导入或采纳记录后，客户端立即补跑超时巡检（Issue #4 系统事件 `overdue`：actor 为 `system`、去重键 `id|endDate`、已完成项目跳过）——服务端导入的已超期任务在同一次启动内即获得审计事件，无需重启应用。运行期改期同样在每次本地修改后触发巡检，截止日改到过去当场记审计。

## 8. Sync states / 同步状态

Per entity: `synced` (outbox empty, no conflict) | `pending` (ops queued or in flight) | `conflicted` (needs user resolution). Persisted locally; surfaced as UI badges (step ③).
每实体三态：`synced`（发件箱空、无冲突）| `pending`（已入队或投递中）| `conflicted`（待用户处理）。本地持久化，第③步以 UI 徽标呈现。
