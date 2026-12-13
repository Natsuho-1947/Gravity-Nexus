# Roadmap
# 项目路线图

This roadmap is staged by risk reduction. Dates are intentionally omitted until the development environment and hardware are verified.  
本路线图按照风险逐步降低的原则分阶段制定。在开发环境和硬件得到验证之前，暂不填写具体日期。

## Phase 0 — Repository and environment / 阶段 0 — 仓库与开发环境

- [x] Create private GitHub repository.  
  创建私有 GitHub 仓库。
- [x] Establish initial product and architecture documentation.  
  建立初始产品与架构文档。
- [ ] Verify Fold S model, HarmonyOS version, DevEco Studio version, SDK, storage headroom, and build capability.  
  确认 Fold S 型号、HarmonyOS 版本、DevEco Studio 版本、SDK、剩余存储空间和构建能力。
- [ ] Verify DevEco Code availability and project-skill discovery behavior.  
  验证 DevEco Code 是否可用，以及它如何发现项目 Skill。
- [ ] Create a minimal HarmonyOS app and run it on target hardware.  
  创建最小化 HarmonyOS 应用，并在目标硬件上运行。

**Exit condition:** reproducible local build and launch on Fold S, with tablet layout strategy understood.  
**阶段完成条件：** 能够在 Fold S 上稳定复现本地构建和启动，并明确平板布局策略。

## Phase 1 — Workspace foundation / 阶段 1 — 工作空间基础

- [ ] Define API contracts and authentication/device pairing.  
  定义 API 契约、身份验证和设备配对机制。
- [ ] Establish backend project structure and local development environment.  
  建立后端项目结构和本地开发环境。
- [ ] Define initial database migrations and audit/provenance conventions.  
  定义初始数据库迁移方案，以及审计和来源追踪规范。
- [ ] Implement health/status endpoint and client connection.  
  实现健康状态接口和客户端连接。
- [ ] Add basic Home and navigation shell.  
  建立基础首页和导航框架。

**Exit condition:** authenticated HarmonyOS client reads workspace status from the backend.  
**阶段完成条件：** 经过身份验证的 HarmonyOS 客户端能够从后端读取工作空间状态。

## Phase 2 — First agent workflow / 阶段 2 — 首个 Agent 工作流程

- [ ] Implement Agent Hub provider interface.  
  实现 Agent Hub Provider 接口。
- [ ] Connect OpenClaw through a server-side adapter.  
  通过服务端适配器接入 OpenClaw。
- [ ] Support sessions, messages, streaming updates, and provider errors.  
  支持会话、消息、流式更新和 Provider 错误处理。
- [ ] Add approval records and delegation confirmation.  
  增加审批记录和委派确认机制。
- [ ] Prevent duplicate side effects after provider timeouts.  
  防止 Provider 超时后重复产生副作用。

**Exit condition:** user can chat with OpenClaw through GNX and inspect task/execution state.  
**阶段完成条件：** 用户可以通过 GNX 与 OpenClaw 对话，并查看任务及执行状态。

## Phase 3 — Calendar end-to-end / 阶段 3 — 日历端到端流程

- [x] Implement GNX Calendar as canonical data. (2026-12-12, PR #14–#15: `ScheduleStore` + `ReliableStore` persistence + `SyncCoordinator` conflict handling.)  
  将 GNX Calendar 实现为日历权威数据源。（2026-12-12，PR #14–#15：`ScheduleStore` + `ReliableStore` 持久化与 `SyncCoordinator` 冲突处理。）
- [x] Agent can propose a structured event, not directly commit it. (2026-12-12, PR #16: `status='proposed'` routed to `ScheduleProposalStore`.)  
  Agent 可以提出结构化事件提案，但不能直接提交。（2026-12-12，PR #16：`status='proposed'` 分流至 `ScheduleProposalStore`。）
- [x] User can inspect and edit the proposal. (2026-12-12, PR #16–#17, PR #19: proposal card + draft editing including location, HomePage tile.)  
  用户可以查看并修改提案。（2026-12-12，PR #16–#17、PR #19：提案卡与草稿编辑含地点，首页待审批入口。）
- [x] User approval commits the event to GNX. (2026-12-12, PR #16: `approveProposal` commits to `ScheduleStore` and enqueues sync ops.)  
  用户批准后，事件才写入 GNX。（2026-12-12，PR #16：`approveProposal` 落库正式日程并入队同步。）
- [x] Verify HarmonyOS Calendar Kit permissions and synchronization behavior. (2026-12-12, PR #18: O-003 verified on Fold S API 26; dedicated `gravity-nexus` local calendar one-way sync.)  
  验证 HarmonyOS Calendar Kit 的权限和同步行为。（2026-12-12，PR #18：Fold S API 26 实测 O-003，`gravity-nexus` 专属本地账户单向同步。）
- [x] Implement event mapping and conflict handling. (`gnx_calendar_map` link mapping with baseline snapshot, two-way sync and calendar-level conflict resolution done in PR #18 + PR #20.)  
  实现事件映射和冲突处理。（PR #18 + PR #20 已完成 `gnx_calendar_map` 映射与基线快照、双向同步及日历级冲突裁决。）
- [x] Add location details and map-app handoff. (2026-12-12, PR #19: `Schedule.location`, CalendarKit `Event.location`, and `MapLauncher` `geo:` Want with non-blocking fallback.)  
  增加地点详情和地图应用跳转能力。（2026-12-12，PR #19：`Schedule.location`、CalendarKit 地点透传与 `MapLauncher` 跳转及安全降级。）
- [x] Work projects (「项目」 page, 2026-11-28 demo slice): custom name/content/color/date range, stored client-side (AppStorage), rendered as calendar roadmap bars plus a collapsible game-style quest panel on the calendar's right side; shared data model across ProjectsPage, roadmap bars, and quest panel.  
  工作项目（「项目」页，2026-11-28 演示切片）：自定义名称/内容/颜色/日期，客户端存储（AppStorage），渲染为日历路线图条 + 日历右侧可收纳的游戏风任务栏；项目页、路线图、任务栏共用同一数据模型。
- [x] Persist the task/project registry on the backend (2026-11-29, v0.2.2): file-persisted mirror at `backend/data/tasks.json`, restored on restart. The GNX client stays the canonical owner (DECISIONS D-019); the backend is a satellite (agent host, pluggable storage node).  
  任务/项目登记表在后端持久化（2026-11-29，v0.2.2）：落盘镜像至 `backend/data/tasks.json`，重启恢复。GNX 客户端仍为权威所有者（DECISIONS D-019）；后端为卫星节点（Agent 宿主、可插拔存储节点）。
- [x] Let the agent assign projects by default: assignments flow agent → client, the client commits them canonically (colors and content user-customizable). Replaces the earlier "persist projects in the Hub backend" wording. (D-022; regression covered by `downSyncImportsAgentAssignedProjectAuthoritatively`.)  
  Agent 默认分配项目：分配走 agent → 客户端 方向，由客户端权威入库（颜色与内容用户可自定义）。替代早前「项目数据落 Hub 后端」的表述。（D-022；回归用例 `downSyncImportsAgentAssignedProjectAuthoritatively` 覆盖。）

**Exit condition:** the primary restaurant-to-calendar workflow works with clear approval and no duplicate events.  
**阶段完成条件：** 餐厅到日历的核心流程能够正常运行，审批清晰且不会产生重复事件。

## Phase 4 — File storage and synchronization / 阶段 4 — 文件存储与同步

- [x] Define Storage Node API and object/version layout.  
  定义 Storage Node API，以及对象和版本的存储结构。
- [x] Implement upload/download, chunking, resume, and hash verification.  
  实现上传/下载、分块传输、断点续传和哈希校验。
- [ ] Implement sync-folder configuration and offline queue.  
  实现同步文件夹配置和离线队列。
- [ ] Implement conflict handling and version history. *(version history archive `MAX_VERSIONS=10` & `baseRev` `409` handling done in PR #24; sync-folder conflict handling pending)*  
  实现冲突处理和版本历史。*（PR #24 已完成版本归档 `MAX_VERSIONS=10` 与 `baseRev` `409` 冲突处理；同步目录级冲突处理待完成）*
- [ ] Prototype HarmonyOS client integration. *(single-file, chunked resume & conflict UI done in PR #23–#24; folder sync pending)*  
  制作 HarmonyOS 客户端集成原型。*（PR #23–#24 已完成单文件上传下载、分块续传与冲突 UI；目录同步待完成）*
- [ ] Implement or select macOS and Windows sync clients.  
  实现或选择 macOS 和 Windows 同步客户端。

**Exit condition:** one designated folder synchronizes reliably across HarmonyOS, Mac, and Windows.  
**阶段完成条件：** 一个指定文件夹能够在 HarmonyOS、Mac 和 Windows 之间可靠同步。

## Phase 5 — Multi-agent and advanced workflows / 阶段 5 — 多 Agent 与高级工作流

- [ ] Add DSH adapter after protocol verification.  
  在验证协议后增加 DSH 适配器。
- [ ] Add Codex adapter with repository-scoped permissions.  
  增加具有仓库范围权限的 Codex 适配器。
- [ ] Investigate Xiaoyi Work / Huawei Agent / A2A official integration options.  
  调研小艺 Work、Huawei Agent 和 A2A 的官方集成方式。
- [ ] Add coordinator planning, approval, monitoring, and result validation.  
  增加协调 Agent 的计划制定、审批、监控和结果验证能力。
- [ ] Add notifications and robust retry/reconciliation.  
  增加通知，以及可靠的重试和状态核对机制。

## Phase 6 — Hardening / 阶段 6 — 加固与完善

- [ ] Threat model and permission review.  
  威胁模型和权限审查。
- [ ] Backup/restore drills.  
  备份与恢复演练。
- [ ] Offline and network-failure testing.  
  离线和网络故障测试。
- [ ] Device-loss and credential-revocation testing.  
  设备丢失和凭证撤销测试。
- [ ] Performance and memory profiling on Fold S and tablets.  
  在 Fold S 和平板上进行性能与内存分析。
- [ ] Accessibility, localization, and responsive-layout review.  
  无障碍、本地化和响应式布局审查。

## Idea pool — beyond the current phases / 新想法池 — 阶段目标之外

New ideas will keep arriving after the initial goals are set. They are parked here with enough design notes to survive until they are scheduled; when one enters a phase, move it there.  
开发目标确定后总会有新想法加入。新想法先停放在这里，并附带足够的设计笔记以便日后排期；一旦进入某个阶段，就把它移过去。

### GNX↔GNX federation / GNX 联邦通讯（2026-11-28 提出）

Each person runs their own Hub and coordinator agent. Hubs should be able to communicate peer-to-peer (federated model, like email/Mastodon), enabling use cases such as: a subordinate's work schedule and progress syncing to their manager, and completed deliverables routing to the manager's approval queue.  
每人运行自己的 Hub 与主控 Agent。Hub 之间应可点对点通讯（联邦模型，类似邮件/Mastodon），场景如：下属的工作安排与进度同步给上级，完成的成果提交给上级审批。

- [ ] Identity and trust: per-user keypair (SSH-style); adding a collaborator = exchanging public keys, pairwise trust without a central account system.  
  身份与信任：每用户一对密钥（SSH 式）；添加协作者即交换公钥，点对点信任，无需中心账号系统。
- [ ] Permission boundary: scope sharing to designated projects/tasks instead of full workspace dumps (consistent with the AGENTS.md philosophy that workspace owners control access).  
  权限边界：只共享指定的项目/任务，而非整个工作空间倾倒（与 AGENTS.md「所有者控制访问」哲学一致）。
- [ ] Exchange protocol (working name GXP): message types such as `task.delegated`, `task.progress`, `task.submitted`, `approval.requested`, `approval.decided` — cross-instance generalization of the existing approval lifecycle in AGENT_ECOSYSTEM.md.  
  交换协议（暂名 GXP）：消息类型如 `task.delegated` / `task.progress` / `task.submitted` / `approval.requested` / `approval.decided`，即 AGENT_ECOSYSTEM.md 现有审批生命周期的跨实例化。
- [ ] Network traversal: same-LAN direct connection first; cross-network via VPN (Tailscale/WireGuard); a lightweight relay is a fallback option (would add a third server component — defer).  
  网络穿透：优先同局域网直连；跨网络用 VPN（Tailscale/WireGuard）；轻中继仅作备选（会引入第三个服务端组件，暂缓）。
- [ ] Rollout: start with one-way push (subordinate Hub pushes progress snapshots and submissions of designated tasks; manager Hub ingests into calendar and approval inbox, pushes decisions back), then bidirectional federation.  
  演进：先做单向推送（下属 Hub 推送指定任务的进度快照与提交，上级 Hub 接入日历与审批收件箱并回推结论），再做双向联邦。

### Interactive terminal / 可交互终端（2026-11-28 提出）

- [ ] Remote interactive command execution from the client: command whitelist, audit log, confirmation for dangerous commands, streaming output over the existing SSE channel, terminal UI (input + scrolling output). New scope beyond the original phases.  
  客户端远程可交互执行命令：命令白名单、审计日志、危险命令确认、复用现有 SSE 通道流式回传输出、终端 UI（命令输入 + 滚动输出）。属原始阶段之外的新范围。

### Client polish backlog / 客户端打磨备选

- [ ] Optional GPT-generated branded SVG icons (functional icons stay on system SymbolGlyph; GPT only for brand/illustration assets).  
  可选：GPT 生成品牌化 SVG 图标（功能图标仍用系统 SymbolGlyph；GPT 仅用于品牌/插画资产）。
- [ ] Settings page to adjust glass-card blur strength and transparency.  
  设置页支持调节玻璃卡片毛玻璃强度与透明度。

## Guiding rule / 指导原则

Do not build a large dashboard before proving a complete workflow. Prioritize the smallest vertical slice that validates the product's core promise.  
在完整工作流程得到验证之前，不要优先构建大型仪表盘。应优先实现能够验证产品核心承诺的最小端到端功能切片。
