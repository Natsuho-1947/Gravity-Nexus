/**
 * Issue #7（Schedule v8）：独立日程实体——与 Project 生命周期互相独立的时间安排。
 * Independent Schedule entity (Issue #7, design v8): a standalone time arrangement
 * whose lifecycle is fully decoupled from any Project.
 * 数据存 AppStorage（key: gnx_schedules，JSON 字符串），写穿透 ReliableStore（fsync）落盘。
 * 全部变更走 createOne/updateOne/deleteOne 统一写路径——版本自增、Outbox 入队、
 * 审计事件追加。PR #14 P1-2：写操作落盘后触发统一投递管线（ProjectStore.drainOutbox
 * ——投递实现实体无关，队列条目自带 entityType='schedule'，与项目操作同批组包提交，
 * 非阻塞发起即可）并广播数据变更 tick；下行合并由 SyncCoordinator 统一分发。
 *
 * 时间规则（v8 §6）：浮动本地墙上时间。date 为 'YYYY-MM-DD' 单自然日；
 * startTime/endTime 为 'HH:mm' 且 startTime < endTime，第一阶段不支持跨午夜；
 * 全链路（存储/同步/渲染）不做任何时区转换与 Date 解析，字符串原样同步。
 */

import { OutboxEntry, ActivityEvent, SyncStore, ConflictItem } from './Sync';
import { RemoteTaskRecord } from '../net/AgentClient';
import { ReliableStore } from './ReliableStore';
import { formatDate, bumpDataTick, ProjectStore } from './Project';

// v8 §5：人员引用——attendees（实际参与者）与 cc（知晓人）共用的最小人员结构
export class PersonRef {
  contactId: string = ''; // '' = 临时外部联系人（非 Contact 记录）
  displayName: string = ''; // 创建时的显示名快照（联系人改名/删除后历史仍可显示）

  constructor(contactId: string, displayName: string) {
    this.contactId = contactId;
    this.displayName = displayName;
  }
}

// 'HH:mm' 合法性：格式 + 数值范围（00–23 时 / 00–59 分）
export function isValidHHmm(t: string): boolean {
  if (t.length !== 5) {
    return false;
  }
  const parts: string[] = t.split(':');
  if (parts.length !== 2 || parts[0].length !== 2 || parts[1].length !== 2) {
    return false;
  }
  const hh: number = Number(parts[0]);
  const mm: number = Number(parts[1]);
  if (!Number.isInteger(hh) || !Number.isInteger(mm)) {
    return false;
  }
  return hh >= 0 && hh <= 23 && mm >= 0 && mm <= 59;
}

export class Schedule {
  id: string = ''; // 's-' + UUID（新建）| 's-migrated-{原ProjectID}'（迁移）
  entityType: string = 'schedule'; // 显式实体类型，上行/下行分发依据
  name: string = '';
  desc: string = '';
  color: string = '#B8860B';
  date: string = ''; // 'YYYY-MM-DD'，第一阶段单个自然日
  isAllDay: boolean = true;
  startTime: string = ''; // 'HH:mm'，全天为空
  endTime: string = ''; // 'HH:mm'，全天为空
  status: string = 'planned'; // 'planned' | 'done' | 'cancelled'
  completedAt: string = ''; // 完成时间（ISO），status→done 时写入
  projectId: string = ''; // 可选关联项目（仅引用 id，不复制数据；指向已删项目时显示占位）
  attendees: PersonRef[] = []; // 实际参与者
  cc: PersonRef[] = []; // 抄送/知晓人（与 attendees 独立）
  legacyCcSent: PersonRef[] = []; // v8 §5.1：迁移历史归档——不参与当前 CC 选择器、不触发发送、不提供编辑
  byAgent: boolean = false; // 由 Agent 分配/创建的业务标识（UI 徽章；与 origin 审计来源非同一概念）
  hidden: boolean = false; // 日历标记/首页聚合隐藏；SchedulePage 列表与搜索仍可见（恢复入口）
  sourceProjectId: string = ''; // 迁移来源（仅迁移产生的记录非空）
  revision: number = 0; // 同步四件套，与 Project 同构
  origin: string = 'user';
  lastModifiedBy: string = 'user';
  updatedAt: string = '';

  constructor(id: string, name: string, desc: string, color: string, date: string, isAllDay: boolean) {
    this.id = id;
    this.name = name;
    this.desc = desc;
    this.color = color;
    this.date = date;
    this.isAllDay = isAllDay;
  }
}

// Issue #7 v8 §6：时间合法性校验。返回 '' 表示合法；否则返回错误说明（保存前拒绝）。
// 定时日程必须 startTime < endTime（'HH:mm' 零填充字符串的词典序即时间序），不支持跨午夜
export function validateTimes(s: Schedule): string {
  if (s.isAllDay) {
    if (s.startTime !== '' || s.endTime !== '') {
      return '全天日程不能设置开始/结束时间';
    }
    return '';
  }
  if (!isValidHHmm(s.startTime) || !isValidHHmm(s.endTime)) {
    return '时间格式须为 HH:mm（00:00–23:59）';
  }
  if (s.startTime >= s.endTime) {
    return '开始时间必须早于结束时间';
  }
  return '';
}

export class ScheduleStore {
  private static readonly KEY = 'gnx_schedules';
  private static readonly FIELD_NAMES: string[] =
    ['name', 'desc', 'color', 'date', 'isAllDay', 'startTime', 'endTime', 'status', 'completedAt',
      'projectId', 'attendees', 'cc', 'legacyCcSent', 'byAgent', 'hidden'];

  static initPersistence(): void {
    // legacy：读旧 persistent_storage（仅作 ReliableStore 一次迁移来源，此后不再依赖）
    PersistentStorage.persistProp<string>(ScheduleStore.KEY, '');
  }

  static load(): Schedule[] {
    const text: string | undefined = AppStorage.get<string>(ScheduleStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    const parsed: Schedule[] = JSON.parse(text);
    // 兜底：畸形/部分记录（远端 JSON 不受本地类型约束）不得把 undefined 带进本地状态
    for (const s of parsed) {
      if (!s.name) {
        s.name = '';
      }
      if (!s.desc) {
        s.desc = '';
      }
      if (!s.color) {
        s.color = '#B8860B';
      }
      if (!s.date) {
        s.date = '';
      }
      // 全天缺失视为 true（全天是缺省语义）；显式 false 保留
      s.isAllDay = s.isAllDay !== false;
      if (!s.startTime) {
        s.startTime = '';
      }
      if (!s.endTime) {
        s.endTime = '';
      }
      if (s.status !== 'done' && s.status !== 'cancelled') {
        s.status = 'planned';
      }
      if (!s.completedAt) {
        s.completedAt = '';
      }
      if (!s.projectId) {
        s.projectId = '';
      }
      if (!(s.attendees instanceof Array)) {
        s.attendees = [];
      }
      if (!(s.cc instanceof Array)) {
        s.cc = [];
      }
      if (!(s.legacyCcSent instanceof Array)) {
        s.legacyCcSent = [];
      }
      s.byAgent = s.byAgent === true;
      s.hidden = s.hidden === true;
      if (!s.sourceProjectId) {
        s.sourceProjectId = '';
      }
      if (!s.revision) {
        s.revision = 1;
      }
      if (!s.origin) {
        s.origin = 'user';
      }
      if (!s.lastModifiedBy) {
        s.lastModifiedBy = 'user';
      }
    }
    return parsed;
  }

  // 原始整包写入（兼容路径用，不入 Outbox、不记审计）
  static save(list: Schedule[]): void {
    ReliableStore.setString(ScheduleStore.KEY, JSON.stringify(list));
  }

  static scheduleById(id: string): Schedule | null {
    for (const s of ScheduleStore.load()) {
      if (s.id === id) {
        return s;
      }
    }
    return null;
  }

  // 新建实体——版本 1、入 Outbox（entityType='schedule'）、记审计；
  // PR #14 P1-2：落盘后触发统一投递（非阻塞发起）；P1-3：补跑超时巡检；
  // P2-2：广播数据变更 tick
  static createOne(s: Schedule, actor: string): void {
    const now: string = new Date().toISOString();
    s.revision = 1;
    s.origin = actor;
    s.lastModifiedBy = actor;
    s.updatedAt = now;
    const list: Schedule[] = ScheduleStore.load();
    list.push(s);
    ReliableStore.setString(ScheduleStore.KEY, JSON.stringify(list));
    ScheduleStore.enqueueOp(s, 'upsert', 0, 1, actor);
    ScheduleStore.recordEvent(actor, 'create', s, []);
    bumpDataTick();
    ScheduleStore.drainOutbox();
    ScheduleStore.checkOverdue();
  }

  // 修改实体——自动 diff 变更字段、版本 +1、入 Outbox、记审计；无变化则不写。
  // 冲突感知：该实体存在未决冲突时，本地修改基于远端版本 rebase，旧冲突与隔离条目一并清除
  static updateOne(id: string, actor: string, mutate: (s: Schedule) => void): void {
    const list: Schedule[] = ScheduleStore.load();
    for (const s of list) {
      if (s.id !== id) {
        continue;
      }
      const before: string[] = ScheduleStore.snapshotFields(s);
      mutate(s);
      const changed: string[] = ScheduleStore.diffFields(before, s);
      if (changed.length === 0) {
        return;
      }
      const conflict: ConflictItem | null = SyncStore.conflictFor('schedule', id);
      let baseRev: number = s.revision;
      if (conflict !== null) {
        baseRev = ScheduleStore.remoteRevOf(conflict);
      }
      s.revision = baseRev + 1;
      s.lastModifiedBy = actor;
      s.updatedAt = new Date().toISOString();
      ReliableStore.setString(ScheduleStore.KEY, JSON.stringify(list));
      ScheduleStore.enqueueOp(s, 'upsert', baseRev, s.revision, actor);
      ScheduleStore.recordEvent(actor, 'update', s, changed);
      if (conflict !== null) {
        SyncStore.removeConflictedEntriesFor('schedule', id);
        SyncStore.removeConflict('schedule', id);
      }
      bumpDataTick();
      ScheduleStore.drainOutbox();
      // 运行期改期/完成态 → 立即巡检：改到过去当场记 overdue 事件，不等下次启动
      ScheduleStore.checkOverdue();
      return;
    }
  }

  // 删除实体——墓碑操作入 Outbox、记审计（冲突感知：rebase 到远端版本）
  static deleteOne(id: string, actor: string): void {
    const list: Schedule[] = ScheduleStore.load();
    let target: Schedule | undefined = undefined;
    const rest: Schedule[] = [];
    for (const s of list) {
      if (s.id === id) {
        target = s;
      } else {
        rest.push(s);
      }
    }
    if (target === undefined) {
      return;
    }
    const conflict: ConflictItem | null = SyncStore.conflictFor('schedule', id);
    let baseRev: number = target.revision;
    if (conflict !== null) {
      baseRev = ScheduleStore.remoteRevOf(conflict);
    }
    ReliableStore.setString(ScheduleStore.KEY, JSON.stringify(rest));
    ScheduleStore.enqueueOp(target, 'delete', baseRev, baseRev + 1, actor);
    ScheduleStore.recordEvent(actor, 'delete', target, []);
    if (conflict !== null) {
      SyncStore.removeConflictedEntriesFor('schedule', id);
      SyncStore.removeConflict('schedule', id);
    }
    bumpDataTick();
    ScheduleStore.drainOutbox();
  }

  // PR #14 P1-3：日程超时巡检——对照 ProjectStore.checkOverdue（Issue #4）语义，
  // status='planned' 且 date 已过今天 → 记一次系统事件（actor='system'，action='overdue'，
  // changedFields=['date']）。去重键 'schedule|{id}|{date}' 存 gnx_overdue_marks
  // （与项目标记 "id|endDate" 同一存储、格式互不冲突：项目键以 id 开头无 'schedule|' 前缀）；
  // done/cancelled 跳过；改期 → 新键即新周期。超时事件不改变日程数据、不入 Outbox
  // （客户端权威，超时是派生状态，非用户操作）。
  // 接入点：EntryAbility 启动/回前台、ScheduleStore.createOne/updateOne、
  // SyncCoordinator 下行导入/采纳、resolveScheduleConflictTakeRemote 采纳远端后。
  static checkOverdue(): void {
    const today: string = formatDate(new Date());
    for (const s of ScheduleStore.load()) {
      if (s.status !== 'planned' || s.date === '' || s.date >= today) {
        continue;
      }
      const mark: string = 'schedule|' + s.id + '|' + s.date;
      if (SyncStore.hasOverdueMark(mark)) {
        continue;
      }
      SyncStore.addOverdueMark(mark);
      const event: ActivityEvent = new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), 'system', 'overdue', 'schedule', s.id, s.name, ['date'], s.revision);
      SyncStore.record(event);
    }
  }

  // PR #14 P1-2：日程侧统一投递——复用 ProjectStore 的投递管线（实现与实体类型无关：
  // pendingOutbox 含全部 entityType，SyncOp 按条目 entityType 组包），非阻塞发起。
  private static drainOutbox(): void {
    ProjectStore.drainOutbox();
  }

  // 冲突记录里的远端 revision（快照缺失时返回 0，rebase 退化为普通新建路径）
  private static remoteRevOf(conflict: ConflictItem): number {
    if (conflict.remoteJson === '') {
      return 0;
    }
    const remote: RemoteTaskRecord = JSON.parse(conflict.remoteJson) as RemoteTaskRecord;
    return remote.revision > 0 ? remote.revision : 0;
  }

  private static personRefsKey(refs: PersonRef[]): string {
    const parts: string[] = [];
    for (const r of refs) {
      parts.push(r.contactId + '|' + r.displayName);
    }
    return parts.join(';');
  }

  private static snapshotFields(s: Schedule): string[] {
    return [s.name, s.desc, s.color, s.date, s.isAllDay ? '1' : '0', s.startTime, s.endTime,
      s.status, s.completedAt, s.projectId, ScheduleStore.personRefsKey(s.attendees),
      ScheduleStore.personRefsKey(s.cc), ScheduleStore.personRefsKey(s.legacyCcSent),
      s.byAgent ? '1' : '0', s.hidden ? '1' : '0'];
  }

  private static diffFields(before: string[], s: Schedule): string[] {
    const after: string[] = ScheduleStore.snapshotFields(s);
    const changed: string[] = [];
    for (let i = 0; i < ScheduleStore.FIELD_NAMES.length; i++) {
      if (before[i] !== after[i]) {
        changed.push(ScheduleStore.FIELD_NAMES[i]);
      }
    }
    return changed;
  }

  private static enqueueOp(s: Schedule, opType: string, baseRev: number, newRev: number, actor: string): void {
    const entry: OutboxEntry = new OutboxEntry(SyncStore.newId(), s.id, opType, baseRev, newRev,
      opType === 'delete' ? '' : JSON.stringify(s), actor, new Date().toISOString(), 'schedule');
    SyncStore.enqueue(entry);
  }

  private static recordEvent(actor: string, action: string, s: Schedule, changedFields: string[]): void {
    const event: ActivityEvent = new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
      SyncStore.deviceId(), actor, action, 'schedule', s.id, s.name, changedFields, s.revision);
    SyncStore.record(event);
  }
}
