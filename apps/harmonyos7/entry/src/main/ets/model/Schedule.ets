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
import { formatDate, parseDate, bumpDataTick, Project, ProjectStore, projectStatusOf, cleanStringList } from './Project';
import { CalendarSyncNotify } from './CalendarSyncNotify';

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
  location: string = ''; // PR #19：地点详情（空串=未设置；同步到系统日历/地图跳转）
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
  linkedNoteIds: string[] = []; // PR 2：关联笔记/画板 ID 列表
  linkedFilePaths: string[] = []; // PR 2：关联文件相对路径列表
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
// PR #16 审查 P2-1：严格日期校验（YYYY-MM-DD 且为真实日历日），防非法串流入
// parseDate 产生 Invalid Date / NaN
export function isValidDateString(d: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d)) {
    return false;
  }
  const parts: string[] = d.split('-');
  const y: number = Number(parts[0]);
  const m: number = Number(parts[1]);
  const day: number = Number(parts[2]);
  if (m < 1 || m > 12 || day < 1 || day > 31) {
    return false;
  }
  const probe: Date = new Date(y, m - 1, day);
  return probe.getFullYear() === y && probe.getMonth() === m - 1 && probe.getDate() === day;
}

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

// PR 1：纯本地墙上日期加减天数（用于日程快捷延期 +1 天 / 倒计时计算，不做时区转换）
export function addDaysToDateString(dateStr: string, deltaDays: number): string {
  const base: Date = isValidDateString(dateStr) ? parseDate(dateStr) : new Date();
  const next: Date = new Date(base.getFullYear(), base.getMonth(), base.getDate() + deltaDays);
  return formatDate(next);
}

// PR 1：距目标日期的剩余天数（>0 未到期，=0 今天，<0 逾期）
export function daysUntilDate(dateStr: string, todayStr: string = ''): number {
  if (!isValidDateString(dateStr)) {
    return 0;
  }
  const refStr: string = todayStr !== '' ? todayStr : formatDate(new Date());
  const diff: number = parseDate(dateStr).getTime() - parseDate(refStr).getTime();
  return Math.round(diff / 86400000);
}

// PR 1：查找日程关联项目是否处于暂停或归档状态（暂停/归档均不提示逾期）
export function linkedProjectStatusOf(s: Schedule, projects: Project[]): string {
  if (s.projectId === '') {
    return '';
  }
  for (const p of projects) {
    if (p.id === s.projectId) {
      return projectStatusOf(p);
    }
  }
  return '';
}

export function isScheduleSuppressedByProject(s: Schedule, projects: Project[]): boolean {
  const st: string = linkedProjectStatusOf(s, projects);
  return st === 'paused' || st === 'archived';
}

export function scheduleCountdownLabel(s: Schedule, suppressedByProject: boolean): string {
  if (s.status !== 'planned' || !isValidDateString(s.date)) {
    return '';
  }
  const days: number = daysUntilDate(s.date);
  if (days > 0) {
    return '还剩 ' + days + ' 天';
  }
  if (days === 0) {
    return '今天';
  }
  if (suppressedByProject) {
    return '';
  }
  return '逾期 ' + Math.abs(days) + ' 天';
}

export function scheduleLinkedCount(s: Schedule): number {
  const nLen: number = s.linkedNoteIds instanceof Array ? s.linkedNoteIds.length : 0;
  const fLen: number = s.linkedFilePaths instanceof Array ? s.linkedFilePaths.length : 0;
  return nLen + fLen;
}

export class ScheduleStore {
  private static readonly KEY = 'gnx_schedules';
  private static readonly FIELD_NAMES: string[] =
    ['name', 'desc', 'location', 'color', 'date', 'isAllDay', 'startTime', 'endTime', 'status',
      'completedAt', 'projectId', 'attendees', 'cc', 'legacyCcSent', 'byAgent', 'hidden',
      'linkedNoteIds', 'linkedFilePaths'];

  static initPersistence(): void {
    // legacy：读旧 persistent_storage（仅作 ReliableStore 一次迁移来源，此后不再依赖）
    PersistentStorage.persistProp<string>(ScheduleStore.KEY, '');
  }

  static load(): Schedule[] {
    const text: string | undefined = AppStorage.get<string>(ScheduleStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: Schedule[] = [];
    try {
      const raw: Object = JSON.parse(text) as Object;
      if (!(raw instanceof Array)) {
        return [];
      }
      parsed = raw as Schedule[];
    } catch (_err) {
      return [];
    }
    // 兜底：畸形/部分记录（远端 JSON 不受本地类型约束）不得把 undefined 带进本地状态
    for (const s of parsed) {
      if (!s.name) {
        s.name = '';
      }
      if (!s.desc) {
        s.desc = '';
      }
      if (typeof s.location !== 'string') {
        s.location = '';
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
      s.linkedNoteIds = cleanStringList(s.linkedNoteIds);
      s.linkedFilePaths = cleanStringList(s.linkedFilePaths);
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
    CalendarSyncNotify.scheduleChanged();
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
      CalendarSyncNotify.scheduleChanged();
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
    CalendarSyncNotify.scheduleChanged();
  }

  // PR #16：批准 Agent 提案——按远端 revision rebase 落库为 planned 并上行。
  // baseRev=提案远端版本（服务端 storedRev 必须等于它才 applied，见 backend
  // /agent/tasks/ops 版本校验），newRev=baseRev+1；审计记 create；决策记录写入
  // 提案存储（approved），随后移除提案。已存在同 id 正式日程时跳过（幂等）。
  // 编辑过的提案草稿（名称/日期/时间等）随对象一并提交。
  static approveProposal(p: Schedule, actor: string): string {
    // PR #16 审查 P2-1：校验后再入库——名称非空、日期为真实 YYYY-MM-DD、
    // 时间合法（validateTimes）。失败返回错误文案，调用方展示并放弃写入。
    const name: string = p.name.trim();
    if (name === '') {
      return '提案名称为空，无法批准';
    }
    if (!isValidDateString(p.date)) {
      return '日期格式须为 YYYY-MM-DD（真实日历日期）';
    }
    const timeError: string = validateTimes(p);
    if (timeError !== '') {
      return timeError;
    }
    for (const s of ScheduleStore.load()) {
      if (s.id === p.id) {
        ScheduleProposalStore.remove(p.id);
        return '';
      }
    }
    // 不原地改写传入对象（调用方可能持有列表元素/草稿引用）
    const approved: Schedule = JSON.parse(JSON.stringify(p)) as Schedule;
    const baseRev: number = approved.revision > 0 ? approved.revision : 0;
    approved.name = name;
    approved.status = 'planned';
    approved.revision = baseRev + 1;
    approved.origin = approved.origin !== '' ? approved.origin : 'agent';
    approved.lastModifiedBy = actor;
    approved.updatedAt = new Date().toISOString();
    const list: Schedule[] = ScheduleStore.load();
    list.push(approved);
    ReliableStore.setString(ScheduleStore.KEY, JSON.stringify(list));
    ScheduleStore.enqueueOp(approved, 'upsert', baseRev, approved.revision, actor);
    ScheduleStore.recordEvent(actor, 'create', approved, []);
    ScheduleProposalStore.recordDecision(approved.id, 'approved', baseRev);
    ScheduleProposalStore.remove(approved.id);
    bumpDataTick();
    ScheduleStore.drainOutbox();
    ScheduleStore.checkOverdue();
    CalendarSyncNotify.scheduleChanged();
    return '';
  }

  // PR #16：拒绝 Agent 提案——不落正式日程、不上行；记决策（rejected @ 当前提案
  // 版本），服务端记录保留。Agent 若提高 revision 重新提案，下行会再次进入提案区。
  static rejectProposal(id: string, actor: string): void {
    const p: Schedule | null = ScheduleProposalStore.proposalById(id);
    const rev: number = p !== null ? p.revision : 0;
    ScheduleProposalStore.recordDecision(id, 'rejected', rev);
    ScheduleProposalStore.remove(id);
    const event: ActivityEvent = new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
      SyncStore.deviceId(), actor, 'reject', 'schedule', id, p !== null ? p.name : '', [], rev);
    SyncStore.record(event);
    bumpDataTick();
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
    const projects: Project[] = ProjectStore.load();
    for (const s of ScheduleStore.load()) {
      if (s.status !== 'planned' || s.date === '' || s.date >= today) {
        continue;
      }
      if (isScheduleSuppressedByProject(s, projects)) {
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
    return [s.name, s.desc, s.location, s.color, s.date, s.isAllDay ? '1' : '0', s.startTime, s.endTime,
      s.status, s.completedAt, s.projectId, ScheduleStore.personRefsKey(s.attendees),
      ScheduleStore.personRefsKey(s.cc), ScheduleStore.personRefsKey(s.legacyCcSent),
      s.byAgent ? '1' : '0', s.hidden ? '1' : '0',
      cleanStringList(s.linkedNoteIds).join(','), cleanStringList(s.linkedFilePaths).join(',')];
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

// ============================================================================
// PR #16（Phase 3）：Agent 日程提案审批流。
// 概念依据 docs/DATA_MODEL.md：日历事件 status ∈ (proposed, confirmed, cancelled)。
// 本客户端用 status='proposed' 标记"Agent 提出、待用户审批"的远端日程：
// - 下行（SyncCoordinator.mergeScheduleRecords）把 proposed 记录分流到本存储，
//   不进入正式日程列表（ScheduleStore），也不进旧视图（伪 Project）；
// - 用户批准 → ScheduleStore.approveProposal 按远端 revision rebase 落库为
//   planned 并上行 upsert（baseRev=远端版本，服务端校验一致后落盘）；
// - 用户拒绝 → 只记本地决策（服务端记录保留；Agent 提高 revision 可重新提案，
//   见 decisionFor/recordDecision 的 revision 比较）。
// ============================================================================

// 用户对某提案的最终决策（用于下行去重与"Agent 改版后重新提案"判定）
export class ProposalDecision {
  id: string = '';
  decision: string = ''; // 'approved' | 'rejected'
  revision: number = 0; // 决策时对应的提案版本
  decidedAt: string = '';

  constructor(id: string, decision: string, revision: number, decidedAt: string) {
    this.id = id;
    this.decision = decision;
    this.revision = revision;
    this.decidedAt = decidedAt;
  }
}

export class ScheduleProposalStore {
  private static readonly KEY = 'gnx_schedule_proposals';
  private static readonly DEC_KEY = 'gnx_schedule_proposal_decisions';

  static initPersistence(): void {
    PersistentStorage.persistProp<string>(ScheduleProposalStore.KEY, '');
    PersistentStorage.persistProp<string>(ScheduleProposalStore.DEC_KEY, '');
  }

  static load(): Schedule[] {
    const text: string | undefined = AppStorage.get<string>(ScheduleProposalStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: Schedule[] = [];
    try {
      const raw: Object = JSON.parse(text) as Object;
      if (!(raw instanceof Array)) {
        return [];
      }
      parsed = raw as Schedule[];
    } catch (_err) {
      return [];
    }
    for (const s of parsed) {
      if (!s.name) {
        s.name = '';
      }
      if (!s.desc) {
        s.desc = '';
      }
      if (typeof s.location !== 'string') {
        s.location = '';
      }
      if (!s.color) {
        s.color = '#B8860B';
      }
      if (!s.date) {
        s.date = '';
      }
      s.isAllDay = s.isAllDay !== false;
      if (!s.startTime) {
        s.startTime = '';
      }
      if (!s.endTime) {
        s.endTime = '';
      }
      s.status = 'proposed';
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
      s.linkedNoteIds = cleanStringList(s.linkedNoteIds);
      s.linkedFilePaths = cleanStringList(s.linkedFilePaths);
      if (!s.sourceProjectId) {
        s.sourceProjectId = '';
      }
      if (!s.revision) {
        s.revision = 1;
      }
      if (!s.origin) {
        s.origin = 'agent';
      }
      if (!s.lastModifiedBy) {
        s.lastModifiedBy = 'agent';
      }
    }
    return parsed;
  }

  static save(list: Schedule[]): void {
    ReliableStore.setString(ScheduleProposalStore.KEY, JSON.stringify(list));
  }

  static proposalById(id: string): Schedule | null {
    for (const p of ScheduleProposalStore.load()) {
      if (p.id === id) {
        return p;
      }
    }
    return null;
  }

  // 下行汇入：按 id 覆盖（远端 revision 更高的提案内容为准）或新增
  static upsert(p: Schedule): void {
    const list: Schedule[] = ScheduleProposalStore.load();
    let found: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === p.id) {
        list[i] = p;
        found = true;
        break;
      }
    }
    if (!found) {
      list.push(p);
    }
    ScheduleProposalStore.save(list);
  }

  // 移除提案（批准/拒绝/远端墓碑）；返回是否确实移除
  static remove(id: string): boolean {
    const list: Schedule[] = ScheduleProposalStore.load();
    const rest: Schedule[] = [];
    let removed: boolean = false;
    for (const p of list) {
      if (p.id === id) {
        removed = true;
      } else {
        rest.push(p);
      }
    }
    if (removed) {
      ScheduleProposalStore.save(rest);
    }
    return removed;
  }

  // 用户在审批前编辑提案（仅本地草稿，不改远端版本；批准时按草稿内容提交）
  static update(id: string, mutate: (p: Schedule) => void): boolean {
    const list: Schedule[] = ScheduleProposalStore.load();
    for (const p of list) {
      if (p.id === id) {
        mutate(p);
        ScheduleProposalStore.save(list);
        bumpDataTick();
        return true;
      }
    }
    return false;
  }

  static decisions(): ProposalDecision[] {
    const text: string | undefined = AppStorage.get<string>(ScheduleProposalStore.DEC_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: ProposalDecision[] = [];
    try {
      const raw: Object = JSON.parse(text) as Object;
      if (!(raw instanceof Array)) {
        return [];
      }
      parsed = raw as ProposalDecision[];
    } catch (_err) {
      return [];
    }
    for (const d of parsed) {
      if (!d.decision) {
        d.decision = '';
      }
      if (!d.revision) {
        d.revision = 0;
      }
      if (!d.decidedAt) {
        d.decidedAt = '';
      }
    }
    return parsed;
  }

  static decisionFor(id: string): ProposalDecision | null {
    for (const d of ScheduleProposalStore.decisions()) {
      if (d.id === id) {
        return d;
      }
    }
    return null;
  }

  static recordDecision(id: string, decision: string, revision: number): void {
    const list: ProposalDecision[] = ScheduleProposalStore.decisions();
    const now: string = new Date().toISOString();
    let found: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        list[i] = new ProposalDecision(id, decision, revision, now);
        found = true;
        break;
      }
    }
    if (!found) {
      list.push(new ProposalDecision(id, decision, revision, now));
    }
    ReliableStore.setString(ScheduleProposalStore.DEC_KEY, JSON.stringify(list));
  }
}
