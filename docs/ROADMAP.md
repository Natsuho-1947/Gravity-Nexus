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

- [ ] Implement GNX Calendar as canonical data.  
  将 GNX Calendar 实现为日历权威数据源。
- [ ] Agent can propose a structured event, not directly commit it.  
  Agent 可以提出结构化事件提案，但不能直接提交。
- [ ] User can inspect and edit the proposal.  
  用户可以查看并修改提案。
- [ ] User approval commits the event to GNX.  
  用户批准后，事件才写入 GNX。
- [ ] Verify HarmonyOS Calendar Kit permissions and synchronization behavior.  
  验证 HarmonyOS Calendar Kit 的权限和同步行为。
- [ ] Implement event mapping and conflict handling.  
  实现事件映射和冲突处理。
- [ ] Add location details and map-app handoff.  
  增加地点详情和地图应用跳转能力。

**Exit condition:** the primary restaurant-to-calendar workflow works with clear approval and no duplicate events.  
**阶段完成条件：** 餐厅到日历的核心流程能够正常运行，审批清晰且不会产生重复事件。

## Phase 4 — File storage and synchronization / 阶段 4 — 文件存储与同步

- [ ] Define Storage Node API and object/version layout.  
  定义 Storage Node API，以及对象和版本的存储结构。
- [ ] Implement upload/download, chunking, resume, and hash verification.  
  实现上传/下载、分块传输、断点续传和哈希校验。
- [ ] Implement sync-folder configuration and offline queue.  
  实现同步文件夹配置和离线队列。
- [ ] Implement conflict handling and version history.  
  实现冲突处理和版本历史。
- [ ] Prototype HarmonyOS client integration.  
  制作 HarmonyOS 客户端集成原型。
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

## Guiding rule / 指导原则

Do not build a large dashboard before proving a complete workflow. Prioritize the smallest vertical slice that validates the product's core promise.  
在完整工作流程得到验证之前，不要优先构建大型仪表盘。应优先实现能够验证产品核心承诺的最小端到端功能切片。
