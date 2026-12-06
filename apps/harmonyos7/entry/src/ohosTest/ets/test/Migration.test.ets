/**
 * PR #11 二轮审查回归测试：迁移状态机 v2 故障注入套件（真实生产写入路径）。
 * PR #11 second-round review regression — migration state machine v2 fault injection.
 *
 * 覆盖（修复②第二轮，A–F 六种中断恢复）：
 * - 10 个持久化边界逐点故障注入（MigrationCrashPoint：started/scheduleWrite/
 *   upsertEnqueue/upsertActivity/upsertMarker/deleteEnqueue/deleteActivity/
 *   deleteMarker/projectDelete/completed）——第一次调用在真实生产写入路径上于该点
 *   抛出中断，第二次调用恢复，逐点验证七条收敛判据（见 assertConverged）；
 * - 全新迁移：确定性 opId/sourceRev 捕获/墓碑 baseRev/marker 落盘；
 * - 状态机上线前存量迁移回填（副本在、无记录）：补删源记录 + 回填 completed，
 *   upsert 已由旧路径投递过不重放（不补 op）；
 * - completed 记录且副本已失时源 Project 重现（陈旧远端数据）：只补删不重建——
 *   用户已删的 Schedule 不被恢复；
 * - D 态防御（旧路径排序：源实体已删而墓碑未入队，v1 记录缺新字段）：恢复补齐
 *   墓碑与 upsert，不丢墓碑、不重复。
 *
 * 测试环境：ReliableStore 未 init → setString 仅写 AppStorage（纯内存环境）；
 * v2 迁移不经 createOne/deleteOne（不触网、不触发投递），op 留在 Outbox 供断言。
 */

import { describe, it, expect } from '@ohos/hypium';
import { Project, ProjectStore } from '../../../main/ets/model/Project';
import { Schedule, ScheduleStore } from '../../../main/ets/model/Schedule';
import { SyncStore, entityResolved } from '../../../main/ets/model/Sync';
import { migrateLegacySchedules, migrationRecords, MigrationRecord, MigrationCrashPoint } from '../../../main/ets/model/UnifiedTasks';

function resetMigrationState(): void {
  AppStorage.setOrCreate<string>('gnx_projects', '[]');
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>('gnx_outbox', '[]');
  AppStorage.setOrCreate<string>('gnx_activity', '[]');
  AppStorage.setOrCreate<string>('gnx_conflicts', '');
  AppStorage.setOrCreate<string>('gnx_schedule_migrations', '');
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
  MigrationCrashPoint.crashAfter = '';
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

// 恢复后统一验收（PR #11 二轮回归清单七条）：只有一份 Schedule、upsert/墓碑各恰一份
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

    it('preStateMachineMigrationIsBackfilled', 0, () => {
      // 状态机上线前的存量迁移（副本在、无记录、原 Project 仍在）：
      // 补删原记录（墓碑入队）+ 回填 completed；upsert 已由旧路径投递过，不补 op
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-5')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-old-5')]));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      expect(sourceExists('p-old-5')).assertFalse();
      expect(copyCount('p-old-5', 's-migrated-p-old-5')).assertEqual(1);
      expect(countOps('p-old-5', 'delete', 'project')).assertEqual(1);
      expect(countOps('s-migrated-p-old-5', 'upsert', 'schedule')).assertEqual(0); // 不重放已投递的 upsert
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].scheduleId).assertEqual('s-migrated-p-old-5');
      // 再次启动不重复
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
}
