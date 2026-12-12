/**
 * PR #18（Phase 3 · O-003 Slice 1）：GNX 正式日程 → 系统日历（GNX 专属账户）
 * 的单向幂等同步状态机。
 *
 * 规则（DECISIONS D-005 / D-019 / O-003）：
 * 1. 只同步"已生效且未取消"的正式日程：status !== 'cancelled' 且 date 非空；
 *    Agent 提案（status='proposed'）绝不下发系统日历。
 * 2. scheduleId ↔ systemEventId 映射持久化在 ReliableStore（'gnx_calendar_map'，
 *    已注册 STRING_KEYS），重启后不重复建事件。
 * 3. 幂等：重复触发只按映射做 update/无变化跳过；revision 未变不写系统。
 * 4. 容错：系统事件被外部删除（update 失败）→ 重建事件并改绑映射；
 *    GNX 侧数据永不因系统日历异常被删除或修改。
 * 5. 权限未授予 / 系统能力不可用 → 整轮静默跳过，GNX 内部功能完全不受影响。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';
import { Schedule } from './Schedule';
import { activeCalendarBridge, CalendarBridge } from './SystemCalendar';

const DOMAIN = 0x0000;
const TAG = 'GNX';

export const CALENDAR_MAP_KEY: string = 'gnx_calendar_map';

// 单条映射：GNX 日程 id ↔ 系统事件 id（revision 用于幂等跳过）
export class CalendarLink {
  scheduleId: string = '';
  eventId: number = -1;
  revision: number = 0;
  updatedAt: string = '';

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
    const parsed: CalendarLink[] = JSON.parse(text);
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

// 同步统计（测试与日志用，不落盘）
export class CalendarSyncReport {
  added: number = 0;
  updated: number = 0;
  removed: number = 0;
  recreated: number = 0; // 系统事件被外部删除后重建
  skipped: number = 0;
  skippedReason: string = ''; // '' | 'unauthorized' | 'unavailable' | 'busy'
}

export class CalendarSync {
  private static syncing: boolean = false;

  // 该日程是否应下发系统日历（正式且未取消、有日期）
  static isSyncable(s: Schedule): boolean {
    return s.status !== 'cancelled' && s.status !== 'proposed' && s.date !== '';
  }

  // 单向幂等同步：以 GNX 列表为权威，把差异写进系统日历
  static async syncAll(schedules: Schedule[], bridge: CalendarBridge | null = null): Promise<CalendarSyncReport> {
    const report: CalendarSyncReport = new CalendarSyncReport();
    if (CalendarSync.syncing) {
      report.skippedReason = 'busy';
      return report;
    }
    CalendarSync.syncing = true;
    try {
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

      for (const s of schedules) {
        if (CalendarSync.isSyncable(s)) {
          liveIds.add(s.id);
          const link: CalendarLink | undefined = byId.get(s.id);
          if (link === undefined || link.eventId < 0) {
            const newId: number = await b.addEvent(s);
            if (newId >= 0) {
              byId.set(s.id, new CalendarLink(s.id, newId, s.revision, new Date().toISOString()));
              report.added++;
            } else {
              report.skipped++;
            }
          } else if (link.revision !== s.revision) {
            const ok: boolean = await b.updateEvent(link.eventId, s);
            if (ok) {
              link.revision = s.revision;
              link.updatedAt = new Date().toISOString();
              report.updated++;
            } else {
              // 系统事件被外部删除：重建（GNX 数据不受影响）
              const newId: number = await b.addEvent(s);
              if (newId >= 0) {
                link.eventId = newId;
                link.revision = s.revision;
                link.updatedAt = new Date().toISOString();
                report.recreated++;
              } else {
                report.skipped++;
              }
            }
          } else {
            report.skipped++; // 版本未变：幂等跳过
          }
        } else {
          // 已取消 / 提案 / 无日期：若曾同步则移除系统事件并解绑
          const stale: CalendarLink | undefined = byId.get(s.id);
          if (stale !== undefined && stale.eventId >= 0) {
            await b.deleteEvent(stale.eventId);
            byId.delete(s.id);
            report.removed++;
          }
        }
      }

      // GNX 中已彻底删除的日程（deleteOne）→ 移除系统事件并解绑
      const keep: CalendarLink[] = [];
      for (const l of byId.values()) {
        if (!liveIds.has(l.scheduleId)) {
          let stillExists: boolean = false;
          for (const s of schedules) {
            if (s.id === l.scheduleId && !CalendarSync.isSyncable(s)) {
              stillExists = true; // 已在上面的 stale 分支处理
            }
          }
          if (!stillExists) {
            if (l.eventId >= 0) {
              await b.deleteEvent(l.eventId);
            }
            report.removed++;
          }
        } else {
          keep.push(l);
        }
      }
      CalendarLinkStore.save(keep);
      return report;
    } finally {
      CalendarSync.syncing = false;
    }
  }

  // 用户主动开启同步：先请求权限，再执行一轮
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

  // 非阻塞后台触发（写路径/启动/回前台）：失败只记日志
  static triggerBackground(schedules: Schedule[]): void {
    CalendarSync.syncAll(schedules).catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'calendar background sync failed: %{public}s', err.message);
    });
  }
}
