# Multi-Device Notes Sync API (`/notes`)
# 多端笔记同步契约（GNX 笔记 ↔ Mac `.md` / 可选 Apple Notes）

Requires Bearer auth (`Authorization: Bearer <token>`). All data is scoped strictly to the authenticated workspace (`default` or signed `gnx_sub_*` tenant).

## Data Model / 数据模型

```json
{
  "id": "note_xxx",
  "title": "架构讨论",
  "kind": "markdown",
  "content": "# 笔记正文\n支持 Markdown",
  "tags": ["工作", "灵感"],
  "color": "",
  "pinned": false,
  "sourceApp": "gnx",
  "sourceDevice": "Fold S",
  "externalId": "",
  "canvasData": null,
  "rev": 3,
  "deleted": false,
  "createdAt": "2026-12-18T00:00:00.000Z",
  "updatedAt": "2026-12-18T00:05:00.000Z",
  "sha256": "..."
}
```

- `kind`: `"markdown"` (active in v1) | `"sketch"` (reserved for M-Pencil vector strokes) | `"board"` (reserved for infinite thinking board graph).
- `canvasData`: optional JSON object for future `"sketch"` / `"board"` stages; backend preserves cleanly across sync.
- `rev`: monotonic per-note revision for optimistic concurrency checks (`baseRev` -> `409 REV_CONFLICT` with `currentRecord`).
- `deleted`: `true` tombstones replicate deletions cleanly without silent resurrection.

## Endpoints / 接口

- `GET /notes` — query params: `sinceRev`, `includeDeleted=1`, `kind`, `q`.
  Response `200`: `{ "registryRev": 12, "notes": [ ... ] }`
- `GET /notes/events` — SSE event stream (`snapshot`, `note.upsert`, `note.delete` + `: ping` keepalive) scoped to workspace.
- `GET /notes/{id}` — returns single note (`404 NOTE_NOT_FOUND` if missing).
- `POST /notes` — creates or upserts a note (`id?`, `title`, `kind?`, `content`, `tags?`, `color?`, `pinned?`, `baseRev?`, `sourceApp?`, `sourceDevice?`, `externalId?`, `canvasData?`).
  Response `201` (created) or `200` (updated/deduplicated): `{ "ok": true, "created": true, "deduplicated": false, "registryRev": 13, "note": { ... } }`
- `PUT /notes/{id}` — updates existing note (`404 NOTE_NOT_FOUND` if absent/deleted; `409 REV_CONFLICT` with `error.currentRecord` if `baseRev` mismatches).
- `DELETE /notes/{id}` — creates deletion tombstone (`?baseRev=N` optional). Returns `{ "ok": true, "registryRev": 14, "note": { ..., "deleted": true } }`.

## System Notes Capability Boundary / 系统备忘录能力边界声明

- **HarmonyOS (Fold S)**: HarmonyOS NEXT enforces application sandbox isolation and provides no public third-party DataShare / `ohos.permission.*` API to silently read/write the built-in 华为备忘录 database. HarmonyOS uses GNX built-in Notes (`NotesPage`) and offers 1-tap Share / Clipboard export for manual handoff.
- **macOS (`GNX Sync`)**: Supports bidirectional sync with a local Markdown notes folder (`syncMacNotes`) and an optional **Apple Notes (`Notes.app`, dedicated `"GNX"` folder)** bridge (`syncAppleNotes`, controlled via macOS Automation permission).
