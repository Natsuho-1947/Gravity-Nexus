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

## Working technical direction (not final deployment commitments)
## 当前技术方向（尚非最终部署承诺）

| ID | Direction / 方向 | Revisit when / 重新评估时机 |
|---|---|---|
| W-001 | HarmonyOS client with ArkTS + ArkUI / HarmonyOS 客户端采用 ArkTS + ArkUI | After SDK and device verification / SDK 和设备验证完成后 |
| W-002 | Node.js Workspace API, REST + optional WebSocket / Node.js Workspace API，REST + 可选 WebSocket | During API prototype / API 原型阶段 |
| W-003 | PostgreSQL as intended shared canonical DB / PostgreSQL 作为计划中的共享权威数据库 | Before backend implementation / 后端实现前 |
| W-004 | Modular monolith initially / 初期采用模块化单体架构 | Reassess with measured scale/operational needs / 根据实际规模和运维需求重新评估 |
| W-005 | OpenClaw as first agent adapter / OpenClaw 作为首个 Agent 适配器 | During first integration / 首次集成阶段 |
| W-006 | Tailscale is a candidate for private remote access / Tailscale 是私有远程访问候选方案 | When remote-access requirements are decided / 远程访问需求确定时 |

## Open questions / 开放问题

- O-001: What exact DevEco Studio / DevEco Code versions are available on Fold S?  
  O-001：Fold S 上可用的 DevEco Studio / DevEco Code 具体版本是什么？
- O-002: How much free disk space remains, and what are the actual SDK/toolchain requirements?  
  O-002：设备还剩多少可用磁盘空间？SDK 和工具链的实际空间要求是多少？
- O-003: Which HarmonyOS Calendar Kit APIs and permissions are available on the target SDK/device?  
  O-003：目标 SDK/设备支持哪些 HarmonyOS Calendar Kit API 和权限？
- O-004: What background execution and transfer behavior can the HarmonyOS app reliably use?  
  O-004：HarmonyOS 应用能够可靠使用哪些后台执行和文件传输能力？
- O-005: Is remote access LAN-only, LAN + Tailscale, or another design?  
  O-005：远程访问采用仅局域网、局域网 + Tailscale，还是其他方案？
- O-006: Is file sync selective, full, or hybrid beyond the confirmed designated-folder requirement?  
  O-006：在已确认指定文件夹同步的基础上，文件同步采用选择性、全量还是混合模式？
- O-007: What official Xiaoyi Work / Huawei Agent / A2A APIs are available to third-party apps?  
  O-007：第三方应用能够使用哪些小艺 Work / Huawei Agent / A2A 官方 API？
- O-008: Where should the initial Workspace API and database run?  
  O-008：初期 Workspace API 和数据库应部署在哪里？
- O-009: Which storage protocol and desktop sync clients best fit the separate Storage Node?  
  O-009：哪种存储协议和桌面同步客户端最适合独立 Storage Node？

## Change policy / 变更规则

Do not rewrite confirmed decisions based on an AI's inference. When a decision changes, preserve the previous entry as superseded and add the new decision with date/context.  
不得根据 AI 的推断擅自改写已确认的决策。决策发生变化时，应保留旧条目并标记为已被替代，同时添加包含日期和上下文的新决策。
