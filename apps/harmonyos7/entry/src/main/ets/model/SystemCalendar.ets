/**
 * PR #18（Phase 3 · O-003 Slice 1）：HarmonyOS 系统日历单向同步的桥接层。
 *
 * 设计边界（DECISIONS D-005 / D-019 / O-003）：
 * - GNX 永远是权威数据源（canonical）；本模块只把 GNX 正式日程单向写入
 *   GNX 专属系统日历账户，绝不回写/删除 GNX 数据。
 * - 只操作本人创建的专属账户（'Gravity Nexus' + CalendarType.LOCAL）；不读取、
 *   不修改系统其他账户中的任何事件（查询一律限定在本账户 Calendar 实例上）。
 * - 系统 API 能力通过 CalendarBridge 抽象隔离；ohosTest 注入 mock 实现即可无权限
 *   稳定跑通状态机测试（CalendarBridgeHook）。
 */

import { calendarManager } from '@kit.CalendarKit';
import { abilityAccessCtrl, bundleManager, Context, PermissionRequestResult } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Project, isProjectPaused } from './Project';
import { Schedule, isValidDateString } from './Schedule';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// GNX 专属账户标识（复用判定以 name + type 为准；displayName 为用户可见名称）
export const GNX_CALENDAR_ACCOUNT_NAME: string = 'gravity-nexus';
export const GNX_CALENDAR_DISPLAY_NAME: string = 'Gravity Nexus';

// PR #20：系统事件快照（仅专属账户读取；用于双向差异判定）
export class SystemEventSnapshot {
  id: number = -1;
  title: string = '';
  description: string = '';
  location: string = '';
  startMillis: number = -1;
  endMillis: number = -1;
  isAllDay: boolean = false;

  constructor(id: number, title: string, description: string, location: string,
    startMillis: number, endMillis: number, isAllDay: boolean) {
    this.id = id;
    this.title = title;
    this.description = description;
    this.location = location;
    this.startMillis = startMillis;
    this.endMillis = endMillis;
    this.isAllDay = isAllDay;
  }
}

// 时间戳 → 本地 'YYYY-MM-DD' / 'HH:mm'（双向同步反解析；边界在单测覆盖）
export function millisToDateStr(millis: number): string {
  if (!Number.isFinite(millis) || millis < 0) {
    return '';
  }
  const d: Date = new Date(millis);
  const m: number = d.getMonth() + 1;
  const day: number = d.getDate();
  return d.getFullYear() + '-' + (m < 10 ? '0' : '') + m + '-' + (day < 10 ? '0' : '') + day;
}

export function millisToTimeStr(millis: number): string {
  if (!Number.isFinite(millis) || millis < 0) {
    return '';
  }
  const d: Date = new Date(millis);
  const h: number = d.getHours();
  const mi: number = d.getMinutes();
  return (h < 10 ? '0' : '') + h + ':' + (mi < 10 ? '0' : '') + mi;
}

// 单向同步所需的最小系统能力（真实实现与 mock 同一契约）
export interface CalendarBridge {
  // 权限是否已授予（拒绝时所有同步静默跳过，GNX 功能不受影响）
  isAuthorized(): Promise<boolean>;
  // 请求权限（仅在用户主动开启同步时调用）
  requestAuthorization(): Promise<boolean>;
  // 确保专属账户存在（创建或复用），失败返回 false
  ensureCalendar(): Promise<boolean>;
  // 新建事件，返回系统事件 id（失败返回 -1）
  addEvent(s: Schedule): Promise<number>;
  // 更新事件（事件不存在视为外部删除，返回 false 由调用方重建）
  updateEvent(eventId: number, s: Schedule): Promise<boolean>;
  // 删除事件（事件已不存在也视为成功）
  deleteEvent(eventId: number): Promise<boolean>;
  // PR #18 复审 P1：批量校验事件是否仍存在（仅限专属账户）。
  // 返回存在的 id 列表；null = 无法确认（临时异常，调用方不得据此重建以免重复）。
  existingEventIds(ids: number[]): Promise<number[] | null>;
  // PR #20 双向同步：批量读取事件快照（仅专属账户）。
  // null = 无法确认（权限/临时异常）→ 整轮同步安全跳过，不得据此判冲突或回写。
  readEvents(ids: number[]): Promise<SystemEventSnapshot[] | null>;
  // 清理专属账户中遗留的已完成/已取消孤儿事件（按 identifier === 'gnx:' + scheduleId 精确匹配）。
  deleteEventsByGnxIds?(gnxIds: string[]): Promise<number>;
  // PR #69 补充：项目（跨天全天事件）写入/更新专属账户（identifier === 'gnx-proj:' + projectId）。
  // 返回系统事件 id；失败返回 -1。
  upsertProjectEvent?(p: Project, existingEventId: number): Promise<number>;
  deleteProjectEventsByIds?(projectIds: string[]): Promise<number>;
}

// ohosTest 注入钩子：非 null 时优先使用（生产恒 null，走真实系统日历）
export class CalendarBridgeHook {
  static impl: CalendarBridge | null = null;
}

export function activeCalendarBridge(): CalendarBridge {
  if (CalendarBridgeHook.impl !== null) {
    return CalendarBridgeHook.impl;
  }
  return RealCalendarBridge.getInstance();
}

// PR #18 复审 P2：日期/时间合法性判定——残缺远端记录不得产出 NaN 时间戳
function isValidHHmm(v: string): boolean {
  return /^\d{2}:\d{2}$/.test(v);
}

// 'YYYY-MM-DD' + 'HH:mm' → 13 位时间戳（本地时区）。
// 日期非法返回 -1；定时日程时间缺失/非法时按当天全天兜底（00:00），保证不传 NaN。
export function scheduleStartMillis(s: Schedule): number {
  if (!isValidDateString(s.date)) {
    return -1;
  }
  const parts: string[] = s.date.split('-');
  const y: number = Number(parts[0]);
  const mo: number = Number(parts[1]) - 1;
  const d: number = Number(parts[2]);
  let millis: number = -1;
  if (s.isAllDay) {
    millis = new Date(y, mo, d, 0, 0, 0).getTime();
  } else {
    const valid: boolean = isValidHHmm(s.startTime);
    const st: string[] = valid ? s.startTime.split(':') : ['0', '0'];
    millis = new Date(y, mo, d, Number(st[0]), Number(st[1]), 0).getTime();
  }
  return Number.isFinite(millis) ? millis : -1;
}

export function scheduleEndMillis(s: Schedule): number {
  if (!isValidDateString(s.date)) {
    return -1;
  }
  const parts: string[] = s.date.split('-');
  const y: number = Number(parts[0]);
  const mo: number = Number(parts[1]) - 1;
  const d: number = Number(parts[2]);
  let millis: number = -1;
  if (s.isAllDay) {
    millis = new Date(y, mo, d, 23, 59, 59).getTime();
  } else {
    const valid: boolean = isValidHHmm(s.endTime);
    const et: string[] = valid ? s.endTime.split(':') : ['23', '59'];
    millis = new Date(y, mo, d, Number(et[0]), Number(et[1]), 0).getTime();
  }
  return Number.isFinite(millis) ? millis : -1;
}

// 真实实现：@kit.CalendarKit（@ohos.calendarManager）封装。
// 全部操作限定在 GNX 专属账户的 Calendar 实例上。
export class RealCalendarBridge implements CalendarBridge {
  private static instance: RealCalendarBridge | null = null;
  private context: Context | null = null;
  private calendar: calendarManager.Calendar | null = null;

  static getInstance(): RealCalendarBridge {
    if (RealCalendarBridge.instance === null) {
      RealCalendarBridge.instance = new RealCalendarBridge();
    }
    return RealCalendarBridge.instance;
  }

  setContext(context: Context): void {
    this.context = context;
  }

  private mgr(): calendarManager.CalendarManager | null {
    if (this.context === null) {
      hilog.warn(DOMAIN, TAG, 'calendar bridge: context not set');
      return null;
    }
    try {
      return calendarManager.getCalendarManager(this.context);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'calendar manager unavailable: %{public}s', e.message);
      return null;
    }
  }

  // 只检查我们声明过的两项权限；未授权即整体降级
  async isAuthorized(): Promise<boolean> {
    if (this.context === null) {
      return false;
    }
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const read: abilityAccessCtrl.GrantStatus =
        await atManager.checkAccessToken(this.tokenId(), 'ohos.permission.READ_CALENDAR');
      const write: abilityAccessCtrl.GrantStatus =
        await atManager.checkAccessToken(this.tokenId(), 'ohos.permission.WRITE_CALENDAR');
      return read === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED &&
        write === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (err) {
      return false;
    }
  }

  private tokenId(): number {
    // 应用自身 token：通过 bundleManager 获取当前应用 tokenId
    const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    return info.appInfo.accessTokenId;
  }

  async requestAuthorization(): Promise<boolean> {
    if (this.context === null) {
      return false;
    }
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const result: PermissionRequestResult =
        await atManager.requestPermissionsFromUser(this.context,
          ['ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR']);
      return result.authResults.length === 2 && result.authResults[0] === 0 && result.authResults[1] === 0;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'calendar permission request failed: %{public}s', e.message);
      return false;
    }
  }

  // 创建或复用专属账户（name + LOCAL 唯一标识；不触碰其他账户）
  async ensureCalendar(): Promise<boolean> {
    if (this.calendar !== null) {
      return true;
    }
    const manager: calendarManager.CalendarManager | null = this.mgr();
    if (manager === null) {
      return false;
    }
    const account: calendarManager.CalendarAccount = {
      name: GNX_CALENDAR_ACCOUNT_NAME,
      type: calendarManager.CalendarType.LOCAL,
      displayName: GNX_CALENDAR_DISPLAY_NAME
    };
    try {
      this.calendar = await manager.getCalendar(account);
      return true;
    } catch (err) {
      // 不存在 → 创建
    }
    try {
      this.calendar = await manager.createCalendar(account);
      hilog.info(DOMAIN, TAG, 'created GNX calendar account');
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'ensure calendar failed: %{public}s', e.message);
      return false;
    }
  }

  private buildEvent(s: Schedule): calendarManager.Event | null {
    const start: number = scheduleStartMillis(s);
    const end: number = scheduleEndMillis(s);
    if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || end < 0 || end < start) {
      hilog.warn(DOMAIN, TAG, 'skip invalid schedule time: %{public}s (%{public}s)', s.id, s.date);
      return null;
    }
    const event: calendarManager.Event = {
      type: calendarManager.EventType.NORMAL,
      title: s.name,
      description: s.desc,
      startTime: start,
      endTime: end,
      isAllDay: s.isAllDay,
      // 专属标识：便于人工核对来源，不作为去重依据（去重靠映射表）
      identifier: 'gnx:' + s.id
    };
    // PR #19：地点非空时写入系统事件地点（location.location）
    if (s.location !== '') {
      event.location = { location: s.location };
    }
    return event;
  }

  async addEvent(s: Schedule): Promise<number> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return -1;
    }
    const event: calendarManager.Event | null = this.buildEvent(s);
    if (event === null) {
      return -1;
    }
    try {
      const id: number = await this.calendar!.addEvent(event);
      hilog.info(DOMAIN, TAG, 'calendar addEvent id=%{public}d location=%{public}s', id, s.location);
      return id;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'addEvent failed: %{public}s', e.message);
      return -1;
    }
  }

  async updateEvent(eventId: number, s: Schedule): Promise<boolean> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return false;
    }
    const built: calendarManager.Event | null = this.buildEvent(s);
    if (built === null) {
      return true; // 时间非法：本次跳过更新，不是"事件缺失"，不触发重建
    }
    try {
      built.id = eventId;
      await this.calendar!.updateEvent(built);
      hilog.info(DOMAIN, TAG, 'calendar updateEvent id=%{public}d location=%{public}s', eventId, s.location);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'updateEvent failed (treat as externally deleted): %{public}s', e.message);
      return false;
    }
  }

  // PR #20：批量读取事件快照（限专属账户；只读映射内 id，不枚举其他账户）
  async readEvents(ids: number[]): Promise<SystemEventSnapshot[] | null> {
    if (ids.length === 0) {
      return [];
    }
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return null;
    }
    try {
      const events: calendarManager.Event[] = await this.calendar!.getEvents(
        calendarManager.EventFilter.filterById(ids),
        ['id', 'title', 'description', 'location', 'startTime', 'endTime', 'isAllDay']);
      const out: SystemEventSnapshot[] = [];
      for (const e of events) {
        if (typeof e.id !== 'number') {
          continue;
        }
        const loc: string = e.location !== undefined && typeof e.location.location === 'string'
          ? e.location.location : '';
        out.push(new SystemEventSnapshot(e.id, typeof e.title === 'string' ? e.title : '',
          typeof e.description === 'string' ? e.description : '', loc,
          typeof e.startTime === 'number' ? e.startTime : -1,
          typeof e.endTime === 'number' ? e.endTime : -1,
          e.isAllDay === true));
      }
      return out;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'readEvents failed (unknown state): %{public}s', e.message);
      return null;
    }
  }

  // PR #18 复审 P1：批量存在性校验（限本账户实例）。
  // null 表示无法确认（调用方不得据此重建，避免重复事件）。
  async existingEventIds(ids: number[]): Promise<number[] | null> {
    if (ids.length === 0) {
      return [];
    }
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return null;
    }
    try {
      const events: calendarManager.Event[] =
        await this.calendar!.getEvents(calendarManager.EventFilter.filterById(ids), ['id']);
      const out: number[] = [];
      for (const e of events) {
        if (typeof e.id === 'number') {
          out.push(e.id);
        }
      }
      return out;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'existingEventIds failed (unknown state): %{public}s', e.message);
      return null;
    }
  }

  async deleteEvent(eventId: number): Promise<boolean> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return false;
    }
    try {
      await this.calendar!.deleteEvent(eventId);
      hilog.info(DOMAIN, TAG, 'calendar deleteEvent id=%{public}d', eventId);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'deleteEvent id=%{public}d failed: code=%{public}s msg=%{public}s',
        eventId, String(e.code), String(e.message));
      // 已不存在（外部删除）也视为成功：后续映射由调用方清理
      return true;
    }
  }

  async deleteEventsByGnxIds(gnxIds: string[]): Promise<number> {
    if (gnxIds.length === 0) {
      return 0;
    }
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return 0;
    }
    const targetIdentifiers: Set<string> = new Set<string>();
    for (const id of gnxIds) {
      targetIdentifiers.add('gnx:' + id);
    }
    let removed: number = 0;
    try {
      const events: calendarManager.Event[] =
        await this.calendar!.getEvents(undefined, ['id', 'identifier']);
      for (const e of events) {
        if (typeof e.id === 'number' && typeof e.identifier === 'string' && targetIdentifiers.has(e.identifier)) {
          const ok: boolean = await this.deleteEvent(e.id);
          if (ok) {
            removed++;
          }
        }
      }
      if (removed > 0) {
        hilog.info(DOMAIN, TAG, 'calendar purged %{public}d orphan event(s)', removed);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'deleteEventsByGnxIds failed: code=%{public}s msg=%{public}s',
        String(e.code), String(e.message));
    }
    return removed;
  }

  private buildProjectEvent(p: Project): calendarManager.Event | null {
    if (!isValidDateString(p.startDate) || !isValidDateString(p.endDate) || p.endDate < p.startDate) {
      hilog.warn(DOMAIN, TAG, 'skip invalid project date range: %{public}s (%{public}s..%{public}s)',
        p.id, p.startDate, p.endDate);
      return null;
    }
    const sp: string[] = p.startDate.split('-');
    const ep: string[] = p.endDate.split('-');
    const start: number = new Date(Number(sp[0]), Number(sp[1]) - 1, Number(sp[2]), 0, 0, 0).getTime();
    const end: number = new Date(Number(ep[0]), Number(ep[1]) - 1, Number(ep[2]), 23, 59, 59).getTime();
    if (!Number.isFinite(start) || !Number.isFinite(end) || end < start) {
      return null;
    }
    const title: string = isProjectPaused(p) ? '[已暂停] ' + p.name : p.name;
    const event: calendarManager.Event = {
      type: calendarManager.EventType.NORMAL,
      title: title,
      description: p.desc,
      startTime: start,
      endTime: end,
      isAllDay: true,
      identifier: 'gnx-proj:' + p.id
    };
    if (p.location !== '') {
      event.location = { location: p.location };
    }
    return event;
  }

  async upsertProjectEvent(p: Project, existingEventId: number): Promise<number> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return -1;
    }
    const event: calendarManager.Event | null = this.buildProjectEvent(p);
    if (event === null) {
      return -1;
    }
    if (existingEventId >= 0) {
      try {
        event.id = existingEventId;
        await this.calendar!.updateEvent(event);
        hilog.info(DOMAIN, TAG, 'calendar updateProjectEvent id=%{public}d proj=%{public}s', existingEventId, p.id);
        return existingEventId;
      } catch (_err) {
        // 外部已被删除 → 走下方重建
      }
    }
    try {
      const id: number = await this.calendar!.addEvent(event);
      hilog.info(DOMAIN, TAG, 'calendar addProjectEvent id=%{public}d proj=%{public}s', id, p.id);
      return id;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'addProjectEvent failed: %{public}s', e.message);
      return -1;
    }
  }

  async deleteProjectEventsByIds(projectIds: string[]): Promise<number> {
    if (projectIds.length === 0) {
      return 0;
    }
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return 0;
    }
    const targets: Set<string> = new Set<string>();
    for (const id of projectIds) {
      targets.add('gnx-proj:' + id);
    }
    let removed: number = 0;
    try {
      const events: calendarManager.Event[] =
        await this.calendar!.getEvents(undefined, ['id', 'identifier']);
      for (const e of events) {
        if (typeof e.id === 'number' && typeof e.identifier === 'string' && targets.has(e.identifier)) {
          if (await this.deleteEvent(e.id)) {
            removed++;
          }
        }
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'deleteProjectEventsByIds failed: code=%{public}s msg=%{public}s',
        String(e.code), String(e.message));
    }
    return removed;
  }
}
