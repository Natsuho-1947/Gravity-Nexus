# Review History
# 审查历史记录

This document records verified pull request reviews, post-merge findings, accepted scope, and required follow-up items. Only verified repository states, commit SHAs, and observed command results are recorded here.  
本文件记录已核实的 Pull Request 审查记录、合入后发现的问题、已确认通过的范围以及后续必须跟进的事项。本文仅记录经过核实的仓库状态、commit SHA 与实测命令结果。

---

## Baseline Review: `main` @ `7321b86` (2026-12-11, Gemini)
## 基线审查：`main` @ `7321b86`（2026-12-11，Gemini）

- **Reviewer / 审查者:** Gemini  
- **Baseline / 审查基线:** `main` @ `7321b86` (includes PR #11 `5bdda73`, PR #12 `a6e5d26`, PR #13 `7321b86`)  
- **Status / 状态:** Follow-up fixes required (tracked in `fix/schedule-sync-and-calendar` Draft PR) / 需要后续修复（跟踪于 `fix/schedule-sync-and-calendar` Draft PR）

### Previously Verified & Merged Scope (Do Not Re-Review Without Regression Evidence)
### 已审查合并范围（无回归证据时不重复审查）

- **PR #11** (`feature/schedule-entity`, head `1c218db`, merged `5bdda73`): Standalone `Schedule` data model, `SyncSchema` 3-branch guard, `ReliableStore.setNumbersBatch`, 9-step backend entity-type pipeline, `UnifiedTasks` migration state machine v2 + 10-point fault injection and remote-registry backfill verification.  
  **PR #11**（`feature/schedule-entity`，HEAD `1c218db`，合并 `5bdda73`）：独立 `Schedule` 数据模型、`SyncSchema` 三分支保护、`ReliableStore.setNumbersBatch`、服务端九步实体类型守卫管线、`UnifiedTasks` 迁移状态机 v2 + 10 点故障注入与远端核验回填。
- **PR #12** (`fix/schedule-conflict-resolution`, head `138b560`, merged `a6e5d26`): Composite-key `(entityType, entityId)` schedule conflict resolution (`keep`/`take`), `hasQueuedDeleteFor` excluding `rejected` entries, immediate persistence of synthesized `completed` migration records, and source re-deletion convergence.  
  **PR #12**（`fix/schedule-conflict-resolution`，HEAD `138b560`，合并 `a6e5d26`）：日程复合键冲突解决（keep/take）、`hasQueuedDeleteFor` 排除 `rejected` 条目、合成 `completed` 迁移记录立即落盘及源删除再收敛。
- **PR #13** (`docs/activate-gemini-co-coordinator`, head `57c57d2`, merged `7321b86`): Bilingual collaboration docs aligned with GPT ↔ Gemini peer co-coordination and `Schedule.ets` strict `startTime < endTime` validation.  
  **PR #13**（`docs/activate-gemini-co-coordinator`，HEAD `57c57d2`，合并 `7321b86`）：双语协作文档对齐 GPT ↔ Gemini 平级协同协调与 `Schedule.ets` 严格 `startTime < endTime` 校验。

### Post-Merge Findings Requiring Fix (`fix/schedule-sync-and-calendar`)
### 合入后发现的待修复问题（`fix/schedule-sync-and-calendar`）

| Severity | Area | Finding | Location |
|---|---|---|---|
| **P1-1** | `CalendarPage` quest panel write routing | All quest-panel mutations (`mutateProject`, `removeProject`, `markDone`, `batchComplete`, `batchRemove`) hardcode `ProjectStore.updateOne`/`deleteOne`, silently no-oping on standalone `Schedule` items loaded via `loadProjectsAndSchedules()`. Also `cc`/`ccSent` assumes `Project` string arrays rather than `Schedule.cc` (`PersonRef[]`). | `apps/harmonyos7/entry/src/main/ets/pages/CalendarPage.ets` (L631–809, L863–1153) |
| **P1-1** | 日历任务栏写路径分流 | 日历任务栏全部写方法硬编码调用 `ProjectStore.updateOne`/`deleteOne`，导致通过 `loadProjectsAndSchedules()` 载入的独立 `Schedule` 操作静默失效；且任务栏 `cc`/`ccSent` 沿用项目字符串数组模型，与 `Schedule.cc`（`PersonRef[]`）不兼容。 | `apps/harmonyos7/entry/src/main/ets/pages/CalendarPage.ets`（L631–809, L863–1153） |
| **P1-2** | `Schedule` down-sync & `SyncCoordinator` | `ProjectStore.downSync()` skips all records where `entityResolved(r.entityType) !== 'project'` and then advances `lastSeenRegistryRev`, causing remote `schedule` creations/updates/tombstones to be ignored permanently. No unified `SyncCoordinator` exists yet; `ScheduleStore` mutations do not trigger `drainOutbox()` directly. | `apps/harmonyos7/entry/src/main/ets/model/Project.ets` (L550–617), `Schedule.ets` (L98–309) |
| **P1-2** | `Schedule` 下行同步与 `SyncCoordinator` | `ProjectStore.downSync()` 跳过非 `'project'` 记录后直接推进 `lastSeenRegistryRev`，导致远端 `schedule` 变更被永久跳过；尚无统一 `SyncCoordinator`，`ScheduleStore` 写操作自身也不触发 `drainOutbox()`。 | `apps/harmonyos7/entry/src/main/ets/model/Project.ets`（L550–617）、`Schedule.ets`（L98–309） |
| **P1-3** | `Schedule` overdue audit & `ActivityPage` entityType | `ProjectStore.checkOverdue()` only scans `ProjectStore.load()`, so overdue standalone `Schedule` items never emit `system:overdue` events. `ActivityPage` neither displays nor filters by `entityType`, omits `entityType` in JSONL export filters, and lacks `fieldLabel()` mappings for `Schedule` fields. | `Project.ets` (L355–368), `EntryAbility.ets` (L28, L63), `ActivityPage.ets` (L101–133, L299–362), `Sync.ets` (L79–102, L359–421) |
| **P1-3** | 日程超时巡检与 `ActivityPage` 实体区分 | `ProjectStore.checkOverdue()` 仅扫描项目，独立日程不产生 `system:overdue` 审计事件；`ActivityPage` 未展示也未按 `entityType` 筛选（含 JSONL 导出筛选），且 `fieldLabel()` 缺少日程字段映射。 | `Project.ets`（L355–368）、`EntryAbility.ets`（L28, L63）、`ActivityPage.ets`（L101–133, L299–362）、`Sync.ets`（L79–102, L359–421） |
| **P2-1** | Backend test temp dir portability | `backend/test/server.test.js` hardcodes `/data/storage/el2/base/temp/deveco/...`, causing all 12 tests to fail with `ENOENT` in `before()` on macOS/CI. | `backend/test/server.test.js` (L25) |
| **P2-1** | 后端测试临时目录可移植性 | `backend/test/server.test.js` 硬编码设备专属路径 `/data/storage/el2/base/temp/deveco/...`，导致 macOS/CI 下 `node --test` 12 条用例全部在 `before()` 钩子因 `ENOENT` 失败。 | `backend/test/server.test.js`（L25） |
| **P2-2** | Cold-start async sync & search refresh | `Index.aboutToAppear()` only updates `this.searchProjects` after `downSync()` + migration; `HomePage` / `CalendarPage` do not auto-refresh when cold-start async sync completes after mount, and sidebar `searchProjects` does not refresh after in-app edits. | `Index.ets` (L44–97), `HomePage.ets` (L23–45), `CalendarPage.ets` (L179–201) |
| **P2-2** | 冷启动异步同步与搜索刷新 | `Index.aboutToAppear()` 在 `downSync()` + 迁移完成后仅刷新 `searchProjects`，若 `HomePage` / `CalendarPage` 已先挂载则不会自动刷新；应用内增删改后侧边栏 `searchProjects` 也不会同步更新。 | `Index.ets`（L44–97）、`HomePage.ets`（L23–45）、`CalendarPage.ets`（L179–201） |

### Verification Executed During Baseline Review
### 基线审查已执行验证

- `node --test backend/test/server.test.js` on macOS: **0/12 passed, 12 failed** (`ENOENT: no such file or directory, mkdir '/data/storage/el2/base/temp/deveco/...'`).
- `node --test backend/test/server.test.js`（macOS 环境）：**0/12 通过，12 失败**（`before()` 创建硬编码目录报 `ENOENT`）。
- ArkTS compilation / `ohosTest` / Fold S device tests: **Not run** on macOS (awaiting DevEco Code / GLM execution on Fold S).
- ArkTS 编译 / `ohosTest` / Fold S 真机测试：macOS 环境**未运行**（待 DevEco Code / GLM 在 Fold S 上执行）。

---

## PR #14 Review & Merge: `main` @ `853a86c` (2026-12-12, Gemini)
## PR #14 审查与合并：`main` @ `853a86c`（2026-12-12，Gemini）

- **Reviewer / 审查者:** Gemini（复核确认合入）  
- **PR / 分支**: [#14](https://github.com/Natsuho-1947/Gravity-Nexus/pull/14) `fix/schedule-sync-and-calendar` @ `cd01ed8` → merged `853a86c`  
- **Status / 状态:** **Approved & Merged by user** / **已通过并经用户合并**

### Verified Scope (Do Not Re-Review Without Regression Evidence)
### 已核实通过范围（无回归证据时不重复审查）

- **P1-1**（`CalendarPage.ets` / `UnifiedTasks.ets`）：`isStandaloneSchedule` / `questUpdate` / `questMarkDone` / `questDelete` 按 `ScheduleStore.scheduleById(id)` 真实存储归属分流，白名单回写不破坏 `Schedule.cc`；旧版 CC 选择器对独立日程隐藏并引导至日程页。
- **P1-2**（`SyncCoordinator.ets` / `Project.ets` / `Schedule.ets`）：`downSync()` 单次遍历按 `entityResolved` 分发 project/schedule；未知类型隔离；`syncSuspended()` 门控完整；`ScheduleStore` 写操作统一触发非阻塞 `drainOutbox()`；`SYNC_SCHEMA_VERSION` 未变。
- **P1-3**（`Schedule.ets` / `EntryAbility.ets` / `ActivityPage.ets` / `Sync.ets`）：`ScheduleStore.checkOverdue()` 全入口接线并以 `'schedule|id|date'` 持久化去重；实体类型徽标/筛选/JSONL `entityTypeFilter`/日程字段中文映射补全。
- **P2-1**（`backend/test/server.test.js`）：`os.tmpdir()` + `GNX_TEST_DATA_DIR`/`GNX_TEST_PORT`；Gemini macOS 实测 `node --test backend/test/server.test.js` 12/12 通过。
- **P2-2**（`gnx_data_tick`）：`Index` / `HomePage` / `CalendarPage` 联动刷新。

### Verification Executed
### 已执行验证

- DevEco / GLM on Fold S: `check_ets_files` 0 diagnostics, `devecocli build` (entry default + entry@ohosTest) BUILD SUCCESSFUL, `aa test` ohosTest **78/78 pass** (incl. new `ScheduleSync.test.ets` × 17), backend `node --test test/server.test.js` **12/12 pass**.
- Gemini on macOS: backend `node --test backend/test/server.test.js` **12/12 pass**.
- DevEco / GLM（Fold S）：`check_ets_files` 0 诊断、`devecocli build`（entry default + entry@ohosTest）成功、`aa test` ohosTest **78/78**（含新增 `ScheduleSync.test.ets` 17 条）、backend `node --test test/server.test.js` **12/12**。
- Gemini（macOS）：backend `node --test backend/test/server.test.js` **12/12 通过**。

### Non-Blocking Follow-ups (P3, no contract change)
### 非阻塞后续项（P3，不改契约）

1. `bumpDataTick()` 改单调递增计数，避免同毫秒连写不触发 `@Watch`；`Index.ets` 迁移完成后可顺带 `bumpDataTick()`。
2. `CalendarPage.collapseCard` 对独立日程跳过 `cc -> ccSent` 检查，避免空转 `mutateProject`。
3. `SyncCoordinator.mergeScheduleRecords` 采纳更新时补字段级 `diffFields` 与 `lastModifiedBy` 字符串类型防御。
