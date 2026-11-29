# Gravity Nexus (GNX) — 引枢

**Personal AI Workspace / 个人 AI 工作空间**  
**Tagline:** Connect. Coordinate. Control. / **标语：** 连接、协调、掌控。

Gravity Nexus is a user-owned personal workspace that connects AI agents, conversations, tasks, calendar events, files, and devices. It is designed to make agents useful collaborators while keeping the user in control of personal data and consequential actions.  
Gravity Nexus（GNX，引枢）是一个由用户拥有的个人工作空间，用于连接 AI Agent、对话、任务、日历事件、文件和设备。它旨在让 Agent 成为真正有用的协作者，同时确保用户始终掌控个人数据与重要操作。

## Project status / 项目状态

This repository is a multi-platform monorepo. The HarmonyOS 7 client lives in `harmonyos7/`, the macOS client is developed independently in `mac/`, and shared backend services, product specifications, and project knowledge remain at the repository root.  
本仓库采用多平台 monorepo 结构。HarmonyOS 7 客户端位于 `harmonyos7/`，macOS 客户端在 `mac/` 中独立开发，共享后端服务、产品规范和项目知识则保留在仓库根目录。

## Core principle / 核心原则

> The user owns the workspace. Agents are collaborators, not administrators.  
> 用户拥有工作空间。Agent 是协作者，不是管理员。

Workspace data is authoritative in GNX. Agents access it through explicit, permission-scoped APIs. Important changes are proposed first and require user approval before becoming committed workspace data.  
GNX 是工作空间数据的权威来源。Agent 通过明确授权、限定权限范围的 API 访问数据。重要变更必须先以提案形式呈现，并在用户批准后才能写入正式工作空间数据。

## Start here / 从这里开始

- [Product brief / 产品简介](docs/PRODUCT_BRIEF.md)
- [System architecture / 系统架构](docs/SYSTEM_ARCHITECTURE.md)
- [Agent ecosystem and approval flow / Agent 生态与审批流程](docs/AGENT_ECOSYSTEM.md)
- [Data model / 数据模型](docs/DATA_MODEL.md)
- [Security and permissions / 安全与权限](docs/SECURITY_AND_PERMISSIONS.md)
- [Design guidelines / 设计规范](docs/DESIGN_GUIDELINES.md)
- [Roadmap / 路线图](docs/ROADMAP.md)
- [Decision log / 决策记录](docs/DECISIONS.md)
- [Knowledge base guide / 知识库指南](knowledge/README.md)
- [Discussion index / 讨论索引](knowledge/DISCUSSIONS.md)
- [Design notes / 设计笔记](knowledge/DESIGN_NOTES.md)
- [Technical research / 技术研究](knowledge/TECHNICAL_RESEARCH.md)
- [Open questions / 待解决问题](knowledge/OPEN_QUESTIONS.md)
- [Curated chat history index / 精选讨论记录索引](knowledge/CHAT_HISTORY.md)
- [AI contributor instructions / AI 协作者规则](AGENTS.md)
- [DevEco Code project skill / DevEco Code 项目技能](.deveco/skills/gnx-context/SKILL.md)

## Platform projects / 平台工程

- [HarmonyOS 7 client / HarmonyOS 7 客户端](harmonyos7/README.md)
- [macOS client / macOS 客户端](mac/README.md)

Each platform owns its application code and build configuration. Shared APIs, data contracts, product decisions, and architecture documents are maintained at the repository root.  
每个平台独立维护自己的应用代码与构建配置。共享 API、数据契约、产品决策和架构文档统一在仓库根目录维护。

## Initial technology direction / 初步技术方向

- HarmonyOS client: ArkTS + ArkUI.  
  HarmonyOS 客户端：采用 ArkTS + ArkUI。
- Workspace backend: Node.js, REST API, with WebSocket/event delivery where useful.  
  工作空间后端：采用 Node.js，提供 REST API，并在适用场景使用 WebSocket/事件推送。
- Data: PostgreSQL as the intended shared source of truth; SQLite may be used for isolated local prototyping.  
  数据层：计划以 PostgreSQL 作为共享权威数据源；独立本地原型可使用 SQLite。
- Agent integrations: provider adapters, beginning with OpenClaw.  
  Agent 集成：通过 Provider 适配器接入，初期从 OpenClaw 开始。
- File storage: a separate storage node with controlled APIs and synchronization clients.  
  文件存储：使用独立存储节点，并通过受控 API 和同步客户端访问。
- Deployment: start as a modular monolith; split services only when justified.  
  部署架构：初期采用模块化单体，只有在确有必要时才拆分服务。

These are working decisions and constraints, not a claim that implementation or device compatibility has already been verified.  
以上属于当前技术方向和约束，并不代表相关功能已经实现或设备兼容性已经验证。

## Repository structure / 仓库结构

```text
.
├── AGENTS.md
├── README.md
├── docs/
│   ├── PRODUCT_BRIEF.md
│   ├── SYSTEM_ARCHITECTURE.md
│   ├── AGENT_ECOSYSTEM.md
│   ├── DATA_MODEL.md
│   ├── SECURITY_AND_PERMISSIONS.md
│   ├── DESIGN_GUIDELINES.md
│   ├── ROADMAP.md
│   └── DECISIONS.md
├── knowledge/
│   ├── README.md
│   ├── DISCUSSIONS.md
│   ├── DESIGN_NOTES.md
│   ├── TECHNICAL_RESEARCH.md
│   ├── OPEN_QUESTIONS.md
│   └── CHAT_HISTORY.md
└── .deveco/
    └── skills/
        └── gnx-context/
            └── SKILL.md
```

## Documentation language / 文档语言

All project documentation should use paragraph-level bilingual formatting: English first, followed immediately by the corresponding Chinese translation. Keep code, identifiers, API names, commands, and established technical terms unchanged when translation would reduce precision.  
所有项目文档均采用段落级双语格式：英文在前，紧接对应的中文翻译。若翻译会降低准确性，则代码、标识符、API 名称、命令和既有技术术语保留原文。

The Chinese text is the primary reading aid for the user; the English text supports technical interoperability and AI coding tools. Keep both versions semantically aligned.  
中文是面向用户的主要阅读文本；英文用于技术协作和 AI 编程工具的兼容性。两种语言必须保持语义一致。
