# Product Brief — Gravity Nexus (GNX) / 引枢
# 产品简介 — Gravity Nexus（GNX）/ 引枢

## 1. Product definition / 产品定义

Gravity Nexus is a personal AI workspace that connects the user's agents, conversations, tasks, calendar, files, and devices in one user-controlled environment.  
Gravity Nexus 是一个个人 AI 工作空间，将用户的 Agent、对话、任务、日历、文件和设备连接到一个由用户掌控的统一环境中。

It is not merely a chatbot interface or an agent launcher. It is the coordination layer where personal context and work artifacts are organized, inspected, edited, synchronized, and safely acted upon.  
它不仅是一个聊天界面或 Agent 启动器，更是一个协调层，用于组织、查看、编辑、同步个人上下文与工作资料，并在安全可控的前提下执行操作。

**Positioning:** Personal AI Workspace  
**产品定位：** 个人 AI 工作空间

**Brand:** Gravity Nexus  
**品牌名称：** Gravity Nexus

**Short name:** GNX  
**简称：** GNX

**Chinese name:** 引枢  
**中文名称：** 引枢

**Tagline:** Connect. Coordinate. Control. / 连接一切，协调万物。  
**品牌标语：** Connect. Coordinate. Control. / 连接一切，协调万物。

## 2. Product promise / 产品承诺

- Talk to the user's chosen AI agents through a consistent workspace.  
  通过统一的工作空间与用户选择的 AI Agent 对话。
- Turn natural-language intent into structured tasks, events, and file operations.  
  将自然语言意图转化为结构化任务、日历事件和文件操作。
- Coordinate specialist agents while keeping the user in the approval loop.  
  协调不同专业 Agent，同时确保用户始终参与审批。
- Keep workspace data available across HarmonyOS, macOS, and Windows devices.  
  让工作空间数据能够在 HarmonyOS、macOS 和 Windows 设备之间使用。
- Let the user inspect and manually change every important record.  
  允许用户查看并手动修改每一项重要记录。

## 3. Primary experience / 核心使用场景

A user discusses a restaurant with an agent and says: "Arrange this for tomorrow after work."  
用户与 Agent 讨论一家餐厅，随后说：“帮我安排明天下班后去。”

The system should:  
系统应当：

1. Resolve the reference using the conversation context.  
   根据当前对话上下文，识别“这家餐厅”具体指什么。
2. Check the user's calendar for conflicts.  
   检查用户日历，确认是否存在时间冲突。
3. Estimate travel time and identify a suitable departure time, using available authorized services.  
   使用当前可用且已获授权的服务估算路程时间，并确定合适的出发时间。
4. Prepare a structured event proposal with venue, time, route details, and source context.  
   生成结构化日程提案，包含地点、时间、路线信息和来源上下文。
5. Show the proposal for user review and editing.  
   将提案展示给用户审核和修改。
6. Only after confirmation, create the event in GNX Calendar.  
   只有在用户确认后，才在 GNX Calendar 中创建事件。
7. Synchronize it to the HarmonyOS system calendar when configured.  
   在完成相关配置后，将事件同步到 HarmonyOS 系统日历。
8. Show the location and allow the user to open navigation in a supported map app.  
   展示地点，并允许用户在受支持的地图应用中打开导航。
9. Accept later changes such as changing the time, moving the venue, or leaving earlier.  
   支持后续调整，例如修改时间、更换地点或提前出发。

This is a target workflow, not a claim that these integrations are already implemented.  
这是目标工作流程，并不代表这些集成目前已经实现。

## 4. Product areas / 产品模块

- **Home:** today's overview, upcoming events, pending approvals, active tasks, and shortcuts.  
  **首页：** 今日概览、即将到来的日程、待审批事项、进行中的任务和快捷入口。
- **Agent:** multi-session conversations, streaming responses, tool activity, task progress, attachments, and approval cards.  
  **Agent：** 多会话对话、流式响应、工具活动、任务进度、附件和审批卡片。
- **Calendar:** month/week/day views, event details, locations, travel context, and system-calendar synchronization.  
  **日历：** 月/周/日视图、事件详情、地点、出行上下文和系统日历同步。
- **Files:** synchronized folders, device locations, transfers, versions, and conflict resolution.  
  **文件：** 同步文件夹、设备位置、文件传输、版本管理和冲突处理。
- **Tasks:** pending, running, completed, failed, and approval-required work.  
  **任务：** 待处理、运行中、已完成、失败和需要审批的工作。

Initial bottom navigation proposal: Home, Agent, Calendar, Files, Tasks. Validate through prototyping.  
初步底部导航方案为：Home（首页）、Agent、Calendar（日历）、Files（文件）和 Tasks（任务）。该方案仍需通过原型验证。

## 5. Users and devices / 用户与设备

The initial product is for one primary user and their trusted devices. The first client target is MateBook Fold S running HarmonyOS. HarmonyOS tablets are also required. macOS and Windows participate in file synchronization and workspace workflows.  
产品初期面向一位主要用户及其可信设备。首个客户端目标是运行 HarmonyOS 的 MateBook Fold S，同时需要兼容 HarmonyOS 平板。macOS 和 Windows 设备也将参与文件同步及工作空间流程。

A shared ArkTS/ArkUI business layer is preferred where supported, with responsive layouts and device-capability adapters. Same OS branding/version does not guarantee identical APIs, permissions, window behavior, or background execution; verify on actual devices.  
在平台支持的前提下，优先复用 ArkTS/ArkUI 业务层，并通过响应式布局和设备能力适配器处理差异。相同的系统品牌或版本并不意味着 API、权限、窗口行为或后台执行能力完全一致，必须在真实设备上验证。

## 6. Non-goals for the first milestone / 首个里程碑暂不追求的目标

- A public multi-tenant SaaS product.  
  面向公众的多租户 SaaS 产品。
- Autonomous agents with unrestricted access.  
  拥有不受限制访问权限的自主 Agent。
- A complex microservice fleet.  
  复杂的微服务集群。
- A custom map/navigation engine.  
  自研地图或导航引擎。
- Replacing each provider's native conversation history.  
  替代各个 Agent Provider 原生的对话历史系统。
- A polished dashboard before the core end-to-end workflow works.  
  在核心端到端流程尚未跑通前，优先制作完整精美的仪表盘。

## 7. Success criteria / 成功标准

The first meaningful success is a complete, inspectable workflow: HarmonyOS client connects to GNX services and an OpenClaw agent; the agent proposes a calendar event; the user edits and approves it; GNX stores it; and configured system-calendar synchronization is verified. The next proof is a file uploaded from HarmonyOS and accessed from Mac and Windows through the same storage system.  
首个有意义的成功标准，是跑通一条完整且可检查的工作流程：HarmonyOS 客户端连接 GNX 服务和 OpenClaw Agent；Agent 提出日程事件；用户修改并批准；GNX 保存事件；随后验证已配置的系统日历同步。下一项验证目标，是从 HarmonyOS 上传文件，并通过同一套存储系统在 Mac 和 Windows 上访问该文件。
