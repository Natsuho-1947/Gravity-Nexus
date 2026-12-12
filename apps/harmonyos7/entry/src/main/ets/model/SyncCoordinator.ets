/**
 * PR #14 P1-2：同步协调器——下行同步（downSync）与统一投递（drainOutbox）的
 * 单一收口。此前 ProjectStore.downSync 只分发 entityType='project' 的记录，
 * schedule 记录下行无路径：日程的远端变更（Agent 创建/他端修改/远端墓碑）在本
 * 客户端永远不可见，只能靠冲突面板间接感知。本模块把下行合并重构为：
 * 拉取登记表 → registryRev 判重 → 单次遍历按 entityResolved 分发 project /
 * schedule 两路合并 → 推进 lastSeenRegistryRev → 有数据变更时广播
 * gnx_data_tick（P2-2，已挂载页面刷新旧视图）。
 *
 * 分发原则（与 PR #11 修复④一致）：只认 entityResolved 解析出的已知类型；
 * 未知非空类型（未来实体）一律隔离跳过，留在登记表等支持它的客户端版本处理，
 * 不得被当前客户端误导入。
 *
 * 投递侧：管线本身与实体类型无关（Outbox 条目自带 entityType，SyncOp 按条目
 * 组包），drainOutbox 仍委托 ProjectStore.drainOutbox——ScheduleStore 写操作
 * （createOne/updateOne/deleteOne）在落盘后非阻塞触发它，日程与项目操作同批
 * 组包提交。
 */

import { AgentClient, RemoteTaskRecord, TaskRegistryPayload } from '../net/AgentClient';
import { ActivityEvent, ConflictItem, SyncStore, entityResolved } from './Sync';
import { ProjectStore, bumpDataTick } from './Project';
import { CalendarSyncNotify } from './CalendarSyncNotify';
import { Schedule, ScheduleStore, ScheduleProposalStore, ProposalDecision } from './Schedule';
import { SyncSchema } from './SyncSchema';
import { scheduleFromRemoteJson, applyRemoteSchedule } from './UnifiedTasks';

// PR #14 测试钩子：注入下行登记表拉取实现（仅 ohosTest 用；生产恒 null，走
// AgentClient.fetchRegistry 真实网络请求）。签名与 fetchRegistry 一致。
export class DownSyncRegistryHook {
  static impl: (() => Promise<TaskRegistryPayload>) | null = null;
}

// PR #14 审查 P3：采纳远端更新时生成字段级 changedFields（审计可读性与 Project
// 侧一致）。ArkTS 禁止动态属性访问，逐字段显式比较；数组字段以 JSON 序列化比较
//（元素为 PersonRef 纯数据，顺序即语义）。
function scheduleDiffFields(before: Schedule, after: Schedule): string[] {
  const out: string[] = [];
  if (before.name !== after.name) {
    out.push('name');
  }
  if (before.desc !== after.desc) {
    out.push('desc');
  }
  if (before.location !== after.location) {
    out.push('location');
  }
  if (before.color !== after.color) {
    out.push('color');
  }
  if (before.date !== after.date) {
    out.push('date');
  }
  if (before.isAllDay !== after.isAllDay) {
    out.push('isAllDay');
  }
  if (before.startTime !== after.startTime) {
    out.push('startTime');
  }
  if (before.endTime !== after.endTime) {
    out.push('endTime');
  }
  if (before.status !== after.status) {
    out.push('status');
  }
  if (before.completedAt !== after.completedAt) {
    out.push('completedAt');
  }
  if (before.projectId !== after.projectId) {
    out.push('projectId');
  }
  if (JSON.stringify(before.attendees) !== JSON.stringify(after.attendees)) {
    out.push('attendees');
  }
  if (JSON.stringify(before.cc) !== JSON.stringify(after.cc)) {
    out.push('cc');
  }
  if (before.byAgent !== after.byAgent) {
    out.push('byAgent');
  }
  if (before.hidden !== after.hidden) {
    out.push('hidden');
  }
  return out;
}

export class SyncCoordinator {
  // 下行同步：暂停（Schema 高于客户端）时统一在此入口拦截——不拉取、不导入、
  // 不推进 registryRev（PR #11 审查修复①语义原样保留）。
  // 返回 Promise：网络/服务端失败时 reject（与 drainOutbox 的尽力而为不同）——
  // Index 迁移链依赖该信号：下行失败 = 远端状态未知 = 本轮不迁移（推迟到下次
  // 联网启动）。
  static downSync(): Promise<void> {
    if (SyncSchema.syncSuspended()) {
      return Promise.resolve();
    }
    const fetch: Promise<TaskRegistryPayload> = DownSyncRegistryHook.impl !== null
      ? DownSyncRegistryHook.impl() : AgentClient.fetchRegistry();
    return fetch.then((reg: TaskRegistryPayload) => {
      if (reg.registryRev === SyncStore.lastSeenRegistryRev()) {
        return;
      }
      const remotes: RemoteTaskRecord[] = reg.tasks instanceof Array ? reg.tasks : [];
      const projectRecords: RemoteTaskRecord[] = [];
      const scheduleRecords: RemoteTaskRecord[] = [];
      for (const r of remotes) {
        const t: string = entityResolved(r.entityType);
        if (t === 'project') {
          projectRecords.push(r);
        } else if (t === 'schedule') {
          scheduleRecords.push(r);
        }
        // 未知类型：隔离跳过（不得落入 Project/Schedule 写入路径）
      }
      let changed: boolean = false;
      if (SyncCoordinator.mergeScheduleRecords(scheduleRecords)) {
        changed = true;
      }
      if (ProjectStore.mergeProjectRecords(projectRecords)) {
        changed = true;
      }
      SyncStore.setLastSeenRegistryRev(reg.registryRev);
      if (changed) {
        // PR #14 P2-2：下行合并落盘 → 广播数据变更 tick，已挂载页面刷新
        bumpDataTick();
      }
    });
  }

  // 统一投递：与实体类型无关的管线（ProjectStore 实现），非阻塞发起
  static drainOutbox(): void {
    ProjectStore.drainOutbox();
  }

  // 日程侧记录合并（与 ProjectStore.mergeProjectRecords 同构）：
  // - 远端墓碑 + 本地仍在 + 无在途操作 → 删除冲突（ConflictItem kind='delete'，
  //   entityType='schedule'），交 SchedulePage 冲突面板裁决；
  // - 本地缺失 + 无待投递操作 → 导入（scheduleFromRemoteJson；服务端 payload
  //   原样落盘，Schedule 字段齐全）；
  // - 本地存在 + 无待投递操作 + 远端 revision 更高 → 采纳远端
  //   （applyRemoteSchedule："缺失=无表态"，revision 对齐权威）。
  // pendingEntities 防复活：离线新建/删除尚未送达时不导入/不覆盖（等投递对账
  // 后自然收敛）。返回是否有数据变更。
  static mergeScheduleRecords(remotes: RemoteTaskRecord[]): boolean {
    // PR #16（Phase 3）：status='proposed' 的远端日程是 Agent 提案——分流到提案区，
    // 不导入正式日程、不进旧视图；批准/拒绝的版本决策用于去重，Agent 改版后重提。
    const liveRemotes: RemoteTaskRecord[] = [];
    let changed: boolean = false;
    for (const r of remotes) {
      const parsed: Schedule = JSON.parse(JSON.stringify(r)) as Schedule;
      if (parsed.status === 'proposed') {
        if (SyncCoordinator.mergeProposal(r)) {
          changed = true;
        }
      } else {
        liveRemotes.push(r);
      }
    }
    const list: Schedule[] = ScheduleStore.load();
    const pendingEntities: string[] = [];
    for (const e of SyncStore.pendingOutbox()) {
      if (entityResolved(e.entityType) === 'schedule' && pendingEntities.indexOf(e.entityId) < 0) {
        pendingEntities.push(e.entityId);
      }
    }
    for (const r of liveRemotes) {
      // PR #16 审查 P1-2：正式日程已存在（他端批准/服务端直接写非 proposed）或
      // 远端墓碑时，清理同 ID 残留提案，避免提案区与正式列表双份并存
      if (ScheduleProposalStore.remove(r.id)) {
        changed = true;
      }
      let local: Schedule | undefined = undefined;
      for (const s of list) {
        if (s.id === r.id) {
          local = s;
          break;
        }
      }
      if (r.deleted) {
        // 远端墓碑 + 本地仍在 + 无在途操作 → 删除冲突；有自己的删除在途时
        // 不算冲突（投递路径正常处理）
        if (local !== undefined && !SyncStore.hasOutboxFor('schedule', r.id)) {
          SyncStore.addOrReplaceConflict(new ConflictItem(r.id, 'delete', JSON.stringify(local),
            JSON.stringify(r), new Date().toISOString(), 'schedule'));
        }
        continue;
      }
      if (local === undefined) {
        if (pendingEntities.indexOf(r.id) >= 0) {
          continue; // 离线新建未送达：防复活，等投递对账
        }
        const imported: Schedule = scheduleFromRemoteJson(JSON.stringify(r));
        list.push(imported);
        changed = true;
        SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
          SyncStore.deviceId(), r.origin !== '' ? r.origin : 'agent', 'create', 'schedule',
          imported.id, imported.name, [], imported.revision));
      } else if (pendingEntities.indexOf(r.id) < 0 && r.revision > local.revision) {
        // 采纳远端：深拷贝防共享引用（applyRemoteSchedule 的数组字段 slice 依赖
        // 远端对象独立于登记表解析结果）
        const before: Schedule = JSON.parse(JSON.stringify(local)) as Schedule;
        applyRemoteSchedule(local, JSON.parse(JSON.stringify(r)) as Schedule);
        changed = true;
        // PR #14 审查 P3：actor 防御——服务端字段可能为非字符串（旧版/异构写入），
        // 非空字符串才采信，否则回落 origin，再回落 'agent'
        const actor: string = (typeof r.lastModifiedBy === 'string' && r.lastModifiedBy !== '')
          ? r.lastModifiedBy
          : ((typeof r.origin === 'string' && r.origin !== '') ? r.origin : 'agent');
        SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
          SyncStore.deviceId(), actor, 'update', 'schedule', local.id, local.name,
          scheduleDiffFields(before, local), local.revision));
      }
    }
    if (changed) {
      ScheduleStore.save(list);
      // 导入/采纳远端后补跑超时巡检（P1-3）：服务器带来的 planned+已过日期
      // 当场记 overdue 事件，不等下次启动
      ScheduleStore.checkOverdue();
      // PR #18 复审 P1：远端下发的新增/变更同样触发系统日历单向同步
      // （迁移状态机的中间写入不走本函数，不会误触发）
      CalendarSyncNotify.scheduleChanged();
    }
    return changed;
  }

  // PR #16：Agent 提案下行合并。返回提案区是否有变化。
  // - 远端墓碑 → 移除本地提案（不产生冲突：提案从未落正式日程）
  // - 已批准/已入库（正式日程存在同 id）→ 跳过，避免审批后又被重新提出来
  // - 已有决策且决策版本 >= 远端版本 → 跳过（拒绝/批准的旧提案不复活）
  // - 否则写/更新提案区；revision 采纳远端，供审批时做 baseRev
  static mergeProposal(r: RemoteTaskRecord): boolean {
    if (r.deleted) {
      return ScheduleProposalStore.remove(r.id);
    }
    for (const s of ScheduleStore.load()) {
      if (s.id === r.id) {
        return false;
      }
    }
    // PR #16 审查 P1-2：本机存在该 ID 的待投递操作（如批准后离线删除）时不得
    // 重新提案复活；墓碑分支在此之前已处理
    if (SyncStore.hasOutboxFor('schedule', r.id)) {
      return false;
    }
    const decision: ProposalDecision | null = ScheduleProposalStore.decisionFor(r.id);
    if (decision !== null && r.revision <= decision.revision) {
      return false;
    }
    const existing: Schedule | null = ScheduleProposalStore.proposalById(r.id);
    if (existing !== null && existing.revision >= r.revision) {
      return false; // 本地已是最新（或用户已编辑草稿），不覆盖
    }
    const proposal: Schedule = scheduleFromRemoteJson(JSON.stringify(r));
    proposal.status = 'proposed';
    ScheduleProposalStore.upsert(proposal);
    return true;
  }
}
