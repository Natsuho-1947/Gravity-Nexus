/**
 * PR #18（Phase 3 · O-003 Slice 1）：GNX → 系统日历单向同步状态机测试。
 * 全部通过 MockCalendarBridge 隔离系统能力（无权限弹窗、可在 ohosTest 稳定运行），
 * 覆盖：幂等新增/更新、取消删除解绑、外部删除重建、提案不同步、未授权静默降级、
 * GNX 已删日程清理系统事件。
 */

import { describe, it, expect } from '@ohos/hypium';
import { Schedule, ScheduleStore } from '../../../main/ets/model/Schedule';
import { CalendarSync, CalendarLinkStore, CalendarLink, CalendarSyncReport, CALENDAR_MAP_KEY } from '../../../main/ets/model/CalendarSync';
import { CalendarBridge, scheduleStartMillis, scheduleEndMillis } from '../../../main/ets/model/SystemCalendar';
import { CalendarSyncNotify } from '../../../main/ets/model/CalendarSyncNotify';

// 内存版系统日历：记录调用次数与事件内容，模拟外部删除
class MockCalendarBridge implements CalendarBridge {
  authorized: boolean = true;
  available: boolean = true;
  events: Map<number, Schedule> = new Map<number, Schedule>();
  removedExternally: number[] = [];
  nextId: number = 100;
  addCalls: number = 0;
  updateCalls: number = 0;
  deleteCalls: number = 0;

  async isAuthorized(): Promise<boolean> {
    return this.authorized;
  }

  async requestAuthorization(): Promise<boolean> {
    return this.authorized;
  }

  async ensureCalendar(): Promise<boolean> {
    return this.available;
  }

  async addEvent(s: Schedule): Promise<number> {
    this.addCalls++;
    const id: number = this.nextId++;
    this.events.set(id, s);
    return id;
  }

  async updateEvent(eventId: number, s: Schedule): Promise<boolean> {
    this.updateCalls++;
    if (this.removedExternally.indexOf(eventId) >= 0) {
      return false; // 模拟系统日历中被外部删除
    }
    if (!this.events.has(eventId)) {
      return false;
    }
    this.events.set(eventId, s);
    return true;
  }

  async deleteEvent(eventId: number): Promise<boolean> {
    this.deleteCalls++;
    this.events.delete(eventId);
    return true;
  }

  // null 模拟"无法确认"（临时异常），调用方不得据此重建
  failExistenceCheck: boolean = false;

  async existingEventIds(ids: number[]): Promise<number[] | null> {
    if (this.failExistenceCheck) {
      return null;
    }
    const out: number[] = [];
    for (const id of ids) {
      if (this.events.has(id) && this.removedExternally.indexOf(id) < 0) {
        out.push(id);
      }
    }
    return out;
  }
}

function futureDate(): string {
  return '2030-06-01';
}

function resetCalendarState(): void {
  AppStorage.setOrCreate<string>('gnx_schedules', '[]');
  AppStorage.setOrCreate<string>(CALENDAR_MAP_KEY, '[]');
  CalendarSyncNotify.impl = null;
}

function makeSchedule(id: string, name: string): Schedule {
  const s: Schedule = new Schedule(id, name, '', '#007AFF', futureDate(), true);
  s.revision = 1;
  return s;
}

export default function calendarSyncTest() {
  describe('GnxCalendarOneWaySyncTest', () => {
    it('addsOnceAndIsIdempotent', 0, async () => {
      // 首次同步建事件；同版本重复同步不重复创建
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const list: Schedule[] = [makeSchedule('s-cal-1', '晨会'), makeSchedule('s-cal-2', '复盘')];
      const first: CalendarSyncReport = await CalendarSync.syncAll(list, bridge);
      expect(first.added).assertEqual(2);
      expect(bridge.addCalls).assertEqual(2);
      expect(CalendarLinkStore.load().length).assertEqual(2);
      const second: CalendarSyncReport = await CalendarSync.syncAll(list, bridge);
      expect(second.added).assertEqual(0);
      expect(second.skipped).assertEqual(2);
      expect(bridge.addCalls).assertEqual(2);
    });

    it('updatesOnRevisionChange', 0, async () => {
      // GNX 侧改期/改名（revision+1）→ 更新同一条系统事件
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-3', '晨会');
      await CalendarSync.syncAll([s], bridge);
      s.name = '晨会（改）';
      s.revision = 2;
      const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
      expect(report.updated).assertEqual(1);
      expect(bridge.updateCalls).assertEqual(1);
      expect(bridge.addCalls).assertEqual(1); // 未新建事件
    });

    it('cancelRemovesEventAndUnlinks', 0, async () => {
      // status='cancelled' → 删除系统事件并解绑映射
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-4', '待取消');
      await CalendarSync.syncAll([s], bridge);
      expect(CalendarLinkStore.load().length).assertEqual(1);
      s.status = 'cancelled';
      s.revision = 2;
      const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
      expect(report.removed).assertEqual(1);
      expect(bridge.deleteCalls).assertEqual(1);
      expect(CalendarLinkStore.load().length).assertEqual(0);
    });

    it('recreatesWhenSystemEventDeletedExternally', 0, async () => {
      // 用户在系统日历里删掉事件 → update 失败 → 重建事件并改绑，GNX 数据不变
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-5', '外部删除');
      await CalendarSync.syncAll([s], bridge);
      const link: CalendarLink | null = CalendarLinkStore.linkFor('s-cal-5');
      expect(link !== null).assertTrue();
      if (link !== null) {
        bridge.removedExternally.push(link.eventId);
        const before: number = link.eventId;
        s.revision = 2;
        const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
        expect(report.recreated).assertEqual(1);
        const after: CalendarLink | null = CalendarLinkStore.linkFor('s-cal-5');
        expect(after !== null && after.eventId !== before).assertTrue();
      }
      expect(ScheduleStore.scheduleById('s-cal-5') === null).assertTrue(); // 同步不写 GNX 库
    });

    it('neverSyncsProposedProposals', 0, async () => {
      // 未批准的 Agent 提案（status='proposed'）绝不下发系统日历
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const p: Schedule = makeSchedule('s-cal-6', '提案日程');
      p.status = 'proposed';
      const report: CalendarSyncReport = await CalendarSync.syncAll([p], bridge);
      expect(report.added).assertEqual(0);
      expect(bridge.addCalls).assertEqual(0);
      expect(CalendarLinkStore.load().length).assertEqual(0);
    });

    it('degradesSilentlyWhenUnauthorized', 0, async () => {
      // 权限被拒 → 整轮跳过，不抛错、不改 GNX 数据、不写映射
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      bridge.authorized = false;
      const s: Schedule = makeSchedule('s-cal-7', '无权限');
      const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
      expect(report.skippedReason).assertEqual('unauthorized');
      expect(bridge.addCalls).assertEqual(0);
      expect(CalendarLinkStore.load().length).assertEqual(0);
    });

    it('removesEventWhenGnXScheduleDeleted', 0, async () => {
      // GNX 删除日程后该 id 不在列表中 → 清理系统事件与映射
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-8', '将被删');
      await CalendarSync.syncAll([s], bridge);
      const report: CalendarSyncReport = await CalendarSync.syncAll([], bridge);
      expect(report.removed).assertEqual(1);
      expect(bridge.deleteCalls).assertEqual(1);
      expect(CalendarLinkStore.load().length).assertEqual(0);
    });

    it('recreatesExternallyDeletedEventWithoutRevisionChange', 0, async () => {
      // PR #18 复审 P1：同 revision（GNX 未改）下外部删除系统事件 → 自动重建，不靠改版本
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-10', '外部删除同版本');
      await CalendarSync.syncAll([s], bridge);
      const link: CalendarLink | null = CalendarLinkStore.linkFor('s-cal-10');
      expect(link !== null).assertTrue();
      if (link !== null) {
        bridge.events.delete(link.eventId); // 模拟用户在系统日历中删除（revision 不变）
        const before: number = link.eventId;
        const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
        expect(report.recreated).assertEqual(1);
        const after: CalendarLink | null = CalendarLinkStore.linkFor('s-cal-10');
        expect(after !== null && after.eventId !== before).assertTrue();
        expect(bridge.addCalls).assertEqual(2);
      }
      expect(s.revision).assertEqual(1); // GNX 版本未变
    });

    it('doesNotRecreateWhenExistenceCheckFails', 0, async () => {
      // 存在性校验异常（无法确认）→ 本轮不重建，避免重复事件
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-11', '校验失败');
      await CalendarSync.syncAll([s], bridge);
      bridge.failExistenceCheck = true;
      bridge.events.clear(); // 系统里已无事件，但无法确认
      const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
      expect(report.recreated).assertEqual(0);
      expect(bridge.addCalls).assertEqual(1);
    });

    it('fallsBackSafelyForInvalidTimes', 0, () => {
      // PR #18 复审 P2：残缺时间串 / 非法日期不得产出 NaN
      const bad: Schedule = new Schedule('s-cal-12', '残缺时间', '', '#007AFF', '2030-06-01', false);
      bad.startTime = '';
      bad.endTime = 'xx:yy';
      const start: number = scheduleStartMillis(bad);
      const end: number = scheduleEndMillis(bad);
      expect(Number.isFinite(start)).assertTrue();
      expect(Number.isFinite(end)).assertTrue();
      expect(start > 0).assertTrue();
      expect(end > start).assertTrue();
      const badDate: Schedule = new Schedule('s-cal-13', '非法日期', '', '#007AFF', '2030-02-31', true);
      expect(scheduleStartMillis(badDate)).assertEqual(-1);
      expect(scheduleEndMillis(badDate)).assertEqual(-1);
    });

    it('marksPendingResyncWhenBusy', 0, async () => {
      // 并发触发：进行中再次调用不阻塞、标记补跑（返回 busy）
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const s: Schedule = makeSchedule('s-cal-14', '并发');
      // 补跑轮次会从 ScheduleStore 取最新数据，先落库保证测试语义与生产一致
      ScheduleStore.save([s]);
      const first: Promise<CalendarSyncReport> = CalendarSync.syncAll(ScheduleStore.load(), bridge);
      const second: CalendarSyncReport = await CalendarSync.syncAll(ScheduleStore.load(), bridge);
      expect(second.skippedReason).assertEqual('busy');
      await first;
      const link: CalendarLink | null = CalendarLinkStore.linkFor('s-cal-14');
      expect(link !== null).assertTrue();
    });

    it('passesLocationToCalendarEventAndToleratesEmpty', 0, async () => {
      // PR #19：地点随事件下发；空地点不报错
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      const withLoc: Schedule = makeSchedule('s-loc-1', '带地点');
      withLoc.location = '望京 SOHO';
      const noLoc: Schedule = makeSchedule('s-loc-2', '无地点');
      noLoc.location = '';
      const report: CalendarSyncReport = await CalendarSync.syncAll([withLoc, noLoc], bridge);
      expect(report.added).assertEqual(2);
      const link: CalendarLink | null = CalendarLinkStore.linkFor('s-loc-1');
      expect(link !== null).assertTrue();
      if (link !== null) {
        const stored: Schedule | undefined = bridge.events.get(link.eventId);
        expect(stored !== undefined && stored.location === '望京 SOHO').assertTrue();
      }
      const link2: CalendarLink | null = CalendarLinkStore.linkFor('s-loc-2');
      expect(link2 !== null).assertTrue();
      if (link2 !== null) {
        const stored2: Schedule | undefined = bridge.events.get(link2.eventId);
        expect(stored2 !== undefined && stored2.location === '').assertTrue();
      }
    });

    it('skipsAllWhenCalendarUnavailable', 0, async () => {
      // 系统能力不可用（如设备不支持/账户创建失败）→ 跳过，不崩溃
      resetCalendarState();
      const bridge: MockCalendarBridge = new MockCalendarBridge();
      bridge.available = false;
      const s: Schedule = makeSchedule('s-cal-9', '不可用');
      const report: CalendarSyncReport = await CalendarSync.syncAll([s], bridge);
      expect(report.skippedReason).assertEqual('unavailable');
      expect(bridge.addCalls).assertEqual(0);
    });
  });
}
