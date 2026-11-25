# System Architecture — Initial Direction

## 1. Principles

- User-owned canonical data.
- API-mediated access with scoped permissions.
- Modular monolith first; extract services only when operationally justified.
- Provider adapters isolate external agent differences.
- Offline-tolerant clients and resumable synchronization.
- Explicit approval for consequential operations.
- Observable, auditable mutations with version checks.

## 2. Logical components

### HarmonyOS client
ArkTS + ArkUI application. Responsibilities: user interface, authentication/device pairing, chat presentation, approval UX, calendar/file/task views, local cache, and foreground/resumable sync.

Target devices: MateBook Fold S first; HarmonyOS tablets also supported. Use responsive layout and capability detection rather than assuming identical device behavior.

### Workspace API
Initial Node.js backend exposing REST APIs and optional WebSocket/event delivery. Logical modules:
- Identity, devices, and authentication
- Calendar and event proposals
- Tasks and approvals
- File metadata and synchronization coordination
- Agent Hub and provider adapters
- Audit log and notifications

These are modules, not necessarily separately deployed services.

### Agent Hub and adapters
A common internal interface for sessions, messages, attachments, streaming events, task execution, cancellation, and capability discovery. Initial candidate: OpenClaw. Future adapters: DeepSeek Harness (DSH), Codex, and Xiaoyi Work where supported.

### Storage Node
A separate server stores actual file objects and versions. Workspace API stores metadata, access policy, and synchronization state. Agents access only approved directories and operations through controlled APIs.

### Desktop clients and services
Mac mini initially hosts OpenClaw and may host early Workspace API deployments. A separate storage machine stores files. macOS and Windows clients synchronize designated folders. Deployment can move later without changing client-facing domain APIs.

## 3. Initial topology

```text
HarmonyOS Fold S / Tablet
  ├── GNX client
  ├── Local cache + sync queue
  └── System Calendar / map handoff
           │ HTTPS / WebSocket
           ▼
       Workspace API ───── PostgreSQL (intended canonical DB)
           │
           ├── Agent Hub ── OpenClaw Gateway (Mac mini)
           │             ├─ future DSH adapter
           │             ├─ future Codex adapter
           │             └─ future Xiaoyi Work adapter
           │
           ├── Calendar / Tasks / Approval / Audit modules
           │
           └── File metadata + Sync coordinator
                         │ controlled transfer API
                         ▼
                    Storage Node
                    ├── File objects
                    └── Versioned content

macOS / Windows sync clients ────────────────┘
```

## 4. Data and persistence

PostgreSQL is the intended shared source of truth for workspace records. SQLite is acceptable for isolated prototypes or device-local cache, but clients and agents must not maintain competing canonical copies.

Actual file bytes live on the Storage Node. The database stores metadata, ownership, version, hashes, folder rules, and synchronization state.

Agent conversation history remains provider-managed by default. GNX stores references and any explicitly imported summaries/artifacts needed for workspace continuity.

## 5. Communication

- REST for CRUD, approvals, authentication, and file metadata.
- WebSocket or server-sent event transport for live chat/task updates where appropriate.
- Resumable, chunked transfer for large files.
- Version/ETag or equivalent preconditions for mutations.
- Idempotency keys for retryable commands.
- Explicit event envelopes with schema versions.

## 6. Reliability

- Local queue for offline actions, with clear pending/failed states.
- Resumable upload/download and integrity verification.
- Conflict detection rather than silent last-write-wins for user-authored records.
- Backoff and bounded retries for provider failures.
- Audit trail for important mutations.
- Backup and restore strategy before real personal data is stored.

## 7. Security boundaries

Clients authenticate as devices/users. Agent adapters receive short-lived, scoped capabilities. Agents do not receive unrestricted database credentials, shell access, or unrestricted storage access. Secrets are held server-side and never committed.

## 8. Decisions still open

- Remote connectivity: LAN only, LAN + Tailscale, or another authenticated remote-access design.
- Exact DB deployment and backup topology.
- Whether the API initially runs on Mac mini or another always-on host.
- File sync policy: selective, full, or hybrid.
- Exact HarmonyOS SDK/Calendar Kit and background task capabilities on target devices.
- Storage protocol and desktop sync implementation.
