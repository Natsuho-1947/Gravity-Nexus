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
 * - 旧版副本回填（三轮 P1-2）：副本存在 ≠ upsert 已投递——旧版 createOne 在
 *   实体落盘后、op 入队前中断（无 Outbox/无审计/无记录）→ 回填必须补齐 upsert
 *   与墓碑；有投递证据（create 审计已记）→ 不重复制造 upsert（避免冲突噪声）；
 * - completed 记录且副本已失时源 Project 重现（陈旧远端数据）：只补删不重建——
 *   用户已删的 Schedule 不被恢复；
 * - D 态防御（旧路径排序：源实体已删而墓碑未入队，v1 记录缺新字段）：恢复补齐
 *   墓碑与 upsert，不丢墓碑、不重复。
 *
 * 测试环境：ReliableStore 未 init → setString 仅写 AppStorage（纯内存环境）；
 * v2 迁移不经 createOne/deleteOne（不触网、不触发投递），op 留在 Outbox 供断言；
 * 迁移门测试经 DrainSubmitHook 注入网络响应（生产恒 null 走真实网络）。
 */

import { describe, it, expect } from '@ohos/hypium';
import { Project, ProjectStore, DrainSubmitHook } from '../../../main/ets/model/Project';
import { Schedule, ScheduleStore } from '../../../main/ets/model/Schedule';
import { OutboxEntry, ActivityEvent, SyncStore, entityResolved } from '../../../main/ets/model/Sync';
import { OpsResponse, OpSubmitResult, RemoteTaskRecord } from '../../../main/ets/net/AgentClient';
import { migrateLegacySchedules, migrationRecords, MigrationRecord, MigrationCrashPoint,
  runMigrationIfReconciled } from '../../../main/ets/model/UnifiedTasks';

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

function opsResponseOf(results: OpSubmitResult[], registryRev: number): OpsResponse {
  return { results: results, registryRev: registryRev };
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
      // 三轮 P1-2 回归（指令场景）：旧版副本实体已落盘（旧 createOne 在实体落盘后、
      // Outbox 入队前中断）；无 Schedule Outbox、无 Schedule create Activity、
      // 无迁移状态记录；重启回填 → upsert 与墓碑都必须补齐（不得凭副本存在跳过
      // upsert 后删源记录——那会丢失远端 Schedule）；再次启动幂等
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-p12-1')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-p12-1')]));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      assertConverged('p-p12-1', 's-migrated-p-p12-1');
    });

    it('preStateMachineBackfillWithUpsertEvidenceSkipsUpsert', 0, () => {
      // 三轮 P1-2 反向：能确认 upsert 已投递（create 审计已记=旧 createOne 完整
      // 跑完）→ 不重复制造无意义 upsert（避免冲突噪声），只补墓碑收敛源记录
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-p12-2')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-p12-2')]));
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), 'user', 'create', 'schedule', 's-migrated-p-p12-2', '旧日程', [], 1));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      expect(copyCount('p-p12-2', 's-migrated-p-p12-2')).assertEqual(1);
      expect(countOps('s-migrated-p-p12-2', 'upsert', 'schedule')).assertEqual(0); // 不重放已投递 upsert
      expect(countOps('p-p12-2', 'delete', 'project')).assertEqual(1);
      expect(sourceExists('p-p12-2')).assertFalse();
      expect(countActivities('create', 'schedule', 's-migrated-p-p12-2')).assertEqual(1); // 审计不重复
      expect(countActivities('delete', 'project', 'p-p12-2')).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].upsertEnqueued).assertTrue(); // 证据落进 marker
      // 再次启动不重复（幂等）
      const ops: number = SyncStore.outbox().length;
      const acts: number = SyncStore.activity().length;
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(SyncStore.outbox().length).assertEqual(ops);
      expect(SyncStore.activity().length).assertEqual(acts);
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
  });
}
