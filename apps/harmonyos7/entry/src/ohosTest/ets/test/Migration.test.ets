/**
 * PR #11 审查修复回归测试（旧式日程迁移状态机）
 * PR #11 review fix regression tests — legacy schedule migration state machine.
 *
 * 覆盖（修复②，回归清单 4/5/6/7）：正常迁移（started→completed 持久化）、
 * 重复调用幂等、进程中断恢复（started + 副本已建 + 原记录仍在 → 补删补记；
 * started + 副本已建 + 原记录已失 → 恢复扫描补记 completed）、状态机上线前的
 * 存量迁移回填（副本在、无记录 → 补删原记录 + 回填 completed）、completed 记录
 * 且副本已失时原 Project 重现（陈旧远端数据）→ 只补删不重建。
 *
 * 测试环境：gnx_sync_suspended=true 阻断投递（不触网），迁移产生的 op 留在
 * Outbox 断言墓碑与 upsert 一致性；ReliableStore 未 init → setString 仅写
 * AppStorage（纯内存环境）。
 */

import { describe, it, expect } from '@ohos/hypium';
import { Project, ProjectStore } from '../../../main/ets/model/Project';
import { Schedule, ScheduleStore } from '../../../main/ets/model/Schedule';
import { OutboxEntry, SyncStore, entityResolved } from '../../../main/ets/model/Sync';
import { migrateLegacySchedules, migrationRecords, MigrationRecord } from '../../../main/ets/model/UnifiedTasks';

function resetMigrationState(): void {
  AppStorage.setOrCreate<string>('gnx_projects', '[]');
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>('gnx_outbox', '[]');
  AppStorage.setOrCreate<string>('gnx_conflicts', '');
  AppStorage.setOrCreate<string>('gnx_schedule_migrations', '');
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
}

// 单日 Project（isSchedule 派生为 true）= 旧式日程
function legacyProject(id: string): Project {
  const p: Project = new Project(id, '旧日程', '备注', '#B8860B', '2026-12-01', '2026-12-01', false, [], [], false);
  p.revision = 1;
  return p;
}

function migratedCopy(sourceId: string): Schedule {
  const s: Schedule = new Schedule('s-migrated-' + sourceId, '旧日程', '备注', '#B8860B', '2026-12-01', true);
  s.sourceProjectId = sourceId;
  s.revision = 1;
  return s;
}

export default function migrationTest() {
  describe('GnxMigrationTest', () => {
    it('freshMigrationPersistsStartedAndCompleted', 0, () => {
      resetMigrationState();
      const seed: Project[] = [legacyProject('p-old-1')];
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify(seed));
      const count: number = migrateLegacySchedules('user');
      expect(count).assertEqual(1);
      // 副本：确定性 ID + sourceProjectId 留痕
      const schedules: Schedule[] = ScheduleStore.load();
      expect(schedules.length).assertEqual(1);
      expect(schedules[0].id).assertEqual('s-migrated-p-old-1');
      expect(schedules[0].sourceProjectId).assertEqual('p-old-1');
      // 原 Project 已删（墓碑 op 入 Outbox）
      expect(ProjectStore.load().length).assertEqual(0);
      // 状态机记录 completed
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].migrationId).assertEqual('mig-p-old-1');
      expect(recs[0].state).assertEqual('completed');
      // 回归清单 7：Schedule 与墓碑 op 一致——upsert(schedule) + delete(project) 均在队列
      const entries: OutboxEntry[] = SyncStore.outbox();
      expect(entries.length).assertEqual(2);
      let hasScheduleUpsert: boolean = false;
      let hasProjectDelete: boolean = false;
      for (const e of entries) {
        if (e.entityId === 's-migrated-p-old-1' && e.opType === 'upsert'
          && entityResolved(e.entityType) === 'schedule') {
          hasScheduleUpsert = true;
        }
        if (e.entityId === 'p-old-1' && e.opType === 'delete'
          && entityResolved(e.entityType) === 'project') {
          hasProjectDelete = true;
        }
      }
      expect(hasScheduleUpsert).assertTrue();
      expect(hasProjectDelete).assertTrue();
    });

    it('rerunIsIdempotent', 0, () => {
      // 回归清单 5：重复调用不重复迁移
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-2')]));
      expect(migrateLegacySchedules('user')).assertEqual(1);
      expect(migrateLegacySchedules('user')).assertEqual(0);
      expect(ScheduleStore.load().length).assertEqual(1);
      expect(migrationRecords().length).assertEqual(1);
      // 幂等重跑不追加任何 op
      expect(SyncStore.outbox().length).assertEqual(2);
    });

    it('interruptedStartedWithCopyAndSourceResumes', 0, () => {
      // 回归清单 4：进程在"副本已建、原记录删除 op 未投递/未生效"处被杀——
      // 重启后凭 started 记录 + 确定性 ID 恢复：补删原记录、补记 completed、不重建副本
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-3')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-old-3')]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations',
        JSON.stringify([new MigrationRecord('mig-p-old-3', 'p-old-3', 's-migrated-p-old-3', 'started', 't0', '')]));
      const count: number = migrateLegacySchedules('user');
      expect(count).assertEqual(1);
      expect(ScheduleStore.load().length).assertEqual(1);
      expect(ProjectStore.load().length).assertEqual(0);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
    });

    it('interruptedStartedWithCopyAndNoSourceCompletesViaRecoveryScan', 0, () => {
      // 回归清单 4 变体：started 记录 + 副本已建 + 原 Project 已失（删除已生效）
      // ——恢复扫描补记 completed，不再产生任何写入
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', '[]');
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-old-4')]));
      AppStorage.setOrCreate<string>('gnx_schedule_migrations',
        JSON.stringify([new MigrationRecord('mig-p-old-4', 'p-old-4', 's-migrated-p-old-4', 'started', 't0', '')]));
      const count: number = migrateLegacySchedules('user');
      expect(count).assertEqual(1);
      expect(ScheduleStore.load().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
      // 恢复扫描只补记账，不追加 op
      expect(SyncStore.outbox().length).assertEqual(0);
    });

    it('preStateMachineMigrationIsBackfilled', 0, () => {
      // 生产环境已有状态机上线前完成的迁移（无记录）+ 旧客户端重建路径：
      // 副本在、无记录、原 Project 仍在 → 补删原记录 + 回填 completed 记录
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-5')]));
      AppStorage.setOrCreate<string>('gnx_schedules', JSON.stringify([migratedCopy('p-old-5')]));
      const count: number = migrateLegacySchedules('user');
      expect(count).assertEqual(0);
      expect(ProjectStore.load().length).assertEqual(0);
      expect(ScheduleStore.load().length).assertEqual(1);
      const recs: MigrationRecord[] = migrationRecords();
      expect(recs.length).assertEqual(1);
      expect(recs[0].state).assertEqual('completed');
      expect(recs[0].scheduleId).assertEqual('s-migrated-p-old-5');
    });

    it('completedRecordWithoutCopyDoesNotRebuild', 0, () => {
      // completed 记录 + 副本已失（迁移后日程被用户删除）+ 原 Project 重现
      // （远端陈旧数据）：视为已迁移——只补删原记录，不重建副本（尊重删除意图）
      resetMigrationState();
      AppStorage.setOrCreate<string>('gnx_projects', JSON.stringify([legacyProject('p-old-6')]));
      AppStorage.setOrCreate<string>('gnx_schedules', '[]');
      AppStorage.setOrCreate<string>('gnx_schedule_migrations',
        JSON.stringify([new MigrationRecord('mig-p-old-6', 'p-old-6', 's-migrated-p-old-6', 'completed', 't0', 't1')]));
      const count: number = migrateLegacySchedules('user');
      expect(count).assertEqual(0);
      expect(ProjectStore.load().length).assertEqual(0);
      expect(ScheduleStore.load().length).assertEqual(0);
      expect(migrationRecords().length).assertEqual(1);
      expect(migrationRecords()[0].state).assertEqual('completed');
    });
  });
}
