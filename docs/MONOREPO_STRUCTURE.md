# GNX Monorepo Structure
# GNX Monorepo 目录结构规范

Status: **Confirmed direction for repository organization**. This document defines directory boundaries; it does not require every planned platform or package to be implemented immediately.  
状态：**已确认的仓库组织方向**。本文定义目录边界，但不要求立即实现所有规划中的平台或共享模块。

## 1. Goals and boundaries
## 1. 目标与边界

GNX uses one repository to coordinate multiple independently built clients, shared technology-neutral contracts, the backend, and cross-platform verification. A Monorepo does not mean that every platform must share one codebase, language, runtime, or build system.  
GNX 使用一个仓库协同管理多个独立构建的客户端、与技术栈解耦的共享契约、后端和跨平台验证。Monorepo 不意味着所有平台必须共用一套代码、语言、运行时或构建系统。

Platform-specific UI, native APIs, permissions, packaging, and build configuration belong to the corresponding application under `apps/`.  
平台专属 UI、原生 API、权限、打包方式和构建配置归属于 `apps/` 中对应的应用。

Shared packages should prioritize schemas, API contracts, protocol definitions, test vectors, and genuinely platform-neutral logic. Avoid extracting abstractions before at least two real consumers need them.  
共享模块优先存放 Schema、API 契约、协议定义、测试向量和真正与平台无关的逻辑。至少有两个真实使用方之前，不要为了抽象而提前抽象。

The backend remains a modular application under `backend/`. The directory layout alone does not imply microservices or independent deployment units.  
后端暂时作为模块化应用保留在 `backend/`。目录划分本身不代表采用微服务或独立部署单元。

## 2. Directory ownership
## 2. 目录职责

- `apps/`: independently built platform clients. Current applications: `harmonyos7/`, `macos-sync/` (standalone macOS file sync client), and `macos/` (reserved for the full macOS GNX client). Future platforms are added only when implementation begins.  
  `apps/`：独立构建的平台客户端。当前应用为 `harmonyos7/`、`macos-sync/`（独立 macOS 轻量文件同步客户端）和 `macos/`（预留给完整 macOS 版 GNX 客户端）。未来平台在真正开始实现时再添加。
- `backend/`: GNX Hub backend and its internal modules. Keep it modular; split deployable services only with a demonstrated operational need.  
  `backend/`：GNX Hub 后端及其内部模块。保持模块化，只有出现明确运维需求时才拆分可独立部署的服务。
- `packages/api-contracts/`: canonical API definitions, request/response schemas, error envelopes, and compatibility rules.  
  `packages/api-contracts/`：权威 API 定义、请求/响应 Schema、错误封装和兼容性规则。
- `packages/data-models/`: shared domain record definitions and serialization rules. Platform-native representations may differ while preserving the canonical semantics.  
  `packages/data-models/`：共享领域记录定义与序列化规则。平台原生表示可以不同，但必须保持权威语义一致。
- `packages/sync-protocol/`: synchronization states, revisions, operation identity, idempotency, conflict types, and resolution semantics.  
  `packages/sync-protocol/`：同步状态、版本、操作标识、幂等性、冲突类型和解决语义。
- `packages/agent-protocol/`: GNX-facing agent request, proposal, approval, execution, and result envelopes. Provider-specific adapters remain implementation details.  
  `packages/agent-protocol/`：GNX 面向 Agent 的请求、提案、审批、执行和结果封装。Provider 专属适配器仍属于具体实现细节。
- `packages/test-fixtures/`: sanitized, deterministic fixtures shared by tests across platforms and backend. Never place production personal data or credentials here.  
  `packages/test-fixtures/`：供不同平台和后端测试共享的脱敏、确定性测试数据。不得放入生产个人数据或凭证。
- `tests/integration/`: repository-level tests spanning multiple modules or processes, such as client-to-backend API flows and sync behavior.  
  `tests/integration/`：跨越多个模块或进程的仓库级测试，例如客户端到后端的 API 流程和同步行为。
- `tests/contract/`: compatibility checks ensuring producers and consumers agree on API and event schemas.  
  `tests/contract/`：兼容性检查，确保生产方和消费方遵循一致的 API 与事件 Schema。
- `tests/e2e/`: complete user journeys through a running application and its dependencies.  
  `tests/e2e/`：通过运行中的应用及其依赖验证完整用户旅程。
- `tests/scenarios/`: reusable, implementation-independent business scenarios and expected outcomes.  
  `tests/scenarios/`：可复用、与具体实现无关的业务场景及预期结果。
- `infrastructure/`: CI workflows support files, local development environment definitions, deployment templates, and operational configuration. GitHub Actions workflow definitions themselves remain in `.github/workflows/`.  
  `infrastructure/`：CI 工作流辅助文件、本地开发环境定义、部署模板和运维配置。GitHub Actions 工作流文件本身仍放在 `.github/workflows/`。
- `docs/`: current product, architecture, API, security, and engineering specifications.  
  `docs/`：当前产品、架构、API、安全和工程规范。
- `knowledge/`: research, supporting context, and curated discussion history.  
  `knowledge/`：研究资料、补充背景和精选讨论记录。

## 3. Test placement policy
## 3. 测试放置规则

Unit tests and focused component tests stay with the module or application they test. This keeps local development fast and makes ownership clear.  
单元测试和局部组件测试放在被测模块或应用内部，以保持本地开发效率并明确维护责任。

Repository-level integration tests belong in `tests/integration/` when they verify interactions across module boundaries. Examples include offline outbox delivery, sync conflict resolution, agent approval flows, and file transfer between a client and backend.  
当测试验证跨模块边界的协作时，应放在 `tests/integration/`。例如离线 Outbox 投递、同步冲突解决、Agent 审批流程，以及客户端与后端之间的文件传输。

Contract tests belong in `tests/contract/`. They should validate compatibility against canonical definitions in `packages/api-contracts/` and protocol packages, not duplicate those definitions.  
契约测试放在 `tests/contract/`，应针对 `packages/api-contracts/` 和协议模块中的权威定义验证兼容性，不要重复维护另一份定义。

End-to-end tests belong in `tests/e2e/`. Device-dependent suites should be separated by platform or execution environment, and should not be described as passing unless run on the required target.  
端到端测试放在 `tests/e2e/`。依赖真实设备的测试应按平台或执行环境区分；未经目标设备实际运行，不得声称通过。

Business scenarios in `tests/scenarios/` describe setup, actions, invariants, and expected outcomes. They may later be implemented by different test runners for different platforms.  
`tests/scenarios/` 中的业务场景描述前置条件、操作、不可违反的约束和预期结果。未来可以由不同平台的测试运行器分别实现。

## 4. Cross-platform invariants
## 4. 跨端不变量

- GNX workspace records remain canonical; clients and agents must not silently overwrite newer user changes.  
  GNX 工作空间记录始终是权威数据；客户端和 Agent 不得静默覆盖用户较新的修改。
- Offline local edits must be persisted locally before synchronization is attempted.  
  离线本地修改必须先在本地持久化，再尝试同步。
- Conflicts that cannot be safely merged must be presented for explicit user resolution.  
  无法安全合并的冲突必须交由用户明确处理。
- Agent-proposed consequential changes require the configured approval flow.  
  Agent 提出的重要变更必须遵循已配置的审批流程。
- Provenance, revision, and audit information must be preserved across platform serialization.  
  来源、版本和审计信息必须在跨平台序列化过程中得到保留。

## 5. Tooling policy
## 5. 工具策略

Do not introduce a repository-wide package manager or task orchestrator until there are multiple compatible packages and a concrete workflow that benefits from it. HarmonyOS DevEco/Hvigor and macOS native build systems may remain independent.  
在出现多个兼容的软件包以及明确受益的工作流之前，不要引入全仓库统一包管理器或任务编排工具。HarmonyOS DevEco/Hvigor 与 macOS 原生构建系统可以保持独立。

## 6. Migration notes
## 6. 迁移说明

The initial directory migration moves the existing `harmonyos7/` project to `apps/harmonyos7/` and the existing `mac/` placeholder to `apps/macos/`. Existing backend, docs, knowledge, assets, tools, and DevEco project skill remain in place.  
首次目录迁移将现有 `harmonyos7/` 工程移动到 `apps/harmonyos7/`，并将现有 `mac/` 占位目录移动到 `apps/macos/`。现有 backend、docs、knowledge、assets、tools 和 DevEco 项目技能保持原位。

This is a path-only organization change for the application projects. Re-open the HarmonyOS project from its new root path in DevEco and verify build/signing configuration locally. No build or device test is claimed by this migration.  
本次应用工程调整仅改变目录路径。迁移后需在 DevEco 中从新路径重新打开 HarmonyOS 工程，并在本地检查构建与签名配置。本次迁移不代表已经完成构建或设备测试。
