# Gravity Nexus (GNX) — 引枢

**Personal AI Workspace**  
**Tagline:** Connect. Coordinate. Control.  
**中文释义：** 连接一切，协调万物。

Gravity Nexus is a user-owned personal workspace that connects AI agents, conversations, tasks, calendar events, files, and devices. It is designed to make agents useful collaborators while keeping the user in control of personal data and consequential actions.

## Project status

This repository contains the initial product definition, architecture principles, agent operating rules, implementation roadmap, and curated project knowledge. It is a planning baseline, not yet a runnable application.

## Core principle

> The user owns the workspace. Agents are collaborators, not administrators.

Workspace data is authoritative in GNX. Agents access it through explicit, permission-scoped APIs. Important changes are proposed first and require user approval before becoming committed workspace data.

## Start here

- [Product brief](docs/PRODUCT_BRIEF.md)
- [System architecture](docs/SYSTEM_ARCHITECTURE.md)
- [Agent ecosystem and approval flow](docs/AGENT_ECOSYSTEM.md)
- [Data model](docs/DATA_MODEL.md)
- [Security and permissions](docs/SECURITY_AND_PERMISSIONS.md)
- [Design guidelines](docs/DESIGN_GUIDELINES.md)
- [Roadmap](docs/ROADMAP.md)
- [Decision log](docs/DECISIONS.md)
- [Knowledge base guide](knowledge/README.md)
- [Discussion index](knowledge/DISCUSSIONS.md)
- [Design notes](knowledge/DESIGN_NOTES.md)
- [Technical research](knowledge/TECHNICAL_RESEARCH.md)
- [Open questions](knowledge/OPEN_QUESTIONS.md)
- [Curated chat history index](knowledge/CHAT_HISTORY.md)
- [AI contributor instructions](AGENTS.md)
- [DevEco Code project skill](.deveco/skills/gnx-context/SKILL.md)

## Initial technology direction

- HarmonyOS client: ArkTS + ArkUI.
- Workspace backend: Node.js, REST API, with WebSocket/event delivery where useful.
- Data: PostgreSQL as the intended shared source of truth; SQLite may be used for isolated local prototyping.
- Agent integrations: provider adapters, beginning with OpenClaw.
- File storage: a separate storage node with controlled APIs and synchronization clients.
- Deployment: start as a modular monolith; split services only when justified.

These are working decisions and constraints, not a claim that implementation or device compatibility has already been verified.

## Repository structure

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

## Language

Product and engineering documentation is maintained primarily in English for tooling interoperability, with Chinese explanations where they improve clarity. User-facing product language should support Chinese first.
