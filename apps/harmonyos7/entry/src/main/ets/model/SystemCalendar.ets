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
import { Schedule } from './Schedule';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// GNX 专属账户标识（复用判定以 name + type 为准；displayName 为用户可见名称）
export const GNX_CALENDAR_ACCOUNT_NAME: string = 'gravity-nexus';
export const GNX_CALENDAR_DISPLAY_NAME: string = 'Gravity Nexus';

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

// 'YYYY-MM-DD' + 'HH:mm' → 13 位时间戳（本地时区）
export function scheduleStartMillis(s: Schedule): number {
  const parts: string[] = s.date.split('-');
  const y: number = Number(parts[0]);
  const mo: number = Number(parts[1]) - 1;
  const d: number = Number(parts[2]);
  if (s.isAllDay) {
    return new Date(y, mo, d, 0, 0, 0).getTime();
  }
  const st: string[] = s.startTime.split(':');
  return new Date(y, mo, d, Number(st[0]), Number(st[1]), 0).getTime();
}

export function scheduleEndMillis(s: Schedule): number {
  const parts: string[] = s.date.split('-');
  const y: number = Number(parts[0]);
  const mo: number = Number(parts[1]) - 1;
  const d: number = Number(parts[2]);
  if (s.isAllDay) {
    return new Date(y, mo, d, 23, 59, 59).getTime();
  }
  const et: string[] = s.endTime.split(':');
  return new Date(y, mo, d, Number(et[0]), Number(et[1]), 0).getTime();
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

  private buildEvent(s: Schedule): calendarManager.Event {
    const event: calendarManager.Event = {
      type: calendarManager.EventType.NORMAL,
      title: s.name,
      description: s.desc,
      startTime: scheduleStartMillis(s),
      endTime: scheduleEndMillis(s),
      isAllDay: s.isAllDay,
      // 专属标识：便于人工核对来源，不作为去重依据（去重靠映射表）
      identifier: 'gnx:' + s.id
    };
    return event;
  }

  async addEvent(s: Schedule): Promise<number> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return -1;
    }
    try {
      const id: number = await this.calendar!.addEvent(this.buildEvent(s));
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
    try {
      const event: calendarManager.Event = this.buildEvent(s);
      event.id = eventId;
      await this.calendar!.updateEvent(event);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'updateEvent failed (treat as externally deleted): %{public}s', e.message);
      return false;
    }
  }

  async deleteEvent(eventId: number): Promise<boolean> {
    if (this.calendar === null && !(await this.ensureCalendar())) {
      return false;
    }
    try {
      await this.calendar!.deleteEvent(eventId);
      return true;
    } catch (err) {
      // 已不存在（外部删除）也视为成功：后续映射由调用方清理
      return true;
    }
  }
}
