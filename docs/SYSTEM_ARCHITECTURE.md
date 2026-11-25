# System Architecture — Initial Direction
# 系统架构 — 初步方向

## 1. Principles / 架构原则

- User-owned canonical data.  
  权威数据由用户拥有和掌控。
- API-mediated access with scoped permissions.  
  通过 API 访问数据，并严格限定权限范围。
- Modular monolith first; extract services only when operationally justified.  
  初期采用模块化单体架构，只有在运维或业务上确有必要时才拆分服务。
- Provider adapters isolate external agent differences.  
  通过 Provider 适配器隔离不同外部 Agent 的差异。
- Offline-tolerant clients and resumable synchronization.  
  客户端应具备离线容错能力，并支持可恢复的同步。
- Explicit approval for consequential operations.  
  重要操作必须获得用户明确批准。
- Observable, auditable mutations with version checks.  
  数据变更必须可观测、可审计，并进行版本检查。

## 2. Logical components / 逻辑组件

### HarmonyOS client / HarmonyOS 客户端

ArkTS + ArkUI application. Responsibilities: user interface, authentication/device pairing, chat presentation, approval UX, calendar/file/task views, local cache, and foreground/resumable sync.  
基于 ArkTS + ArkUI 构建。职责包括用户界面、身份验证与设备配对、聊天展示、审批交互、日历/文件/任务视图、本地缓存，以及前台同步和可恢复同步。

Target devices: MateBook Fold S first; HarmonyOS tablets also supported. Use responsive layout and capability detection rather than assuming identical device behavior.  
目标设备优先为 MateBook Fold S，同时支持 HarmonyOS 平板。应使用响应式布局和设备能力检测，而不是假设不同设备的行为完全相同。

### Workspace API / 工作空间 API

Initial Node.js backend exposing REST APIs and optional WebSocket/event delivery. Logical modules:  
初期采用 Node.js 后端，提供 REST API，并按需支持 WebSocket/事件推送。逻辑模块包括：

- Identity, devices, and authentication  
  身份、设备与身份验证
- Calendar and event proposals  
  日历与事件提案
- Tasks and approvals  
  任务与审批
- File metadata and synchronization coordination  
  文件元数据与同步协调
- Agent Hub and provider adapters  
  Agent Hub 与 Provider 适配器
- Audit log and notifications  
  审计日志与通知

These are modules, not necessarily separately deployed services.  
以上是逻辑模块，并不意味着它们必须作为独立服务部署。

### Agent Hub and adapters / Agent Hub 与适配器

A common internal interface for sessions, messages, attachments, streaming events, task execution, cancellation, and capability discovery. Initial candidate: OpenClaw. Future adapters: DeepSeek Harness (DSH), Codex, and Xiaoyi Work where supported.  
为会话、消息、附件、流式事件、任务执行、取消操作和能力发现提供统一的内部接口。首个候选接入对象为 OpenClaw；未来可根据实际支持情况接入 DeepSeek Harness（DSH）、Codex 和小艺 Work。

### Storage Node / 存储节点

A separate server stores actual file objects and versions. Workspace API stores metadata, access policy, and synchronization state. Agents access only approved directories and operations through controlled APIs.  
由独立服务器保存实际文件对象及其版本。Workspace API 保存文件元数据、访问策略和同步状态。Agent 只能通过受控 API 访问获批的目录和操作。

### Desktop clients and services / 桌面端客户端与服务

Mac mini initially hosts OpenClaw and may host early Workspace API deployments. A separate storage machine stores files. macOS and Windows clients synchronize designated folders. Deployment can move later without changing client-facing domain APIs.  
初期由 Mac mini 运行 OpenClaw，也可以承载早期 Workspace API 部署。另一台独立存储设备负责保存文件。macOS 和 Windows 客户端同步指定文件夹。未来可以迁移服务部署位置，而不必改变面向客户端的领域 API。

## 3. Initial topology / 初始部署拓扑

The diagram below is a conceptual topology, not a verified deployment.  
下图是概念性部署拓扑，并非已经验证的实际部署。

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

## 4. Data and persistence / 数据与持久化

PostgreSQL is the intended shared source of truth for workspace records. SQLite is acceptable for isolated prototypes or device-local cache, but clients and agents must not maintain competing canonical copies.  
PostgreSQL 计划作为工作空间记录的共享权威数据源。SQLite 可用于独立原型或设备本地缓存，但客户端和 Agent 不得各自维护相互竞争的权威副本。

Actual file bytes live on the Storage Node. The database stores metadata, ownership, version, hashes, folder rules, and synchronization state.  
实际文件内容保存在 Storage Node。数据库保存元数据、所有权、版本、哈希值、文件夹规则和同步状态。

Agent conversation history remains provider-managed by default. GNX stores references and any explicitly imported summaries/artifacts needed for workspace continuity.  
默认情况下，Agent 对话历史仍由各自 Provider 管理。GNX 只保存维持工作空间连续性所需的引用，以及用户明确导入的摘要或产物。

## 5. Communication / 通信方式

- REST for CRUD, approvals, authentication, and file metadata.  
  REST 用于 CRUD、审批、身份验证和文件元数据操作。
- WebSocket or server-sent event transport for live chat/task updates where appropriate.  
  在适用场景中，使用 WebSocket 或 Server-Sent Events 推送实时聊天和任务更新。
- Resumable, chunked transfer for large files.  
  大文件采用分块、可续传的传输方式。
- Version/ETag or equivalent preconditions for mutations.  
  数据变更使用 Version、ETag 或等效的前置条件检查。
- Idempotency keys for retryable commands.  
  可重试命令使用幂等键。
- Explicit event envelopes with schema versions.  
  事件使用带有 Schema 版本的明确数据封装。

## 6. Reliability / 可靠性

- Local queue for offline actions, with clear pending/failed states.  
  为离线操作提供本地队列，并清晰显示待处理或失败状态。
- Resumable upload/download and integrity verification.  
  支持上传/下载续传和完整性校验。
- Conflict detection rather than silent last-write-wins for user-authored records.  
  对用户创建或编辑的记录进行冲突检测，不得静默采用最后写入者覆盖策略。
- Backoff and bounded retries for provider failures.  
  Provider 调用失败时采用退避策略和有限次数重试。
- Audit trail for important mutations.  
  为重要数据变更保留审计记录。
- Backup and restore strategy before real personal data is stored.  
  在保存真实个人数据之前，建立备份与恢复方案。

## 7. Security boundaries / 安全边界

Clients authenticate as devices/users. Agent adapters receive short-lived, scoped capabilities. Agents do not receive unrestricted database credentials, shell access, or unrestricted storage access. Secrets are held server-side and never committed.  
客户端以用户/设备身份进行认证。Agent 适配器获得短时有效且范围受限的能力。Agent 不得获得不受限制的数据库凭证、Shell 权限或存储访问权限。密钥保存在服务端，绝不提交到代码仓库。

## 8. Decisions still open / 尚待决定的事项

- Remote connectivity: LAN only, LAN + Tailscale, or another authenticated remote-access design.  
  远程连接方式：仅局域网、局域网 + Tailscale，或其他经过身份验证的远程访问方案。
- Exact DB deployment and backup topology.  
  数据库的具体部署方式和备份拓扑。
- Whether the API initially runs on Mac mini or another always-on host.  
  初期 API 部署在 Mac mini，还是其他能够持续运行的主机上。
- File sync policy: selective, full, or hybrid.  
  文件同步策略：选择性同步、全量同步或混合模式。
- Exact HarmonyOS SDK/Calendar Kit and background task capabilities on target devices.  
  目标设备所支持的 HarmonyOS SDK、Calendar Kit 和后台任务能力。
- Storage protocol and desktop sync implementation.  
  存储协议及桌面端同步实现方式。
