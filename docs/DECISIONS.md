# Decision Log
# 决策记录

This log separates confirmed user decisions from working directions and unresolved questions. Update it when the user explicitly decides or changes a direction.  
本记录用于区分用户已确认的决策、当前技术方向和未解决的问题。只有在用户明确作出决定或改变方向时，才更新相应条目。

## Confirmed / 已确认

| ID | Decision / 决策 | Notes / 说明 |
|---|---|---|
| D-001 | Product name is Gravity Nexus / 产品名称为 Gravity Nexus | Short name GNX; Chinese name 引枢 / 简称 GNX；中文名“引枢” |
| D-002 | Product category is Personal AI Workspace / 产品类别为个人 AI 工作空间 | Connect agents, calendar, files, tasks, and devices / 连接 Agent、日历、文件、任务和设备 |
| D-003 | User remains the authority / 用户拥有最终决定权 | Agents are collaborators, not administrators / Agent 是协作者，不是管理员 |
| D-004 | Agent orchestration uses approval mode / Agent 协作采用审批模式 | Ask the user before invoking another agent / 调用其他 Agent 前必须询问用户 |
| D-005 | GNX owns canonical calendar data / GNX 拥有日历权威数据 | Support two-way synchronization with HarmonyOS system calendar / 支持与 HarmonyOS 系统日历双向同步 |
| D-006 | File center is a multi-device synchronization space / 文件中心是多设备同步空间 | Designated folders should sync across tablet, Mac, and Windows / 指定文件夹应在平板、Mac 和 Windows 之间同步 |
| D-007 | Separate Storage Node / 使用独立 Storage Node | Actual file data is stored on a separate server from the Mac mini agent host / 实际文件数据存储在独立于 Mac mini Agent 主机的服务器上 |
| D-008 | Fold S is the first development/runtime target / Fold S 是首要开发与运行目标 | HarmonyOS tablets must also be supported / 同时必须支持 HarmonyOS 平板 |
| D-009 | User wants memory-conscious implementation / 用户希望控制内存与资源占用 | Fold S has 16 GB RAM; actual free storage is not yet verified / Fold S 配备 16 GB RAM；实际剩余存储空间尚未验证 |
| D-010 | Project documentation uses paragraph-level bilingual formatting / 项目文档采用段落级双语格式 | English first, followed immediately by the corresponding Chinese translation / 英文在前，紧接对应的中文翻译 |
| D-011 | Bundle name is com.gravity.nexus / 应用包名为 com.gravity.nexus | Confirmed at project creation, 2026-11-28 / 2026-11-28 建项时确认 |
| D-012 | UI follows a Mac-style frosted-glass aesthetic with gold accents, in both light and dark themes / UI 采用 Mac 风格毛玻璃 + 金色点缀，浅色与深色双主题 | Light: white + #B8860B; dark: #1C1C1E + #D4AF37; follows system theme; UI copy is Chinese-primary / 浅色：白底 + #B8860B；深色：#1C1C1E + #D4AF37；跟随系统；界面文案中文为主（2026-11-28/29 用户逐项确认） |
| D-013 | Functional icons use HarmonyOS system SymbolGlyph only; generated imagery is for brand assets only / 功能图标只用系统 SymbolGlyph；生成图像仅限品牌资产 | Symbol names verified against symbol.json, never guessed / 图标名对照 symbol.json 验证，不凭记忆猜（2026-11-28） |
| D-014 | cc (carbon-copy) semantics: collapsing the card sends; sending is irrevocable; sent recipients are locked / 抄送语义：收纳卡片即发送；发送不可撤回；已发送名单锁定 | `cc: string[]` pending picks + `ccSent: string[]` sent list; new recipients may be appended and sent again / cc 为待发送勾选、ccSent 为已发送名单；可追加新联系人再次发送（2026-11-29 用户确认） |
| D-015 | The task/project list auto-syncs to the agent on every local save / 每次本地保存自动把任务/项目清单同步给 Agent | Fire-and-forget `POST /agent/tasks` (API_CONTRACT v0.2.1); silent failure never blocks local writes / 失败静默、绝不阻塞本地写入（2026-11-28） |
| D-016 | Every change is synced to the GitHub monorepo when complete / 每次修改完成后同步 GitHub 单仓 | API-based sync via `tools/github_sync.js`; token passed via environment only, never committed / 经 tools/github_sync.js API 同步；token 仅经环境变量传入，绝不入库（2026-11-28） |
| D-017 | Prototype backend runs on-device (Fold S), then migrates to Mac mini over SSH / 原型期后端先跑在 Fold S 本机，之后经 SSH 迁移至 Mac mini | Port 8765, placeholder Bearer token; migration plan user-confirmed / 端口 8765、占位 Bearer token；迁移方式用户已确认（2026-11-28）。Resolves O-008 / 解决 O-008 |
| D-018 | Interactive terminal and GNX↔GNX federation added to scope / 可交互终端与 GNX 联邦通讯纳入范围 | Parked in ROADMAP idea pool with design notes; scheduled into phases later / 停放于 ROADMAP 想法池并附设计笔记，后续排入阶段（2026-11-28） |
| D-019 | The GNX client is the primary carrier and canonical data owner; the backend is a satellite / GNX 客户端为主体载体与权威数据所有者，后端为卫星节点 | Clarified 2026-11-29: Mac only hosts the OpenClaw agent (and incidentally a storage node — see D-007, storage is pluggable, Windows/custom devices later). The `/agent/tasks` registry is a file-persisted backend mirror (v0.2.2), not the source of truth; agent-assigned projects will sync agent→client, with the client persisting canonically / 2026-11-29 澄清：Mac 仅作 OpenClaw Agent 宿主（顺带存储节点——见 D-007，存储可插拔，以后可换 Windows/自定义设备）。/agent/tasks 登记表为后端落盘镜像（v0.2.2）而非权威；Agent 分配的项目走 agent→客户端 方向同步，由客户端权威持久化 |


| D-021 | Offline-first operation, explicit sync conflict resolution, and user-visible audit history / 离线优先运行、显式同步冲突解决与用户可见操作审计 | Confirmed 2026-11-29: local edits remain available offline and queue for reconnect; conflicting local/remote changes must be reviewable with Keep local / Use incoming / Manual merge / Decide later choices; a dedicated Activity History records user/Agent/device/sync actions; filtered logs can be exported for AI analysis only after user review and explicit sharing. See `docs/SYNC_AND_AUDIT_SPEC.md`. / 2026-11-29 确认：离线时可继续本地编辑并排队等待重连；本地/远端冲突必须可查看，并提供保留本地、采用远端、手动合并、稍后处理；独立操作历史记录用户/Agent/设备/同步操作；日志可筛选导出供 AI 分析，但必须经用户预览并明确分享。详见 `docs/SYNC_AND_AUDIT_SPEC.md`。 |
| D-022 | Agent-assigned projects commit directly as client-canonical records (unlike Schedule proposals) / Agent 分配的项目默认直接权威入库（不同于日程提案审批流） | Confirmed 2026-12-13: `ProjectStore.mergeProjectRecords` already imports agent-assigned projects (`byAgent: true`) directly into `gnx_projects` with user-editable content/colors and conflict handling, so no separate project-proposal inbox is added. / 2026-12-13 确认：`ProjectStore.mergeProjectRecords` 已将 Agent 分配项目（`byAgent: true`）直接纳入客户端权威存储，用户可自由改色改内容并参与同步冲突处理，无需另建项目提案审批箱。 |
| D-023 | Phase 4 Slice 1 starts with an HTTP REST + SHA-256 single-file workspace prototype in `backend/` / Phase 4 切片 1 先以 `backend/` 内解耦 HTTP REST + SHA-256 单文件读写原型起步 | Confirmed 2026-12-13: keep Storage Node logic in a decoupled module inside `backend/` (pluggable per D-007), validating HTTP upload/download + SHA-256 verification on Fold S before adding chunked resume and designated-folder bidirectional sync. / 2026-12-13 确认：在 `backend/` 内以独立解耦模块实现 Storage Node 原型（遵循 D-007 可插拔边界），先在 Fold S 跑通 HTTP 单文件上传下载与 SHA-256 校验，再叠加分块断点续传与指定目录双向同步。 |

## Working technical direction (not final deployment commitments)
## 当前技术方向（尚非最终部署承诺）

| ID | Direction / 方向 | Revisit when / 重新评估时机 |
|---|---|---|
| W-001 | HarmonyOS client with ArkTS + ArkUI / HarmonyOS 客户端采用 ArkTS + ArkUI | After SDK and device verification / SDK 和设备验证完成后 |
| W-002 | Node.js Workspace API, REST + SSE / Node.js Workspace API，REST + SSE | Prototype v0.2 implements SSE streaming (WebSocket unused); revisit if bidirectional push is needed / 原型 v0.2 已实现 SSE 流式（未用 WebSocket）；需要双向推送时重新评估 |
| W-003 | PostgreSQL as intended shared canonical DB / PostgreSQL 作为计划中的共享权威数据库 | Before backend implementation / 后端实现前 |
| W-004 | Modular monolith initially / 初期采用模块化单体架构 | Reassess with measured scale/operational needs / 根据实际规模和运维需求重新评估 |
| W-005 | OpenClaw as first agent adapter / OpenClaw 作为首个 Agent 适配器 | During first integration / 首次集成阶段 |
| W-006 | Tailscale is a candidate for private remote access / Tailscale 是私有远程访问候选方案 | When remote-access requirements are decided / 远程访问需求确定时 |

## Open questions / 开放问题

- O-001: ~~What exact DevEco Studio / DevEco Code versions are available on Fold S?~~ Partially resolved 2026-11-28: DevEco Studio + DevEco Code run on-device; build and deploy verified end-to-end (exact version numbers still unrecorded).  
  O-001：~~Fold S 上可用的 DevEco Studio / DevEco Code 具体版本是什么？~~ 2026-11-28 部分解决：DevEco Studio + DevEco Code 可在本机运行；构建与部署已端到端验证（具体版本号尚未记录）。
- O-002: ~~How much free disk space remains, and what are the actual SDK/toolchain requirements?~~ Partially resolved 2026-11-28: toolchain fits and works on-device; exact free-space figure still unrecorded.  
  O-002：~~设备还剩多少可用磁盘空间？SDK 和工具链的实际空间要求是多少？~~ 2026-11-28 部分解决：工具链已在本机装下并可用；确切剩余空间数值尚未记录。
- O-003: ~~Which HarmonyOS Calendar Kit APIs and permissions are available on the target SDK/device?~~ Resolved 2026-12-12 on Fold S (API 26 / HarmonyOS, compatibleSdkVersion 26.0.0). Verified in `@ohos.calendarManager` (imported via `@kit.CalendarKit` → `calendarManager`):
  - `calendarManager.getCalendarManager(context)` → `CalendarManager`; `createCalendar(account)` / `getCalendar(account)` with `CalendarAccount { name, type: CalendarType.LOCAL, displayName }` — a dedicated "Gravity Nexus" local account can be created and reused on-device.
  - `Calendar.addEvent(event): Promise<number>` / `updateEvent(event)` / `deleteEvent(id)` / `getEvents(EventFilter.filterById([...]))` all usable; `Event { type: EventType.NORMAL, title, description, startTime, endTime, isAllDay, identifier }` covers the GNX schedule shape.
  - Permissions: `ohos.permission.READ_CALENDAR` + `ohos.permission.WRITE_CALENDAR` (user_grant; `WRITE_WHOLE_CALENDAR`/`READ_WHOLE_CALENDAR` also accepted by the API annotations). Declared in `module.json5` with reason/usedScene and requested at runtime via `abilityAccessCtrl.requestPermissionsFromUser`.
  - Limitation observed: the ArkTS checker still emits informational 28079 "apply for permission" hints on SDK API calls even when the permission is declared — harmless (build passes); no platform-level restriction found for third-party local accounts.
  - Scope decision (Slice 1): GNX stays canonical; only one-way GNX → dedicated system calendar account is implemented (no reverse write-back yet), other system calendars are never read or modified.
  - 2026-12-12 Slice 2 follow-up: `Event.location = { location: <string> }` writes through to the system calendar; verified on Fold S — an event created by GNX in the `gravity-nexus` account displayed its title and `外滩十八号8` location in the system Calendar app; location is omitted when empty. Map handoff: this Fold S image has no user-facing map app (only `com.huawei.hms.mapservice`), so `want { action: 'ohos.want.action.viewData', uri: 'geo:0,0?q=...' }` fails with 16000019 ("No matching ability") and GNX degrades to a non-blocking "未找到可用的地图应用" hint.
  O-003：~~目标 SDK/设备支持哪些 HarmonyOS Calendar Kit API 和权限？~~ 2026-12-12 在 Fold S（API 26，compatibleSdkVersion 26.0.0）实测解决：`@ohos.calendarManager`（经 `@kit.CalendarKit` 的 `calendarManager` 导入）可创建/复用专属本地账户（`CalendarType.LOCAL` + displayName "Gravity Nexus"），addEvent/updateEvent/deleteEvent/getEvents 均可用；权限为 user_grant 的 `READ_CALENDAR` + `WRITE_CALENDAR`（`*_WHOLE_CALENDAR` 亦被 API 注解接受），已在 module.json5 声明并在运行时申请。唯一遗留为 ArkTS 检查器对已声明权限仍提示 28079 信息级告警（不影响构建）。Slice 1 范围：GNX 权威，仅做 GNX → 专属账户单向同步，绝不读取/修改其他系统日历。2026-12-12 地点与地图跟进：`Event.location = { location: <string> }` 可透传写入系统日历；已在 Fold S 实测，`gravity-nexus` 账户中由 GNX 创建的事件在系统「日历」App 内可同时展示标题与地点 `外滩十八号8`（地点为空时省略）。地图跳转方面，当前 Fold S 镜像未预装面向用户的地图应用（仅含 `com.huawei.hms.mapservice`），`want { action: 'ohos.want.action.viewData', uri: 'geo:0,0?q=...' }` 会返回 16000019（"No matching ability"），GNX 已安全降级为非阻塞提示「未找到可用的地图应用」。
  - 2026-12-13 Slice 2 (two-way) device findings: clearing `s.location = ''` and calling `updateEvent` **without** `event.location` cleared the location shown in the system Calendar app (no stale value), so no `{ location: '' }` workaround is needed. Events owned by the `gravity-nexus` third-party account are **read-only in the system Calendar app** (the details view offers no edit affordance), so external-edit/reverse-sync scenarios cannot be exercised through the Calendar UI; the reverse flow is verified by unit tests with the injected `CalendarBridge` mock plus on-device add/update/read-back through CalendarKit.  
    2026-12-13 Slice 2（双向）真机结论：将 `s.location = ''` 后调用 `updateEvent` 时**省略** `event.location`，系统「日历」App 中该事件的地点已被清除（无残留），因此无需传 `{ location: '' }` 兜底。`gravity-nexus` 第三方账户的事件在系统「日历」App 中为**只读**（详情页没有编辑入口），因此“在系统日历里修改后再反向同步”的场景无法通过日历 UI 实测；反向同步路径由注入 `CalendarBridge` mock 的单测 + 真机 CalendarKit 新增/更新/回读闭环共同验证。
  - 2026-12-13 Map handoff update (PR #21): verified on Fold S that `@kit.MapKit` `petalMaps.openMapTextSearch(context, { destinationName })` (with `maps://textSearch?query=` fallback targeting `com.huawei.hmos.maps.app / EntryAbility`) opens Petal Maps reliably, replacing the unsupported `geo:` URI.  
    2026-12-13 地图跳转更新（PR #21）：已在 Fold S 实测确认 `@kit.MapKit` 的 `petalMaps.openMapTextSearch(context, { destinationName })`（配合显式拉起 `com.huawei.hmos.maps.app / EntryAbility` 的 `maps://textSearch?query=` 兜底）可成功拉起 Petal Maps，替代此前该镜像不支持的 `geo:` URI。
- O-004 (further, 2026-12-13, Phase 4 Slice 2): streaming reads are feasible on Fold S — the client computes SHA-256 incrementally (`cryptoFramework.Md.update` fed chunk-by-chunk, single `digest()` at the end) and uploads 512KB chunks read via `fileIo.readSync` with offset/length, so large files are never fully materialised in memory (D-009). Resume state is a lightweight `gnx_upload_sessions` entry (ReliableStore) storing only the uploadId; progress itself is re-queried from the server. Chunked upload/complete and version downloads were verified end-to-end against the local backend; conflict (409) and resume paths are covered by mock-transport unit tests. Background transfer/resume-after-process-kill remains untested.  
  O-004（进一步，2026-12-13，Phase 4 Slice 2）：Fold S 上流式读取可行——客户端用 `cryptoFramework.Md.update` 逐块喂入、最后单次 `digest()` 完成全量 SHA-256，并以 512KB 分片、`fileIo.readSync` 的 offset/length 读取上传，大文件不会整块驻留内存（符合 D-009）。断点续传状态仅为轻量 `gnx_upload_sessions`（ReliableStore）中的 uploadId，进度以服务端查询为准。分块上传/完成与历史版本下载已对本地后端端到端验证；409 冲突与续传路径由 mock 传输层单测覆盖。后台传输与进程被杀后的续传仍未验证。
- O-004 (partial, 2026-12-13, Phase 4 Slice 1): on Fold S (API 26) the app successfully uses `@kit.CoreFileKit` `fileIo` for local read/write of downloaded bytes, `@kit.CryptoArchitectureKit` `cryptoFramework.createMd('SHA256')` for digest calculation (verified end-to-end: downloaded bytes matched the server `X-File-Sha256`), and `@kit.NetworkKit` `http.HttpRequest` with `ARRAY_BUFFER` for binary upload/download. `picker.DocumentViewPicker` compiles and is wired for file selection, but the system picker UI itself was not automated in this slice (touch-driven system dialog); upload flow is covered by unit tests through the `FilePickerHook`/transport mocks. Remaining O-004 items (background transfer, resume, multi-device sync) are still open.  
  O-004（部分解决，2026-12-13，Phase 4 Slice 1）：Fold S（API 26）实测可用：`@kit.CoreFileKit` 的 `fileIo` 读写下载字节、`@kit.CryptoArchitectureKit` 的 `cryptoFramework.createMd('SHA256')` 计算摘要（端到端验证：下载字节与服务端 `X-File-Sha256` 一致）、`@kit.NetworkKit` 的 `http.HttpRequest` + `ARRAY_BUFFER` 完成二进制上传/下载。`picker.DocumentViewPicker` 已编译接入用于选文件，但本切片未对系统选择器 UI 做自动化（触屏系统弹窗），上传链路由 `FilePickerHook`/传输层 mock 的单测覆盖。O-004 其余项（后台传输、断点续传、多设备同步）仍未解决。
- O-004: What background execution and transfer behavior can the HarmonyOS app reliably use?  
  O-004：HarmonyOS 应用能够可靠使用哪些后台执行和文件传输能力？
- O-005: Is remote access LAN-only, LAN + Tailscale, or another design?  
  O-005：远程访问采用仅局域网、局域网 + Tailscale，还是其他方案？
- O-006: Is file sync selective, full, or hybrid beyond the confirmed designated-folder requirement? Partially scoped 2026-12-13 (D-023): Slice 1 validates workspace file upload/download + SHA-256 first; selective vs full folder policy remains to be finalized in Slice 2.  
  O-006：在已确认指定文件夹同步的基础上，文件同步采用选择性、全量还是混合模式？2026-12-13 部分明确（D-023）：Slice 1 先跑通工作区文件上传/下载 + SHA-256 校验，文件夹选择性/全量策略待 Slice 2 进一步确定。
- O-007: What official Xiaoyi Work / Huawei Agent / A2A APIs are available to third-party apps?  
  O-007：第三方应用能够使用哪些小艺 Work / Huawei Agent / A2A 官方 API？
- O-008: ~~Where should the initial Workspace API and database run?~~ Resolved 2026-11-28 by D-017: on-device during prototype, then Mac mini over SSH.  
  O-008：~~初期 Workspace API 和数据库应部署在哪里？~~ 2026-11-28 由 D-017 解决：原型期跑本机，之后 SSH 迁移 Mac mini。
- O-009: Which storage protocol and desktop sync clients best fit the separate Storage Node? Partially scoped 2026-12-13 (D-023): HTTP REST + SHA-256 is chosen for the initial HarmonyOS ↔ backend Storage Node prototype; desktop sync clients and final protocol remain open for Slice 2+.  
  O-009：哪种存储协议和桌面同步客户端最适合独立 Storage Node？2026-12-13 部分明确（D-023）：首期鸿蒙 ↔ 后端 Storage Node 原型采用 HTTP REST + SHA-256；桌面客户端选型与终版协议待 Slice 2+ 确定。

## Change policy / 变更规则

Do not rewrite confirmed decisions based on an AI's inference. When a decision changes, preserve the previous entry as superseded and add the new decision with date/context.  
不得根据 AI 的推断擅自改写已确认的决策。决策发生变化时，应保留旧条目并标记为已被替代，同时添加包含日期和上下文的新决策。
