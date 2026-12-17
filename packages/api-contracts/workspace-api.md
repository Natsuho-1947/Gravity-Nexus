# Workspace API — Core Endpoints
# Workspace API — 核心接口

Contract version: **1.0** (deployed since backend v0.1.0-phase1; unchanged through v0.2.2).
契约版本：**1.0**（自后端 v0.1.0-phase1 起部署，至 v0.2.2 未变）。

Transport, auth, and error envelope conventions are defined in [README.md](README.md) and apply to every GNX endpoint.
传输、鉴权与错误封装约定见 [README.md](README.md)，适用于所有 GNX 接口。

## `GET /health` — liveness probe / 存活探测

Unauthenticated. 无需鉴权。

Response `200`:
```json
{ "status": "ok" }
```

Notes: no version or time fields by design — it must stay answerable even when the rest of the API is degraded. Clients use it for connection-state checks and manual retry.
说明：刻意不含版本与时间字段——即使 API 其余部分降级也必须能应答。客户端用它做连接状态检查与手动重试。

## `GET /workspace/status` — workspace summary / 工作空间概要

Requires Bearer auth. 需 Bearer 鉴权。

Response `200`:
```json
{
  "workspaceName": "Gravity Nexus",
  "version": "0.2.2-phase2",
  "phase": "phase2-prototype",
  "serverTime": "2026-11-28T08:00:00.000Z"
}
```

Field semantics / 字段语义:

- `workspaceName` — display name of the workspace; stable string.
  工作空间显示名；稳定字符串。
- `version` — backend implementation version, for diagnostics only. **Not** the contract version; do not branch client logic on it.
  后端实现版本号，仅供诊断。**不是**契约版本；客户端逻辑不得依赖它分支。
- `phase` — lifecycle label (`phase1-prototype` | `phase2-prototype` | …), display only.
  生命周期标签，仅用于展示。
- `serverTime` — server clock in ISO 8601 UTC. For display and rough skew estimation; never a conflict-resolution input (see task-sync.md §Conflict rules / 严禁用于冲突判定，见 task-sync.md 冲突规则一节)。

Errors: `401 UNAUTHORIZED`, `404 NOT_FOUND`, `405 METHOD_NOT_ALLOWED`.
错误：`401 UNAUTHORIZED`、`404 NOT_FOUND`、`405 METHOD_NOT_ALLOWED`。

## Client display requirements / 客户端展示要求

The Home page shows: connection state (`connecting` | `online` | `offline`), `workspaceName`, `phase`, `serverTime`. Tapping the status card retries `GET /workspace/status`.
首页展示：连接状态（`connecting` / `online` / `offline`）、`workspaceName`、`phase`、`serverTime`。点击状态卡片重试 `GET /workspace/status`。

## Cross-Device Clipboard Sync / 跨端剪贴板同步 (`/clipboard`)

Requires Bearer auth. All entries are UTF-8 plain text (max 48KB) with monotonic `rev`, SHA-256 content hash for anti-echo deduplication, and automatic TTL expiration (`retentionMinutes`, 5–1440).
需 Bearer 鉴权。条目为 UTF-8 纯文本（上限 48KB），带单调递增值 `rev`、防回环 SHA-256 去重及自动过期时间 `expiresAt`。

- `GET /clipboard` → `{ rev, latest: ClipboardEntry | null, history: ClipboardEntry[] }`
- `GET /clipboard/events` — SSE event stream (`snapshot`, `clipboard`, `cleared` + `: ping` keepalive) for low-power push sync
- `POST /clipboard` / `PUT /clipboard` — body `{ text, sourceDevice?, sourcePlatform?, retentionMinutes? }` → `{ ok, deduplicated, rev, latest, history }`
- `DELETE /clipboard` — clears active entry and history, bumping `rev` → `{ ok, rev, latest: null, history: [] }`

## Public Access & Built-in Lucky Network Management (`/workspace/network`)

Requires Bearer auth. Supports LAN-only minimal mode (`publicAccess.enabled = false`) and optional public HTTPS gateway (`publicAccess.enabled = true`) on any non-443 port (`httpsPort`, default `18443`) with independent DDNS toggle (`ddns.enabled = false` by default so external DDNS-GO never conflicts).
需 Bearer 鉴权。支持局域网极简模式与可选公网 HTTPS（默认避开 443，内置 DDNS 默认关闭以免与外部 DDNS-GO 冲突）。

- `GET /workspace/network` — redacted network config, `lanUrls`, `publicUrl`, `httpsActive`, `httpsPort`, and cert expiry
- `POST /workspace/network` — updates `network_config.json` and reloads HTTPS listener + DDNS scheduler
- `POST /workspace/network/generate-token` — generates and saves a random 32-char `gnx_...` Bearer token
- `POST /workspace/network/ddns-run` — triggers one DDNS update immediately
- `POST /workspace/network/cert-issue` — runs ACME v2 DNS-01 certificate issuance/renewal
- `POST /workspace/network/wan-probe` — probes `https://<domain>:<httpsPort>/health` from server side
