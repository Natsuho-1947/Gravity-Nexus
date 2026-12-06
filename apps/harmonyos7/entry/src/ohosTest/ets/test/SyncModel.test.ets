/**
 * PR #11 审查修复回归测试（客户端同步模型）
 * PR #11 review fix regression tests — client sync model.
 *
 * 覆盖：修复③ 冲突 (entityType, entityId) 复合键（增删改查、同 ID 不同类型共存、
 * 旧记录缺失类型按 'project' 解释）；修复④ entityResolved 语义（缺失/空 →
 * 'project'，未知非空类型保留原值）；修复① 同步暂停统一拦截
 * （gnx_sync_suspended → drainOutbox 不投递不出队）+ Schema 三分支可观测行为。
 *
 * 说明：ohosTest 环境不调用 ReliableStore.init —— setString 只写 AppStorage
 * （文件路径为空时 flush 直接跳过），恰好提供纯内存测试环境；真实落盘路径由
 * 真机回归覆盖。
 */

import { describe, it, expect } from '@ohos/hypium';
import { OutboxEntry, SyncStore, ConflictItem, entityResolved } from '../../../main/ets/model/Sync';
import { ProjectStore } from '../../../main/ets/model/Project';
import { SyncSchema, SYNC_SCHEMA_VERSION } from '../../../main/ets/model/SyncSchema';

function resetSyncState(): void {
  AppStorage.setOrCreate<string>('gnx_projects', '[]');
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>('gnx_outbox', '[]');
  AppStorage.setOrCreate<string>('gnx_conflicts', '');
  AppStorage.setOrCreate<string>('gnx_activity', '');
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
}

export default function syncModelTest() {
  describe('GnxSyncModelTest', () => {
    it('entityResolvedSemantics', 0, () => {
      // 修复④：缺失/空 → 'project'（兼容规则，缺失≠未知）
      expect(entityResolved(undefined)).assertEqual('project');
      expect(entityResolved('')).assertEqual('project');
      // 已知类型原样返回
      expect(entityResolved('project')).assertEqual('project');
      expect(entityResolved('schedule')).assertEqual('schedule');
      // 未知非空类型保留原值——由调用方隔离，不得归并为 'project'
      expect(entityResolved('note')).assertEqual('note');
    });

    it('conflictCompositeKeyAddAndLookup', 0, () => {
      resetSyncState();
      // 修复③：同 entityId 不同实体类型的冲突各自保留，不互相覆盖
      SyncStore.addOrReplaceConflict(new ConflictItem('x-1', 'edit', 'l1', 'r1', 't1', 'project'));
      SyncStore.addOrReplaceConflict(new ConflictItem('x-1', 'edit', 'l2', 'r2', 't2', 'schedule'));
      let list: ConflictItem[] = SyncStore.conflicts();
      expect(list.length).assertEqual(2);
      // 同类型同 ID 才覆盖
      SyncStore.addOrReplaceConflict(new ConflictItem('x-1', 'edit', 'l3', 'r3', 't3', 'project'));
      list = SyncStore.conflicts();
      expect(list.length).assertEqual(2);
      const pc: ConflictItem | null = SyncStore.conflictFor('project', 'x-1');
      expect(pc === null ? '' : pc.localJson).assertEqual('l3');
      const sc: ConflictItem | null = SyncStore.conflictFor('schedule', 'x-1');
      expect(sc === null ? '' : sc.localJson).assertEqual('l2');
    });

    it('conflictCompositeKeyRemove', 0, () => {
      resetSyncState();
      SyncStore.addOrReplaceConflict(new ConflictItem('x-2', 'edit', 'l1', 'r1', 't1', 'project'));
      SyncStore.addOrReplaceConflict(new ConflictItem('x-2', 'edit', 'l2', 'r2', 't2', 'schedule'));
      // 修复③：删除只清同类型同 ID
      SyncStore.removeConflict('project', 'x-2');
      const list: ConflictItem[] = SyncStore.conflicts();
      expect(list.length).assertEqual(1);
      expect(entityResolved(list[0].entityType)).assertEqual('schedule');
      expect(SyncStore.conflictFor('project', 'x-2') === null).assertTrue();
      expect(SyncStore.conflictFor('schedule', 'x-2') !== null).assertTrue();
    });

    it('conflictCompositeKeyLegacyRecordWithoutType', 0, () => {
      resetSyncState();
      // 旧冲突记录（状态机/复合键之前落盘）缺失 entityType → 按 'project' 解释：
      // 新的 project 冲突应覆盖它，而不是因类型不同并存成两条
      const legacyJson: string =
        '[{"entityId":"x-3","kind":"edit","localJson":"old","remoteJson":"oldr","createdAt":"t0"}]';
      AppStorage.setOrCreate<string>('gnx_conflicts', legacyJson);
      let list: ConflictItem[] = SyncStore.conflicts();
      expect(list.length).assertEqual(1);
      expect(entityResolved(list[0].entityType)).assertEqual('project');
      SyncStore.addOrReplaceConflict(new ConflictItem('x-3', 'edit', 'new', 'newr', 't1', 'project'));
      list = SyncStore.conflicts();
      expect(list.length).assertEqual(1);
      expect(list[0].localJson).assertEqual('new');
    });

    it('hasOutboxForCompositeKey', 0, () => {
      resetSyncState();
      SyncStore.enqueue(new OutboxEntry('op-1', 'x-9', 'upsert', 0, 1, '{}', 'user', 't', 'schedule'));
      expect(SyncStore.hasOutboxFor('schedule', 'x-9')).assertTrue();
      expect(SyncStore.hasOutboxFor('project', 'x-9')).assertFalse();
      // 旧队列条目缺失 entityType → 按 'project' 解释
      const legacyOutboxJson: string =
        '[{"opId":"op-2","entityId":"x-10","opType":"upsert","baseRev":0,"newRev":1,' +
        '"payload":"{}","actor":"user","createdAt":"t","conflicted":false}]';
      AppStorage.setOrCreate<string>('gnx_outbox', legacyOutboxJson);
      expect(SyncStore.hasOutboxFor('project', 'x-10')).assertTrue();
      expect(SyncStore.hasOutboxFor('schedule', 'x-10')).assertFalse();
    });

    it('drainOutboxGatedWhenSuspended', 0, () => {
      // 修复①：同步暂停时投递入口统一拦截——条目留队、不出队、不触网
      resetSyncState();
      SyncStore.enqueue(new OutboxEntry('op-3', 'p-x', 'upsert', 0, 1, '{}', 'user', 't', 'project'));
      AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
      expect(SyncSchema.syncSuspended()).assertTrue();
      ProjectStore.drainOutbox();
      expect(SyncStore.pendingOutbox().length).assertEqual(1);
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(-1);
      // 恢复（未暂停）时 gate 放行——此用例只验证拦截语义；真实投递由真机回归覆盖
      AppStorage.setOrCreate<boolean>('gnx_sync_suspended', false);
      expect(SyncSchema.syncSuspended()).assertFalse();
    });

    it('schemaCheckOnLaunchBranches', 0, () => {
      // local === 版本 → 正常同步
      AppStorage.setOrCreate<number>('gnx_sync_schema', SYNC_SCHEMA_VERSION);
      expect(SyncSchema.checkOnLaunch()).assertTrue();
      // local > 版本 → 暂停同步（返回 false，不抛错、不落盘）
      AppStorage.setOrCreate<number>('gnx_sync_schema', SYNC_SCHEMA_VERSION + 1);
      expect(SyncSchema.checkOnLaunch()).assertFalse();
      expect(SyncSchema.syncSuspended() === false).assertTrue();
      // 注：local < 版本的升级分支依赖 ReliableStore.setNumbersBatch（要求 init 后的
      // 文件路径），在未 init 的单测环境会抛错——该分支由真机回归与后端测试覆盖
    });
  });
}
