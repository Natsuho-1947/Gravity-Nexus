/**
 * PR #18（Phase 3 · O-003 Slice 1）+ PR #20（Slice 2）：
 * GNX 正式日程 ↔ 系统日历（GNX 专属账户）同步。
 *
 * Slice 1：GNX → 系统日历单向幂等同步（新增/更新/取消删除/外部删除重建）。
 * Slice 2：双向同步与冲突处理——
 * - CalendarLink 记录上次同步基线快照（syncedTitle/Desc/Location/Date/IsAllDay/
 *   StartTime/EndTime），精确区分“仅 GNX 改 / 仅系统改 / 双方改”；
 * - 仅系统改且通过 GNX 规则校验（单日、时间合法、不跨午夜）→ 回写 GNX
 *   （updateOne(actor='system-calendar')，自增 revision + Outbox + 审计），
 *   并立即把 link.revision/快照对齐 → 绝不回声写回系统日历；
 * - 双方改或系统改为 GNX 不支持形态 → 结构化冲突落盘（gnx_calendar_conflicts），
 *   UI 二选一裁决，禁止静默覆盖；
 * - 读取失败（权限/异常 → null）整轮跳过，不误判冲突、不误回写；
 * - 仍仅操作 gravity-nexus 专属账户，其他账户绝不读取/修改/删除。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';
import { ThemeStore } from './ThemeStore';
import { Project, ProjectStore, isSchedule, isProjectPaused, isProjectArchived, isProjectDone, projectStatusOf } from './Project';
import { Schedule, ScheduleStore, validateTimes, isValidDateString } from './Schedule';
import { activeCalendarBridge, CalendarBridge, SystemEventSnapshot, millisToDateStr,
  millisToTimeStr } from './SystemCalendar';

const DOMAIN = 0x0000;
const TAG = 'GNX';

export const CALENDAR_MAP_KEY: string = 'gnx_calendar_map';
export const PROJECT_CALENDAR_MAP_KEY: string = 'gnx_project_calendar_map';
export const CALENDAR_CONFLICT_KEY: string = 'gnx_calendar_conflicts';

// 项目 ↔ 系统日历跨天全天事件映射（独立于日程映射表，identifier 前缀 'gnx-proj:'）
export class ProjectCalendarLink {
  projectId: string = '';
  eventId: number = -1;
  revision: number = 0;
  status: string = 'active';
  startDate: string = '';
  endDate: string = '';
  title: string = '';

  constructor(projectId: string, eventId: number, revision: number, status: string,
    startDate: string, endDate: string, title: string) {
    this.projectId = projectId;
    this.eventId = eventId;
    this.revision = revision;
    this.status = status;
    this.startDate = startDate;
    this.endDate = endDate;
    this.title = title;
  }
}

export class ProjectCalendarLinkStore {
  static load(): ProjectCalendarLink[] {
    const text: string | undefined = AppStorage.get<string>(PROJECT_CALENDAR_MAP_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    try {
      const parsed: Object = JSON.parse(text) as Object;
      return parsed instanceof Array ? parsed as ProjectCalendarLink[] : [];
    } catch (_err) {
      return [];
    }
  }

  static save(list: ProjectCalendarLink[]): void {
    ReliableStore.setString(PROJECT_CALENDAR_MAP_KEY, JSON.stringify(list));
  }
}

// 单条映射：GNX 日程 id ↔ 系统事件 id + 上次同步基线快照
export class CalendarLink {
  scheduleId: string = '';
  eventId: number = -1;
  revision: number = 0; // 上次对齐时的 GNX revision
  updatedAt: string = '';
  // 基线快照（PR #20；旧版 map JSON 缺这些字段时 synced=false 表示尚未建立基线）
  synced: boolean = false;
  syncedTitle: string = '';
  syncedDesc: string = '';
  syncedLocation: string = '';
  syncedDate: string = '';
  syncedIsAllDay: boolean = false;
  syncedStartTime: string = '';
  syncedEndTime: string = '';

  constructor(scheduleId: string, eventId: number, revision: number, updatedAt: string) {
    this.scheduleId = scheduleId;
    this.eventId = eventId;
    this.revision = revision;
    this.updatedAt = updatedAt;
  }
}

// 映射表读写（ReliableStore 持久化，重启恢复）
export class CalendarLinkStore {
  static load(): CalendarLink[] {
    const text: string | undefined = AppStorage.get<string>(CALENDAR_MAP_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: CalendarLink[] = [];
    try {
      parsed = JSON.parse(text);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'gnx_calendar_map unreadable, resetting');
      return [];
    }
    for (const l of parsed) {
      if (!l.scheduleId) {
        l.scheduleId = '';
      }
      if (typeof l.eventId !== 'number') {
        l.eventId = -1;
      }
      if (!l.revision) {
        l.revision = 0;
      }
      if (!l.updatedAt) {
        l.updatedAt = '';
      }
      // 旧版映射无快照字段：synced=false，首次同步按“当前 GNX = 基线”对齐
      l.synced = l.synced === true;
      if (typeof l.syncedTitle !== 'string') {
        l.syncedTitle = '';
      }
      if (typeof l.syncedDesc !== 'string') {
        l.syncedDesc = '';
      }
      if (typeof l.syncedLocation !== 'string') {
        l.syncedLocation = '';
      }
      if (typeof l.syncedDate !== 'string') {
        l.syncedDate = '';
      }
      l.syncedIsAllDay = l.syncedIsAllDay === true;
      if (typeof l.syncedStartTime !== 'string') {
        l.syncedStartTime = '';
      }
      if (typeof l.syncedEndTime !== 'string') {
        l.syncedEndTime = '';
      }
    }
    return parsed;
  }

  static save(list: CalendarLink[]): void {
    ReliableStore.setString(CALENDAR_MAP_KEY, JSON.stringify(list));
  }

  static linkFor(scheduleId: string): CalendarLink | null {
    for (const l of CalendarLinkStore.load()) {
      if (l.scheduleId === scheduleId) {
        return l;
      }
    }
    return null;
  }
}

// 联合类型冲突记录（PR #20）：双方同时变更 / 系统改为 GNX 不支持形态
export class CalendarConflict {
  scheduleId: string = '';
  kind: string = ''; // 'bothChanged' | 'unsupported'
  reason: string = '';
  gnxName: string = '';
  gnxDate: string = '';
  gnxLocation: string = '';
  sysName: string = '';
  sysDate: string = '';
  sysLocation: string = '';
  sysJson: string = ''; // SystemEventSnapshot JSON（裁决“采用系统”时使用）
  createdAt: string = '';

  constructor(scheduleId: string, kind: string, reason: string) {
    this.scheduleId = scheduleId;
    this.kind = kind;
    this.reason = reason;
    this.createdAt = new Date().toISOString();
  }
}

export class CalendarConflictStore {
  static load(): CalendarConflict[] {
    const text: string | undefined = AppStorage.get<string>(CALENDAR_CONFLICT_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: CalendarConflict[] = [];
    try {
      parsed = JSON.parse(text);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'gnx_calendar_conflicts unreadable, resetting');
      return [];
    }
    for (const c of parsed) {
      if (!c.scheduleId) {
        c.scheduleId = '';
      }
      if (!c.kind) {
        c.kind = 'bothChanged';
      }
      if (!c.reason) {
        c.reason = '';
      }
      if (!c.gnxName) {
        c.gnxName = '';
      }
      if (!c.gnxDate) {
        c.gnxDate = '';
      }
      if (!c.gnxLocation) {
        c.gnxLocation = '';
      }
      if (!c.sysName) {
        c.sysName = '';
      }
      if (!c.sysDate) {
        c.sysDate = '';
      }
      if (!c.sysLocation) {
        c.sysLocation = '';
      }
      if (!c.sysJson) {
        c.sysJson = '';
      }
      if (!c.createdAt) {
        c.createdAt = '';
      }
    }
    return parsed;
  }

  static save(list: CalendarConflict[]): void {
    ReliableStore.setString(CALENDAR_CONFLICT_KEY, JSON.stringify(list));
  }

  static forId(id: string): CalendarConflict | null {
    for (const c of CalendarConflictStore.load()) {
      if (c.scheduleId === id) {
        return c;
      }
    }
    return null;
  }

  static upsert(c: CalendarConflict): void {
    const list: CalendarConflict[] = CalendarConflictStore.load();
    let found: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].scheduleId === c.scheduleId) {
        list[i] = c;
        found = true;
        break;
      }
    }
    if (!found) {
      list.push(c);
    }
    CalendarConflictStore.save(list);
  }

  static remove(id: string): void {
    const list: CalendarConflict[] = CalendarConflictStore.load();
    const rest: CalendarConflict[] = [];
    for (const c of list) {
      if (c.scheduleId !== id) {
        rest.push(c);
      }
    }
    CalendarConflictStore.save(rest);
  }
}

// 同步统计（测试与日志用，不落盘）
export class CalendarSyncReport {
  added: number = 0;
  updated: number = 0;
  removed: number = 0;
  recreated: number = 0; // 系统事件被外部删除后重建
  pulled: number = 0; // 系统 → GNX 回流
  conflicts: number = 0; // 新登记冲突
  skipped: number = 0;
  skippedReason: string = ''; // ''|'unauthorized'|'unavailable'|'busy'|'readFailed'
}

function snapshotOfSchedule(s: Schedule): CalendarLink {
  const l: CalendarLink = new CalendarLink(s.id, -1, s.revision, new Date().toISOString());
  l.synced = true;
  l.syncedTitle = s.name;
  l.syncedDesc = s.desc;
  l.syncedLocation = s.location;
  l.syncedDate = s.date;
  l.syncedIsAllDay = s.isAllDay;
  l.syncedStartTime = s.isAllDay ? '' : s.startTime;
  l.syncedEndTime = s.isAllDay ? '' : s.endTime;
  return l;
}

function applyScheduleSnapshot(link: CalendarLink, s: Schedule): void {
  link.synced = true;
  link.syncedTitle = s.name;
  link.syncedDesc = s.desc;
  link.syncedLocation = s.location;
  link.syncedDate = s.date;
  link.syncedIsAllDay = s.isAllDay;
  link.syncedStartTime = s.isAllDay ? '' : s.startTime;
  link.syncedEndTime = s.isAllDay ? '' : s.endTime;
  link.updatedAt = new Date().toISOString();
}

// 系统快照与基线是否一致（仅这些字段参与双向判定）
function snapshotMatches(link: CalendarLink, ev: SystemEventSnapshot): boolean {
  const date: string = millisToDateStr(ev.startMillis);
  const allDay: boolean = ev.isAllDay;
  const start: string = allDay ? '' : millisToTimeStr(ev.startMillis);
  const end: string = allDay ? '' : millisToTimeStr(ev.endMillis);
  return link.syncedTitle === ev.title && link.syncedDesc === ev.description &&
    link.syncedLocation === ev.location && link.syncedDate === date &&
    link.syncedIsAllDay === allDay && link.syncedStartTime === start && link.syncedEndTime === end;
}

// 系统事件 → GNX 的可落库形态校验（当前 GNX 仅支持单日、不跨午夜）
function validateSystemSnapshot(ev: SystemEventSnapshot): string {
  const date: string = millisToDateStr(ev.startMillis);
  const endDate: string = millisToDateStr(ev.endMillis);
  if (!isValidDateString(date) || !isValidDateString(endDate)) {
    return '系统事件的日期无效';
  }
  if (date !== endDate) {
    return '系统事件跨多天，GNX 当前仅支持单日日程';
  }
  if (!ev.isAllDay) {
    const probe: Schedule = new Schedule('probe', '', '', '#B8860B', date, false);
    probe.startTime = millisToTimeStr(ev.startMillis);
    probe.endTime = millisToTimeStr(ev.endMillis);
    const err: string = validateTimes(probe);
    if (err !== '') {
      return err + '（系统事件时间不受支持）';
    }
  }
  return '';
}

export class CalendarSync {
  private static syncing: boolean = false;
  private static pendingResync: boolean = false;
  private static autoAuthAttempted: boolean = false;

  static isSyncable(s: Schedule): boolean {
    const st: string = s.status.trim().toLowerCase();
    return st !== 'cancelled' && st !== 'proposed' && st !== 'done' && s.date.trim() !== '';
  }

  static async syncAll(schedules: Schedule[], bridge: CalendarBridge | null = null): Promise<CalendarSyncReport> {
    if (CalendarSync.syncing) {
      CalendarSync.pendingResync = true;
      const busy: CalendarSyncReport = new CalendarSyncReport();
      busy.skippedReason = 'busy';
      return busy;
    }
    CalendarSync.syncing = true;
    let report: CalendarSyncReport = new CalendarSyncReport();
    try {
      report = await CalendarSync.syncOnce(schedules, bridge);
      if (CalendarSync.pendingResync) {
        CalendarSync.pendingResync = false;
        report = await CalendarSync.syncOnce(ScheduleStore.load(), bridge);
      }
    } finally {
      CalendarSync.syncing = false;
    }
    return report;
  }

  private static async syncOnce(schedules: Schedule[], bridge: CalendarBridge | null = null): Promise<CalendarSyncReport> {
    const report: CalendarSyncReport = new CalendarSyncReport();
    const b: CalendarBridge = bridge !== null ? bridge : activeCalendarBridge();
    let authorized: boolean = false;
    try {
      authorized = await b.isAuthorized();
    } catch (err) {
      authorized = false;
    }
    if (!authorized) {
      report.skippedReason = 'unauthorized';
      return report;
    }
    let ready: boolean = false;
    try {
      ready = await b.ensureCalendar();
    } catch (err) {
      ready = false;
    }
    if (!ready) {
      report.skippedReason = 'unavailable';
      return report;
    }

    const links: CalendarLink[] = CalendarLinkStore.load();
    const byId: Map<string, CalendarLink> = new Map<string, CalendarLink>();
    for (const l of links) {
      byId.set(l.scheduleId, l);
    }
    const liveIds: Set<string> = new Set<string>();

    // 批量读取映射内系统事件快照（仅专属账户）；失败 → 整轮安全跳过
    const readIds: number[] = [];
    for (const s of schedules) {
      if (!CalendarSync.isSyncable(s)) {
        continue;
      }
      const l: CalendarLink | undefined = byId.get(s.id);
      if (l !== undefined && l.eventId >= 0) {
        readIds.push(l.eventId);
      }
    }
    let snapshots: Map<number, SystemEventSnapshot> = new Map<number, SystemEventSnapshot>();
    if (readIds.length > 0) {
      const events: SystemEventSnapshot[] | null = await b.readEvents(readIds);
      if (events === null) {
        report.skippedReason = 'readFailed';
        return report;
      }
      for (const e of events) {
        snapshots.set(e.id, e);
      }
    }

    const orphanIds: string[] = [];
    for (const s of schedules) {
      if (CalendarSync.isSyncable(s)) {
        liveIds.add(s.id);
        const link: CalendarLink | undefined = byId.get(s.id);
        if (link === undefined || link.eventId < 0) {
          const newId: number = await b.addEvent(s);
          if (newId >= 0) {
            const fresh: CalendarLink = snapshotOfSchedule(s);
            fresh.eventId = newId;
            byId.set(s.id, fresh);
            report.added++;
          } else {
            report.skipped++;
          }
          continue;
        }
        const snap: SystemEventSnapshot | undefined = snapshots.get(link.eventId);
        if (snap === undefined) {
          // 系统事件被外部删除 → 以 GNX 为准重建（GNX 权威，不丢数据）
          const newId: number = await b.addEvent(s);
          if (newId >= 0) {
            link.eventId = newId;
            link.revision = s.revision;
            applyScheduleSnapshot(link, s);
            report.recreated++;
          } else {
            report.skipped++;
          }
          continue;
        }
        const gnxChanged: boolean = link.revision !== s.revision;
        const sysChanged: boolean = link.synced && !snapshotMatches(link, snap);
        if (gnxChanged && sysChanged) {
          // 双方同时变更：禁止静默覆盖，登记冲突等待用户裁决
          if (CalendarConflictStore.forId(s.id) === null) {
            CalendarConflictStore.upsert(CalendarSync.buildConflict(s, snap, 'bothChanged', ''));
            report.conflicts++;
          } else {
            report.skipped++;
          }
          continue;
        }
        if (gnxChanged) {
          const ok: boolean = await b.updateEvent(link.eventId, s);
          if (ok) {
            link.revision = s.revision;
            applyScheduleSnapshot(link, s);
            report.updated++;
          } else {
            const newId: number = await b.addEvent(s);
            if (newId >= 0) {
              link.eventId = newId;
              link.revision = s.revision;
              applyScheduleSnapshot(link, s);
              report.recreated++;
            } else {
              report.skipped++;
            }
          }
          continue;
        }
        if (sysChanged) {
          // 仅系统日历变更：先按 GNX 规则校验，再回流（不向系统日历写，避免回声）
          const invalid: string = validateSystemSnapshot(snap);
          if (invalid !== '') {
            if (CalendarConflictStore.forId(s.id) === null) {
              CalendarConflictStore.upsert(CalendarSync.buildConflict(s, snap, 'unsupported', invalid));
              report.conflicts++;
            } else {
              report.skipped++;
            }
            continue;
          }
          CalendarSync.applySystemToGnx(s.id, snap);
          const updated: Schedule | null = ScheduleStore.scheduleById(s.id);
          if (updated !== null) {
            link.revision = updated.revision;
            applyScheduleSnapshot(link, updated);
          }
          report.pulled++;
          continue;
        }
        if (!link.synced) {
          // 旧版映射（无基线）：以当前 GNX 为基线对齐，不产生任何写入
          applyScheduleSnapshot(link, s);
        }
        report.skipped++;
      } else {
        // 已取消 / 已完成 / 提案 / 无日期：若曾同步则移除系统事件并解绑；若无映射则记录做孤儿兜底清理
        const stale: CalendarLink | undefined = byId.get(s.id);
        if (stale !== undefined && stale.eventId >= 0) {
          await b.deleteEvent(stale.eventId);
          byId.delete(s.id);
          report.removed++;
        } else {
          orphanIds.push(s.id);
        }
        // PR #20 复审 P2：已取消/已完成/不可同步日程的残留冲突一并清理
        CalendarConflictStore.remove(s.id);
      }
    }

    if (orphanIds.length > 0 && b.deleteEventsByGnxIds !== undefined) {
      const purged: number = await b.deleteEventsByGnxIds(orphanIds);
      report.removed += purged;
    }

    // GNX 中已彻底删除的日程（deleteOne）→ 移除系统事件并解绑
    const keep: CalendarLink[] = [];
    for (const l of byId.values()) {
      if (!liveIds.has(l.scheduleId)) {
        let stillExists: boolean = false;
        for (const s of schedules) {
          if (s.id === l.scheduleId && !CalendarSync.isSyncable(s)) {
            stillExists = true;
          }
        }
        if (!stillExists) {
          if (l.eventId >= 0) {
            await b.deleteEvent(l.eventId);
          }
          // PR #20 复审 P2：GNX 已删除日程的残留冲突清理
          CalendarConflictStore.remove(l.scheduleId);
          report.removed++;
        }
      } else {
        keep.push(l);
      }
    }
    CalendarLinkStore.save(keep);
    // PR #69 补充：同步将多日项目写入/更新/清理到同一 GNX 专属系统日历账户
    await CalendarSync.syncProjectsOnce(ProjectStore.load(), b, report);
    return report;
  }

  static isProjectSyncable(p: Project): boolean {
    if (isSchedule(p) || p.hidden || isProjectDone(p) || isProjectArchived(p)) {
      return false;
    }
    return isValidDateString(p.startDate) && isValidDateString(p.endDate) && p.endDate >= p.startDate;
  }

  private static async syncProjectsOnce(projects: Project[], b: CalendarBridge, report: CalendarSyncReport): Promise<void> {
    if (b.upsertProjectEvent === undefined) {
      return;
    }
    const links: ProjectCalendarLink[] = ProjectCalendarLinkStore.load();
    const byId: Map<string, ProjectCalendarLink> = new Map<string, ProjectCalendarLink>();
    for (const l of links) {
      byId.set(l.projectId, l);
    }
    const liveIds: Set<string> = new Set<string>();
    const orphanIds: string[] = [];

    // 读取映射内项目事件以检测外部删除（仅专属账户）
    const existingIds: number[] = [];
    for (const p of projects) {
      if (!CalendarSync.isProjectSyncable(p)) {
        continue;
      }
      const l: ProjectCalendarLink | undefined = byId.get(p.id);
      if (l !== undefined && l.eventId >= 0) {
        existingIds.push(l.eventId);
      }
    }
    let aliveEventIds: Set<number> | null = null;
    if (existingIds.length > 0) {
      const checked: number[] | null = await b.existingEventIds(existingIds);
      if (checked !== null) {
        aliveEventIds = new Set<number>();
        for (const eid of checked) {
          aliveEventIds.add(eid);
        }
      }
    }

    for (const p of projects) {
      if (CalendarSync.isProjectSyncable(p)) {
        liveIds.add(p.id);
        const desiredStatus: string = projectStatusOf(p);
        const desiredTitle: string = isProjectPaused(p) ? '[已暂停] ' + p.name : p.name;
        const link: ProjectCalendarLink | undefined = byId.get(p.id);
        const missingExternally: boolean = link !== undefined && link.eventId >= 0 &&
          aliveEventIds !== null && !aliveEventIds.has(link.eventId);
        if (link === undefined || link.eventId < 0 || missingExternally) {
          const newId: number = await b.upsertProjectEvent(p, -1);
          if (newId >= 0) {
            byId.set(p.id, new ProjectCalendarLink(p.id, newId, p.revision, desiredStatus,
              p.startDate, p.endDate, desiredTitle));
            if (missingExternally) {
              report.recreated++;
            } else {
              report.added++;
            }
          }
          continue;
        }
        const unchanged: boolean = link.revision === p.revision && link.status === desiredStatus &&
          link.title === desiredTitle && link.startDate === p.startDate && link.endDate === p.endDate;
        if (unchanged) {
          continue;
        }
        const updatedId: number = await b.upsertProjectEvent(p, link.eventId);
        if (updatedId >= 0) {
          const recreated: boolean = updatedId !== link.eventId;
          byId.set(p.id, new ProjectCalendarLink(p.id, updatedId, p.revision, desiredStatus,
            p.startDate, p.endDate, desiredTitle));
          if (recreated) {
            report.recreated++;
          } else {
            report.updated++;
          }
        }
      } else {
        const stale: ProjectCalendarLink | undefined = byId.get(p.id);
        if (stale !== undefined && stale.eventId >= 0) {
          await b.deleteEvent(stale.eventId);
          byId.delete(p.id);
          report.removed++;
        } else {
          orphanIds.push(p.id);
        }
      }
    }

    if (orphanIds.length > 0 && b.deleteProjectEventsByIds !== undefined) {
      const purged: number = await b.deleteProjectEventsByIds(orphanIds);
      report.removed += purged;
    }

    const keep: ProjectCalendarLink[] = [];
    for (const l of byId.values()) {
      if (!liveIds.has(l.projectId)) {
        if (l.eventId >= 0) {
          await b.deleteEvent(l.eventId);
          report.removed++;
        }
      } else {
        keep.push(l);
      }
    }
    ProjectCalendarLinkStore.save(keep);
  }

  // 构造冲突记录（双方同时变更 / 系统形态不受支持）
  private static buildConflict(s: Schedule, ev: SystemEventSnapshot, kind: string, reason: string): CalendarConflict {
    const c: CalendarConflict = new CalendarConflict(s.id, kind, reason);
    c.gnxName = s.name;
    c.gnxDate = s.date === '' ? '' : s.date + (s.isAllDay ? '' : ' ' + s.startTime + '-' + s.endTime);
    c.gnxLocation = s.location;
    c.sysName = ev.title;
    const sysDate: string = millisToDateStr(ev.startMillis);
    c.sysDate = sysDate === '' ? '' : sysDate + (ev.isAllDay ? '' :
      ' ' + millisToTimeStr(ev.startMillis) + '-' + millisToTimeStr(ev.endMillis));
    c.sysLocation = ev.location;
    const sysJson: string = JSON.stringify(ev);
    c.sysJson = sysJson;
    return c;
  }

  // 系统变更 → GNX（updateOne 自增 revision + Outbox + 审计，actor='system-calendar'）
  private static applySystemToGnx(scheduleId: string, ev: SystemEventSnapshot): void {
    const date: string = millisToDateStr(ev.startMillis);
    const allDay: boolean = ev.isAllDay;
    const start: string = allDay ? '' : millisToTimeStr(ev.startMillis);
    const end: string = allDay ? '' : millisToTimeStr(ev.endMillis);
    ScheduleStore.updateOne(scheduleId, 'system-calendar', (t: Schedule) => {
      t.name = ev.title;
      t.desc = ev.description;
      t.location = ev.location;
      t.date = date;
      t.isAllDay = allDay;
      t.startTime = start;
      t.endTime = end;
    });
  }

  // 裁决 A：保留 GNX → 强制把 GNX 覆盖到系统日历并刷新基线
  static async resolveKeepGnx(scheduleId: string): Promise<boolean> {
    const conflict: CalendarConflict | null = CalendarConflictStore.forId(scheduleId);
    const s: Schedule | null = ScheduleStore.scheduleById(scheduleId);
    if (conflict === null || s === null || !CalendarSync.isSyncable(s)) {
      // PR #20 复审 P2：日程已删除/已取消 → 清理冲突，绝不写回系统日历
      CalendarConflictStore.remove(scheduleId);
      return false;
    }
    const b: CalendarBridge = activeCalendarBridge();
    const link: CalendarLink | null = CalendarLinkStore.linkFor(scheduleId);
    try {
      let ok: boolean = false;
      if (link !== null && link.eventId >= 0) {
        ok = await b.updateEvent(link.eventId, s);
      } else {
        const id: number = await b.addEvent(s);
        ok = id >= 0;
        if (ok && link !== null) {
          link.eventId = id;
        }
      }
      if (!ok) {
        return false;
      }
    } catch (err) {
      return false;
    }
    if (link !== null) {
      link.revision = s.revision;
      applyScheduleSnapshot(link, s);
      const all: CalendarLink[] = CalendarLinkStore.load();
      for (let i = 0; i < all.length; i++) {
        if (all[i].scheduleId === scheduleId) {
          all[i] = link;
        }
      }
      CalendarLinkStore.save(all);
    }
    CalendarConflictStore.remove(scheduleId);
    return true;
  }

  // 裁决 B：采用系统日历 → 回写 GNX 并刷新基线（unsupported 形态不允许采用）
  static async resolveTakeSystem(scheduleId: string): Promise<boolean> {
    const conflict: CalendarConflict | null = CalendarConflictStore.forId(scheduleId);
    if (conflict === null || conflict.sysJson === '') {
      CalendarConflictStore.remove(scheduleId);
      return false;
    }
    if (conflict.kind === 'unsupported') {
      return false;
    }
    const cur: Schedule | null = ScheduleStore.scheduleById(scheduleId);
    if (cur === null || !CalendarSync.isSyncable(cur)) {
      // PR #20 复审 P2：已删除/已取消日程 → 清理冲突，不回写
      CalendarConflictStore.remove(scheduleId);
      return false;
    }
    const ev: SystemEventSnapshot = JSON.parse(conflict.sysJson) as SystemEventSnapshot;
    const invalid: string = validateSystemSnapshot(ev);
    if (invalid !== '') {
      return false;
    }
    CalendarSync.applySystemToGnx(scheduleId, ev);
    const updated: Schedule | null = ScheduleStore.scheduleById(scheduleId);
    const link: CalendarLink | null = CalendarLinkStore.linkFor(scheduleId);
    if (updated !== null && link !== null) {
      link.revision = updated.revision;
      applyScheduleSnapshot(link, updated);
      const all: CalendarLink[] = CalendarLinkStore.load();
      for (let i = 0; i < all.length; i++) {
        if (all[i].scheduleId === scheduleId) {
          all[i] = link;
        }
      }
      CalendarLinkStore.save(all);
    }
    CalendarConflictStore.remove(scheduleId);
    return true;
  }

  static async requestThenSync(schedules: Schedule[]): Promise<CalendarSyncReport> {
    const bridge: CalendarBridge = activeCalendarBridge();
    let ok: boolean = false;
    try {
      ok = await bridge.requestAuthorization();
    } catch (err) {
      ok = false;
    }
    const report: CalendarSyncReport = await CalendarSync.syncAll(schedules, bridge);
    if (!ok) {
      report.skippedReason = 'unauthorized';
    }
    return report;
  }

  static triggerBackground(schedules: Schedule[]): void {
    if (!ThemeStore.calendarSyncEnabled()) {
      return;
    }
    CalendarSync.syncAll(schedules).catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'calendar background sync failed: %{public}s', err.message);
    });
  }

  /**
   * 无感全自动同步入口（供日历页 / 日程页进入时调用）：
   * - 已授权：直接静默执行 syncAll；
   * - 未授权且本次会话尚未主动请求过：在场景内平滑请求一次权限，同意后立即自动同步；
   * - 若用户拒绝或已请求过，则不再打扰，仅保留右上角手动按钮入口。
   */
  static ensureAutoSync(schedules: Schedule[], bridge: CalendarBridge | null = null): void {
    if (!ThemeStore.calendarSyncEnabled()) {
      return;
    }
    const b: CalendarBridge = bridge !== null ? bridge : activeCalendarBridge();
    b.isAuthorized()
      .then((authorized: boolean) => {
        if (authorized) {
          CalendarSync.syncAll(schedules, b).catch((err: Error) => {
            hilog.warn(DOMAIN, TAG, 'calendar auto sync failed: %{public}s', err.message);
          });
          return;
        }
        if (CalendarSync.autoAuthAttempted) {
          return;
        }
        CalendarSync.autoAuthAttempted = true;
        b.requestAuthorization()
          .then((granted: boolean) => {
            if (granted) {
              CalendarSync.syncAll(ScheduleStore.load(), b).catch((err: Error) => {
                hilog.warn(DOMAIN, TAG, 'calendar auto sync after auth failed: %{public}s', err.message);
              });
            }
          })
          .catch(() => {});
      })
      .catch(() => {});
  }
}
