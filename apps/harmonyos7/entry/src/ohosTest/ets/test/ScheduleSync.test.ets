/**
 * PR #14 回归测试：SyncCoordinator 下行分发 + 日程超时巡检 + 日历页写分流 + 数据 tick。
 * PR #14 regression — downSync dispatch, schedule overdue audit, calendar write routing, data tick.
 *
 * 覆盖：
 * - P1-2 SyncCoordinator.downSync（DownSyncRegistryHook 注入登记表，真实合并路径）：
 *   远端 schedule 导入 / 高版本采纳 / 远端墓碑 → schedule 删除冲突 /
 *   pending 操作防复活（本地无记录但 op 在队 → 不导入）/
 *   未知 entityType 隔离（不落 Project/Schedule 任一存储）/
 *   同步暂停拦截（不拉取不推进 rev）/ registryRev 未变跳过合并 /
 *   project 记录经协调器仍正常合并（重构回归）；
 * - P1-2 日程写操作触发统一投递：ScheduleStore.createOne 落盘后经
 *   ProjectStore.drainOutbox 组包提交（请求含 entityType='schedule' 的 op）；
 * - P1-3 ScheduleStore.checkOverdue：planned+已过日期记一次系统事件（跨"重启"
 *   ——活动日志清空后凭持久化标记不重复记）/ done 与未来日期跳过 /
 *   新建即超期当场记事件；
 * - P1-3 resolveScheduleConflictTakeRemote 采纳远端后补跑超时巡检
 *   （远端带来的 planned+已过日期组合当场记 overdue）；
 * - P1-1 日历页写分流（questUpdate/questMarkDone/questDelete）：
 *   独立日程按真实存储归属路由到 ScheduleStore（revision 递增、审计
 *   entityType='schedule'、参与者 cc 不被旧视图写路径破坏）；
 *   单日 Project（isSchedule 派生为 true 但存储在 ProjectStore）不误路由；
 * - P2-2 写路径落盘后广播 gnx_data_tick。
 *
 * 测试环境：ReliableStore 未 init → setString 仅写 AppStorage（纯内存环境）；
 * 默认 gnx_sync_suspended=true（写操作不触网），需投递/下行的用例显式恢复。
 */

import { describe, it, expect } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Project, ProjectStore, formatDate, DrainSubmitHook, bumpDataTick } from '../../../main/ets/model/Project';
import { Schedule, ScheduleStore, ScheduleProposalStore, ProposalDecision, PersonRef } from '../../../main/ets/model/Schedule';
import { OutboxEntry, ActivityEvent, SyncStore, ConflictItem } from '../../../main/ets/model/Sync';
import { OpsResponse, RemoteTaskRecord, TaskRegistryPayload } from '../../../main/ets/net/AgentClient';
import { SyncCoordinator, DownSyncRegistryHook } from '../../../main/ets/model/SyncCoordinator';
import { ReliableStore } from '../../../main/ets/model/ReliableStore';
import { questUpdate, questMarkDone, questDelete, isStandaloneSchedule,
  resolveScheduleConflictTakeRemote, RemoteRegistryHook } from '../../../main/ets/model/UnifiedTasks';

function resetScheduleSyncState(): void {
  AppStorage.setOrCreate<string>('gnx_projects', '[]');
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>('gnx_outbox', '[]');
  AppStorage.setOrCreate<string>('gnx_activity', '[]');
  AppStorage.setOrCreate<string>('gnx_conflicts', '');
  AppStorage.setOrCreate<string>('gnx_overdue_marks', '[]');
  AppStorage.setOrCreate<string>('gnx_schedule_proposals', '[]');
  AppStorage.setOrCreate<string>('gnx_schedule_proposal_decisions', '[]');
  AppStorage.setOrCreate<number>('gnx_last_registry_rev', -1);
  AppStorage.setOrCreate<number>('gnx_data_tick', 0);
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
  DrainSubmitHook.impl = null;
  DownSyncRegistryHook.impl = null;
  RemoteRegistryHook.impl = null;
}

function resumeSync(): void {
  AppStorage.setOrCreate<boolean>('gnx_sync_suspended', false);
}

function countActs(action: string, entityType: string, entityId: string): number {
  let n: number = 0;
  for (const ev of SyncStore.activity()) {
    if (ev.action === action && ev.entityType === entityType && ev.entityId === entityId) {
      n++;
    }
  }
  return n;
}

// 最近一条匹配的审计事件（字段级 diff / actor 断言用）
function lastAct(action: string, entityType: string, entityId: string): ActivityEvent | null {
  const acts: ActivityEvent[] = SyncStore.activity();
  for (let i = acts.length - 1; i >= 0; i--) {
    const ev: ActivityEvent = acts[i];
    if (ev.action === action && ev.entityType === entityType && ev.entityId === entityId) {
      return ev;
    }
  }
  return null;
}

function registryOf(tasks: RemoteTaskRecord[], registryRev: number): TaskRegistryPayload {
  return { tasks: tasks, registryRev: registryRev, syncedAt: '2026-12-10T00:00:00.000Z' };
}

function emptyOpsResponse(registryRev: number): OpsResponse {
  return { results: [], registryRev: registryRev };
}

// 远端 schedule 记录：服务端把 upsert payload 原样落盘并随登记表返回——JSON
// 里带全 Schedule 字段（date/isAllDay/status/attendees…），TS 接口只声明公共
// 字段；经 JSON.parse 惯例构造，与生产 JSON.parse(text) as TaskRegistryPayload
// 同构（不为接口造子类型，不丢字段）
function remoteScheduleFull(id: string, name: string, date: string, status: string,
  revision: number, deleted: boolean): RemoteTaskRecord {
  const json: string = '{"id":"' + id + '","entityType":"schedule","name":"' + name + '","desc":"远端备注",'
    + '"color":"#007AFF","startDate":"' + date + '","endDate":"' + date + '","byAgent":false,'
    + '"cc":[],"ccSent":[],"hidden":false,"done":false,"doneAt":"",'
    + '"revision":' + revision + ',"origin":"agent","lastModifiedBy":"agent",'
    + '"updatedAt":"2026-12-10T00:00:00.000Z","deleted":' + (deleted ? 'true' : 'false') + ','
    + '"date":"' + date + '","isAllDay":true,"startTime":"","endTime":"",'
    + '"status":"' + status + '","completedAt":"","projectId":"","attendees":[],'
    + '"legacyCcSent":[],"sourceProjectId":""}';
  return JSON.parse(json) as RemoteTaskRecord;
}

// 远端 schedule 记录（lastModifiedBy 以 JSON 原文注入——异构/旧版服务端可能给出
// 非字符串值，验证采纳路径的 actor 类型防御）
function remoteScheduleWithActor(id: string, name: string, date: string, revision: number,
  lastModifiedByJson: string): RemoteTaskRecord {
  const json: string = '{"id":"' + id + '","entityType":"schedule","name":"' + name + '","desc":"远端备注",'
    + '"color":"#007AFF","startDate":"' + date + '","endDate":"' + date + '","byAgent":false,'
    + '"cc":[],"ccSent":[],"hidden":false,"done":false,"doneAt":"",'
    + '"revision":' + revision + ',"origin":"agent","lastModifiedBy":' + lastModifiedByJson + ','
    + '"updatedAt":"2026-12-10T00:00:00.000Z","deleted":false,'
    + '"date":"' + date + '","isAllDay":true,"startTime":"","endTime":"",'
    + '"status":"planned","completedAt":"","projectId":"","attendees":[],'
    + '"legacyCcSent":[],"sourceProjectId":""}';
  return JSON.parse(json) as RemoteTaskRecord;
}

function remoteProjectRecord(id: string, revision: number, byAgent: boolean = false): RemoteTaskRecord {
  return {
    id: id,
    entityType: 'project',
    name: '远端项目',
    desc: '',
    color: '#B8860B',
    startDate: '2026-11-01',
    endDate: '2026-12-30',
    byAgent: byAgent,
    cc: [],
    ccSent: [],
    hidden: false,
    done: false,
    doneAt: '',
    revision: revision,
    origin: 'user',
    lastModifiedBy: 'user',
    updatedAt: '2026-12-10T00:00:00.000Z',
    deleted: false
  };
}

// 未来日期（不触发超时巡检）
function futureDate(): string {
  return '2030-06-01';
}

export default function scheduleSyncTest() {
  // ---- P1-2：SyncCoordinator 下行分发（project/schedule 单次遍历合并） ----
  describe('GnxDownSyncDispatchTest', () => {
    it('downSyncImportsRemoteSchedule', 0, async () => {
      // 本地无记录 + 无在途操作 → 导入远端日程；记 create 审计；推进 registryRev
      resetScheduleSyncState();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-1', '远端日程', futureDate(), 'planned', 3, false)], 88));
      };
      await SyncCoordinator.downSync();
      const imported: Schedule | null = ScheduleStore.scheduleById('s-ds-1');
      expect(imported !== null).assertTrue();
      if (imported !== null) {
        expect(imported.name).assertEqual('远端日程');
        expect(imported.date).assertEqual(futureDate());
        expect(imported.revision).assertEqual(3);
      }
      expect(countActs('create', 'schedule', 's-ds-1')).assertEqual(1);
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(88);
    });

    it('downSyncAdoptsHigherRevisionSchedule', 0, async () => {
      // 本地 rev 2 + 远端 rev 5 + 无在途操作 → 采纳远端内容并对齐权威版本
      resetScheduleSyncState();
      resumeSync();
      const local: Schedule = new Schedule('s-ds-adopt', '本地日程', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-adopt', '远端新名', futureDate(), 'planned', 5, false)], 89));
      };
      await SyncCoordinator.downSync();
      const after: Schedule | null = ScheduleStore.scheduleById('s-ds-adopt');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.name).assertEqual('远端新名');
        expect(after.revision).assertEqual(5);
      }
      expect(countActs('update', 'schedule', 's-ds-adopt')).assertEqual(1);
    });

    it('downSyncAdoptRecordsFieldLevelDiff', 0, async () => {
      // PR #14 审查 P3：采纳远端更新时审计记字段级 changedFields（name 变化被识别）
      resetScheduleSyncState();
      resumeSync();
      const local: Schedule = new Schedule('s-ds-diff', '本地日程', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-diff', '远端新名', futureDate(), 'planned', 5, false)], 91));
      };
      await SyncCoordinator.downSync();
      const ev: ActivityEvent | null = lastAct('update', 'schedule', 's-ds-diff');
      expect(ev !== null).assertTrue();
      if (ev !== null) {
        expect(ev.changedFields.indexOf('name') >= 0).assertTrue();
        expect(ev.changedFields.indexOf('status') >= 0).assertFalse(); // 未变化字段不入 diff
        expect(ev.actor).assertEqual('agent');
      }
    });

    it('downSyncAdoptNonStringLastModifiedByFallsBackToOrigin', 0, async () => {
      // PR #14 审查 P3：lastModifiedBy 非字符串（异构服务端）→ 回落 origin
      resetScheduleSyncState();
      resumeSync();
      const local: Schedule = new Schedule('s-ds-actor', '本地日程', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleWithActor('s-ds-actor', '远端日程', futureDate(), 5, '5')], 92));
      };
      await SyncCoordinator.downSync();
      const ev: ActivityEvent | null = lastAct('update', 'schedule', 's-ds-actor');
      expect(ev !== null).assertTrue();
      if (ev !== null) {
        expect(ev.actor).assertEqual('agent'); // origin 回落
      }
    });

    it('downSyncTombstoneRegistersScheduleDeleteConflict', 0, async () => {
      // 远端墓碑 + 本地仍在 + 无在途操作 → schedule 删除冲突（复合键登记，本地不删）
      resetScheduleSyncState();
      resumeSync();
      const local: Schedule = new Schedule('s-ds-tomb', '本地日程', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-tomb', '远端日程', futureDate(), 'planned', 5, true)], 90));
      };
      await SyncCoordinator.downSync();
      const conflict: ConflictItem | null = SyncStore.conflictFor('schedule', 's-ds-tomb');
      expect(conflict !== null).assertTrue();
      if (conflict !== null) {
        expect(conflict.kind).assertEqual('delete');
      }
      expect(ScheduleStore.scheduleById('s-ds-tomb') !== null).assertTrue(); // 本地保留待裁决
    });

    it('downSyncPendingOpPreventsResurrection', 0, async () => {
      // 本地无记录但存在待投递 schedule upsert（离线新建未送达）→ 不导入，
      // 等投递对账后自然收敛（防复活）
      resetScheduleSyncState();
      resumeSync();
      SyncStore.enqueue(new OutboxEntry('op-pend-1', 's-ds-pend', 'upsert', 0, 1,
        '{}', 'user', new Date().toISOString(), 'schedule'));
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-pend', '远端日程', futureDate(), 'planned', 4, false)], 91));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleStore.scheduleById('s-ds-pend')).assertNull(); // 未被导入复活
      expect(countActs('create', 'schedule', 's-ds-pend')).assertEqual(0);
    });

    it('downSyncPendingOpPreventsOverwrite', 0, async () => {
      // 本地 rev 2 + 远端 rev 5 但本地有在途 upsert → 不采纳（离线编辑未送达，
      // 不得被远端覆盖）
      resetScheduleSyncState();
      resumeSync();
      const local: Schedule = new Schedule('s-ds-ow', '本地新编辑', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      SyncStore.enqueue(new OutboxEntry('op-ow-1', 's-ds-ow', 'upsert', 1, 2,
        JSON.stringify(local), 'user', new Date().toISOString(), 'schedule'));
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-ow', '远端旧名', futureDate(), 'planned', 5, false)], 92));
      };
      await SyncCoordinator.downSync();
      const after: Schedule | null = ScheduleStore.scheduleById('s-ds-ow');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.name).assertEqual('本地新编辑'); // 未被覆盖
        expect(after.revision).assertEqual(2);
      }
    });

    it('downSyncIsolatesUnknownEntityType', 0, async () => {
      // 未知非空类型（未来实体）不落入任一存储——留在登记表等支持它的客户端
      resetScheduleSyncState();
      resumeSync();
      const future: RemoteTaskRecord = {
        id: 'x-future-1',
        entityType: 'futureThing',
        name: '未来实体',
        desc: '',
        color: '#B8860B',
        startDate: '',
        endDate: '',
        byAgent: false,
        cc: [],
        ccSent: [],
        hidden: false,
        done: false,
        doneAt: '',
        revision: 1,
        origin: 'agent',
        lastModifiedBy: 'agent',
        updatedAt: '2026-12-10T00:00:00.000Z',
        deleted: false
      };
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([future], 93));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleStore.scheduleById('x-future-1')).assertNull();
      let inProjects: boolean = false;
      for (const p of ProjectStore.load()) {
        if (p.id === 'x-future-1') {
          inProjects = true;
        }
      }
      expect(inProjects).assertFalse();
      // registryRev 照常推进（未知类型隔离 ≠ 拉取失败）
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(93);
    });

    it('downSyncSuspendedSkipsFetchAndMerge', 0, async () => {
      // 同步暂停（Schema 高于客户端）→ 不拉取（hook 不触发）、不导入、不推进 rev
      resetScheduleSyncState();
      let fetched: boolean = false;
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        fetched = true;
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-sus', '远端日程', futureDate(), 'planned', 3, false)], 94));
      };
      await SyncCoordinator.downSync();
      expect(fetched).assertFalse();
      expect(ScheduleStore.scheduleById('s-ds-sus')).assertNull();
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(-1);
    });

    it('downSyncSameRegistryRevSkipsMerge', 0, async () => {
      // registryRev 与上次一致 → 跳过合并（拉取到达但无导入）
      resetScheduleSyncState();
      resumeSync();
      SyncStore.setLastSeenRegistryRev(87);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-ds-same', '远端日程', futureDate(), 'planned', 3, false)], 87));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleStore.scheduleById('s-ds-same')).assertNull();
    });

    it('downSyncImportsAgentAssignedProjectAuthoritatively', 0, async () => {
      // D-022：Agent 分配的项目（byAgent）经 downSync 直接权威入库，无需提案草稿；
      // 用户本地改颜色/备注后 revision+1，同版本远端不覆盖
      resetScheduleSyncState();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteProjectRecord('p-agent-1', 3, true)], 100));
      };
      await SyncCoordinator.downSync();
      let imported: Project | undefined = undefined;
      for (const p of ProjectStore.load()) {
        if (p.id === 'p-agent-1') {
          imported = p;
        }
      }
      expect(imported !== undefined).assertTrue();
      if (imported !== undefined) {
        expect(imported.byAgent).assertTrue();
        expect(imported.revision).assertEqual(3);
        expect(imported.color).assertEqual('#B8860B');
      }
      // 用户本地编辑颜色与备注（暂停同步：只验证本地修订，不触发真实网络投递，
      // 避免在途 drain 影响后续用例）
      AppStorage.setOrCreate<boolean>('gnx_sync_suspended', true);
      ProjectStore.updateOne('p-agent-1', 'user', (t: Project) => {
        t.color = '#FF9500';
        t.desc = '用户本地备注';
      });
      let edited: Project | undefined = undefined;
      for (const p of ProjectStore.load()) {
        if (p.id === 'p-agent-1') {
          edited = p;
        }
      }
      expect(edited !== undefined).assertTrue();
      if (edited !== undefined) {
        expect(edited.revision).assertEqual(4);
        expect(edited.color).assertEqual('#FF9500');
      }
      // 同版本（rev 3）远端再次下发：不得覆盖本地修订
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteProjectRecord('p-agent-1', 3, true)], 101));
      };
      await SyncCoordinator.downSync();
      let after: Project | undefined = undefined;
      for (const p of ProjectStore.load()) {
        if (p.id === 'p-agent-1') {
          after = p;
        }
      }
      expect(after !== undefined).assertTrue();
      if (after !== undefined) {
        expect(after.revision).assertEqual(4);
        expect(after.color).assertEqual('#FF9500');
        expect(after.desc).assertEqual('用户本地备注');
      }
    });

    it('downSyncStillMergesProjectRecords', 0, async () => {
      // 重构回归：project 记录经协调器同一次 downSync 正常导入项目侧
      resetScheduleSyncState();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteProjectRecord('p-ds-1', 4)], 95));
      };
      await SyncCoordinator.downSync();
      let imported: Project | undefined = undefined;
      for (const p of ProjectStore.load()) {
        if (p.id === 'p-ds-1') {
          imported = p;
          break;
        }
      }
      expect(imported !== undefined).assertTrue();
      if (imported !== undefined) {
        expect(imported.name).assertEqual('远端项目');
        expect(imported.revision).assertEqual(4);
      }
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(95);
    });
  });

  // ---- P1-2：日程写操作触发统一投递管线 ----
  describe('GnxScheduleDrainTest', () => {
    it('scheduleWriteDrainsUnifiedPipeline', 0, () => {
      // ScheduleStore.createOne 落盘后触发 ProjectStore.drainOutbox——请求组包
      // 带上 entityType='schedule' 的 op（管线与实体类型无关，同批提交）
      resetScheduleSyncState();
      resumeSync();
      let seen: string = '';
      DrainSubmitHook.impl = (payloadJson: string): Promise<OpsResponse> => {
        seen = payloadJson;
        return Promise.resolve(emptyOpsResponse(96));
      };
      const s: Schedule = new Schedule('s-drain-1', '日程投递', '', '#007AFF', futureDate(), true);
      ScheduleStore.createOne(s, 'user');
      expect(seen.indexOf('s-drain-1') >= 0).assertTrue();
      expect(seen.indexOf('"entityType":"schedule"') >= 0).assertTrue();
    });
  });

  // ---- P1-3：日程超时巡检 ----
  describe('GnxScheduleOverdueTest', () => {
    it('checkOverdueRecordsScheduleOnceAndDedupesAcrossRestart', 0, () => {
      // planned + date 已过今天 → 记一次系统事件（actor='system'，
      // changedFields=['date']）；重复调用去重；活动日志清空（环形逐出等价
      // 模拟"重启"）后凭持久化标记仍不重复记
      resetScheduleSyncState();
      const yesterday: string = formatDate(new Date(Date.now() - 86400000));
      const s: Schedule = new Schedule('s-ovd-1', '超时日程', '', '#007AFF', yesterday, true);
      ScheduleStore.save([s]);
      ScheduleStore.checkOverdue();
      expect(countActs('overdue', 'schedule', 's-ovd-1')).assertEqual(1);
      ScheduleStore.checkOverdue();
      expect(countActs('overdue', 'schedule', 's-ovd-1')).assertEqual(1); // 去重
      AppStorage.setOrCreate<string>('gnx_activity', '[]');
      ScheduleStore.checkOverdue();
      expect(countActs('overdue', 'schedule', 's-ovd-1')).assertEqual(0); // 无新增
    });

    it('checkOverdueSkipsDoneAndFutureSchedules', 0, () => {
      // done（即使日期已过）与未来日期不记超时
      resetScheduleSyncState();
      const yesterday: string = formatDate(new Date(Date.now() - 86400000));
      const tomorrow: string = formatDate(new Date(Date.now() + 86400000));
      const done: Schedule = new Schedule('s-ovd-done', '已完成日程', '', '#007AFF', yesterday, true);
      done.status = 'done';
      done.completedAt = '2026-12-01T00:00:00.000Z';
      const future: Schedule = new Schedule('s-ovd-fut', '未来日程', '', '#007AFF', tomorrow, true);
      ScheduleStore.save([done, future]);
      ScheduleStore.checkOverdue();
      expect(SyncStore.activity().length).assertEqual(0);
    });

    it('createOverdueScheduleRecordsEventImmediately', 0, () => {
      // 新建即已超期 → createOne 落盘后立即巡检记事件，不等下次启动
      resetScheduleSyncState();
      const yesterday: string = formatDate(new Date(Date.now() - 86400000));
      const s: Schedule = new Schedule('s-ovd-new', '新建超时', '', '#007AFF', yesterday, true);
      ScheduleStore.createOne(s, 'user');
      expect(countActs('overdue', 'schedule', 's-ovd-new')).assertEqual(1);
    });

    it('takeRemoteAdoptionRunsOverdueAudit', 0, () => {
      // 采纳远端（A 分支）后补跑巡检：远端带来的 planned+已过日期当场记 overdue
      resetScheduleSyncState();
      const local: Schedule = new Schedule('s-tr-1', '本地日程', '', '#007AFF', futureDate(), true);
      local.revision = 2;
      ScheduleStore.save([local]);
      const remote: Schedule = new Schedule('s-tr-1', '远端日程', '', '#007AFF', '2020-01-01', true);
      remote.revision = 5;
      remote.status = 'planned';
      SyncStore.addOrReplaceConflict(new ConflictItem('s-tr-1', 'edit', JSON.stringify(local),
        JSON.stringify(remote), new Date().toISOString(), 'schedule'));
      resolveScheduleConflictTakeRemote('s-tr-1');
      const after: Schedule | null = ScheduleStore.scheduleById('s-tr-1');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.date).assertEqual('2020-01-01');
        expect(after.revision).assertEqual(5);
      }
      expect(countActs('overdue', 'schedule', 's-tr-1')).assertEqual(1);
    });
  });

  // ---- P1-1：日历页写分流（按真实存储归属路由） ----
  describe('GnxQuestRoutingTest', () => {
    it('questUpdateRoutesStandaloneScheduleToScheduleStore', 0, () => {
      // 独立日程：questUpdate 经视图 mutate 后回写 ScheduleStore——revision 递增、
      // 审计 entityType='schedule'；参与者 cc 不被旧视图写路径破坏；
      // ProjectStore 不出现该实体（不误写）
      resetScheduleSyncState();
      const s: Schedule = new Schedule('s-route-1', '原日程', '备注', '#007AFF', futureDate(), true);
      s.cc = [new PersonRef('c-1', '王总')];
      ScheduleStore.createOne(s, 'user'); // 暂停态：入队不投递
      AppStorage.setOrCreate<string>('gnx_outbox', '[]'); // 清队以便断言 revision 链
      questUpdate('s-route-1', 'user', (p: Project) => {
        p.name = '改名日程';
      });
      const after: Schedule | null = ScheduleStore.scheduleById('s-route-1');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.name).assertEqual('改名日程');
        expect(after.revision).assertEqual(2);
        expect(after.cc.length).assertEqual(1); // 参与者不动
        expect(after.cc[0].displayName).assertEqual('王总');
        expect(after.date).assertEqual(futureDate()); // 日期不经白名单外字段漂移
      }
      expect(countActs('update', 'schedule', 's-route-1')).assertEqual(1);
      let inProjects: boolean = false;
      for (const p of ProjectStore.load()) {
        if (p.id === 's-route-1') {
          inProjects = true;
        }
      }
      expect(inProjects).assertFalse();
      expect(isStandaloneSchedule('s-route-1')).assertTrue();
    });

    it('questUpdateKeepsSingleDayProjectInProjectStore', 0, () => {
      // 单日 Project（isSchedule 派生为 true 但存储在 ProjectStore）：按真实
      // 存储归属路由，不误建 Schedule、不丢编辑
      resetScheduleSyncState();
      const p: Project = new Project('p-single-1', '单日项目', '', '#B8860B', '2026-12-01', '2026-12-01', false, [], [], false);
      ProjectStore.createOne(p, 'user');
      AppStorage.setOrCreate<string>('gnx_outbox', '[]');
      questUpdate('p-single-1', 'user', (t: Project) => {
        t.name = '改名单日';
      });
      expect(ScheduleStore.scheduleById('p-single-1')).assertNull(); // 不误路由
      expect(isStandaloneSchedule('p-single-1')).assertFalse();
      let renamed: boolean = false;
      for (const q of ProjectStore.load()) {
        if (q.id === 'p-single-1' && q.name === '改名单日') {
          renamed = true;
        }
      }
      expect(renamed).assertTrue();
    });

    it('questMarkDoneAndDeleteRouteBothStores', 0, () => {
      // 完成/删除分流：日程 → status='done'+completedAt / ScheduleStore.deleteOne；
      // 项目 → done/doneAt / ProjectStore.deleteOne
      resetScheduleSyncState();
      const s: Schedule = new Schedule('s-done-1', '日程完成', '', '#007AFF', futureDate(), true);
      ScheduleStore.createOne(s, 'user');
      const p: Project = new Project('p-done-1', '项目完成', '', '#B8860B', '2026-11-01', '2026-12-30', false, [], [], false);
      ProjectStore.createOne(p, 'user');
      AppStorage.setOrCreate<string>('gnx_outbox', '[]');
      questMarkDone('s-done-1', 'user');
      questMarkDone('p-done-1', 'user');
      const afterSchedule: Schedule | null = ScheduleStore.scheduleById('s-done-1');
      expect(afterSchedule !== null).assertTrue();
      if (afterSchedule !== null) {
        expect(afterSchedule.status).assertEqual('done');
        expect(afterSchedule.completedAt !== '').assertTrue();
      }
      let projectDone: boolean = false;
      for (const q of ProjectStore.load()) {
        if (q.id === 'p-done-1' && q.done && q.doneAt !== '') {
          projectDone = true;
        }
      }
      expect(projectDone).assertTrue();
      questDelete('s-done-1', 'user');
      questDelete('p-done-1', 'user');
      expect(ScheduleStore.scheduleById('s-done-1')).assertNull();
      let projectGone: boolean = true;
      for (const q of ProjectStore.load()) {
        if (q.id === 'p-done-1') {
          projectGone = false;
        }
      }
      expect(projectGone).assertTrue();
    });
  });

  // ---- PR #16：Agent 日程提案审批流 ----
  describe('GnxProposalTest', () => {
    it('proposedRecordGoesToProposalStoreNotLiveSchedules', 0, async () => {
      // 远端 status='proposed' → 进提案区，正式日程列表与旧视图均不出现
      resetScheduleSyncState();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-1', '提案日程', futureDate(), 'proposed', 2, false)], 93));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleStore.scheduleById('s-prop-1') === null).assertTrue();
      const prop: Schedule | null = ScheduleProposalStore.proposalById('s-prop-1');
      expect(prop !== null).assertTrue();
      if (prop !== null) {
        expect(prop.status).assertEqual('proposed');
        expect(prop.revision).assertEqual(2);
      }
      expect(SyncStore.lastSeenRegistryRev()).assertEqual(93);
    });

    it('approveProposalCommitsWithRebasedRevision', 0, () => {
      // 批准 → 正式日程 planned、revision=远端+1、Outbox baseRev=远端版本、决策 approved
      resetScheduleSyncState();
      const p: Schedule = new Schedule('s-prop-2', '提案日程', '备注', '#007AFF', futureDate(), true);
      p.status = 'proposed';
      p.revision = 3;
      p.origin = 'agent';
      ScheduleProposalStore.upsert(p);
      ScheduleStore.approveProposal(p, 'user');
      const live: Schedule | null = ScheduleStore.scheduleById('s-prop-2');
      expect(live !== null).assertTrue();
      if (live !== null) {
        expect(live.status).assertEqual('planned');
        expect(live.revision).assertEqual(4);
        expect(live.lastModifiedBy).assertEqual('user');
      }
      let baseRev: number = -1;
      let newRev: number = -1;
      for (const e of SyncStore.pendingOutbox()) {
        if (e.entityId === 's-prop-2') {
          baseRev = e.baseRev;
          newRev = e.newRev;
        }
      }
      expect(baseRev).assertEqual(3);
      expect(newRev).assertEqual(4);
      const d: ProposalDecision | null = ScheduleProposalStore.decisionFor('s-prop-2');
      expect(d !== null && d.decision === 'approved').assertTrue();
    });

    it('rejectedProposalIsNotReimported', 0, async () => {
      // 拒绝 → 同版本再次下行不复活
      resetScheduleSyncState();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-3', '提案日程', futureDate(), 'proposed', 2, false)], 94));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleProposalStore.proposalById('s-prop-3') !== null).assertTrue();
      ScheduleStore.rejectProposal('s-prop-3', 'user');
      expect(ScheduleProposalStore.proposalById('s-prop-3') === null).assertTrue();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-3', '提案日程', futureDate(), 'proposed', 2, false)], 95));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleProposalStore.proposalById('s-prop-3') === null).assertTrue();
      const d: ProposalDecision | null = ScheduleProposalStore.decisionFor('s-prop-3');
      expect(d !== null && d.decision === 'rejected').assertTrue();
    });

    it('higherRevisionReproposesAfterRejection', 0, async () => {
      // Agent 改版（rev 5 > 拒绝时 rev 2）→ 重新进入提案区
      resetScheduleSyncState();
      resumeSync();
      const p: Schedule = new Schedule('s-prop-4', '旧提案', '', '#007AFF', futureDate(), true);
      p.status = 'proposed';
      p.revision = 2;
      ScheduleProposalStore.upsert(p);
      ScheduleStore.rejectProposal('s-prop-4', 'user');
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-4', '改版提案', futureDate(), 'proposed', 5, false)], 96));
      };
      await SyncCoordinator.downSync();
      const again: Schedule | null = ScheduleProposalStore.proposalById('s-prop-4');
      expect(again !== null).assertTrue();
      if (again !== null) {
        expect(again.name).assertEqual('改版提案');
        expect(again.revision).assertEqual(5);
      }
    });

    it('editedProposalDraftIsCommittedOnApprove', 0, () => {
      // 审批前编辑草稿 → 批准提交的是草稿内容
      resetScheduleSyncState();
      const p: Schedule = new Schedule('s-prop-5', '原名', '', '#007AFF', futureDate(), true);
      p.status = 'proposed';
      p.revision = 2;
      ScheduleProposalStore.upsert(p);
      ScheduleProposalStore.update('s-prop-5', (t: Schedule) => {
        t.name = '改名后';
        t.date = '2030-07-02';
      });
      const draft: Schedule | null = ScheduleProposalStore.proposalById('s-prop-5');
      expect(draft !== null).assertTrue();
      if (draft !== null) {
        ScheduleStore.approveProposal(draft, 'user');
      }
      const live: Schedule | null = ScheduleStore.scheduleById('s-prop-5');
      expect(live !== null).assertTrue();
      if (live !== null) {
        expect(live.name).assertEqual('改名后');
        expect(live.date).assertEqual('2030-07-02');
      }
    });

    it('proposalTombstoneRemovesProposalWithoutConflict', 0, async () => {
      // 远端撤回提案（墓碑）→ 提案移除，不产生删除冲突
      resetScheduleSyncState();
      resumeSync();
      const p: Schedule = new Schedule('s-prop-6', '提案日程', '', '#007AFF', futureDate(), true);
      p.status = 'proposed';
      p.revision = 2;
      ScheduleProposalStore.upsert(p);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-6', '提案日程', futureDate(), 'proposed', 3, true)], 97));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleProposalStore.proposalById('s-prop-6') === null).assertTrue();
      expect(SyncStore.conflictFor('schedule', 's-prop-6') === null).assertTrue();
    });
  });

  // ---- PR #16 复审：持久化 / 状态流转 / 校验 ----
  describe('GnxProposalReviewTest', () => {
    it('proposalDraftAndDecisionSurviveColdStart', 0, () => {
      // P1-1：提案与拒绝决策写入 ReliableStore 后，清空 AppStorage 重新加载完整恢复
      resetScheduleSyncState();
      const ctx: Context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const path: string = ctx.filesDir + '/gnx_store_proposal_test.json';
      try {
        fs.unlinkSync(path);
      } catch (err) {
        // 首次运行文件不存在
      }
      ReliableStore.initForTest(path);
      const keep: Schedule = new Schedule('s-prop-persist', '持久化提案', '', '#007AFF', futureDate(), true);
      keep.status = 'proposed';
      keep.revision = 2;
      ScheduleProposalStore.upsert(keep);
      const dead: Schedule = new Schedule('s-prop-dead', '被拒提案', '', '#007AFF', futureDate(), true);
      dead.status = 'proposed';
      dead.revision = 1;
      ScheduleProposalStore.upsert(dead);
      ScheduleStore.rejectProposal('s-prop-dead', 'user');
      // 冷启动：AppStorage 清空后重新从文件加载
      AppStorage.setOrCreate<string>('gnx_schedule_proposals', '');
      AppStorage.setOrCreate<string>('gnx_schedule_proposal_decisions', '[]');
      ReliableStore.initForTest(path);
      expect(ScheduleProposalStore.proposalById('s-prop-persist') !== null).assertTrue();
      expect(ScheduleProposalStore.proposalById('s-prop-dead') === null).assertTrue();
      expect(ScheduleProposalStore.decisionFor('s-prop-dead') !== null).assertTrue();
      ReliableStore.initForTest('');
      try {
        fs.unlinkSync(path);
      } catch (err) {
        // 清理失败不影响断言
      }
    });

    it('liveRecordClearsStaleProposalForSameId', 0, async () => {
      // P1-2①：他端批准/服务端非 proposed 状态下行 → 正式入库且清理同 ID 旧提案
      resetScheduleSyncState();
      resumeSync();
      const stale: Schedule = new Schedule('s-prop-live', '旧提案', '', '#007AFF', futureDate(), true);
      stale.status = 'proposed';
      stale.revision = 2;
      ScheduleProposalStore.upsert(stale);
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-live', '已批准日程', futureDate(), 'planned', 3, false)], 98));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleProposalStore.proposalById('s-prop-live') === null).assertTrue();
      const live: Schedule | null = ScheduleStore.scheduleById('s-prop-live');
      expect(live !== null).assertTrue();
      if (live !== null) {
        expect(live.name).assertEqual('已批准日程');
      }
    });

    it('pendingDeleteOpPreventsProposalResurrection', 0, async () => {
      // P1-2②：本机有待投递 delete op（批准后离线删除）→ 高版本 proposed 不复活
      resetScheduleSyncState();
      const live: Schedule = new Schedule('s-prop-del', '已删日程', '', '#007AFF', futureDate(), true);
      live.revision = 2;
      ScheduleStore.save([live]);
      ScheduleStore.deleteOne('s-prop-del', 'user'); // suspended 状态：落 Outbox 但不投递
      expect(SyncStore.hasOutboxFor('schedule', 's-prop-del')).assertTrue();
      resumeSync();
      DownSyncRegistryHook.impl = (): Promise<TaskRegistryPayload> => {
        return Promise.resolve(registryOf([remoteScheduleFull('s-prop-del', '提案复活', futureDate(), 'proposed', 5, false)], 99));
      };
      await SyncCoordinator.downSync();
      expect(ScheduleProposalStore.proposalById('s-prop-del') === null).assertTrue();
      expect(ScheduleStore.scheduleById('s-prop-del') === null).assertTrue();
    });

    it('approveRejectsInvalidProposal', 0, () => {
      // P2-1：非法时间 / 空名称 / 非法日期一律拒绝入库，且不污染入参对象
      resetScheduleSyncState();
      const badTime: Schedule = new Schedule('s-prop-bad-time', '非法时间', '', '#007AFF', futureDate(), false);
      badTime.status = 'proposed';
      badTime.revision = 1;
      badTime.startTime = '10:00';
      badTime.endTime = '09:00';
      expect(ScheduleStore.approveProposal(badTime, 'user') !== '').assertTrue();
      expect(ScheduleStore.scheduleById('s-prop-bad-time') === null).assertTrue();
      expect(badTime.status).assertEqual('proposed');

      const noName: Schedule = new Schedule('s-prop-no-name', '   ', '', '#007AFF', futureDate(), true);
      noName.status = 'proposed';
      noName.revision = 1;
      expect(ScheduleStore.approveProposal(noName, 'user') !== '').assertTrue();
      expect(ScheduleStore.scheduleById('s-prop-no-name') === null).assertTrue();

      const badDate: Schedule = new Schedule('s-prop-bad-date', '非法日期', '', '#007AFF', '2030-02-31', true);
      badDate.status = 'proposed';
      badDate.revision = 1;
      expect(ScheduleStore.approveProposal(badDate, 'user') !== '').assertTrue();
      expect(ScheduleStore.scheduleById('s-prop-bad-date') === null).assertTrue();
    });
  });

  // ---- PR #19：地点字段 ----
  describe('GnxScheduleLocationTest', () => {
    it('locationMissingDefaultsToEmptyString', 0, () => {
      // 旧记录无 location 字段 → load 兜底空串
      resetScheduleSyncState();
      AppStorage.setOrCreate<string>('gnx_schedules',
        '[{"id":"s-loc-old","name":"旧日程","date":"2030-06-01","isAllDay":true,"status":"planned","revision":1}]');
      const s: Schedule | null = ScheduleStore.scheduleById('s-loc-old');
      expect(s !== null).assertTrue();
      if (s !== null) {
        expect(s.location).assertEqual('');
      }
    });

    it('editingLocationBumpsRevisionAndAuditsField', 0, () => {
      // 编辑地点 → revision+1、changedFields 含 'location'、Outbox 有新版本
      resetScheduleSyncState();
      const s: Schedule = new Schedule('s-loc-edit', '改地点', '', '#007AFF', futureDate(), true);
      ScheduleStore.save([s]);
      ScheduleStore.updateOne('s-loc-edit', 'user', (t: Schedule) => {
        t.location = '外滩';
      });
      const after: Schedule | null = ScheduleStore.scheduleById('s-loc-edit');
      expect(after !== null).assertTrue();
      if (after !== null) {
        expect(after.location).assertEqual('外滩');
        expect(after.revision).assertEqual(2);
      }
      const ev: ActivityEvent | null = lastAct('update', 'schedule', 's-loc-edit');
      expect(ev !== null).assertTrue();
      if (ev !== null) {
        expect(ev.changedFields.indexOf('location') >= 0).assertTrue();
      }
    });

    it('proposalLocationSurvivesEditAndApproval', 0, () => {
      // Agent 提案带地点 → 草稿改地点 → 批准后正式日程保留最新地点
      resetScheduleSyncState();
      const p: Schedule = new Schedule('s-loc-prop', '提案', '', '#007AFF', futureDate(), true);
      p.status = 'proposed';
      p.revision = 2;
      p.location = '陆家嘴';
      ScheduleProposalStore.upsert(p);
      ScheduleProposalStore.update('s-loc-prop', (t: Schedule) => {
        t.location = '静安寺';
      });
      const draft: Schedule | null = ScheduleProposalStore.proposalById('s-loc-prop');
      expect(draft !== null).assertTrue();
      if (draft !== null) {
        const err: string = ScheduleStore.approveProposal(draft, 'user');
        expect(err).assertEqual('');
      }
      const live: Schedule | null = ScheduleStore.scheduleById('s-loc-prop');
      expect(live !== null).assertTrue();
      if (live !== null) {
        expect(live.location).assertEqual('静安寺');
        expect(live.status).assertEqual('planned');
      }
    });
  });

  // ---- P2-2：数据变更 tick ----
  describe('GnxDataTickTest', () => {
    it('writeOpsBumpDataTick', 0, () => {
      // 写路径落盘后广播 gnx_data_tick（页面 @StorageLink @Watch 刷新信号）
      resetScheduleSyncState();
      const s: Schedule = new Schedule('s-tick-1', 'tick', '', '#007AFF', futureDate(), true);
      ScheduleStore.createOne(s, 'user');
      const tick: number | undefined = AppStorage.get<number>('gnx_data_tick');
      expect(tick !== undefined && tick > 0).assertTrue();
    });

    it('bumpDataTickIsMonotonic', 0, () => {
      // PR #14 审查 P3：同毫秒连续 bump 也必产生新值（防 @Watch 漏触发）
      resetScheduleSyncState();
      bumpDataTick();
      const first: number | undefined = AppStorage.get<number>('gnx_data_tick');
      bumpDataTick();
      const second: number | undefined = AppStorage.get<number>('gnx_data_tick');
      expect(first !== undefined && second !== undefined).assertTrue();
      if (first !== undefined && second !== undefined) {
        expect(second > first).assertTrue();
      }
    });
  });
}
