/**
 * PR #18：日程写路径 → 系统日历单向同步的解耦触发器。
 * ScheduleStore 写完落盘后调用 CalendarSyncNotify.scheduleChanged()；
 * 具体实现由 EntryAbility 在启动时注册（避免 Schedule ↔ CalendarSync 循环依赖，
 * 也让 ohosTest 可在无系统能力时置空）。
 */
export class CalendarSyncNotify {
  static impl: (() => void) | null = null;

  static scheduleChanged(): void {
    if (CalendarSyncNotify.impl !== null) {
      CalendarSyncNotify.impl();
    }
  }
}
