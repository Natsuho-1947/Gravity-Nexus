/**
 * PR #11 回归测试：迁移状态机 v2 故障注入套件 + 三轮迁移门/旧版回填（真实生产写入路径）。
 * PR #11 regression — migration state machine v2 fault injection + round-3 gate/backfill.
 *
 * 覆盖：
 * - 状态机 v2（二轮修复②，A–F 六种中断恢复）：10 个持久化边界逐点故障注入
 *   （MigrationCrashPoint：started/scheduleWrite/upsertEnqueue/upsertActivity/
 *   upsertMarker/deleteEnqueue/deleteActivity/deleteMarker/projectDelete/completed）
 *   ——第一次调用在真实生产写入路径上于该点抛出中断，第二次调用恢复，
 *   逐点验证七条收敛判据（见 assertConverged）；
 * - 迁移门（三轮 P1-1）：Promise settle ≠ 投递成功——DrainSubmitHook 注入
 *   /agent/tasks/ops 响应，走真实投递管线（组包/出队/冲突登记）覆盖：
 *   网络失败推迟 / 服务端 conflict 推迟 / 响应缺结果残留待处理推迟 /
 *   全部成功对账后迁移 / 推迟后下次启动恢复 / 同步暂停推迟；
 * - 迁移门（四轮 P1-1）：服务端 invalid（协议拒绝）≠ 成功对账——REJECTED 与
 *   网络失败区分；invalid 条目隔离保留在 Outbox（不静默丢弃用户修改），
 *   本轮与下次启动迁移均推迟（迁移门不失忆）；
 * - 旧版副本回填（三轮 P1-2 → 四轮 P1-2）：副本存在 ≠ upsert 已投递；四轮起
 *   本地证据（create 审计、revision>1）不再单独作为远端成功证据——旧版副本由
 *   迁移门经远端登记表核对（RemoteRegistryHook 注入，核对 Schedule ID、
 *   entityType、revision）：远端缺失 → 补齐 upsert+墓碑 / 远端匹配 → 不重放 /
 *   类型或版本不匹配 → 登记冲突快照不盲目覆盖、迁移推迟 / 登记表不可达 →
 *   不删源不标记完成、推迟重查；在队 upsert op（迟早投递）免补不双入队；
 * - 旧版 started 记录（五轮 P1）：状态机 v1 时代落盘的 started 记录（原始 JSON
 *   模拟，缺 sourceRev/opId/marker 字段——归一化路径）与旧版副本同一套证据规则：
 *   Activity/revision/副本存在均非远端成功证据；迁移门远端核验（RemoteRegistryHook）
 *   覆盖 源已删/源仍在 两分支：远端缺失 → 补齐 upsert 后才收敛 / 远端匹配 →
 *   不重放 / 类型不匹配、远端墓碑、revision 倒挂 → 冲突登记推迟不覆盖 / 不可达
 *   → 推迟保留恢复可达后收敛；
 * - 新状态机记录回归（五轮 P1）：marker 可靠落盘 + upsert 在队 → 不双入队；
 *   marker 完整 + upsert 已投递出队 → 不重复制造 upsert；重复启动幂等——
 *   v2 记录不触发远端核验（本地 marker + 确定性 opId + 排水语义自洽）。
 * - completed 记录且副本已失时源 Project 重现（陈旧远端数据）：只补删不重建——
 *   用户已删的 Schedule 不被恢复；
 * - D 态防御（旧路径排序：源实体已删而墓碑未入队，v1 记录缺新字段）：恢复补齐
 *   墓碑与 upsert，不丢墓碑、不重复。
 * - PR #12 审查修复回归：completed 记录 + 源 Project 重现（陈旧远端数据）的
 *   再收敛三态——旧墓碑已投递出队 → 新 UUID 墓碑重新入队（不复用旧 opId）/
 *   旧墓碑仍在队 → 不重复入队只删本地源；无记录裁决合成的 completed 记录
 *   立即持久化（重启可读），源重现时不重建已让位副本、生成新源删除墓碑。
 * - 六轮审查修复回归：hasQueuedDeleteFor 排除 rejected 隔离条目（服务端拒绝过
 *   的操作不会再次投递，不得视为有效在队墓碑）——rejected 墓碑 + 源重现 →
 *   重新安排有效删除操作且隔离记录保留；conflicted/pending 墓碑照常防双入队。
 *
 * 测试环境：ReliableStore 未 init → setString 仅写 AppStorage（纯内存环境）；
 * v2 迁移不经 createOne/deleteOne（不触网、不触发投递），op 留在 Outbox 供断言；
 * 迁移门测试经 DrainSubmitHook 注入网络响应（生产恒 null 走真实网络）。
 */

import { describe, it, expect } from '@ohos/hypium';
import { Project, ProjectStore, DrainSubmitHook } from '../../../main/ets/model/Project';
import { Schedule, ScheduleStore } from '../../../main/ets/model/Schedule';
import { OutboxEntry, ActivityEvent, SyncStore, entityResolved, ConflictItem } from '../../../main/ets/model/Sync';
import { OpsResponse, OpSubmitResult, RemoteTaskRecord, TaskRegistryPayload } from '../../../main/ets/net/AgentClient';
import { migrateLegacySchedules, migrationRecords, MigrationRecord, MigrationCrashPoint,
  runMigrationIfReconciled, RemoteRegistryHook,
  resolveScheduleConflictKeepLocal, resolveScheduleConflictTakeRemote } from '../../../main/ets/model/UnifiedTasks';

function resetMigrationState(): void {
  AppStorage.setOrCreate<string>('gnx_projects', '[]');
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>('gnx_outbox', '[]');
  AppStorage.setOrCreate<string>('gnx_activity', '[]');
  AppStorage.setOrCreate<string>('gnx_conflicts', '');
  AppStorage.setOrCreate<string>('gnx_schedule_migrations', '');
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
  MigrationCrashPoint.crashAfter = '';
  DrainSubmitHook.impl = null;
  RemoteRegistryHook.impl = null;
}

// 迁移门测试前置：恢复同步（resetMigrationState 默认暂停——状态机测试防误投递；
// 对账门测试必须解除暂停，否则 reconcile 在投递前即返回 SUSPENDED）
function resumeSyncForGateTest(): void {
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', false);
}

// 单日 Project（isSchedule 派生 true）= 旧式日程；revision=3 验证 sourceRev 捕获与墓碑 baseRev
function legacyProject(id: string): Project {
  const p: Project = new Project(id, '旧日程', '备注', '#B8860B', '2026-12-01', '2026-12-01', false, [], [], false);
  p.revision = 3;
  return p;
}

function seedLegacy(id: string): void {
  AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject(id)]));
}

function migratedCopy(sourceId: string): Schedule {
  const s: Schedule = new Schedule('s-migrated-' + sourceId, '旧日程', '备注', '#B8860B', '2026-12-01', true);
  s.sourceProjectId = sourceId;
  s.revision = 1;
  return s;
}

// 迁移前 Outbox 里积压的旧 Project 操作（模拟离线编辑后待对账状态）：
// baseRev=当前版本、newRev=+1，与 updateOne 真实入队形态一致
function seedPendingProjectOp(opId: string, entityId: string, newRev: number): void {
  const p: Project = new Project(entityId, '旧项目', '备注', '#B8860B', '2026-11-01', '2026-12-30', false, [], [], false);
  p.revision = newRev;
  SyncStore.enqueue(new OutboxEntry(opId, entityId, 'upsert', newRev - 1, newRev,
    JSON.stringify(p), 'user', new Date().toISOString(), 'project'));
}

function countOps(entityId: string, opType: string, entityType: string): number {
  let n: number = 0;
  for (const e of SyncStore.outbox()) {
    if (e.entityId === entityId && e.opType === opType && entityResolved(e.entityType) === entityType) {
      n++;
    }
  }
  return n;
}

function countActivities(action: string, entityType: string, entityId: string): number {
  let n: number = 0;
  for (const ev of SyncStore.activity()) {
    if (ev.action === action && ev.entityType === entityType && ev.entityId === entityId) {
      n++;
    }
  }
  return n;
}

function sourceExists(id: string): boolean {
  for (const p of ProjectStore.load()) {
    if (p.id === id) {
      return true;
    }
  }
  return false;
}

function copyCount(sourceId: string, scheduleId: string): number {
  let n: number = 0;
  for (const s of ScheduleStore.load()) {
    if (s.id === scheduleId || s.sourceProjectId === sourceId) {
      n++;
    }
  }
  return n;
}

// 恢复后统一验收（PR #11 回归清单七条）：只有一份 Schedule、upsert/墓碑各恰一份
// 可投递、Activity 无重复、源实体已删、最终 completed、再次启动零变化（幂等）
function assertConverged(sourceId: string, scheduleId: string): void {
  expect(copyCount(sourceId, scheduleId)).assertEqual(1);
  expect(countOps(scheduleId, 'upsert', 'schedule')).assertEqual(1);
  expect(countOps(sourceId, 'delete', 'project')).assertEqual(1);
  expect(countActivities('create', 'schedule', scheduleId)).assertEqual(1);
  expect(countActivities('delete', 'project', sourceId)).assertEqual(1);
  expect(sourceExists(sourceId)).assertFalse();
  const recs: MigrationRecord[] = migrationRecords();
  expect(recs.length).assertEqual(1);
  expect(recs[0].state).assertEqual('completed');
  const ops: number = SyncStore.outbox().length;
  const acts: number = SyncStore.activity().length;
  const scheds: number = ScheduleStore.load().length;
  expect(migrateLegacySchedules('user')).assertEqual(0);
  expect(SyncStore.outbox().length).assertEqual(ops);
  expect(SyncStore.activity().length).assertEqual(acts);
  expect(ScheduleStore.load().length).assertEqual(scheds);
}

// 故障注入：第一次调用在 checkpoint 处中断（必须抛出 MIGRATION_CRASH:{name}），
// 第二次调用无中断恢复并收敛——测试走真实生产写入路径，非模拟最终状态
function crashAndResume(crashAt: string): number {
  MigrationCrashPoint.crashAfter = crashAt;
  let threw: boolean = false;
  try {
    migrateLegacySchedules('user');
  } catch (e) {
    threw = true;
  }
  expect(threw).assertTrue();
  MigrationCrashPoint.crashAfter = '';
  return migrateLegacySchedules('user');
}

// ---- 三轮 P1-1：注入响应构造（/agent/tasks/ops 契约，接口字面量显式类型） ----

function remoteRecord(id: string, revision: number): RemoteTaskRecord {
  return {
    id: id,
    entityType: 'project',
    name: '远端记录',
    desc: '',
    color: '#B8860B',
    startDate: '2026-11-01',
    endDate: '2026-12-30',
    byAgent: false,
    cc: [],
    ccSent: [],
    hidden: false,
    done: false,
    doneAt: '',
    revision: revision,
    origin: 'user',
    lastModifiedBy: 'user',
    updatedAt: '2026-12-06T00:00:00.000Z',
    deleted: false
  };
}

function appliedResult(opId: string, entityId: string, revision: number): OpSubmitResult {
  return {
    opId: opId,
    entityId: entityId,
    status: 'applied',
    revision: revision,
    currentRev: revision,
    currentRecord: remoteRecord(entityId, revision)
  };
}

function conflictResult(opId: string, entityId: string, remoteRev: number): OpSubmitResult {
  return {
    opId: opId,
    entityId: entityId,
    status: 'conflict',
    revision: remoteRev,
    currentRev: remoteRev,
    currentRecord: remoteRecord(entityId, remoteRev)
  };
}

// 四轮 P1-1：服务端按协议拒绝（invalid）——对账不得当成功，操作隔离保留
function invalidResult(opId: string, entityId: string): OpSubmitResult {
  return {
    opId: opId,
    entityId: entityId,
    status: 'invalid',
    revision: 0,
    currentRev: 0,
    currentRecord: remoteRecord(entityId, 1)
  };
}

function opsResponseOf(results: OpSubmitResult[], registryRev: number): OpsResponse {
  return { results: results, registryRev: registryRev };
}

// ---- 四轮 P1-2：远端登记表核对注入构造 ----

function remoteScheduleRecord(id: string, revision: number): RemoteTaskRecord {
  return {
    id: id,
    entityType: 'schedule',
    name: '远端日程',
    desc: '',
    color: '#B8860B',
    startDate: '2026-12-01',
    endDate: '2026-12-01',
    byAgent: false,
    cc: [],
    ccSent: [],
    hidden: false,
    done: false,
    doneAt: '',
    revision: revision,
    origin: 'user',
    lastModifiedBy: 'user',
    updatedAt: '2026-12-06T00:00:00.000Z',
    deleted: false
  };
}

function registryOf(tasks: RemoteTaskRecord[], registryRev: number): TaskRegistryPayload {
  return { tasks: tasks, registryRev: registryRev, syncedAt: '2026-12-06T00:00:00.000Z' };
}

// 四轮 P1-2 场景种子：旧版迁移副本（状态机上线前）——源 Project 在 + 副本在 +
// create 审计已记（旧 createOne 本地步骤完成的诱饵证据，四轮起不得作为远端成功
// 证据）+ 无 Outbox op + 无迁移状态记录
function seedPreStateMachineCopy(sourceId: string): void {
  seedLegacy(sourceId);
  const copy: Schedule = migratedCopy(sourceId);
  AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
  SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
    SyncStore.deviceId(), 'user', 'create', 'schedule', copy.id, copy.name, [], copy.revision));
}

// ---- 五轮 P1：旧版 started 记录（状态机 v1 时代落盘）种子 ----

// 原始 JSON 字符串模拟 v1 落盘记录（缺 sourceRev/upsertOpId/deleteOpId/marker
// 字段——归一化为安全默认值：0/''/''/false/false；upsertOpId='' 即"旧版记录"标识）
function seedLegacyStartedRecord(sourceId: string): void {
  AppStorage.setOrCreate<string>('gnx_schedule_migrations',
    '[{"migrationId":"mig-' + sourceId + '","sourceProjectId":"' + sourceId
      + '","scheduleId":"s-migrated-' + sourceId
      + '","state":"started","createdAt":"t0","completedAt":""}]');
}

// 带"诱饵证据"的旧版副本：revision>1（5）+ create 审计已记——旧版 createOne 本地
// 步骤完成的痕迹，五轮起均不得作为远端成功证据（Activity 只防重复记账、revision
// 只用于版本比较）
function seedLureCopy(sourceId: string): void {
  const evolved: Schedule = migratedCopy(sourceId);
  evolved.revision = 5;
  AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([evolved]));
  SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
    SyncStore.deviceId(), 'user', 'create', 'schedule', 's-migrated-' + sourceId, '旧日程', [], 5));
}

// ---- 日程冲突解决（schedule 复合键冲突的用户裁决路径）种子与断言 ----

// 通用日程冲突种子（kind='edit'，entityType='schedule' 复合键）
function seedScheduleConflict(entityId: string, localJson: string, remoteJson: string): void {
  SyncStore.addOrReplaceConflict(new ConflictItem(entityId, 'edit', localJson, remoteJson,
    new Date().toISOString(), 'schedule'));
}

// 普通日程（非迁移副本）
function plainSchedule(id: string, name: string, revision: number): Schedule {
  const s: Schedule = new Schedule(id, name, '备注', '#007AFF', '2026-12-10', true);
  s.revision = revision;
  return s;
}

// 远端 schedule 墓碑记录
function remoteTombstoneSchedule(id: string, revision: number): RemoteTaskRecord {
  const r: RemoteTaskRecord = remoteScheduleRecord(id, revision);
  r.deleted = true;
  return r;
}

// 冲突/拒绝隔离条目种子（entityType='schedule'；flag='conflicted' | 'rejected'）
function seedQuarantinedOp(opId: string, entityId: string, flag: string): void {
  const e: OutboxEntry = new OutboxEntry(opId, entityId, 'upsert', 1, 2, '{}',
    'user', new Date().toISOString(), 'schedule');
  if (flag === 'conflicted') {
    e.conflicted = true;
  } else {
    e.rejected = true;
  }
  SyncStore.enqueue(e);
}

function quarantinedOpCount(opId: string): number {
  let n: number = 0;
  for (const e of SyncStore.outbox()) {
    if (e.opId === opId) {
      n++;
    }
  }
  return n;
}

function upsertBaseRevOf(entityId: string): number {
  for (const e of SyncStore.outbox()) {
    if (e.entityId === entityId && e.opType === 'upsert') {
      return e.baseRev;
    }
  }
  return -1;
}

// 动态 DrainSubmitHook 的请求解析形态（OpsRequest/SyncOp 为 Project.ets 模块
// 私有类，测试侧以接口镜像 wire 格式——按请求内 op 逐条回 applied）
interface HookOp {
  opId: string;
  entityId: string;
  newRev: number;
}

interface HookRequest {
  ops: HookOp[];
}

export default function migrationTest() {
  describe('GnxMigrationTest', () => {
    it('freshMigrationPersistsFullStateMachine', 0, () => {
      // 全新迁移：started→completed 全程 + 确定性 opId + sourceRev 捕获 + marker 落盘
      resetMigrationState();
      seedLegacy('p-fresh');
      expect(migrateLegacySchedules('user')).assertEqual(1);
      // 确定性 opId 与墓碑版本链（sourceRev=3 → baseRev 3 / newRev 4）
      let upOpId: string = '';
      let upBase: number = -1;
      let upNew: number = -1;
      let delBase: number = -1;
      let delNew: number = -1;
      let delOpId: string = '';
      for (const e of SyncStore.outbox()) {
        if (e.entityId === 's-migrated-p-fresh' && e.opType === 'upsert') {
          upOpId = e.opId;
          upBase = e.baseRev;
          upNew = e.newRev;
        }
        if (e.entityId === 'p-fresh' && e.opType === 'delete') {
          delOpId = e.opId;
          delBase = e.baseRev;
          delNew = e.newRev;
        }
      }
      expect(upOpId).assertEqual('migup-s-migrated-p-fresh');
      expect(upBase).assertEqual(0);
      expect(upNew).assertEqual(1);
      expect(delOpId).assertEqual('migdel-p-fresh');
      expect(delBase).assertEqual(3);
      expect(delNew).assertEqual(4);
      // 状态机记录：completed + 扩展字段
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].sourceRev).assertEqual(3);
      expect(recs[0].upsertOpId).assertEqual('migup-s-migrated-p-fresh');
      expect(recs[0].deleteOpId).assertEqual('migdel-p-fresh');
      expect(recs[0].upsertEnqueued).assertTrue();
      expect(recs[0].deleteEnqueued).assertTrue();
      assertConverged('p-fresh', 's-migrated-p-fresh');
    });

    it('crashAfterStartedRecoversAState', 0, () => {
      // A 态：started 已持久化但 Schedule 未建
      resetMigrationState();
      seedLegacy('p-crash-a');
      expect(crashAndResume('started')).assertEqual(1);
      assertConverged('p-crash-a', 's-migrated-p-crash-a');
    });

    it('crashAfterScheduleWriteRecoversBState', 0, () => {
      // B 态：Schedule 数据已写入但 upsert op 未入 Outbox——副本存在≠迁移成功，op 必须补齐
      resetMigrationState();
      seedLegacy('p-crash-b');
      expect(crashAndResume('scheduleWrite')).assertEqual(1);
      assertConverged('p-crash-b', 's-migrated-p-crash-b');
    });

    it('crashAfterUpsertEnqueueRecovers', 0, () => {
      // upsert op 已入队、审计未记：恢复不重复入队（确定性 opId 幂等）、补审计
      resetMigrationState();
      seedLegacy('p-crash-c1');
      expect(crashAndResume('upsertEnqueue')).assertEqual(1);
      assertConverged('p-crash-c1', 's-migrated-p-crash-c1');
    });

    it('crashAfterUpsertActivityRecovers', 0, () => {
      resetMigrationState();
      seedLegacy('p-crash-c2');
      expect(crashAndResume('upsertActivity')).assertEqual(1);
      assertConverged('p-crash-c2', 's-migrated-p-crash-c2');
    });

    it('crashAfterUpsertMarkerRecovers', 0, () => {
      resetMigrationState();
      seedLegacy('p-crash-c3');
      expect(crashAndResume('upsertMarker')).assertEqual(1);
      assertConverged('p-crash-c3', 's-migrated-p-crash-c3');
    });

    it('crashAfterDeleteEnqueueRecovers', 0, () => {
      // C 态：upsert 已入队、Project 未删——墓碑已入队，恢复不重复、补审计、删实体
      resetMigrationState();
      seedLegacy('p-crash-c4');
      expect(crashAndResume('deleteEnqueue')).assertEqual(1);
      assertConverged('p-crash-c4', 's-migrated-p-crash-c4');
    });

    it('crashAfterDeleteActivityRecovers', 0, () => {
      resetMigrationState();
      seedLegacy('p-crash-c5');
      expect(crashAndResume('deleteActivity')).assertEqual(1);
      assertConverged('p-crash-c5', 's-migrated-p-crash-c5');
    });

    it('crashAfterDeleteMarkerRecovers', 0, () => {
      resetMigrationState();
      seedLegacy('p-crash-c6');
      expect(crashAndResume('deleteMarker')).assertEqual(1);
      assertConverged('p-crash-c6', 's-migrated-p-crash-c6');
    });

    it('crashAfterProjectDeleteRecoversEState', 0, () => {
      // E 态：两 op 已入队、源实体已删、completed 未落盘——恢复扫描补记，不重复入队
      resetMigrationState();
      seedLegacy('p-crash-e');
      expect(crashAndResume('projectDelete')).assertEqual(1);
      assertConverged('p-crash-e', 's-migrated-p-crash-e');
    });

    it('crashAfterCompletedRecoversFState', 0, () => {
      // F 态变体：completed 已持久化（两 op 已入队）——重跑纯幂等收敛（返回 0，零重复）；
      // "completed 未落盘"窗口由 crashAfterProjectDeleteRecoversEState 覆盖
      resetMigrationState();
      seedLegacy('p-crash-f');
      expect(crashAndResume('completed')).assertEqual(0);
      assertConverged('p-crash-f', 's-migrated-p-crash-f');
    });

    it('preStateMachineBackfillWithoutUpsertEvidenceEnqueuesUpsert', 0, () => {
      // 三/四轮 P1-2 回归（指令场景）：旧版副本实体已落盘（旧 createOne 在实体落盘后、
      // Outbox 入队前中断）；无 Schedule Outbox、无 Schedule create Activity、
      // 无迁移状态记录；直调迁移（无远端确认）→ upsert 与墓碑都必须补齐（四轮 P1-2：
      // 本地证据缺失时唯二免补依据=远端登记表确认或在队 op，此处皆无——不得凭副本
      // 存在跳过 upsert 后删源记录，那会丢失远端 Schedule）；再次启动幂等
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-p12-1')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-p12-1')]));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      assertConverged('p-p12-1', 's-migrated-p-p12-1');
    });

    it('preStateMachineBackfillWithConfirmedRemoteSkipsUpsert', 0, () => {
      // 四轮 P1-2：本地证据（create 审计已记=旧 createOne 完成本地步骤的诱饵）不再
      // 单独作为远端成功证据；唯迁移门远端登记表核对确认（confirmedRemote 传入，
      // 类型/版本匹配且未删除）才免补 upsert——只补墓碑收敛源记录，不制造重复操作
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-p12-2')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-p12-2')]));
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), 'user', 'create', 'schedule', 's-migrated-p-p12-2', '旧日程', [], 1));
      expect(migrateLegacySchedules('user', ['s-migrated-p-p12-2'])).assertEqual(1);
      expect(copyCount('p-p12-2', 's-migrated-p-p12-2')).assertEqual(1);
      expect(countOps('s-migrated-p-p12-2', 'upsert', 'schedule')).assertEqual(0); // 远端确认 → 不重放
      expect(countOps('p-p12-2', 'delete', 'project')).assertEqual(1);
      expect(sourceExists('p-p12-2')).assertFalse();
      expect(countActivities('create', 'schedule', 's-migrated-p-p12-2')).assertEqual(1); // 审计不重复
      expect(countActivities('delete', 'project', 'p-p12-2')).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].upsertEnqueued).assertTrue(); // 远端确认落进 marker
      // 再次启动不重复（幂等）
      const ops: number = SyncStore.outbox().length;
      const acts: number = SyncStore.activity().length;
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(SyncStore.outbox().length).assertEqual(ops);
      expect(SyncStore.activity().length).assertEqual(acts);
    });

    it('preStateMachineBackfillWithQueuedUpsertAvoidsDoubleEnqueue', 0, () => {
      // 四轮 P1-2：副本在 + 仍有会投递的在队 upsert op（旧 createOne 的 UUID opId）
      // → op 在队迟早投递，回填不得双入队；补墓碑收敛源记录后幂等
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-p12-3')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-p12-3')]));
      SyncStore.enqueue(new OutboxEntry('op-old-uuid-3', 's-migrated-p-p12-3', 'upsert', 0, 1,
        JSON.stringify(migratedCopy('p-p12-3')), 'user', new Date().toISOString(), 'schedule'));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      expect(countOps('s-migrated-p-p12-3', 'upsert', 'schedule')).assertEqual(1); // 仅旧 op，无双入队
      expect(countOps('p-p12-3', 'delete', 'project')).assertEqual(1);
      expect(sourceExists('p-p12-3')).assertFalse();
      expect(migrationRecords()[0].state).assertEqual('completed');
      const ops: number = SyncStore.outbox().length;
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(SyncStore.outbox().length).assertEqual(ops);
    });

    it('completedRecordWithoutCopyDoesNotResurrectSchedule', 0, () => {
      // completed 记录 + 副本已失（迁移后日程被用户删除）+ 原 Project 重现（远端陈旧
      // 数据）：视为已迁移——只补删原记录（新 opId 墓碑），不重建副本（尊重删除意图）
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-6')]));
      AppStorage.setOrCreate<string>('gnx_schedules', '[]');
      AppStorage.setOrCreate<string>('gnx_schedule_migrations',
        JSON.stringify([new MigrationRecord('mig-p-old-6', 'p-old-6', 's-migrated-p-old-6', 'completed', 't0', 't1')]));
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(sourceExists('p-old-6')).assertFalse();
      expect(copyCount('p-old-6', 's-migrated-p-old-6')).assertEqual(0); // 不复活
      expect(countOps('p-old-6', 'delete', 'project')).assertEqual(1); // 再删除走新 UUID opId
      expect(countOps('s-migrated-p-old-6', 'upsert', 'schedule')).assertEqual(0);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });

    it('dStateDefenseReenqueuesMissingTombstone', 0, () => {
      // D 态防御（旧路径排序：源实体已删而墓碑未入队；v1 记录缺新字段）：
      // 恢复补齐墓碑与 upsert，不丢墓碑、不重复。原始 JSON 模拟 v1 落盘记录
      // （缺 sourceRev/opId/marker 字段——归一化路径）
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', '[]');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-old-d')]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations',
        '[{"migrationId":"mig-p-old-d","sourceProjectId":"p-old-d","scheduleId":"s-migrated-p-old-d","state":"started","createdAt":"t0","completedAt":""}]');
      expect(migrateLegacySchedules('user')).assertEqual(1);
      assertConverged('p-old-d', 's-migrated-p-old-d');
    });
  });

  // ---- 三轮 P1-1：迁移前有效对账门（Promise settle ≠ 投递成功） ----
  describe('GnxMigrationReconcileTest', () => {
    it('networkFailureDefersMigrationWithoutTouchingData', 0, async () => {
      // 网络失败（hook reject，真实管线 catch 兜底）→ NETWORK_FAILURE → 本轮迁移推迟：
      // 不丢弃 Outbox、不删除本地 Project、无副本无记录（数据原样）
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-net-1');
      seedPendingProjectOp('op-old-net', 'p-net-1', 4);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.reject(new Error('network down'));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-net-1')).assertTrue();
      expect(copyCount('p-net-1', 's-migrated-p-net-1')).assertEqual(0);
      expect(migrationRecords().length).assertEqual(0);
      expect(countOps('p-net-1', 'upsert', 'project')).assertEqual(1); // 旧 op 未被丢弃
      expect(countActivities('delete', 'project', 'p-net-1')).assertEqual(0);
    });

    it('serverConflictDefersMigration', 0, async () => {
      // 服务端返回 conflict（真实管线登记冲突 + 条目隔离）→ CONFLICT → 本轮迁移推迟，
      // 等用户经冲突 UI 解决后下次启动重试
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-cf-1');
      seedPendingProjectOp('op-old-cf', 'p-cf-1', 4);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([conflictResult('op-old-cf', 'p-cf-1', 9)], 90));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-cf-1')).assertTrue();
      expect(copyCount('p-cf-1', 's-migrated-p-cf-1')).assertEqual(0);
      expect(migrationRecords().length).assertEqual(0);
      // 旧 op 隔离在队列（conflicted），冲突已登记
      let conflicted: boolean = false;
      for (const e of SyncStore.outbox()) {
        if (e.opId === 'op-old-cf' && e.conflicted) {
          conflicted = true;
        }
      }
      expect(conflicted).assertTrue();
      expect(SyncStore.hasConflicts()).assertTrue();
    });

    it('pendingProjectOpsDefersMigration', 0, async () => {
      // 服务端响应缺结果（请求成功但旧 Project 操作既未 applied 出队、也未 conflict
      // 隔离）→ 仍待处理 → PENDING_OPS → 本轮迁移推迟（Promise settle ≠ 对账完成）
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-pd-1');
      seedPendingProjectOp('op-old-pd', 'p-pd-1', 4);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([], 90));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-pd-1')).assertTrue();
      expect(copyCount('p-pd-1', 's-migrated-p-pd-1')).assertEqual(0);
      expect(migrationRecords().length).assertEqual(0);
      expect(countOps('p-pd-1', 'upsert', 'project')).assertEqual(1); // 未出队
    });

    it('reconciledOldOpsAllowMigration', 0, async () => {
      // 所有旧 Project 操作成功对账（applied 出队 + registryRev 推进）后才执行迁移；
      // 断言请求组包带上了旧操作（真实管线组包），迁移 op 不在本批（门通过后才跑）
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ok-1');
      seedPendingProjectOp('op-old-ok', 'p-ok-1', 4);
      let seenOldOp: boolean = false;
      DrainSubmitHook.impl = (payloadJson: string): Promise<OpsResponse> => {
        seenOldOp = payloadJson.indexOf('op-old-ok') >= 0;
        return Promise.resolve(opsResponseOf([appliedResult('op-old-ok', 'p-ok-1', 4)], 91));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(seenOldOp).assertTrue();
      expect(countOps('p-ok-1', 'upsert', 'project')).assertEqual(0); // 旧 op 已出队（对账完成）
      assertConverged('p-ok-1', 's-migrated-p-ok-1');
    });

    it('deferredMigrationRecoversOnNextLaunch', 0, async () => {
      // 迁移推迟后下次启动正常恢复：第一次网络失败推迟（数据不动），
      // 第二次成功对账 → 迁移执行并七条收敛
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-recover-1');
      seedPendingProjectOp('op-old-rc', 'p-recover-1', 4);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.reject(new Error('network down'));
      };
      const first: boolean = await runMigrationIfReconciled('user');
      expect(first).assertFalse();
      expect(sourceExists('p-recover-1')).assertTrue();
      expect(migrationRecords().length).assertEqual(0);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([appliedResult('op-old-rc', 'p-recover-1', 4)], 92));
      };
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertTrue();
      assertConverged('p-recover-1', 's-migrated-p-recover-1');
    });

    it('suspendedSyncDefersMigration', 0, async () => {
      // 同步暂停（Schema 高于客户端）→ SUSPENDED → 迁移推迟；
      // 条目留队、本地数据不动（暂停只冻结同步域）
      resetMigrationState();
      seedLegacy('p-sus-1');
      seedPendingProjectOp('op-old-sus', 'p-sus-1', 4);
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-sus-1')).assertTrue();
      expect(copyCount('p-sus-1', 's-migrated-p-sus-1')).assertEqual(0);
      expect(migrationRecords().length).assertEqual(0);
      expect(countOps('p-sus-1', 'upsert', 'project')).assertEqual(1); // 留队待恢复
    });

    it('invalidProjectOpRejectsReconciliationAndDefersMigration', 0, async () => {
      // 四轮 P1-1：服务端返回 invalid（协议拒绝）→ 不得当成功对账（REJECTED 与
      // 网络失败区分）→ 本轮迁移不执行；操作隔离保留在 Outbox（不静默丢弃——
      // payload/诊断信息在，用户修改不丢）；源 Project 与用户数据原样；
      // 下次启动重新检查：隔离条目使迁移继续推迟（迁移门不失忆）
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-inv-1');
      seedPendingProjectOp('op-old-inv', 'p-inv-1', 4);
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([invalidResult('op-old-inv', 'p-inv-1')], 90));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-inv-1')).assertTrue(); // 源保留，用户修改不丢
      expect(copyCount('p-inv-1', 's-migrated-p-inv-1')).assertEqual(0); // 未迁移
      expect(migrationRecords().length).assertEqual(0); // 未标记迁移
      expect(countActivities('delete', 'project', 'p-inv-1')).assertEqual(0); // 未删源
      let rejected: boolean = false;
      for (const e of SyncStore.outbox()) {
        if (e.opId === 'op-old-inv' && e.rejected) {
          rejected = true;
        }
      }
      expect(rejected).assertTrue(); // 隔离保留而非删除
      expect(countOps('p-inv-1', 'upsert', 'project')).assertEqual(1);
      // 下次启动重新检查：drain 跳过隔离条目，对账评估感知 rejected → 迁移仍推迟
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertFalse();
      expect(sourceExists('p-inv-1')).assertTrue();
      expect(copyCount('p-inv-1', 's-migrated-p-inv-1')).assertEqual(0);
      expect(migrationRecords().length).assertEqual(0);
      expect(countOps('p-inv-1', 'upsert', 'project')).assertEqual(1); // 隔离条目仍在
    });
  });

  // ---- 四轮 P1-2：旧版副本远端登记表核对（本地 Activity/revision 非远端成功证据） ----
  describe('GnxMigrationBackfillTest', () => {
    it('backfillWithoutRemoteScheduleEnqueuesUpsertAndTombstone', 0, async () => {
      // 副本存在、create 审计存在（诱饵证据）、Outbox 无 op；远端登记表无该
      // Schedule → 必须补齐 Schedule upsert 与 Project 墓碑（本地证据不算数）
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-bf-1');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(copyCount('p-bf-1', 's-migrated-p-bf-1')).assertEqual(1);
      expect(countOps('s-migrated-p-bf-1', 'upsert', 'schedule')).assertEqual(1); // 远端缺失 → 补齐
      expect(countOps('p-bf-1', 'delete', 'project')).assertEqual(1); // 墓碑收敛
      expect(sourceExists('p-bf-1')).assertFalse();
      expect(countActivities('create', 'schedule', 's-migrated-p-bf-1')).assertEqual(1); // 审计不重复
      expect(countActivities('delete', 'project', 'p-bf-1')).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      // 再次启动验证幂等：迁移 op 全部投递成功后，无迁移动作、无重复 op/审计
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([
          appliedResult('migup-s-migrated-p-bf-1', 's-migrated-p-bf-1', 1),
          appliedResult('migdel-p-bf-1', 'p-bf-1', 4)
        ], 88));
      };
      const again: boolean = await runMigrationIfReconciled('user');
      expect(again).assertFalse();
      expect(countOps('s-migrated-p-bf-1', 'upsert', 'schedule')).assertEqual(0); // 已投递出队
      expect(countActivities('create', 'schedule', 's-migrated-p-bf-1')).assertEqual(1);
      expect(countActivities('delete', 'project', 'p-bf-1')).assertEqual(1);
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      expect(sourceExists('p-bf-1')).assertFalse();
    });

    it('backfillWithMatchingRemoteScheduleSkipsUpsert', 0, async () => {
      // 副本存在、远端已有匹配 Schedule（同 ID、entityType=schedule、revision 不
      // 低于本地、未删除）→ 服务端已确认实体存在，不重复制造无意义 upsert
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-bf-2');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-bf-2', 2)], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(copyCount('p-bf-2', 's-migrated-p-bf-2')).assertEqual(1);
      expect(countOps('s-migrated-p-bf-2', 'upsert', 'schedule')).assertEqual(0); // 远端已有 → 不重放
      expect(countOps('p-bf-2', 'delete', 'project')).assertEqual(1); // 墓碑照常收敛
      expect(sourceExists('p-bf-2')).assertFalse();
      expect(countActivities('create', 'schedule', 's-migrated-p-bf-2')).assertEqual(1);
      expect(countActivities('delete', 'project', 'p-bf-2')).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].upsertEnqueued).assertTrue(); // 远端确认落进 marker
      // 再次启动幂等：墓碑投递后无迁移动作、无重复
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([appliedResult('migdel-p-bf-2', 'p-bf-2', 4)], 88));
      };
      const again: boolean = await runMigrationIfReconciled('user');
      expect(again).assertFalse();
      expect(countOps('p-bf-2', 'delete', 'project')).assertEqual(0); // 已投递出队
      expect(countActivities('delete', 'project', 'p-bf-2')).assertEqual(1);
      expect(migrationRecords().length).assertEqual(1);
    });

    it('backfillWithRemoteTypeMismatchEntersConflictPath', 0, async () => {
      // 远端同 ID 记录但 entityType 不匹配（'project'）→ 不得盲目覆盖远端数据：
      // 登记冲突快照（本地副本 vs 远端记录）进入安全处理，本轮迁移推迟，源保留
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-bf-3');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteRecord('s-migrated-p-bf-3', 5)], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-bf-3')).assertTrue(); // 不删源
      expect(copyCount('p-bf-3', 's-migrated-p-bf-3')).assertEqual(1); // 副本保留
      expect(migrationRecords().length).assertEqual(0); // 未标记迁移
      expect(countOps('s-migrated-p-bf-3', 'upsert', 'schedule')).assertEqual(0); // 不覆盖远端
      expect(countOps('p-bf-3', 'delete', 'project')).assertEqual(0); // 未收敛墓碑
      const conflicts = SyncStore.conflicts();
      expect(conflicts.length).assertEqual(1);
      expect(conflicts[0].entityId).assertEqual('s-migrated-p-bf-3');
      expect(entityResolved(conflicts[0].entityType)).assertEqual('schedule');
      // 下次启动：冲突未解决 → 迁移继续推迟（数据原样）
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertFalse();
      expect(sourceExists('p-bf-3')).assertTrue();
      expect(migrationRecords().length).assertEqual(0);
    });

    it('backfillWithRemoteRevisionMismatchEntersConflictPath', 0, async () => {
      // 远端同 ID 且类型匹配但 revision 低于本地副本（版本倒挂）→ 不得盲目覆盖：
      // 登记冲突快照，本轮迁移推迟，源与副本保留
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-bf-4');
      const evolved: Schedule = migratedCopy('p-bf-4');
      evolved.revision = 3; // 本地副本已演进（rev3）
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([evolved]));
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-bf-4', 1)], 87)); // 远端 rev1
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-bf-4')).assertTrue();
      expect(copyCount('p-bf-4', 's-migrated-p-bf-4')).assertEqual(1);
      expect(migrationRecords().length).assertEqual(0);
      expect(countOps('s-migrated-p-bf-4', 'upsert', 'schedule')).assertEqual(0);
      expect(countOps('p-bf-4', 'delete', 'project')).assertEqual(0);
      const conflicts = SyncStore.conflicts();
      expect(conflicts.length).assertEqual(1);
      expect(conflicts[0].entityId).assertEqual('s-migrated-p-bf-4');
      expect(entityResolved(conflicts[0].entityType)).assertEqual('schedule');
    });

    it('backfillWithInaccessibleRemoteDefersMigration', 0, async () => {
      // 远端登记表不可访问 → 无法确认远端状态 → 不删除源 Project、不标记迁移
      // 完成，推迟迁移保留本地数据；下次启动恢复可达后重查正常收敛（幂等）
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-bf-5');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.reject(new Error('registry unreachable'));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-bf-5')).assertTrue(); // 不删源
      expect(copyCount('p-bf-5', 's-migrated-p-bf-5')).assertEqual(1); // 副本保留
      expect(migrationRecords().length).assertEqual(0); // 不标记迁移完成
      expect(countOps('s-migrated-p-bf-5', 'upsert', 'schedule')).assertEqual(0);
      expect(countOps('p-bf-5', 'delete', 'project')).assertEqual(0);
      // 再次启动：远端恢复可达且匹配 → 正常收敛（远端确认 → 不重放 upsert）
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-bf-5', 1)], 87));
      };
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertTrue();
      expect(sourceExists('p-bf-5')).assertFalse();
      expect(countOps('s-migrated-p-bf-5', 'upsert', 'schedule')).assertEqual(0); // 远端确认 → 不重放
      expect(countOps('p-bf-5', 'delete', 'project')).assertEqual(1);
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });
  });

  // ---- 五轮 P1：旧版 started 记录远端核验（Activity/revision 非远端成功证据） ----
  describe('GnxMigrationLegacyStartedTest', () => {
    it('legacyStartedSourceGoneWithLureEvidenceEnqueuesUpsert', 0, async () => {
      // 指令场景 1：旧 started 记录 + 源 Project 已删 + 副本在 + create 审计在 +
      // revision>1 + Outbox 无 upsert + 远端无记录 → 必须补齐 Schedule upsert；
      // 不得仅凭 Activity/revision 跳过（否则删源收敛后远端 Schedule 永久丢失）
      resetMigrationState();
      resumeSyncForGateTest();
      seedLureCopy('p-ls-1');
      seedLegacyStartedRecord('p-ls-1'); // 源 Project 不在（v1 旧路径中途源已删）
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(countOps('s-migrated-p-ls-1', 'upsert', 'schedule')).assertEqual(1); // 补齐，不被诱饵证据跳过
      expect(countOps('p-ls-1', 'delete', 'project')).assertEqual(1); // D 态防御补墓碑
      expect(countActivities('create', 'schedule', 's-migrated-p-ls-1')).assertEqual(1); // 审计不重复
      expect(countActivities('delete', 'project', 'p-ls-1')).assertEqual(1);
      expect(copyCount('p-ls-1', 's-migrated-p-ls-1')).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].upsertOpId).assertEqual('migup-s-migrated-p-ls-1'); // 确定性 opId 落定
      // 幂等：迁移 op 全部投递成功后再次启动零变化（须设 hook——outbox 非空时
      // drain 走真实网络）
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([
          appliedResult('migup-s-migrated-p-ls-1', 's-migrated-p-ls-1', 1),
          appliedResult('migdel-p-ls-1', 'p-ls-1', 1)
        ], 88));
      };
      const again: boolean = await runMigrationIfReconciled('user');
      expect(again).assertFalse();
      expect(countOps('s-migrated-p-ls-1', 'upsert', 'schedule')).assertEqual(0); // 已投递出队
      expect(countActivities('create', 'schedule', 's-migrated-p-ls-1')).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });

    it('legacyStartedSourcePresentEnqueuesUpsertBeforeSourceDeletion', 0, async () => {
      // 指令场景 2：源仍在 + 副本在 + 审计在 + Outbox 无 upsert + 远端无记录 →
      // 必须补齐 upsert（投递保障落定）后才收敛源删除——不无保障删源
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ls-2');
      seedLureCopy('p-ls-2');
      seedLegacyStartedRecord('p-ls-2');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(countOps('s-migrated-p-ls-2', 'upsert', 'schedule')).assertEqual(1); // 补齐
      expect(countOps('p-ls-2', 'delete', 'project')).assertEqual(1); // 墓碑收敛
      expect(countActivities('create', 'schedule', 's-migrated-p-ls-2')).assertEqual(1);
      expect(sourceExists('p-ls-2')).assertFalse();
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      // 幂等：投递成功后再次启动零变化
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([
          appliedResult('migup-s-migrated-p-ls-2', 's-migrated-p-ls-2', 1),
          appliedResult('migdel-p-ls-2', 'p-ls-2', 4)
        ], 88));
      };
      const again: boolean = await runMigrationIfReconciled('user');
      expect(again).assertFalse();
      expect(countOps('s-migrated-p-ls-2', 'upsert', 'schedule')).assertEqual(0);
      expect(countOps('p-ls-2', 'delete', 'project')).assertEqual(0);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });

    it('legacyStartedWithMatchingRemoteSkipsUpsertAndConverges', 0, async () => {
      // 指令场景 3：远端存在匹配 Schedule（同 ID、entityType=schedule、未删除、
      // revision 不低于本地）→ 服务端已确认存在，不重复创建 upsert，正常收敛墓碑
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ls-3');
      seedLureCopy('p-ls-3'); // 本地 rev5
      seedLegacyStartedRecord('p-ls-3');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-ls-3', 5)], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(countOps('s-migrated-p-ls-3', 'upsert', 'schedule')).assertEqual(0); // 不重复
      expect(countOps('p-ls-3', 'delete', 'project')).assertEqual(1); // 墓碑照常收敛
      expect(sourceExists('p-ls-3')).assertFalse();
      expect(countActivities('create', 'schedule', 's-migrated-p-ls-3')).assertEqual(1);
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      // 幂等：墓碑投递后再次启动零变化
      DrainSubmitHook.impl = (): Promise<OpsResponse> => {
        return Promise.resolve(opsResponseOf([appliedResult('migdel-p-ls-3', 'p-ls-3', 4)], 88));
      };
      const again: boolean = await runMigrationIfReconciled('user');
      expect(again).assertFalse();
      expect(countOps('p-ls-3', 'delete', 'project')).assertEqual(0);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });

    it('legacyStartedWithRemoteTypeMismatchDefers', 0, async () => {
      // 指令场景 4（类型不匹配）：远端同 ID 记录 entityType='project' → 不得盲目
      // 覆盖远端：登记冲突快照，迁移推迟，源 Project 保留，不标记 completed
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ls-4');
      seedLureCopy('p-ls-4');
      seedLegacyStartedRecord('p-ls-4');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteRecord('s-migrated-p-ls-4', 7)], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-ls-4')).assertTrue(); // 源保留
      expect(countOps('s-migrated-p-ls-4', 'upsert', 'schedule')).assertEqual(0); // 不覆盖
      expect(countOps('p-ls-4', 'delete', 'project')).assertEqual(0); // 未收敛墓碑
      expect(migrationRecords()[0].state).assertEqual('started'); // 不标记完成
      const conflicts = SyncStore.conflicts();
      expect(conflicts.length).assertEqual(1);
      expect(conflicts[0].entityId).assertEqual('s-migrated-p-ls-4');
      expect(entityResolved(conflicts[0].entityType)).assertEqual('schedule');
      // 下次启动：冲突未解决 → 继续推迟（数据原样）
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertFalse();
      expect(sourceExists('p-ls-4')).assertTrue();
      expect(migrationRecords()[0].state).assertEqual('started');
    });

    it('legacyStartedWithRemoteTombstoneDefers', 0, async () => {
      // 指令场景 4（远端墓碑，源已不在）：远端同 ID 已删除 → 不得盲目覆盖远端
      // 墓碑：登记冲突快照，迁移推迟，记录保持 started 不标记 completed
      resetMigrationState();
      resumeSyncForGateTest();
      seedLureCopy('p-ls-5');
      seedLegacyStartedRecord('p-ls-5');
      const tombstone: RemoteTaskRecord = remoteScheduleRecord('s-migrated-p-ls-5', 5);
      tombstone.deleted = true;
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([tombstone], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(countOps('s-migrated-p-ls-5', 'upsert', 'schedule')).assertEqual(0); // 不覆盖远端墓碑
      expect(countOps('p-ls-5', 'delete', 'project')).assertEqual(0);
      expect(copyCount('p-ls-5', 's-migrated-p-ls-5')).assertEqual(1); // 副本保留
      expect(migrationRecords()[0].state).assertEqual('started'); // 不标记完成
      expect(SyncStore.conflicts().length).assertEqual(1);
    });

    it('legacyStartedWithRemoteRevisionRegressionDefers', 0, async () => {
      // 指令场景 4（revision 倒挂，源仍在）：本地副本 rev5、远端同 ID rev2 →
      // 版本倒挂：登记冲突快照，迁移推迟，源保留，不覆盖远端
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ls-6');
      seedLureCopy('p-ls-6');
      seedLegacyStartedRecord('p-ls-6');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-ls-6', 2)], 87));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-ls-6')).assertTrue();
      expect(countOps('s-migrated-p-ls-6', 'upsert', 'schedule')).assertEqual(0);
      expect(countOps('p-ls-6', 'delete', 'project')).assertEqual(0);
      expect(migrationRecords()[0].state).assertEqual('started');
      expect(SyncStore.conflicts().length).assertEqual(1);
      expect(SyncStore.conflicts()[0].entityId).assertEqual('s-migrated-p-ls-6');
    });

    it('legacyStartedWithInaccessibleRemoteDefersAndRecovers', 0, async () => {
      // 指令场景 5：远端不可达 → 不删除源 Project、不标记 completed、不补投；
      // 下次启动远端恢复可达（匹配）后继续收敛
      resetMigrationState();
      resumeSyncForGateTest();
      seedLegacy('p-ls-7');
      seedLureCopy('p-ls-7');
      seedLegacyStartedRecord('p-ls-7');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.reject(new Error('registry unreachable'));
      };
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertFalse();
      expect(sourceExists('p-ls-7')).assertTrue(); // 不删源
      expect(countOps('s-migrated-p-ls-7', 'upsert', 'schedule')).assertEqual(0); // 不补投
      expect(countOps('p-ls-7', 'delete', 'project')).assertEqual(0);
      expect(migrationRecords()[0].state).assertEqual('started'); // 不标记 completed
      expect(copyCount('p-ls-7', 's-migrated-p-ls-7')).assertEqual(1); // 副本保留
      // 下次启动远端恢复可达且匹配 → 继续收敛（确认 → 不重放 upsert）
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleRecord('s-migrated-p-ls-7', 5)], 87));
      };
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertTrue();
      expect(sourceExists('p-ls-7')).assertFalse();
      expect(countOps('s-migrated-p-ls-7', 'upsert', 'schedule')).assertEqual(0);
      expect(countOps('p-ls-7', 'delete', 'project')).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });

    it('v2MarkerWithQueuedUpsertDoesNotDoubleEnqueue', 0, () => {
      // 指令场景 6a（新状态机回归）：marker 已可靠落盘 + upsert 仍在队（E 态：
      // 两 op 已入队、源已删、completed 未落盘）→ 不重复入队；重复启动幂等
      resetMigrationState();
      const copy: Schedule = migratedCopy('p-v2-1');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      SyncStore.enqueue(new OutboxEntry('migup-s-migrated-p-v2-1', 's-migrated-p-v2-1', 'upsert', 0, 1,
        JSON.stringify(copy), 'user', new Date().toISOString(), 'schedule'));
      SyncStore.enqueue(new OutboxEntry('migdel-p-v2-1', 'p-v2-1', 'delete', 3, 4, '',
        'user', new Date().toISOString(), 'project'));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-v2-1', 'p-v2-1', 's-migrated-p-v2-1', 'started', 't0', '',
          3, 'migup-s-migrated-p-v2-1', 'migdel-p-v2-1', true, true)
      ]));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      assertConverged('p-v2-1', 's-migrated-p-v2-1'); // 含重复启动幂等（不双入队/不重复审计）
    });

    it('v2DeliveredWithCompleteMarkerDoesNotManufactureUpsert', 0, async () => {
      // 指令场景 6b（新状态机回归）：upsert 已成功投递出队（marker 完整）→
      // 不重复制造 upsert；经迁移门（无 RemoteRegistryHook——v2 记录本地判据自洽，
      // 不触发远端核验、无网络请求）；重复启动幂等
      resetMigrationState();
      resumeSyncForGateTest();
      const copy: Schedule = migratedCopy('p-v2-2');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-v2-2', 'p-v2-2', 's-migrated-p-v2-2', 'started', 't0', '',
          3, 'migup-s-migrated-p-v2-2', 'migdel-p-v2-2', true, false)
      ]));
      const migrated: boolean = await runMigrationIfReconciled('user');
      expect(migrated).assertTrue();
      expect(countOps('s-migrated-p-v2-2', 'upsert', 'schedule')).assertEqual(0); // 已投递 → 不制造
      expect(countOps('p-v2-2', 'delete', 'project')).assertEqual(1); // D 态防御补墓碑
      expect(countActivities('create', 'schedule', 's-migrated-p-v2-2')).assertEqual(1); // 补审计一次
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      // 重复启动幂等（直调：outbox 有墓碑 op，不经门避免真实网络 drain）
      const ops: number = SyncStore.outbox().length;
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(SyncStore.outbox().length).assertEqual(ops);
      expect(countOps('s-migrated-p-v2-2', 'upsert', 'schedule')).assertEqual(0);
    });
  });

  // ---- 日程冲突解决：schedule 复合键冲突的保留本地/采用远端 ----
  // 场景 A（正常冲突，远端为 schedule 记录）/ B（远端墓碑，迁移门 mismatch）/
  // C（远端同 ID 记录非 schedule 类型——服务端类型守卫使原 ID 永久不可写）。
  // 裁决后冲突/拒绝隔离条目清除、迁移链路收敛（防迁移门重查回环）。
  describe('GnxScheduleConflictResolutionTest', () => {
    it('keepLocalRebasesCopyOntoRemoteRevision', 0, () => {
      // A 场景：保留本地 = 基于远端 revision rebase 重放；该实体的
      // 冲突/拒绝隔离条目一并清除（裁决动作取代旧操作）
      resetMigrationState();
      const copy: Schedule = plainSchedule('s-a', '本地版本', 2);
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedQuarantinedOp('op-conf-a', 's-a', 'conflicted');
      seedQuarantinedOp('op-rej-a', 's-a', 'rejected');
      seedScheduleConflict('s-a', JSON.stringify(copy), JSON.stringify(remoteScheduleRecord('s-a', 5)));
      resolveScheduleConflictKeepLocal('s-a');
      const after: Schedule | null = ScheduleStore.scheduleById('s-a');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.revision).assertEqual(6); // rebase 到远端 rev5 + 1
        expect(after.name).assertEqual('本地版本'); // 内容保留
      }
      expect(countOps('s-a', 'upsert', 'schedule')).assertEqual(1);
      expect(upsertBaseRevOf('s-a')).assertEqual(5); // baseRev 对齐远端版本
      expect(quarantinedOpCount('op-conf-a')).assertEqual(0); // 冲突隔离清除
      expect(quarantinedOpCount('op-rej-a')).assertEqual(0); // 拒绝隔离清除
      expect(SyncStore.conflicts().length).assertEqual(0);
      expect(countActivities('sync', 'schedule', 's-a')).assertEqual(1);
    });

    it('takeRemoteAdoptsRemoteContentOverCopy', 0, () => {
      // A 场景：采用远端 = 覆盖本地字段、对齐远端 revision（远端即权威，不发操作）
      resetMigrationState();
      const copy: Schedule = plainSchedule('s-a', '本地版本', 2);
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedScheduleConflict('s-a', JSON.stringify(copy), JSON.stringify(remoteScheduleRecord('s-a', 5)));
      resolveScheduleConflictTakeRemote('s-a');
      const after: Schedule | null = ScheduleStore.scheduleById('s-a');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.name).assertEqual('远端日程'); // remoteScheduleRecord 的名字
        expect(after.revision).assertEqual(5);
      }
      expect(countOps('s-a', 'upsert', 'schedule')).assertEqual(0); // 不发操作
      expect(countActivities('sync', 'schedule', 's-a')).assertEqual(1);
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('takeRemoteImportsRemoteScheduleWhenLocalMissing', 0, () => {
      // A 场景（本地已删）：采用远端 = 重新导入远端记录；畸形/部分字段按默认值兜底
      resetMigrationState();
      seedScheduleConflict('s-miss', '', JSON.stringify(remoteScheduleRecord('s-miss', 3)));
      resolveScheduleConflictTakeRemote('s-miss');
      const imported: Schedule | null = ScheduleStore.scheduleById('s-miss');
      expect(imported !== null).assertTrue();
      if (imported !== null) {
        expect(imported.name).assertEqual('远端日程');
        expect(imported.revision).assertEqual(3);
        expect(imported.date).assertEqual(''); // remoteScheduleRecord 无 date 字段 → 默认兜底
      }
      expect(countActivities('create', 'schedule', 's-miss')).assertEqual(1);
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('keepLocalOnRemoteTombstoneEnqueuesResurrection', 0, () => {
      // B 场景（远端墓碑）：保留本地 = rebase upsert（服务端同类型 upsert 命中
      // 墓碑 rev 即复活）；keep 无让位语义，迁移链路不在此路径收敛
      resetMigrationState();
      seedLegacy('p-bt');
      const copy: Schedule = migratedCopy('p-bt');
      copy.revision = 2;
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictKeepLocal(copy.id);
      const after: Schedule | null = ScheduleStore.scheduleById('s-migrated-p-bt');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.revision).assertEqual(5); // 墓碑 rev4 + 1
      }
      expect(countOps('s-migrated-p-bt', 'upsert', 'schedule')).assertEqual(1);
      expect(upsertBaseRevOf('s-migrated-p-bt')).assertEqual(4);
      expect(sourceExists('p-bt')).assertTrue(); // keep 不收敛源
      expect(migrationRecords().length).assertEqual(0);
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('takeRemoteOnRemoteTombstoneConvergesBackfillPair', 0, () => {
      // B 场景：采用远端 = 本地副本让位 + 迁移链路收敛（合成 completed 记录
      // 阻断主循环"全新迁移"重建副本 + 源删除 + 源墓碑入队）——不收敛则迁移门
      // 下次重查重新登记同一冲突（回环）
      resetMigrationState();
      seedLegacy('p-bt2');
      const copy: Schedule = migratedCopy('p-bt2');
      copy.revision = 2;
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedQuarantinedOp('op-conf-bt2', copy.id, 'conflicted');
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(ScheduleStore.scheduleById('s-migrated-p-bt2') === null).assertTrue(); // 副本让位
      expect(countActivities('delete', 'schedule', 's-migrated-p-bt2')).assertEqual(1); // 让位审计
      expect(quarantinedOpCount('op-conf-bt2')).assertEqual(0);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1); // 合成 completed 记录
      expect(recs[0].state).assertEqual('completed');
      expect(sourceExists('p-bt2')).assertFalse(); // 源收敛删除
      expect(countOps('p-bt2', 'delete', 'project')).assertEqual(1); // 源墓碑入队
      expect(SyncStore.conflicts().length).assertEqual(0);
      expect(migrateLegacySchedules('user')).assertEqual(0); // 下次启动零迁移动作（无回环）
    });

    it('keepLocalOnTypeMismatchRehomesCopyToFreshId', 0, () => {
      // C 场景（远端同 ID 记录非 schedule 类型）：服务端类型守卫使原 ID 对日程
      // 永久不可写——保留本地 = 副本重定居新 's-' ID 按新建重放（内容零丢失），
      // 旧 ID 的冲突/拒绝隔离条目清除，迁移记录收敛 completed + 源删除
      resetMigrationState();
      seedLegacy('p-ck');
      const copy: Schedule = migratedCopy('p-ck');
      copy.revision = 5;
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedQuarantinedOp('op-conf-ck', copy.id, 'conflicted');
      seedQuarantinedOp('op-rej-ck', copy.id, 'rejected');
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteRecord(copy.id, 5)));
      resolveScheduleConflictKeepLocal(copy.id);
      const schedules: Schedule[] = ScheduleStore.load();
      expect(schedules.length).assertEqual(1);
      const rehomed: Schedule = schedules[0];
      expect(rehomed.id !== 's-migrated-p-ck').assertTrue(); // 重定居新 ID
      expect(rehomed.id.startsWith('s-')).assertTrue();
      expect(rehomed.sourceProjectId).assertEqual('p-ck'); // 内容/来源零丢失
      expect(rehomed.revision).assertEqual(1); // 全新建路径
      expect(countOps(rehomed.id, 'upsert', 'schedule')).assertEqual(1);
      expect(upsertBaseRevOf(rehomed.id)).assertEqual(0);
      expect(countActivities('create', 'schedule', rehomed.id)).assertEqual(1);
      expect(quarantinedOpCount('op-conf-ck')).assertEqual(0); // 旧 ID 队列残留清除
      expect(quarantinedOpCount('op-rej-ck')).assertEqual(0);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(sourceExists('p-ck')).assertFalse();
      expect(countOps('p-ck', 'delete', 'project')).assertEqual(1);
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('takeRemoteOnTypeMismatchYieldsCopyAndConverges', 0, () => {
      // C 场景：采用远端 = 本地副本让位（远端记录由 project 侧处理）+ 迁移收敛
      resetMigrationState();
      seedLegacy('p-ct');
      const copy: Schedule = migratedCopy('p-ct');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteRecord(copy.id, 5)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(ScheduleStore.load().length).assertEqual(0); // 副本让位
      expect(countActivities('delete', 'schedule', copy.id)).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(sourceExists('p-ct')).assertFalse();
      expect(countOps('p-ct', 'delete', 'project')).assertEqual(1);
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('resolvedTombstoneConflictUnblocksMigrationGate', 0, async () => {
      // 端到端（PR #11 死角回归）：迁移门 mismatch（墓碑）登记 schedule 冲突 →
      // 迁移永久推迟；采用远端解决后，下次启动迁移门不再重新登记冲突（死锁解除）
      resetMigrationState();
      resumeSyncForGateTest();
      seedPreStateMachineCopy('p-e2e');
      RemoteRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteTombstoneSchedule('s-migrated-p-e2e', 2)], 87));
      };
      const first: boolean = await runMigrationIfReconciled('user');
      expect(first).assertFalse(); // mismatch → 推迟
      expect(SyncStore.conflicts().length).assertEqual(1);
      resolveScheduleConflictTakeRemote('s-migrated-p-e2e');
      expect(SyncStore.conflicts().length).assertEqual(0);
      // 下次启动：合成 completed 记录 + 源已删 → 无远端核验对象，源墓碑正常
      // 投递（动态 hook 按请求内 op 逐条回 applied），不再重新登记冲突
      DrainSubmitHook.impl = (requestJson: string): Promise<OpsResponse> => {
        const req: HookRequest = JSON.parse(requestJson) as HookRequest;
        const results: OpSubmitResult[] = [];
        for (const op of req.ops) {
          results.push(appliedResult(op.opId, op.entityId, op.newRev));
        }
        return Promise.resolve(opsResponseOf(results, 88));
      };
      RemoteRegistryHook.impl = null;
      const second: boolean = await runMigrationIfReconciled('user');
      expect(second).assertFalse(); // 无迁移动作（已收敛）
      expect(SyncStore.conflicts().length).assertEqual(0); // 死锁解除：无新冲突
      expect(ScheduleStore.load().length).assertEqual(0); // 副本未被重建
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      expect(countOps('p-e2e', 'delete', 'project')).assertEqual(0); // 墓碑已投递出队
    });
  });

  // ---- PR #12 审查修复回归：completed 迁移记录的源删除必须支持重新收敛 ----
  // 旧 bug：① ensureSourceDeletion 以 deleteEnqueued marker 作跳过依据——completed
  // 记录的旧墓碑已投递出队后源 Project 重现（远端陈旧数据）时不再入队新墓碑，
  // 本地源被删而远端记录残留，downSync 会再次导入；② convergeMigrationOnResolvedCopy
  // 新合成的 completed 记录在源已不在路径未持久化——重启后主循环按"全新迁移"
  // 重建已让位的副本。
  describe('GnxMigrationReconvergenceTest', () => {
    it('completedRecordWithDeliveredTombstoneRegeneratesFreshDeleteOp', 0, () => {
      // 审查场景 A：completed 记录 + deleteEnqueued=true + 旧墓碑已投递出队 +
      // 源 Project 重现 → 旧 marker 不得阻止重新收敛：生成新 UUID 删除操作
      // （不复用已被服务端去重的旧确定性 opId）、本地源删除、重复执行不重复生成
      resetMigrationState();
      seedLegacy('p-rd1');
      const copy: Schedule = migratedCopy('p-rd1');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      // completed 记录 + 双 marker 置位（旧墓碑 'migdel-p-rd1' 已投递，不在 Outbox）
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-rd1', 'p-rd1', 's-migrated-p-rd1', 'completed', 't0', 't1',
          3, 'migup-s-migrated-p-rd1', 'migdel-p-rd1', true, true)]));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(ScheduleStore.load().length).assertEqual(0); // 副本让位
      expect(countOps('p-rd1', 'delete', 'project')).assertEqual(1); // 新墓碑重新入队
      let newOpId: string = '';
      for (const e of SyncStore.outbox()) {
        if (e.entityId === 'p-rd1' && e.opType === 'delete') {
          newOpId = e.opId;
        }
      }
      expect(newOpId !== '').assertTrue();
      expect(newOpId !== 'migdel-p-rd1').assertTrue(); // 不复用旧 opId（已投递被去重）
      expect(sourceExists('p-rd1')).assertFalse(); // 本地源删除
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].deleteOpId).assertEqual(newOpId); // 记录跟踪新墓碑
      expect(recs[0].deleteEnqueued).assertTrue();
      // 同一裁决重复执行（冲突已消费）+ 下次启动迁移：不重复生成墓碑
      resolveScheduleConflictTakeRemote(copy.id);
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(countOps('p-rd1', 'delete', 'project')).assertEqual(1);
    });

    it('completedRecordWithQueuedTombstoneSkipsReenqueueButRemovesSource', 0, () => {
      // 审查场景 B：completed 记录 + 旧墓碑仍在 Outbox（冲突态条目）+ 源 Project
      // 重现 → 已有可投递墓碑不得重复入队；本地源正常收敛删除
      resetMigrationState();
      seedLegacy('p-rd2');
      const copy: Schedule = migratedCopy('p-rd2');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-rd2', 'p-rd2', 's-migrated-p-rd2', 'completed', 't0', 't1',
          3, 'migup-s-migrated-p-rd2', 'migdel-p-rd2', true, true)]));
      // 旧墓碑仍在队（冲突态 project 墓碑——未裁决前不得被顶掉，也不得双入队）
      const seeded: OutboxEntry = new OutboxEntry('migdel-p-rd2', 'p-rd2', 'delete', 3, 4, '',
        'user', new Date().toISOString(), 'project');
      seeded.conflicted = true;
      SyncStore.enqueue(seeded);
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(countOps('p-rd2', 'delete', 'project')).assertEqual(1); // 仅种子那份，无新增
      expect(sourceExists('p-rd2')).assertFalse(); // 本地源正常收敛删除
      expect(SyncStore.conflicts().length).assertEqual(0);
    });

    it('synthesizedCompletedRecordIsPersistedWithoutSource', 0, () => {
      // 审查场景 C：无迁移记录 + 源 Project 已不存在 + 远端冲突裁决 → 合成
      // completed 记录必须立即持久化（不能依赖后续分支偶然 save）；重新读取
      // （重启后）仍能读到；已让位的 Schedule 不被重建
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', '[]');
      const copy: Schedule = migratedCopy('p-rd3');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(ScheduleStore.load().length).assertEqual(0); // 副本让位
      // 重新读取持久层（模拟重启后读取）：合成记录已落盘
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].migrationId).assertEqual('mig-p-rd3');
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].completedAt !== '').assertTrue();
      expect(recs[0].scheduleId).assertEqual('s-migrated-p-rd3');
      // 下次启动：不重新创建已让位的 Schedule
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(ScheduleStore.load().length).assertEqual(0);
    });

    it('persistedSynthesizedRecordConvergesReappearedSourceWithoutRecreation', 0, () => {
      // 审查场景 D（端到端）：无迁移记录 + 源不存在时裁决（合成记录持久化）→
      // 源 Project 再次出现（远端陈旧数据）→ 主循环识别此前 completed 记录：
      // 不重建已让位的 Schedule、正确生成新的源删除墓碑（新 UUID，非旧确定性 opId）
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', '[]');
      const copy: Schedule = migratedCopy('p-rd4');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      // 源 Project 重现（远端陈旧数据流入）
      seedLegacy('p-rd4');
      expect(migrateLegacySchedules('user')).assertEqual(0); // 识别 completed，无迁移动作
      expect(ScheduleStore.load().length).assertEqual(0); // 不重建已让位的 Schedule
      expect(sourceExists('p-rd4')).assertFalse(); // 源收敛删除
      expect(countOps('p-rd4', 'delete', 'project')).assertEqual(1); // 新源删除墓碑
      let newOpId: string = '';
      for (const e of SyncStore.outbox()) {
        if (e.entityId === 'p-rd4' && e.opType === 'delete') {
          newOpId = e.opId;
        }
      }
      expect(newOpId !== '').assertTrue();
      expect(newOpId !== 'migdel-p-rd4').assertTrue(); // 新 UUID，不复用旧确定性 opId
      // 幂等：再次启动不重复生成墓碑
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(countOps('p-rd4', 'delete', 'project')).assertEqual(1);
    });

    it('rejectedTombstoneIsNotDeliverableAndFreshDeleteIsEnqueued', 0, () => {
      // 六轮审查场景 A：rejected Project 墓碑（服务端 invalid 隔离，永不投递）+
      // completed 记录 + 源 Project 重现 → rejected 不视为有效在队墓碑：生成新的
      // 有效删除操作（新 opId 不复用被拒绝的 opId），本地源在新墓碑入队并持久化
      // 后删除；原 rejected 隔离记录不得被静默清除
      resetMigrationState();
      seedLegacy('p-rj1');
      const copy: Schedule = migratedCopy('p-rj1');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-rj1', 'p-rj1', 's-migrated-p-rj1', 'completed', 't0', 't1',
          3, 'migup-s-migrated-p-rj1', 'migdel-p-rj1', true, true)]));
      const rejectedOp: OutboxEntry = new OutboxEntry('migdel-p-rj1', 'p-rj1', 'delete', 3, 4, '',
        'user', new Date().toISOString(), 'project');
      rejectedOp.rejected = true;
      SyncStore.enqueue(rejectedOp);
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      let rejectedPreserved: boolean = false;
      let freshOpId: string = '';
      for (const e of SyncStore.outbox()) {
        if (e.opId === 'migdel-p-rj1') {
          rejectedPreserved = e.rejected;
        }
        if (e.entityId === 'p-rj1' && e.opType === 'delete' && e.opId !== 'migdel-p-rj1') {
          freshOpId = e.opId;
        }
      }
      expect(rejectedPreserved).assertTrue(); // 原 rejected 隔离记录原样保留
      expect(freshOpId !== '').assertTrue(); // 新的有效删除操作已入队
      expect(freshOpId !== 'migdel-p-rj1').assertTrue(); // 不复用被拒绝操作的 opId
      expect(sourceExists('p-rj1')).assertFalse(); // 本地源在新墓碑入队后删除
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].deleteOpId).assertEqual(freshOpId); // 新墓碑已持久化
      // 幂等：下次启动不重复生成
      expect(migrateLegacySchedules('user')).assertEqual(0);
      let freshCount: number = 0;
      for (const e of SyncStore.outbox()) {
        if (e.entityId === 'p-rj1' && e.opType === 'delete' && e.opId === freshOpId) {
          freshCount++;
        }
      }
      expect(freshCount).assertEqual(1);
    });

    it('conflictedTombstoneStillCountsAsQueuedDelete', 0, () => {
      // 六轮审查场景 B：conflicted Project 墓碑 + completed 记录 + 源 Project 重现 →
      // 冲突操作仍在等待用户裁决，仍被识别为在队墓碑：不重复生成第二个删除操作，
      // 本地源正常收敛删除
      resetMigrationState();
      seedLegacy('p-rj2');
      const copy: Schedule = migratedCopy('p-rj2');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-rj2', 'p-rj2', 's-migrated-p-rj2', 'completed', 't0', 't1',
          3, 'migup-s-migrated-p-rj2', 'migdel-p-rj2', true, true)]));
      const conflictedOp: OutboxEntry = new OutboxEntry('migdel-p-rj2', 'p-rj2', 'delete', 3, 4, '',
        'user', new Date().toISOString(), 'project');
      conflictedOp.conflicted = true;
      SyncStore.enqueue(conflictedOp);
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(countOps('p-rj2', 'delete', 'project')).assertEqual(1); // 不重复生成
      let conflictedPreserved: boolean = false;
      for (const e of SyncStore.outbox()) {
        if (e.opId === 'migdel-p-rj2') {
          conflictedPreserved = e.conflicted;
        }
      }
      expect(conflictedPreserved).assertTrue(); // 仍是原冲突条目
      expect(sourceExists('p-rj2')).assertFalse(); // 本地源正常收敛删除
    });

    it('pendingTombstoneKeepsIdempotentSkip', 0, () => {
      // 六轮审查场景 C：普通 pending Project 墓碑（未冲突未拒绝）+ completed 记录 +
      // 源 Project 重现 → 已有会投递的在队墓碑，不重复入队（现有幂等行为不变）
      resetMigrationState();
      seedLegacy('p-rj3');
      const copy: Schedule = migratedCopy('p-rj3');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([copy]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations', JSON.stringify([
        new MigrationRecord('mig-p-rj3', 'p-rj3', 's-migrated-p-rj3', 'completed', 't0', 't1',
          3, 'migup-s-migrated-p-rj3', 'migdel-p-rj3', true, true)]));
      SyncStore.enqueue(new OutboxEntry('migdel-p-rj3', 'p-rj3', 'delete', 3, 4, '',
        'user', new Date().toISOString(), 'project'));
      seedScheduleConflict(copy.id, JSON.stringify(copy), JSON.stringify(remoteTombstoneSchedule(copy.id, 4)));
      resolveScheduleConflictTakeRemote(copy.id);
      expect(countOps('p-rj3', 'delete', 'project')).assertEqual(1); // 不重复入队
      expect(quarantinedOpCount('migdel-p-rj3')).assertEqual(1); // 仍是原 pending 条目
      expect(sourceExists('p-rj3')).assertFalse(); // 本地源收敛删除
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(countOps('p-rj3', 'delete', 'project')).assertEqual(1);
    });
  });
}
