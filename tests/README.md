# GNX Test Strategy
# GNX 测试策略

Keep unit and focused component tests next to the code they test. Use this directory for repository-level verification across modules, processes, platforms, and user journeys.

单元测试和局部组件测试放在被测代码附近。本目录用于管理跨模块、跨进程、跨平台和完整用户旅程的仓库级验证。

- `integration/`: interactions across module or process boundaries. / 跨模块或进程边界的协作测试。
- `contract/`: API and event schema compatibility. / API 与事件 Schema 兼容性测试。
- `e2e/`: complete flows through running applications. / 通过运行中应用验证完整流程。
- `scenarios/`: reusable business setup, actions, invariants, and expected outcomes. / 可复用业务场景的前置条件、操作、约束和预期结果。

A directory existing does not mean tests already exist or pass. Record the actual command, environment, and result for every verification run.

目录存在不代表测试已经编写或通过。每次验证都应记录实际执行的命令、环境和结果。
