![Gravity Nexus (GNX) — Personal AI Workspace](assets/brand/github-cover.png)

# Gravity Nexus (GNX) — 引枢

**Personal AI Workspace / 个人 AI 工作空间**  
**Tagline:** Connect. Coordinate. Control. / **标语：** 连接、协调、掌控。

Gravity Nexus is a user-owned personal workspace that connects AI agents, conversations, tasks, calendar events, files, and devices. It is designed to make agents useful collaborators while keeping the user in control of personal data and consequential actions.  
Gravity Nexus（GNX，引枢）是一个由用户拥有的个人工作空间，用于连接 AI Agent、对话、任务、日历事件、文件和设备。它旨在让 Agent 成为真正有用的协作者，同时确保用户始终掌控个人数据与重要操作。

## Project status / 项目状态

This repository uses a multi-platform Monorepo structure: independent clients live under `apps/`, shared contracts and cross-platform modules under `packages/`, and repository-level tests under `tests/`. The backend remains a modular application under `backend/`.  
本仓库采用多平台 Monorepo 结构：独立客户端位于 `apps/`，共享契约与跨平台模块位于 `packages/`，仓库级测试位于 `tests/`。后端暂时保留为 `backend/` 下的模块化应用。

## Core principle / 核心原则

> The user owns the workspace. Agents are collaborators, not administrators.  
> 用户拥有工作空间。Agent 是协作者，不是管理员。

Workspace data is authoritative in GNX. Agents access it through explicit, permission-scoped APIs. Important changes are proposed first and require user approval before becoming committed workspace data.  
GNX 是工作空间数据的权威来源。Agent 通过明确授权、限定权限范围的 API 访问数据。重要变更必须先以提案形式呈现，并在用户批准后才能写入正式工作空间数据。

## Start here / 从这里开始

- [Monorepo structure / Monorepo 结构](docs/MONOREPO_STRUCTURE.md)
- [Product brief / 产品简介](docs/PRODUCT_BRIEF.md)
- [System architecture / 系统架构](docs/SYSTEM_ARCHITECTURE.md)
- [Agent ecosystem and approval flow / Agent 生态与审批流程](docs/AGENT_ECOSYSTEM.md)
- [Data model / 数据模型](docs/DATA_MODEL.md)
- [Security and permissions / 安全与权限](docs/SECURITY_AND_PERMISSIONS.md)
- [Synchronization and audit specification / 同步与审计规范](docs/SYNC_AND_AUDIT_SPEC.md)
- [Design guidelines / 设计规范](docs/DESIGN_GUIDELINES.md)
- [Roadmap / 路线图](docs/ROADMAP.md)
- [Decision log / 决策记录](docs/DECISIONS.md)
- [Review history / 审查历史记录](docs/REVIEW_HISTORY.md)
- [Knowledge base guide / 知识库指南](knowledge/README.md)
- [AI contributor instructions / AI 协作者规则](AGENTS.md)
- [Multi-agent development workflow / 多智能体协同开发工作流](ai-collaboration/README.md)
- [DevEco Code project skill / DevEco Code 项目技能](.deveco/skills/gnx-context/SKILL.md)

## Applications / 客户端应用

- [HarmonyOS 7 client / HarmonyOS 7 客户端](apps/harmonyos7/README.md)
- [macOS client / macOS 客户端](apps/macos/README.md)

Each platform owns its application code and build configuration. Platform-specific UI, system integrations, and native dependencies stay inside the corresponding app.  
每个平台独立维护自己的应用代码与构建配置。平台专属 UI、系统集成和原生依赖保留在对应应用目录内。

## Shared modules / 共享模块

The `packages/` directory is the home for technology-neutral contracts, schemas, protocol definitions, and reusable cross-platform assets. Do not force ArkTS and Swift application code into a shared runtime merely to claim code reuse.  
`packages/` 用于存放与平台技术栈解耦的接口契约、数据 Schema、协议定义和可复用跨端资产。不要为了追求代码复用而强行让 ArkTS 与 Swift 应用代码运行在同一套运行时中。

## Backend and architecture / 后端与架构

- Workspace backend: Node.js, REST API, with WebSocket/event delivery where useful.  
  工作空间后端：采用 Node.js，提供 REST API，并在适用场景使用 WebSocket/事件推送。
- Agent integrations: provider adapters, beginning with OpenClaw.  
  Agent 集成：通过 Provider 适配器接入，初期从 OpenClaw 开始。
- File storage: a separate storage node with controlled APIs and synchronization clients.  
  文件存储：使用独立存储节点，并通过受控 API 和同步客户端访问。
- Deployment: start as a modular monolith; split services only when justified.  
  部署架构：初期采用模块化单体，只有在确有必要时才拆分服务。

These are working directions, not a claim that implementation or device compatibility has already been verified.  
以上属于当前技术方向，并不代表相关功能已经实现或设备兼容性已经验证。

## Repository structure / 仓库结构

```text
.
├── apps/
│   ├── harmonyos7/       # HarmonyOS 7 client / HarmonyOS 7 客户端
│   └── macos/            # macOS client / macOS 客户端
├── backend/              # Modular backend / 模块化后端
├── packages/
│   ├── api-contracts/    # API schemas and contracts / API Schema 与契约
│   ├── data-models/      # Shared data definitions / 共享数据定义
│   ├── sync-protocol/    # Sync and conflict protocol / 同步与冲突协议
│   ├── agent-protocol/   # Agent interoperability / Agent 互操作协议
│   └── test-fixtures/    # Shared test data / 共享测试数据
├── tests/
│   ├── integration/      # Cross-module integration / 跨模块集成测试
│   ├── contract/         # API and schema compatibility / API 与 Schema 兼容性测试
│   ├── e2e/              # End-to-end tests / 端到端测试
│   └── scenarios/        # Reusable business scenarios / 可复用业务场景
├── infrastructure/       # CI and deployment assets / CI 与部署资产
├── docs/                 # Product and engineering specifications / 产品与工程规范
├── knowledge/            # Research and discussion context / 研究与讨论资料
├── assets/               # Brand and shared assets / 品牌与共享资源
├── tools/                # Developer utilities / 开发工具
├── AGENTS.md
└── README.md
```

## Test placement / 测试放置规则

Unit tests stay beside the module they test. Repository-level integration, contract, end-to-end, and cross-device scenario tests live under `tests/`. A test should be placed according to the behavior boundary it verifies, not merely the language used.  
单元测试放在被测模块附近。仓库级集成测试、契约测试、端到端测试和跨设备场景测试统一放在 `tests/`。测试位置应由它验证的行为边界决定，而不是仅由使用的编程语言决定。

## Documentation language / 文档语言

All project documentation should use paragraph-level bilingual formatting: English first, followed immediately by the corresponding Chinese translation. Keep code, identifiers, API names, commands, and established technical terms unchanged when translation would reduce precision.  
所有项目文档均采用段落级双语格式：英文在前，紧接对应的中文翻译。若翻译会降低准确性，则代码、标识符、API 名称、命令和既有技术术语保留原文。

The Chinese text is the primary reading aid for the user; the English text supports technical interoperability and AI coding tools. Keep both versions semantically aligned.  
中文是面向用户的主要阅读文本；英文用于技术协作和 AI 编程工具的兼容性。两种语言必须保持语义一致。
