import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { RainbowColorButton } from '../components/RainbowColorButton';
import { DashedHatchBackdrop } from '../components/DashedHatchBackdrop';
import { LinkedSpineFrame } from '../components/LinkedResourceSpine';
import { Project, ProjectStore, parseDate, formatDate, formatShort, PRESET_COLORS, projectStatusOf, isProjectPaused, isProjectArchived } from '../model/Project';
import { Contact, ContactStore } from '../model/Contact';
import { Schedule, ScheduleStore, ScheduleProposalStore, PersonRef, validateTimes, isValidDateString, addDaysToDateString, scheduleCountdownLabel, isScheduleSuppressedByProject, daysUntilDate, scheduleLinkedCount } from '../model/Schedule';
import { CalendarSync, CalendarSyncReport, CalendarConflict, CalendarConflictStore } from '../model/CalendarSync';
import { MapLauncher, MapLaunchResult } from '../model/MapLauncher';
import { ConflictItem, SyncStore, entityResolved } from '../model/Sync';
import { RemoteTaskRecord } from '../net/AgentClient';
import { resolveScheduleConflictKeepLocal, resolveScheduleConflictTakeRemote } from '../model/UnifiedTasks';
import { DEFAULT_TEXT_LIGHT, DEFAULT_THEME_ID, KEY_TEXT_LIGHT, KEY_THEME_ID, ThemeStore } from '../model/ThemeStore';

/**
 * Issue #7（Schedule v8 阶段三）：独立日程页——数据源切换为 ScheduleStore（gnx_schedules），
 * 与项目（ProjectStore）生命周期完全解耦。布局/视觉/交互继承 PR #8 已验收的
 * ProjectsPage（玻璃卡、四分组、批量选择、折叠分组、二次确认删除）。
 *
 * v8 §5：participants（attendees）与 cc（抄送）均为 PersonRef{contactId, displayName}[]，
 * 两组独立多选互不联动；contactId 指向 ContactStore 联系人（改名/删除后靠 displayName
 * 快照显示）；临时外部联系人（contactId=''）仅参与者支持，抄送仅可选联系人。
 *
 * v8 §6：全天日程隐藏起止时间；定时日程 startTime < endTime（不跨午夜），
 * 表单提交前经 validateTimes 校验，卡片内时间选择器保持该不变式。
 */

class ScheduleGroup {
  project: Project;
  items: Schedule[];
  doneCount: number;
  totalCount: number;

  constructor(project: Project, items: Schedule[], doneCount: number, totalCount: number) {
    this.project = project;
    this.items = items;
    this.doneCount = doneCount;
    this.totalCount = totalCount;
  }
}

@Component
export struct SchedulePage {
  onOpenLinkedResources: (id: string, openPicker: boolean) => void = () => {};
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @State schedules: Schedule[] = [];
  @State contacts: Contact[] = [];
  @State projects: Project[] = [];
  @State showForm: boolean = false;
  // PR #16：Agent 日程提案区（待审批）
  @State proposals: Schedule[] = [];
  @State proposalEditId: string = '';
  @State proposalDraftName: string = '';
  @State proposalDraftDesc: string = '';
  @State proposalDraftDate: string = '';
  @State proposalDraftLocation: string = ''; // PR #19：提案草稿地点
  @State mapMsg: string = ''; // PR #19：地图跳转降级提示
  // PR #20：系统日历双向同步冲突（双方变更/系统形态不支持）
  @StorageLink('gnx_calendar_conflicts') conflictsCalJson: string = '';
  @State calConflictOpen: boolean = false;
  @State calConflictMsg: string = '';
  // 新建表单（v8 §3 完整字段）
  @State newName: string = '';
  @State newDesc: string = '';
  @State newLocation: string = ''; // PR #19：新建表单地点
  @State newColor: string = '#B8860B';
  @State newDate: string = '';
  @State newIsAllDay: boolean = true;
  @State newStartTime: string = '09:00';
  @State newEndTime: string = '10:00';
  @State newProjectId: string = '';
  @State newAttendees: PersonRef[] = [];
  @State newCc: PersonRef[] = [];
  @State formProjectOpen: boolean = false;
  @State formAttendeeOpen: boolean = false;
  @State formCcOpen: boolean = false;
  @State formExtAttendee: string = '';
  @State formError: string = '';
  // 列表交互
  @State expandedId: string = '';
  @State attendeePickerId: string = '';
  @State ccPickerId: string = '';
  @State projectPickerId: string = '';
  @State extAttendeeInput: string = '';
  @State selecting: boolean = false;
  @State selectedIds: string[] = [];
  @State showOverdue: boolean = false;
  @State showDone: boolean = false;
  @State showCancelled: boolean = false;
  @State sectionDetailId: string = ''; // 分组条目（超时/已完成/已取消）点开的只读详情行
  @State conflictPanelOpen: boolean = false;
  @StorageLink('gnx_conflicts') conflictsJson: string = '';
  // PR #16 审查 P2-3：数据变更 tick——下行导入/他页写入/提案变化后刷新三份列表
  // （只重载数据，不触发 drainOutbox，避免 tick 与投递互相触发）
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;
  @State proposalError: string = '';
  // PR #18：系统日历单向同步的状态提示（权限结果/同步统计）
  @State calendarMsg: string = '';

  aboutToAppear(): void {
    ContactStore.ensureSeeded();
    ProjectStore.ensureSeeded();
    this.contacts = ContactStore.load();
    this.refresh();
    CalendarSync.ensureAutoSync(this.schedules);
  }

  private onDataTick(): void {
    this.schedules = ScheduleStore.load();
    this.proposals = ScheduleProposalStore.load();
    this.projects = ProjectStore.load();
  }

  private refresh(): void {
    this.schedules = ScheduleStore.load();
    this.proposals = ScheduleProposalStore.load();
    this.projects = ProjectStore.load();
    // 日程 Outbox 补投递复用 Project 的统一投递管线（drainOutbox 对
    // project/schedule 两类条目一视同仁；完整 SyncCoordinator 归阶段二）
    ProjectStore.drainOutbox();
  }

  // ---------- 分组：进行中 / 超时 / 已完成 / 已取消 ----------

  // v8 / PR 1：日程超时 = 计划中、日期早于今天，且未挂靠于已暂停/已归档项目
  private isOverdue(s: Schedule): boolean {
    if (s.status !== 'planned' || s.date === '' || s.date >= formatDate(new Date())) {
      return false;
    }
    return !isScheduleSuppressedByProject(s, this.projects);
  }

  private linkedProject(s: Schedule): Project | null {
    if (s.projectId === '') {
      return null;
    }
    for (const p of this.projects) {
      if (p.id === s.projectId) {
        return p;
      }
    }
    return null;
  }

  private isPausedByProject(s: Schedule): boolean {
    const p: Project | null = this.linkedProject(s);
    return p !== null && isProjectPaused(p);
  }

  private countdownBadgeOf(s: Schedule): string {
    return scheduleCountdownLabel(s, isScheduleSuppressedByProject(s, this.projects));
  }

  private countdownColorOf(s: Schedule): ResourceColor {
    if (s.date === '') {
      return ThemeStore.textTertiary(this.textLight);
    }
    const d: number = daysUntilDate(s.date);
    if (d < 0) {
      return $r('app.color.gnx_error');
    }
    if (d === 0) {
      return $r('app.color.gnx_success');
    }
    return ThemeStore.accent(this.themeId);
  }

  private scheduleKey(s: Schedule): string {
    return s.id + '-' + s.color + '-' + s.date + '-' + s.isAllDay + '-' + s.startTime + '-' +
      s.endTime + '-' + s.status + '-' + s.projectId + '-' + String(this.isPausedByProject(s)) + '-' +
      s.linkedNoteIds.join(',') + '|' + s.linkedFilePaths.join(',') + '-' +
      this.personsKey(s.attendees) + '-' + this.personsKey(s.cc) + '-' + s.hidden + '-' +
      (this.expandedId === s.id) + '-' + (this.attendeePickerId === s.id) + '-' +
      (this.ccPickerId === s.id) + '-' + (this.projectPickerId === s.id) + '-' +
      (this.conflictForEntity(s.id) !== null) + '-' + (this.selectedIds.indexOf(s.id) >= 0);
  }

  private projectSchedulesCount(projectId: string): number[] {
    let done: number = 0;
    let total: number = 0;
    for (const s of this.schedules) {
      if (s.projectId === projectId && s.status !== 'cancelled') {
        total++;
        if (s.status === 'done') {
          done++;
        }
      }
    }
    return [done, total];
  }

  private groupedActiveSchedules(): ScheduleGroup[] {
    const active: Schedule[] = this.activeSchedules();
    const groups: ScheduleGroup[] = [];
    const seen: Set<string> = new Set<string>();
    for (const s of active) {
      const p: Project | null = this.linkedProject(s);
      if (p === null || isProjectArchived(p) || seen.has(p.id)) {
        continue;
      }
      seen.add(p.id);
      const bucket: Schedule[] = active.filter((item: Schedule) => item.projectId === p.id);
      const counts: number[] = this.projectSchedulesCount(p.id);
      groups.push(new ScheduleGroup(p, bucket, counts[0], counts[1]));
    }
    return groups;
  }

  private unlinkedActiveSchedules(): Schedule[] {
    return this.activeSchedules().filter((s: Schedule) => {
      const p: Project | null = this.linkedProject(s);
      return p === null || isProjectArchived(p);
    });
  }

  private postponeSchedule(s: Schedule, days: number): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      t.date = addDaysToDateString(t.date, days);
    });
  }

  private overdueDays(s: Schedule): number {
    const diff: number = parseDate(formatDate(new Date())).getTime() - parseDate(s.date).getTime();
    return Math.floor(diff / 86400000);
  }

  private sortedByDate(list: Schedule[]): Schedule[] {
    const arr: Schedule[] = list.slice();
    arr.sort((a: Schedule, b: Schedule): number => {
      if (a.date !== b.date) {
        return a.date < b.date ? -1 : 1;
      }
      const at: string = a.isAllDay ? '' : a.startTime;
      const bt: string = b.isAllDay ? '' : b.startTime;
      if (at !== bt) {
        return at < bt ? -1 : 1;
      }
      return 0;
    });
    return arr;
  }

  private activeSchedules(): Schedule[] {
    return this.sortedByDate(this.schedules.filter((s: Schedule) => s.status === 'planned' && !this.isOverdue(s)));
  }

  private overdueSchedules(): Schedule[] {
    return this.sortedByDate(this.schedules.filter((s: Schedule) => this.isOverdue(s)));
  }

  private doneSchedules(): Schedule[] {
    return this.sortedByDate(this.schedules.filter((s: Schedule) => s.status === 'done'));
  }

  private cancelledSchedules(): Schedule[] {
    return this.sortedByDate(this.schedules.filter((s: Schedule) => s.status === 'cancelled'));
  }

  // ---------- 展示辅助 ----------

  private timeLabel(s: Schedule): string {
    return s.isAllDay ? '全天' : s.startTime + '–' + s.endTime;
  }

  private dateLine(s: Schedule): string {
    const datePart: string = s.date === '' ? '未设置日期' : formatShort(s.date);
    return datePart + ' · ' + this.timeLabel(s);
  }

  private personsLabel(refs: PersonRef[]): string {
    const names: string[] = [];
    for (const r of refs) {
      names.push(r.displayName);
    }
    return names.join('、');
  }

  private personsKey(refs: PersonRef[]): string {
    const parts: string[] = [];
    for (const r of refs) {
      parts.push(r.contactId + '|' + r.displayName);
    }
    return parts.join(';');
  }

  private personsSummary(s: Schedule): string {
    const parts: string[] = [];
    if (s.attendees.length > 0) {
      parts.push('参与：' + this.personsLabel(s.attendees));
    }
    if (s.cc.length > 0) {
      parts.push('抄送：' + this.personsLabel(s.cc));
    }
    return parts.join(' · ');
  }

  // 关联项目：只存 projectId；指向已删项目时显示占位（v8 §5 生命周期独立）
  private projectLabel(s: Schedule): string {
    if (s.projectId === '') {
      return '';
    }
    for (const p of this.projects) {
      if (p.id === s.projectId) {
        return p.name;
      }
    }
    return '已移除的项目';
  }

  private hasContactRef(refs: PersonRef[], contactId: string): boolean {
    for (const r of refs) {
      if (r.contactId === contactId) {
        return true;
      }
    }
    return false;
  }

  // ---------- 冲突（读联动状态，仅日程实体） ----------

  private conflictList(): ConflictItem[] {
    if (this.conflictsJson === '') {
      return [];
    }
    const parsed: ConflictItem[] = JSON.parse(this.conflictsJson);
    const out: ConflictItem[] = [];
    for (const c of parsed) {
      if (entityResolved(c.entityType) === 'schedule') {
        out.push(c);
      }
    }
    return out;
  }

  private conflictForEntity(id: string): ConflictItem | null {
    for (const c of this.conflictList()) {
      if (c.entityId === id) {
        return c;
      }
    }
    return null;
  }

  // 冲突涉及的本地当前记录（可能已被用户继续编辑，展示以当前为准）
  private currentLocal(entityId: string): Schedule | null {
    for (const s of this.schedules) {
      if (s.id === entityId) {
        return s;
      }
    }
    return null;
  }

  private conflictTitle(c: ConflictItem): string {
    const local: Schedule | null = this.currentLocal(c.entityId);
    if (local !== null) {
      return local.name;
    }
    if (c.localJson !== '') {
      const snap: Schedule = JSON.parse(c.localJson) as Schedule;
      return snap.name;
    }
    if (c.remoteJson !== '') {
      const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
      return r.name;
    }
    return c.entityId;
  }

  private conflictKindLabel(c: ConflictItem): string {
    if (c.remoteJson === '') {
      return '本地与远端版本不一致';
    }
    const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
    if (r.deleted) {
      return '远端已删除，本地仍有记录';
    }
    if (entityResolved(r.entityType) !== 'schedule') {
      return '远端同 ID 记录类型异常（非日程）';
    }
    return '本地与远端版本不一致';
  }

  // 四选一：保留本地（rebase 重放；迁移 mismatch 时副本重定居新 ID）
  private resolveKeep(c: ConflictItem): void {
    resolveScheduleConflictKeepLocal(c.entityId);
    this.refresh();
    if (this.conflictList().length === 0) {
      this.conflictPanelOpen = false;
    }
  }

  // 四选一：采用远端（覆盖/删除本地，远端即权威）
  private resolveTake(c: ConflictItem): void {
    resolveScheduleConflictTakeRemote(c.entityId);
    this.refresh();
    if (this.conflictList().length === 0) {
      this.conflictPanelOpen = false;
    }
  }

  // 四选一：手动合并——展开本地卡片直接编辑，保存时走 updateOne 冲突感知 rebase（保留本地语义）
  private resolveMerge(c: ConflictItem): void {
    this.conflictPanelOpen = false;
    this.expandedId = c.entityId;
  }

  // 四选一：稍后处理
  private resolveLater(): void {
    this.conflictPanelOpen = false;
  }

  // ---------- 写路径（ScheduleStore 统一入口：版本自增、Outbox、审计） ----------

  private mutateSchedule(id: string, mutate: (s: Schedule) => void): void {
    ScheduleStore.updateOne(id, 'user', mutate);
    this.refresh();
  }

  private removeSchedule(id: string): void {
    if (this.expandedId === id) {
      this.expandedId = '';
    }
    ScheduleStore.deleteOne(id, 'user');
    this.refresh();
  }

  private confirmRemove(s: Schedule): void {
    this.getUIContext().showAlertDialog({
      title: '删除日程',
      message: '确定删除「' + s.name + '」吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: ThemeStore.accent(this.themeId),
        action: () => {
          this.removeSchedule(s.id);
        }
      }
    });
  }

  // ---------- 状态流转（独立生命周期：不触碰 Project） ----------

  private markDone(id: string): void {
    ScheduleStore.updateOne(id, 'user', (t: Schedule) => {
      if (t.status === 'planned') {
        t.status = 'done';
        t.completedAt = new Date().toISOString();
      }
    });
  }

  private cancelSchedule(id: string): void {
    this.mutateSchedule(id, (t: Schedule) => {
      if (t.status === 'planned') {
        t.status = 'cancelled';
      }
    });
  }

  private restoreStatus(id: string): void {
    this.mutateSchedule(id, (t: Schedule) => {
      if (t.status !== 'planned') {
        t.status = 'planned';
        t.completedAt = '';
      }
    });
  }

  private setHidden(id: string, hidden: boolean): void {
    this.mutateSchedule(id, (t: Schedule) => {
      t.hidden = hidden;
    });
  }

  // ---------- 分组条目只读详情（超时/已完成/已取消：点击展开完整字段，不可修改，须先恢复） ----------

  // ISO 时间 → 本地可读 'YYYY-MM-DD HH:mm'
  private formatIso(iso: string): string {
    if (iso === '') {
      return '';
    }
    const d: Date = new Date(iso);
    const mo: number = d.getMonth() + 1;
    const day: number = d.getDate();
    const hh: number = d.getHours();
    const mi: number = d.getMinutes();
    return d.getFullYear() + '-' + (mo < 10 ? '0' + mo : '' + mo) + '-' + (day < 10 ? '0' + day : '' + day) +
      ' ' + (hh < 10 ? '0' + hh : '' + hh) + ':' + (mi < 10 ? '0' + mi : '' + mi);
  }

  private statusLabelOf(s: Schedule): string {
    if (s.status === 'done') {
      return '已完成';
    }
    if (s.status === 'cancelled') {
      return '已取消';
    }
    return this.isOverdue(s) ? '已超时' : '进行中';
  }

  private flagsLabel(s: Schedule): string {
    const parts: string[] = [];
    if (s.hidden) {
      parts.push('已隐藏');
    }
    if (s.byAgent) {
      parts.push('Agent 创建');
    }
    return parts.join('、');
  }

  // 超时条目恢复：日期顺延至今日（分组按日期派生，不改日期则恢复后仍落回超时组，无法编辑）
  private confirmRestoreOverdue(s: Schedule): void {
    const today: string = formatDate(new Date());
    this.getUIContext().showAlertDialog({
      title: '恢复日程',
      message: '将「' + s.name + '」的日期从 ' + s.date + ' 顺延至今天（' + today +
        '），恢复到主列表后即可编辑。是否继续？',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '恢复',
        fontColor: ThemeStore.accent(this.themeId),
        action: () => {
          this.restoreOverdue(s.id);
        }
      }
    });
  }

  private restoreOverdue(id: string): void {
    const today: string = formatDate(new Date());
    this.mutateSchedule(id, (t: Schedule) => {
      t.date = today;
    });
    this.sectionDetailId = '';
  }

  // ---------- 日期 / 全天 / 时间（v8 §6 不变式：start < end，不跨午夜） ----------

  private pickScheduleDate(s: Schedule): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: s.date === '' ? new Date() : parseDate(s.date),
      onDateAccept: (value: Date) => {
        this.mutateSchedule(s.id, (t: Schedule) => {
          t.date = formatDate(value);
        });
      }
    });
  }

  // 全天/定时切换：全天清空起止时间；切回定时补默认时间保持可保存状态
  private toggleAllDay(s: Schedule, on: boolean): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      t.isAllDay = on;
      if (on) {
        t.startTime = '';
        t.endTime = '';
      } else if (t.startTime === '' || t.endTime === '') {
        t.startTime = '09:00';
        t.endTime = '10:00';
      }
    });
  }

  private fmtTime(hour: number, minute: number): string {
    const h: string = hour < 10 ? '0' + hour : '' + hour;
    const m: string = minute < 10 ? '0' + minute : '' + minute;
    return h + ':' + m;
  }

  private hhmmToDate(t: string, fallbackHour: number, fallbackMinute: number): Date {
    if (t.length === 5) {
      return new Date(2026, 0, 1, Number(t.substring(0, 2)), Number(t.substring(3, 5)));
    }
    return new Date(2026, 0, 1, fallbackHour, fallbackMinute);
  }

  // t + 60 分钟，封顶 23:59（保证同日内可构造合法结束时间）
  private addOneHourClamped(t: string): string {
    const total: number = Math.min(Number(t.substring(0, 2)) * 60 + Number(t.substring(3, 5)) + 60, 23 * 60 + 59);
    return this.fmtTime(Math.floor(total / 60), total % 60);
  }

  // t - 60 分钟，下限 00:00
  private minusOneHourClamped(t: string): string {
    const total: number = Math.max(Number(t.substring(0, 2)) * 60 + Number(t.substring(3, 5)) - 60, 0);
    return this.fmtTime(Math.floor(total / 60), total % 60);
  }

  private pickStartTime(s: Schedule): void {
    this.getUIContext().showTimePickerDialog({
      selected: this.hhmmToDate(s.startTime, 9, 0),
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const t: string = this.fmtTime(value.hour, value.minute);
        if (t >= '23:59') {
          return; // 同日内无法构造更晚的结束时间
        }
        this.mutateSchedule(s.id, (x: Schedule) => {
          x.startTime = t;
          if (x.endTime === '' || x.endTime <= t) {
            x.endTime = this.addOneHourClamped(t);
          }
        });
      }
    });
  }

  private pickEndTime(s: Schedule): void {
    this.getUIContext().showTimePickerDialog({
      selected: this.hhmmToDate(s.endTime, 10, 0),
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const t: string = this.fmtTime(value.hour, value.minute);
        if (t <= '00:00') {
          return;
        }
        this.mutateSchedule(s.id, (x: Schedule) => {
          x.endTime = t;
          if (x.startTime === '' || x.startTime >= t) {
            x.startTime = this.minusOneHourClamped(t);
          }
        });
      }
    });
  }

  // ---------- 参与者 / 抄送（v8 §5：两组独立 PersonRef 多选 + 临时外部联系人） ----------

  private openAttendeePicker(s: Schedule): void {
    const open: boolean = this.attendeePickerId !== s.id;
    this.attendeePickerId = open ? s.id : '';
    this.ccPickerId = '';
    this.projectPickerId = '';
    this.extAttendeeInput = '';
  }

  private openCcPicker(s: Schedule): void {
    const open: boolean = this.ccPickerId !== s.id;
    this.ccPickerId = open ? s.id : '';
    this.attendeePickerId = '';
    this.projectPickerId = '';
    this.extAttendeeInput = '';
  }

  private openProjectPicker(s: Schedule): void {
    const open: boolean = this.projectPickerId !== s.id;
    this.projectPickerId = open ? s.id : '';
    this.attendeePickerId = '';
    this.ccPickerId = '';
    this.extAttendeeInput = '';
  }

  private toggleAttendee(s: Schedule, c: Contact): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      const rest: PersonRef[] = [];
      let found: boolean = false;
      for (const r of t.attendees) {
        if (r.contactId === c.id) {
          found = true;
        } else {
          rest.push(r);
        }
      }
      if (!found) {
        rest.push(new PersonRef(c.id, c.name));
      }
      t.attendees = rest;
    });
  }

  private toggleCc(s: Schedule, c: Contact): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      const rest: PersonRef[] = [];
      let found: boolean = false;
      for (const r of t.cc) {
        if (r.contactId === c.id) {
          found = true;
        } else {
          rest.push(r);
        }
      }
      if (!found) {
        rest.push(new PersonRef(c.id, c.name));
      }
      t.cc = rest;
    });
  }

  private addExternalAttendee(s: Schedule): void {
    const n: string = this.extAttendeeInput.trim();
    if (n === '') {
      return;
    }
    this.mutateSchedule(s.id, (t: Schedule) => {
      let dup: boolean = false;
      for (const r of t.attendees) {
        if (r.contactId === '' && r.displayName === n) {
          dup = true;
        }
      }
      if (!dup) {
        t.attendees.push(new PersonRef('', n));
      }
    });
    this.extAttendeeInput = '';
  }

  private removeAttendeeAt(s: Schedule, index: number): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      if (index >= 0 && index < t.attendees.length) {
        t.attendees.splice(index, 1);
      }
    });
  }

  // ---------- 关联项目（单选，可清除） ----------

  private toggleProjectLink(s: Schedule, projectId: string): void {
    this.mutateSchedule(s.id, (t: Schedule) => {
      if (t.projectId === projectId) {
        t.projectId = '';
      } else {
        t.projectId = projectId;
      }
    });
  }

  // ---------- 批量操作 ----------

  private isSelected(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private toggleSelect(id: string): void {
    const idx: number = this.selectedIds.indexOf(id);
    if (idx >= 0) {
      this.selectedIds.splice(idx, 1);
    } else {
      this.selectedIds.push(id);
      this.selecting = true;
    }
    if (this.selectedIds.length === 0) {
      this.selecting = false;
    }
  }

  private selectAllActive(): void {
    const ids: string[] = [];
    for (const s of this.activeSchedules()) {
      ids.push(s.id);
    }
    this.selectedIds = ids;
    this.selecting = ids.length > 0;
  }

  private deselectAll(): void {
    this.selectedIds = [];
    this.selecting = false;
  }

  private batchComplete(): void {
    const ids: string[] = this.selectedIds.slice();
    for (const id of ids) {
      this.markDone(id);
    }
    this.deselectAll();
    this.refresh();
  }

  private batchRemove(): void {
    const ids: string[] = this.selectedIds.slice();
    for (const id of ids) {
      if (this.expandedId === id) {
        this.expandedId = '';
      }
      ScheduleStore.deleteOne(id, 'user');
    }
    this.deselectAll();
    this.refresh();
  }

  private confirmBatchDelete(): void {
    this.getUIContext().showAlertDialog({
      title: '删除日程',
      message: '确定删除选中的 ' + this.selectedIds.length + ' 个日程吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: ThemeStore.accent(this.themeId),
        action: () => {
          this.batchRemove();
        }
      }
    });
  }

  // ---------- 分组级清理 ----------

  private confirmClearOverdue(): void {
    this.getUIContext().showAlertDialog({
      title: '清除超时',
      message: '确定删除全部 ' + this.overdueSchedules().length + ' 个超时日程吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清除',
        fontColor: ThemeStore.accent(this.themeId),
        action: () => {
          this.clearOverdue();
        }
      }
    });
  }

  private clearOverdue(): void {
    const ids: string[] = [];
    for (const s of this.overdueSchedules()) {
      ids.push(s.id);
    }
    for (const id of ids) {
      ScheduleStore.deleteOne(id, 'user');
    }
    this.refresh();
  }

  private confirmClearDone(): void {
    this.getUIContext().showAlertDialog({
      title: '清空已完成',
      message: '确定删除全部 ' + this.doneSchedules().length + ' 个已完成日程吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清空',
        fontColor: ThemeStore.accent(this.themeId),
        action: () => {
          this.clearDone();
        }
      }
    });
  }

  private clearDone(): void {
    const ids: string[] = [];
    for (const s of this.doneSchedules()) {
      ids.push(s.id);
    }
    for (const id of ids) {
      ScheduleStore.deleteOne(id, 'user');
    }
    this.refresh();
  }

  // ---------- 新建表单操作 ----------

  private pickFormDate(): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: this.newDate === '' ? new Date() : parseDate(this.newDate),
      onDateAccept: (value: Date) => {
        this.newDate = formatDate(value);
        this.formError = '';
      }
    });
  }

  private pickFormTime(isStart: boolean): void {
    this.getUIContext().showTimePickerDialog({
      selected: this.hhmmToDate(isStart ? this.newStartTime : this.newEndTime, isStart ? 9 : 10, 0),
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const t: string = this.fmtTime(value.hour, value.minute);
        if (isStart) {
          this.newStartTime = t;
          if (this.newEndTime <= t) {
            this.newEndTime = this.addOneHourClamped(t);
          }
        } else {
          this.newEndTime = t;
          if (this.newStartTime >= t) {
            this.newStartTime = this.minusOneHourClamped(t);
          }
        }
        this.formError = '';
      }
    });
  }

  private toggleFormAttendee(c: Contact): void {
    const rest: PersonRef[] = [];
    let found: boolean = false;
    for (const r of this.newAttendees) {
      if (r.contactId === c.id) {
        found = true;
      } else {
        rest.push(r);
      }
    }
    if (!found) {
      rest.push(new PersonRef(c.id, c.name));
    }
    this.newAttendees = rest;
  }

  private toggleFormCc(c: Contact): void {
    const rest: PersonRef[] = [];
    let found: boolean = false;
    for (const r of this.newCc) {
      if (r.contactId === c.id) {
        found = true;
      } else {
        rest.push(r);
      }
    }
    if (!found) {
      rest.push(new PersonRef(c.id, c.name));
    }
    this.newCc = rest;
  }

  private addFormExternalAttendee(): void {
    const n: string = this.formExtAttendee.trim();
    if (n === '') {
      return;
    }
    let dup: boolean = false;
    for (const r of this.newAttendees) {
      if (r.contactId === '' && r.displayName === n) {
        dup = true;
      }
    }
    if (!dup) {
      this.newAttendees = this.newAttendees.concat([new PersonRef('', n)]);
    }
    this.formExtAttendee = '';
  }

  private removeFormAttendeeAt(index: number): void {
    if (index >= 0 && index < this.newAttendees.length) {
      this.newAttendees.splice(index, 1);
    }
  }

  private toggleFormProject(projectId: string): void {
    if (this.newProjectId === projectId) {
      this.newProjectId = '';
    } else {
      this.newProjectId = projectId;
    }
  }

  private resetForm(): void {
    this.newName = '';
    this.newDesc = '';
    this.newLocation = '';
    this.newColor = '#B8860B';
    this.newDate = '';
    this.newIsAllDay = true;
    this.newStartTime = '09:00';
    this.newEndTime = '10:00';
    this.newProjectId = '';
    this.newAttendees = [];
    this.newCc = [];
    this.formProjectOpen = false;
    this.formAttendeeOpen = false;
    this.formCcOpen = false;
    this.formExtAttendee = '';
    this.formError = '';
  }

  private addSchedule(): void {
    const name: string = this.newName.trim();
    if (name === '' || this.newDate === '') {
      this.formError = '请填写日程名称与日期';
      return;
    }
    const probe: Schedule = new Schedule('s-probe', name, '', this.newColor, this.newDate, this.newIsAllDay);
    probe.startTime = this.newIsAllDay ? '' : this.newStartTime;
    probe.endTime = this.newIsAllDay ? '' : this.newEndTime;
    const err: string = validateTimes(probe);
    if (err !== '') {
      this.formError = err;
      return;
    }
    // PR #11 审查修复⑤：UUID 生成 ID（保留 's-' 前缀）——Date.now() 在快速连续
    // 创建时会同毫秒碰撞；UUID 无时间依赖，已有 ID 不受影响
    const s: Schedule = new Schedule('s-' + SyncStore.newId(), name, this.newDesc.trim(),
      this.newColor, this.newDate, this.newIsAllDay);
    s.startTime = probe.startTime;
    s.endTime = probe.endTime;
    s.location = this.newLocation.trim();
    s.projectId = this.newProjectId;
    s.attendees = this.newAttendees;
    s.cc = this.newCc;
    ScheduleStore.createOne(s, 'user');
    this.resetForm();
    this.showForm = false;
    this.refresh();
  }

  // ---------- 卡片折叠 ----------

  private collapseCard(): void {
    this.attendeePickerId = '';
    this.ccPickerId = '';
    this.projectPickerId = '';
    this.extAttendeeInput = '';
    this.expandedId = '';
  }

  // ---------- UI ----------

  @Builder
  selectBox(s: Schedule) {
    Stack() {
      Circle({ width: 18, height: 18 })
        .fill(this.isSelected(s.id) ? ThemeStore.accent(this.themeId) : Color.Transparent)
        .stroke(this.isSelected(s.id) ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_glass_border'))
        .strokeWidth(1.5)
      if (this.isSelected(s.id)) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(11)
          .fontColor([ThemeStore.onAccent(this.themeId)])
      }
    }
    .width(22)
    .height(22)
    .onClick(() => this.toggleSelect(s.id))
  }

  // 外部联系人/已选人员 chip（可移除）
  @Builder
  personChip(name: string, onRemove: () => void) {
    Row({ space: 4 }) {
      Text(name)
        .fontSize(10)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 120 })
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize(9)
        .fontColor([ThemeStore.textTertiary(this.textLight)])
    }
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_glass_border'))
    .onClick(() => onRemove())
  }

  // 外部联系人输入行（仅参与者；抄送不支持外部联系人）
  @Builder
  externalInputRow(onAdd: () => void) {
    Row({ space: 6 }) {
      TextInput({ placeholder: '外部联系人姓名', text: this.extAttendeeInput })
        .fontSize(11)
        .placeholderFont({ size: 12 })
        .height(30)
        .padding({ left: 10, right: 10 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor($r('app.color.gnx_glass_border'))
        .borderRadius(8)
        .layoutWeight(1)
        .onChange((v: string) => {
          this.extAttendeeInput = v;
        })
      Row() {
        Text('添加')
          .fontSize(11)
          .fontColor(ThemeStore.accent(this.themeId))
      }
      .padding({ left: 10, right: 10 })
      .height(30)
      .justifyContent(FlexAlign.Center)
      .borderRadius(8)
      .backgroundColor($r('app.color.gnx_glass_border'))
      .onClick(() => onAdd())
    }
    .width('100%')
  }

  // 已选外部联系人 chips（仅参与者；contactId='' 的条目）
  @Builder
  externalChips(s: Schedule) {
    Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
      ForEach(s.attendees, (r: PersonRef, idx: number) => {
        if (r.contactId === '') {
          this.personChip(r.displayName, () => {
            this.removeAttendeeAt(s, idx);
          })
        }
      }, (r: PersonRef) => 'ext-att-' + r.displayName)
    }
  }

  // 联系人多选列表（参与者/抄送各自独立调用）
  @Builder
  contactPickerList(s: Schedule, isAttendee: boolean) {
    Column({ space: 5 }) {
      ForEach(this.contacts, (c: Contact) => {
        Row({ space: 10 }) {
          Circle({ width: 7, height: 7 })
            .fill(isAttendee
              ? (this.hasContactRef(s.attendees, c.id) ? s.color : $r('app.color.gnx_glass_border'))
              : (this.hasContactRef(s.cc, c.id) ? s.color : $r('app.color.gnx_glass_border')))
          Text(c.name)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
            .maxLines(1)
          Text(c.title)
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          if (isAttendee ? this.hasContactRef(s.attendees, c.id) : this.hasContactRef(s.cc, c.id)) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(13)
              .fontColor([ThemeStore.accent(this.themeId)])
          }
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          if (isAttendee) {
            this.toggleAttendee(s, c);
          } else {
            this.toggleCc(s, c);
          }
        })
      }, (c: Contact) => c.id + '-' + c.name + '-' + (isAttendee
        ? this.hasContactRef(s.attendees, c.id) : this.hasContactRef(s.cc, c.id)))
      if (isAttendee) {
        this.externalChips(s)
        this.externalInputRow(() => {
          this.addExternalAttendee(s);
        })
        Text('外部联系人仅存显示名')
          .fontSize(9)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }
    }
    .width('100%')
  }

  // 关联项目单选列表（含"无关联"清除项）
  @Builder
  projectPickerList(s: Schedule) {
    Column({ space: 5 }) {
      if (s.projectId !== '') {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.xmark_circle'))
            .fontSize(13)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('无关联')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .layoutWeight(1)
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.toggleProjectLink(s, s.projectId);
        })
      }
      ForEach(this.projects, (p: Project) => {
        Row({ space: 10 }) {
          Circle({ width: 7, height: 7 })
            .fill(p.color)
          Text(p.name)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          if (s.projectId === p.id) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(13)
              .fontColor([ThemeStore.accent(this.themeId)])
          }
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.toggleProjectLink(s, p.id);
        })
      }, (p: Project) => p.id + '-' + p.name + '-' + (s.projectId === p.id))
      Text('仅引用项目，不改变项目状态')
        .fontSize(9)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
    }
    .width('100%')
  }

  // 单条日程冲突卡——本地 vs 远端并排对比 + 四选一（与 ProjectsPage 冲突卡同构）
  @Builder
  conflictCard(c: ConflictItem) {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
            .fontSize(14)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text(this.conflictTitle(c))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')

        Text(this.conflictKindLabel(c))
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')

        // 本地版本
        this.conflictSide(c, true)
        // 远端版本
        this.conflictSide(c, false)

        Row({ space: 8 }) {
          Row() {
            Text('保留本地')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
          }
          .padding({ left: 14, right: 14 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.accent(this.themeId))
          .layoutWeight(1)
          .onClick(() => this.resolveKeep(c))

          Row() {
            Text('采用远端')
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 14, right: 14 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .layoutWeight(1)
          .onClick(() => this.resolveTake(c))
        }
        .width('100%')

        Row({ space: 8 }) {
          if (this.currentLocal(c.entityId) !== null) {
            Row() {
              Text('手动合并')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .padding({ left: 14, right: 14 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .layoutWeight(1)
            .onClick(() => this.resolveMerge(c))
          }
          Row() {
            Text('稍后处理')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .padding({ left: 14, right: 14 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .layoutWeight(1)
          .onClick(() => this.resolveLater())
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  // 冲突单侧展示：本地=当前记录（无则快照，再无则"已删除"）；远端=快照（墓碑则"已删除"）
  @Builder
  conflictSide(c: ConflictItem, isLocal: boolean) {
    Column({ space: 4 }) {
      Text(isLocal ? '本地版本' : '远端版本')
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')

      if (isLocal) {
        this.localSideBody(c)
      } else {
        this.remoteSideBody(c)
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(10)
    .backgroundColor(ThemeStore.navBg(this.themeId))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  localSideBody(c: ConflictItem) {
    if (this.currentLocal(c.entityId) !== null) {
      Text(this.localField(c.entityId, 'name'))
        .fontSize(12)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.localField(c.entityId, 'desc') === '' ? '（无内容）' : this.localField(c.entityId, 'desc'))
        .fontSize(10)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.localField(c.entityId, 'dateLine'))
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
    } else if (c.localJson !== '') {
      Text('本地已删除（此为删除前快照）')
        .fontSize(11)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .width('100%')
      Text(this.conflictTitle(c))
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    } else {
      Text('本地已删除')
        .fontSize(11)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .width('100%')
    }
  }

  @Builder
  remoteSideBody(c: ConflictItem) {
    if (c.remoteJson !== '') {
      Text(this.remoteField(c, 'name'))
        .fontSize(12)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.remoteField(c, 'desc') === '' ? '（无内容）' : this.remoteField(c, 'desc'))
        .fontSize(10)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.remoteField(c, 'dateLine'))
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
    } else {
      Text('远端记录不可用')
        .fontSize(11)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .width('100%')
    }
  }

  // 本地当前记录取字段（dateLine = 日期 + 定时日程的起止时间）
  private localField(entityId: string, field: string): string {
    const s: Schedule | null = this.currentLocal(entityId);
    if (s === null) {
      return '';
    }
    if (field === 'name') {
      return s.name;
    }
    if (field === 'desc') {
      return s.desc;
    }
    if (s.isAllDay) {
      return s.date;
    }
    return s.date + ' ' + s.startTime + '-' + s.endTime;
  }

  // 远端字段取值（墓碑/异类型记录/缺失字段的容错展示；schedule 记录为本地模型
  // 原样序列化，按 Schedule 解析读取日程专有字段）
  private remoteField(c: ConflictItem, field: string): string {
    if (c.remoteJson === '') {
      return '';
    }
    const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
    if (r.deleted) {
      return field === 'name' ? '（远端已删除此日程）' : '';
    }
    if (entityResolved(r.entityType) !== 'schedule') {
      return field === 'name' ? '（远端为非日程记录）' : '';
    }
    const s: Schedule = JSON.parse(c.remoteJson) as Schedule;
    if (field === 'name') {
      return typeof s.name === 'string' && s.name !== '' ? s.name : '（未命名）';
    }
    if (field === 'desc') {
      return typeof s.desc === 'string' ? s.desc : '';
    }
    const dateStr: string = typeof s.date === 'string' ? s.date : '';
    if (s.isAllDay !== false) {
      return dateStr;
    }
    const startStr: string = typeof s.startTime === 'string' ? s.startTime : '';
    const endStr: string = typeof s.endTime === 'string' ? s.endTime : '';
    return dateStr + ' ' + startStr + '-' + endStr;
  }

  @Builder
  pausedScheduleBg(color: string) {
    DashedHatchBackdrop({
      hatchColor: color,
      borderRadiusValue: 16,
      lineGap: 12,
      dashLength: 5.5,
      dashSpace: 3.5,
      lineWidth: 1.3,
      bgAlpha: 0.05,
      strokeAlpha: 0.32
    })
  }

  @Builder
  scheduleCard(s: Schedule) {
    if (this.isPausedByProject(s)) {
      Column() {
        Column() {
          LinkedSpineFrame({
            itemColor: s.color,
            count: scheduleLinkedCount(s),
            spineWidth: 34,
            compact: true,
            radius: 16,
            onOpenSpine: (): void => {
              this.onOpenLinkedResources(s.id, false);
            }
          }) {
            if (this.expandedId === s.id) {
              this.expandedCard(s)
            } else {
              this.collapsedCard(s)
            }
          }
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor(this.textLight === '1' ? '#B81C1C1E' : '#CCFFFFFF')
      }
      .width('100%')
      .borderRadius(16)
      .background(this.pausedScheduleBg(s.color))
      .border({ width: 1.2, color: s.color, style: BorderStyle.Dashed })
      .clip(true)
    } else if (scheduleLinkedCount(s) > 0) {
      GlassCard({ interactive: this.expandedId !== s.id, flush: true }) {
        LinkedSpineFrame({
          itemColor: s.color,
          count: scheduleLinkedCount(s),
          spineWidth: 34,
          compact: true,
          radius: 16,
          onOpenSpine: (): void => {
            this.onOpenLinkedResources(s.id, false);
          }
        }) {
          if (this.expandedId === s.id) {
            this.expandedCard(s)
          } else {
            this.collapsedCard(s)
          }
        }
      }
    } else {
      GlassCard({ interactive: this.expandedId !== s.id }) {
        if (this.expandedId === s.id) {
          this.expandedCard(s)
        } else {
          this.collapsedCard(s)
        }
      }
    }
  }

  // 紧凑态：复选框 + 色条 + 名称 + 徽章 + 内容 + 日期时间 + 人员摘要，整卡点击展开
  @Builder
  collapsedCard(s: Schedule) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        this.selectBox(s)
        if (scheduleLinkedCount(s) === 0) {
          Column()
            .width(4)
            .height(52)
            .borderRadius(2)
            .backgroundColor(s.color)
        }
        Column({ space: 5 }) {
          Row({ space: 8 }) {
            Text(s.name)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.isPausedByProject(s)) {
              Text('已暂停')
                .fontSize(9)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (this.countdownBadgeOf(s) !== '') {
              Text(this.countdownBadgeOf(s))
                .fontSize(9)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.countdownColorOf(s))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (this.conflictForEntity(s.id) !== null) {
              Text('冲突')
                .fontSize(9)
                .fontColor('#FF3B30')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (s.byAgent) {
              Text('Agent 分配')
                .fontSize(9)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (s.hidden) {
              Text('已隐藏')
                .fontSize(9)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
          }
          .width('100%')

          if (s.desc !== '') {
            Text(s.desc)
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Text(this.dateLine(s) + (this.personsSummary(s) !== '' ? ' · ' + this.personsSummary(s) : ''))
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          if (s.location !== '') {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.map'))
                .fontSize(10)
                .fontColor([ThemeStore.accent(this.themeId)])
              Text(s.location)
                .fontSize(11)
                .fontColor(ThemeStore.accent(this.themeId))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              MacFloat({ radius: 11 }) {
                Row({ space: 3 }) {
                  SymbolGlyph($r('sys.symbol.map'))
                    .fontSize(9)
                    .fontColor([ThemeStore.accent(this.themeId)])
                  Text('地图')
                    .fontSize(10)
                    .fontColor(ThemeStore.accent(this.themeId))
                }
                .padding({ left: 8, right: 8 })
                .height(22)
                .justifyContent(FlexAlign.Center)
                .borderRadius(11)
                .backgroundColor($r('app.color.gnx_glass_border'))
                .onClick(() => this.openMap(s.location))
              }
            }
            .width('100%')
            .onClick(() => this.openMap(s.location))
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(12)
          .fontColor([ThemeStore.textTertiary(this.textLight)])
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .onClick(() => {
      this.expandedId = s.id;
    })
  }

  // 展开态：完整表单（名称/内容/颜色/日期/全天-定时/关联项目/参与者/抄送/隐藏/状态/删除）
  @Builder
  expandedCard(s: Schedule) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        if (scheduleLinkedCount(s) === 0) {
          Column()
            .width(4)
            .height(44)
            .borderRadius(2)
            .backgroundColor(s.color)
        }
        Row({ space: 8 }) {
          Text(s.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.conflictForEntity(s.id) !== null) {
            Text('冲突')
              .fontSize(9)
              .fontColor('#FF3B30')
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          if (this.isOverdue(s)) {
            Text('超时 ' + this.overdueDays(s) + ' 天')
              .fontSize(9)
              .fontColor($r('app.color.gnx_error'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          if (s.byAgent) {
            Text('Agent 分配')
              .fontSize(9)
              .fontColor(ThemeStore.accent(this.themeId))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_up'))
              .fontSize(13)
              .fontColor([ThemeStore.textSecondary(this.textLight)])
          }
          .width(28)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.collapseCard();
          })
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')

      Row({ space: 8 }) {
        ForEach(PRESET_COLORS, (col: string) => {
          MacFloat({ lift: -1, radius: 13, showShadow: false }) {
            Stack() {
              Circle({ width: 18, height: 18 })
                .fill(col)
              if (s.color === col) {
                Circle({ width: 18, height: 18 })
                  .stroke(ThemeStore.textPrimary(this.textLight))
                  .strokeWidth(1.5)
                  .fill(Color.Transparent)
              }
            }
            .width(26)
            .height(26)
            .borderRadius(13)
            .backgroundColor(Color.Transparent)
            .hoverEffect(HoverEffect.None)
            .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
            .onClick(() => this.mutateSchedule(s.id, (t: Schedule) => {
              t.color = col;
            }))
          }
        }, (col: string) => col + '-' + (s.color === col))
        RainbowColorButton({
          currentColor: s.color,
          presetColors: PRESET_COLORS,
          dotSize: 18,
          hitSize: 26,
          allowDefault: false,
          defaultLabel: '默认色',
          onColorPicked: (hexColor: string): void => {
            if (hexColor !== '') {
              this.mutateSchedule(s.id, (t: Schedule) => {
                t.color = hexColor;
              });
            }
          }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      TextInput({ text: s.name, placeholder: '日程名称' })
        .fontSize(13)
        .placeholderFont({ size: 12 })
        .height(38)
        .padding({ left: 12, right: 12 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(10)
        .onChange((v: string) => this.mutateSchedule(s.id, (t: Schedule) => {
          t.name = v;
        }))

      TextArea({ text: s.desc, placeholder: '备注（可选）' })
        .fontSize(13)
        .placeholderFont({ size: 12 })
        .constraintSize({ minHeight: 38, maxHeight: 160 })
        .padding({ left: 12, right: 12 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(10)
        .onChange((v: string) => this.mutateSchedule(s.id, (t: Schedule) => {
          t.desc = v;
        }))

      // PR #19：地点编辑 + 地图跳转（地点为空时仍可编辑，交通入口在地点非空时出现）
      Row({ space: 8 }) {
        TextInput({ text: s.location, placeholder: '地点（可选）' })
          .fontSize(13)
          .height(38)
          .padding({ left: 12, right: 12 })
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .layoutWeight(1)
          .onChange((v: string) => this.mutateSchedule(s.id, (t: Schedule) => {
            t.location = v;
          }))
        MacFloat({ radius: 16 }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.map'))
              .fontSize(12)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('地图导航')
              .fontSize(12)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.openMap(s.location))
        }
      }
      .width('100%')

      // 日期：单自然日
      Row({ space: 10 }) {
        Text('日期')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        MacFloat({ radius: 16 }) {
          Row() {
            Text(s.date === '' ? '选择日期' : formatShort(s.date))
              .fontSize(12)
              .fontColor(s.date === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.pickScheduleDate(s))
        }
      }
      .width('100%')

      // 全天/定时：全天隐藏起止时间（v8 §6）
      Row({ space: 10 }) {
        Text('全天')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Toggle({ type: ToggleType.Switch, isOn: s.isAllDay })
          .selectedColor(ThemeStore.accent(this.themeId))
          .width(34)
          .height(19)
          .onChange((isOn: boolean) => this.toggleAllDay(s, isOn))
        Blank()
        if (!s.isAllDay) {
          Row() {
            Text(s.startTime === '' ? '开始' : s.startTime)
              .fontSize(12)
              .fontColor(s.startTime === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.pickStartTime(s))
          Text('–')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          Row() {
            Text(s.endTime === '' ? '结束' : s.endTime)
              .fontSize(12)
              .fontColor(s.endTime === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.pickEndTime(s))
        }
      }
      .width('100%')

      // 关联项目（可选，仅引用）
      Row({ space: 8 }) {
        Text('关联项目')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Row({ space: 5 }) {
          Text(s.projectId === '' ? '选择项目（可选）' : this.projectLabel(s))
            .fontSize(12)
            .fontColor(s.projectId === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph(this.projectPickerId === s.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .layoutWeight(1)
        .onClick(() => {
          this.openProjectPicker(s);
        })
      }
      .width('100%')

      if (this.projectPickerId === s.id) {
        this.projectPickerList(s)
      }

      // 参与者（PersonRef 多选 + 外部联系人，与抄送独立）
      Row({ space: 8 }) {
        Text('参与者')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Row({ space: 5 }) {
          Text(s.attendees.length === 0 ? '选择联系人（可多选）' : this.personsLabel(s.attendees))
            .fontSize(12)
            .fontColor(s.attendees.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph(this.attendeePickerId === s.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .layoutWeight(1)
        .onClick(() => {
          this.openAttendeePicker(s);
        })
      }
      .width('100%')

      if (this.attendeePickerId === s.id) {
        this.contactPickerList(s, true)
      }

      // 抄送（PersonRef 多选，仅联系人；不支持外部联系人）
      Row({ space: 8 }) {
        Text('抄送')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Row({ space: 5 }) {
          Text(s.cc.length === 0 ? '选择联系人（可多选）' : this.personsLabel(s.cc))
            .fontSize(12)
            .fontColor(s.cc.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph(this.ccPickerId === s.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .layoutWeight(1)
        .onClick(() => {
          this.openCcPicker(s);
        })
      }
      .width('100%')

      if (this.ccPickerId === s.id) {
        this.contactPickerList(s, false)
      }

      Row({ space: 10 }) {
        Text('在日历与首页隐藏')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: s.hidden })
          .selectedColor(ThemeStore.accent(this.themeId))
          .width(34)
          .height(19)
          .onChange((isOn: boolean) => this.setHidden(s.id, isOn))
      }
      .width('100%')

      Row({ space: 8 }) {
        MacFloat({ radius: 15 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.link'))
              .fontSize(12)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(scheduleLinkedCount(s) > 0 ? '关联资料 (' + scheduleLinkedCount(s) + ')' : '关联文件/笔记')
              .fontSize(11)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .padding({ left: 12, right: 12 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.onOpenLinkedResources(s.id, scheduleLinkedCount(s) === 0);
          })
        }
        Blank()
        if (s.status === 'planned') {
          MacFloat({ radius: 15 }) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.checkmark_circle'))
                .fontSize(13)
                .fontColor([$r('app.color.gnx_success')])
              Text('日程完成')
                .fontSize(12)
                .fontColor($r('app.color.gnx_success'))
            }
            .padding({ left: 14, right: 14 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.markDone(s.id);
              this.collapseCard();
              this.refresh();
            })
          }
          MacFloat({ radius: 15 }) {
            Row({ space: 4 }) {
              Text('延期+1天')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .padding({ left: 12, right: 12 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.postponeSchedule(s, 1))
          }
          MacFloat({ radius: 15 }) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.xmark_circle'))
                .fontSize(13)
                .fontColor([ThemeStore.textTertiary(this.textLight)])
              Text('取消日程')
                .fontSize(12)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .padding({ left: 14, right: 14 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.cancelSchedule(s.id);
              this.collapseCard();
            })
          }
        } else {
          MacFloat({ radius: 15 }) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.clock'))
                .fontSize(13)
                .fontColor([ThemeStore.accent(this.themeId)])
              Text('恢复进行中')
                .fontSize(12)
                .fontColor(ThemeStore.accent(this.themeId))
            }
            .padding({ left: 14, right: 14 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.restoreStatus(s.id);
              this.collapseCard();
            })
          }
        }
        MacFloat({ radius: 15 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(13)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
            Text('删除日程')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .padding({ left: 14, right: 14 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.confirmRemove(s))
        }
      }
      .width('100%')
    }
    .width('100%')
  }

  // 超时分组——行可点开详情（日期时间/备注/参与者/抄送/关联项目）+ 完成或删除
  // ---------- PR #20：系统日历冲突卡 ----------

  @Builder
  calendarConflictCard(c: CalendarConflict) {
    GlassCard() {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(c.kind === 'unsupported' ? '系统日历格式不支持' : '双方同时修改')
            .fontSize(9)
            .fontColor($r('app.color.gnx_error'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
          Text(c.gnxName === '' ? '（未命名日程）' : c.gnxName)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('GNX')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width(36)
          Text(c.gnxName + ' · ' + c.gnxDate + (c.gnxLocation !== '' ? ' · ' + c.gnxLocation : ''))
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .layoutWeight(1)
            .maxLines(2)
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('系统')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width(36)
          Text(c.sysName + ' · ' + c.sysDate + (c.sysLocation !== '' ? ' · ' + c.sysLocation : ''))
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .layoutWeight(1)
            .maxLines(2)
        }
        .width('100%')

        if (c.reason !== '') {
          Text(c.reason)
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
        }

        Row({ space: 8 }) {
          Blank()
          Row() {
            Text('保留 GNX（覆盖系统日历）')
              .fontSize(11)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .padding({ left: 12, right: 12 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.resolveCalKeep(c.scheduleId))
          if (c.kind !== 'unsupported') {
            Row() {
              Text('采用系统日历修改')
                .fontSize(11)
                .fontColor($r('app.color.gnx_success'))
            }
            .padding({ left: 12, right: 12 })
            .height(28)
            .justifyContent(FlexAlign.Center)
            .borderRadius(14)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.resolveCalTake(c.scheduleId))
          }
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  // ---------- PR #16：Agent 提案区（待审批） ----------

  @Builder
  proposalSection() {
    if (this.proposals.length > 0) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.wand_and_stars'))
          .fontSize(12)
          .fontColor([ThemeStore.accent(this.themeId)])
        Text('Agent 提案 ' + this.proposals.length + ' 项待审批')
          .fontSize(12)
          .fontColor(ThemeStore.accent(this.themeId))
          .layoutWeight(1)
      }
      .width('100%')
      .height(30)
      .padding({ left: 12, right: 12 })
      .borderRadius(10)
      .backgroundColor(ThemeStore.navBg(this.themeId))

      if (this.proposalError !== '') {
        Text(this.proposalError)
          .fontSize(11)
          .fontColor($r('app.color.gnx_error'))
          .width('100%')
          .padding({ left: 4 })
      }

      ForEach(this.proposals, (p: Schedule) => {
        this.proposalCard(p)
      }, (p: Schedule) => p.id + '-' + p.revision + '-' + p.name + '-' + p.desc + '-' + p.date + '-' +
        (this.proposalEditId === p.id) + '-' + this.proposalDraftName + '-' + this.proposalDraftDate)
    }
  }

  @Builder
  proposalCard(prop: Schedule) {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('Agent 提案')
            .fontSize(9)
            .fontColor(ThemeStore.accent(this.themeId))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
          Text(prop.name === '' ? '（未命名日程）' : prop.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('v' + prop.revision)
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .width('100%')

        if (this.proposalEditId === prop.id) {
          this.proposalEditForm(prop)
        } else {
          if (prop.desc !== '') {
            Text(prop.desc)
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Text(this.dateLine(prop))
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
          if (prop.location !== '') {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.map'))
                .fontSize(10)
                .fontColor([ThemeStore.accent(this.themeId)])
              Text(prop.location)
                .fontSize(11)
                .fontColor(ThemeStore.accent(this.themeId))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .onClick(() => this.openMap(prop.location))
          }
          Row({ space: 8 }) {
            MacFloat({ radius: 14 }) {
              Row() {
                Text('编辑')
                  .fontSize(11)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .padding({ left: 12, right: 12 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.beginProposalEdit(prop))
            }
            Blank()
            MacFloat({ radius: 14 }) {
              Row() {
                Text('拒绝')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              .padding({ left: 12, right: 12 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.rejectProposal(prop.id))
            }
            MacFloat({ radius: 14 }) {
              Row() {
                Text('批准并加入日程')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.gnx_success'))
              }
              .padding({ left: 12, right: 12 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.approveProposal(prop))
            }
          }
          .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  proposalEditForm(p: Schedule) {
    Column({ space: 8 }) {
      TextInput({ text: this.proposalDraftName, placeholder: '日程名称' })
        .fontSize(13)
        .placeholderFont({ size: 12 })
        .height(34)
        .onChange((v: string) => {
          this.proposalDraftName = v;
        })
      TextInput({ text: this.proposalDraftDate, placeholder: '日期 YYYY-MM-DD（必填）' })
        .fontSize(13)
        .height(34)
        .onChange((v: string) => {
          this.proposalDraftDate = v;
        })
      TextInput({ text: this.proposalDraftDesc, placeholder: '备注' })
        .fontSize(13)
        .placeholderFont({ size: 12 })
        .height(34)
        .onChange((v: string) => {
          this.proposalDraftDesc = v;
        })
      TextInput({ text: this.proposalDraftLocation, placeholder: '地点（可选）' })
        .fontSize(13)
        .height(34)
        .onChange((v: string) => {
          this.proposalDraftLocation = v;
        })
      Row({ space: 8 }) {
        Row() {
          Text('取消')
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => this.cancelProposalEdit())
        Blank()
        Row() {
          Text('保存修改')
            .fontSize(11)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => this.saveProposalEdit())
        Row() {
          Text('批准并加入日程')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_success'))
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => this.approveProposal(p))
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  overdueSection() {
    if (this.overdueSchedules().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showOverdue ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('超时 ' + this.overdueSchedules().length + ' 项')
            .fontSize(12)
            .fontColor($r('app.color.gnx_error'))
            .layoutWeight(1)
          MacFloat({ radius: 13 }) {
            Row() {
              Text('清除超时')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.confirmClearOverdue())
          }
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.showOverdue = !this.showOverdue;
        })
      }

      if (this.showOverdue) {
        ForEach(this.overdueSchedules(), (s: Schedule) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                  .fontSize(13)
                  .fontColor([$r('app.color.gnx_error')])
                Text(s.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(this.dateLine(s))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                Text('超时 ' + this.overdueDays(s) + ' 天')
                  .fontSize(10)
                  .fontColor($r('app.color.gnx_error'))
                MacFloat({ radius: 13 }) {
                  Row() {
                    Text('删除')
                      .fontSize(11)
                      .fontColor(ThemeStore.accent(this.themeId))
                  }
                  .padding({ left: 10, right: 10 })
                  .height(26)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(13)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.confirmRemove(s))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === s.id ? '' : s.id;
              })
            }

            if (this.sectionDetailId === s.id) {
              this.readOnlyDetail(s)
            }
          }
          .width('100%')
        }, (s: Schedule) => s.id + '-' + s.name + '-' + s.status + '-' + (this.sectionDetailId === s.id))
      }
    }
  }

  // 已完成分组——单项恢复 + 整组清空
  @Builder
  doneSection() {
    if (this.doneSchedules().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showDone ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('已完成 ' + this.doneSchedules().length + ' 项')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .layoutWeight(1)
          MacFloat({ radius: 13 }) {
            Row() {
              Text('清空已完成')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.confirmClearDone())
          }
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.showDone = !this.showDone;
        })
      }

      if (this.showDone) {
        ForEach(this.doneSchedules(), (s: Schedule) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle'))
                  .fontSize(13)
                  .fontColor([$r('app.color.gnx_success')])
                Text(s.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(this.dateLine(s))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                MacFloat({ radius: 13 }) {
                  Row() {
                    Text('恢复')
                      .fontSize(11)
                      .fontColor(ThemeStore.accent(this.themeId))
                  }
                  .padding({ left: 10, right: 10 })
                  .height(26)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(13)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.restoreStatus(s.id))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === s.id ? '' : s.id;
              })
            }

            if (this.sectionDetailId === s.id) {
              this.readOnlyDetail(s)
            }
          }
          .width('100%')
        }, (s: Schedule) => s.id + '-' + s.name + '-' + s.completedAt + '-' + (this.sectionDetailId === s.id))
      }
    }
  }

  // 已取消分组——单项恢复/删除
  @Builder
  cancelledSection() {
    if (this.cancelledSchedules().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showCancelled ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('已取消 ' + this.cancelledSchedules().length + ' 项')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .layoutWeight(1)
        }
        .width('100%')
        .height(34)
        .padding({ left: 12, right: 12 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.showCancelled = !this.showCancelled;
        })
      }

      if (this.showCancelled) {
        ForEach(this.cancelledSchedules(), (s: Schedule) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.xmark_circle'))
                  .fontSize(13)
                  .fontColor([ThemeStore.textTertiary(this.textLight)])
                Text(s.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(this.dateLine(s))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                MacFloat({ radius: 13 }) {
                  Row() {
                    Text('恢复')
                      .fontSize(11)
                      .fontColor(ThemeStore.accent(this.themeId))
                  }
                  .padding({ left: 10, right: 10 })
                  .height(26)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(13)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.restoreStatus(s.id))
                }
                MacFloat({ radius: 13 }) {
                  Row() {
                    Text('删除')
                      .fontSize(11)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                  .padding({ left: 10, right: 10 })
                  .height(26)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(13)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.confirmRemove(s))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === s.id ? '' : s.id;
              })
            }

            if (this.sectionDetailId === s.id) {
              this.readOnlyDetail(s)
            }
          }
          .width('100%')
        }, (s: Schedule) => s.id + '-' + s.name + '-' + s.status + '-' + (this.sectionDetailId === s.id))
      }
    }
  }

  // ---------- 分组条目只读详情构建 ----------

  // 只读详情字段行：固定宽标签 + 值（值空显示「无」）
  @Builder
  detailField(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width(58)
      Text(value === '' ? '无' : value)
        .fontSize(10)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .layoutWeight(1)
    }
    .width('100%')
  }

  // 颜色字段行：色点 + 色值
  @Builder
  detailColorField(color: string) {
    Row({ space: 8 }) {
      Text('颜色')
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width(58)
      Row({ space: 6 }) {
        Circle({ width: 10, height: 10 })
          .fill(color)
        Text(color)
          .fontSize(10)
          .fontColor(ThemeStore.textSecondary(this.textLight))
      }
      .layoutWeight(1)
    }
    .width('100%')
  }

  // 分组条目完整只读详情：清晰标注全部字段，不提供任何修改入口；须先恢复才能编辑
  @Builder
  readOnlyDetail(s: Schedule) {
    Column({ space: 5 }) {
      Text('完整信息（只读）——如需修改，请先恢复')
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
      this.detailField('状态', this.statusLabelOf(s) + (this.isOverdue(s) ? '（超时 ' + this.overdueDays(s) + ' 天）' : ''))
      this.detailField('日期', s.date === '' ? '未设置' : s.date)
      this.detailField('时间', this.timeLabel(s))
      this.detailField('备注', s.desc)
      this.detailField('关联项目', s.projectId === '' ? '' : this.projectLabel(s))
      this.detailField('参与者', this.personsLabel(s.attendees))
      this.detailField('抄送', this.personsLabel(s.cc))
      this.detailColorField(s.color)
      this.detailField('标记', this.flagsLabel(s))
      if (s.status === 'done') {
        this.detailField('完成时间', this.formatIso(s.completedAt))
      }
      this.detailField('更新时间', this.formatIso(s.updatedAt))
      this.detailField('版本', 'v' + s.revision)
      Row({ space: 8 }) {
        if (s.status === 'planned') {
          MacFloat({ radius: 13 }) {
            Row() {
              Text('标记完成')
                .fontSize(11)
                .fontColor($r('app.color.gnx_success'))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor($r('app.color.gnx_glass_border'))
            .onClick(() => {
              this.markDone(s.id);
              this.sectionDetailId = '';
              this.refresh();
            })
          }
          MacFloat({ radius: 13 }) {
            Row() {
              Text('恢复（顺延至今日）')
                .fontSize(11)
                .fontColor(ThemeStore.accent(this.themeId))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor($r('app.color.gnx_glass_border'))
            .onClick(() => this.confirmRestoreOverdue(s))
          }
        } else {
          MacFloat({ radius: 13 }) {
            Row() {
              Text('恢复')
                .fontSize(11)
                .fontColor(ThemeStore.accent(this.themeId))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor($r('app.color.gnx_glass_border'))
            .onClick(() => {
              this.restoreStatus(s.id);
              this.sectionDetailId = '';
            })
          }
        }
        MacFloat({ radius: 13 }) {
          Row() {
            Text('删除')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .padding({ left: 10, right: 10 })
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_glass_border'))
          .onClick(() => this.confirmRemove(s))
        }
      }
      .width('100%')
      .margin({ top: 4 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 8 })
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_glass_border'))
    .alignItems(HorizontalAlign.Start)
  }

  // ---------- PR #20：系统日历双向同步冲突 ----------

  private calConflicts(): CalendarConflict[] {
    return CalendarConflictStore.load();
  }

  private resolveCalKeep(id: string): void {
    CalendarSync.resolveKeepGnx(id).then((ok: boolean) => {
      this.calConflictMsg = ok ? '' : '裁决失败：无法写入系统日历';
      this.refresh();
    });
  }

  private resolveCalTake(id: string): void {
    CalendarSync.resolveTakeSystem(id).then((ok: boolean) => {
      this.calConflictMsg = ok ? '' : '该冲突无法采用系统版本';
      this.refresh();
    });
  }

  // ---------- PR #19：地点地图跳转 ----------

  private openMap(location: string): void {
    // PR #19 收尾：getHostContext() 可能为 undefined——交给 MapLauncher 安全降级
    const host: Context | undefined = this.getUIContext().getHostContext();
    const ctx: common.UIAbilityContext | null =
      host !== undefined ? host as common.UIAbilityContext : null;
    MapLauncher.open(location, ctx).then((r: MapLaunchResult) => {
      this.mapMsg = MapLauncher.messageOf(r);
      if (r.ok) {
        this.mapMsg = '';
      }
    });
  }

  // ---------- PR #18：系统日历单向同步 ----------

  // 用户主动开启：请求日历权限 → 以 GNX 正式日程为权威同步到专属账户
  private syncToSystemCalendar(): void {
    this.calendarMsg = '正在同步…';
    CalendarSync.requestThenSync(ScheduleStore.load()).then((r: CalendarSyncReport) => {
      if (r.skippedReason === 'unauthorized') {
        this.calendarMsg = '未授予日历权限，GNX 日程功能不受影响';
      } else if (r.skippedReason === 'busy') {
        this.calendarMsg = '同步进行中，完成后会自动补同步一轮';
      } else if (r.skippedReason === 'unavailable') {
        this.calendarMsg = '系统日历不可用，已跳过同步';
      } else if (r.skippedReason === 'readFailed') {
        this.calendarMsg = '系统日历读取失败，本轮已跳过';
      } else {
        this.calendarMsg = '已同步：新增 ' + r.added + ' · 更新 ' + r.updated +
          ' · 删除 ' + r.removed + ' · 重建 ' + r.recreated;
      }
    });
  }

  // ---------- PR #16：Agent 日程提案审批 ----------

  private beginProposalEdit(p: Schedule): void {
    this.proposalEditId = p.id;
    this.proposalDraftName = p.name;
    this.proposalDraftDesc = p.desc;
    this.proposalDraftDate = p.date;
    this.proposalDraftLocation = p.location;
    this.proposalError = '';
  }

  private cancelProposalEdit(): void {
    this.proposalEditId = '';
    this.proposalError = '';
  }

  // 保存草稿（仅本地提案区；批准时才按草稿内容提交上行）。
  // PR #16 审查 P2-1：名称非空、日期为严格 YYYY-MM-DD 真实日历日，否则拒绝保存
  private saveProposalEdit(): void {
    const id: string = this.proposalEditId;
    if (id === '') {
      return;
    }
    const name: string = this.proposalDraftName.trim();
    const desc: string = this.proposalDraftDesc;
    const date: string = this.proposalDraftDate.trim();
    if (name === '') {
      this.proposalError = '日程名称不能为空';
      return;
    }
    if (!isValidDateString(date)) {
      this.proposalError = '日期格式须为 YYYY-MM-DD（真实日历日期）';
      return;
    }
    ScheduleProposalStore.update(id, (p: Schedule) => {
      p.name = name;
      p.desc = desc;
      p.date = date;
      p.location = this.proposalDraftLocation.trim();
    });
    this.proposalError = '';
    this.proposalEditId = '';
    this.refresh();
  }

  // PR #16 审查 P2-1：批准前在副本上合并草稿并经模型层校验（名称/日期/时间），
  // 校验失败仅提示、不写入正式日程，也不原地污染列表对象
  private approveProposal(p: Schedule): void {
    const target: Schedule = JSON.parse(JSON.stringify(p)) as Schedule;
    if (this.proposalEditId === p.id) {
      target.name = this.proposalDraftName.trim();
      target.desc = this.proposalDraftDesc;
      target.date = this.proposalDraftDate.trim();
      target.location = this.proposalDraftLocation.trim();
    }
    const error: string = ScheduleStore.approveProposal(target, 'user');
    if (error !== '') {
      this.proposalError = error;
      return;
    }
    this.proposalError = '';
    this.proposalEditId = '';
    this.refresh();
  }

  private rejectProposal(id: string): void {
    ScheduleStore.rejectProposal(id, 'user');
    this.proposalEditId = '';
    this.proposalError = '';
    this.refresh();
  }

  // ---------- 新建表单（完整字段） ----------

  @Builder
  addForm() {
    GlassCard() {
      Column({ space: 12 }) {
        Text('新建日程')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .width('100%')

        TextInput({ placeholder: '日程名称', text: this.newName })
          .fontSize(13)
          .placeholderFont({ size: 12 })
          .height(38)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newName = v;
            this.formError = '';
          })

        TextInput({ placeholder: '备注（可选）', text: this.newDesc })
          .fontSize(13)
          .placeholderFont({ size: 12 })
          .height(38)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newDesc = v;
          })

        TextInput({ placeholder: '地点（可选，支持一键打开地图）', text: this.newLocation })
          .fontSize(13)
          .height(38)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newLocation = v;
          })

        Text('颜色')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .width('100%')
        Row({ space: 10 }) {
          ForEach(PRESET_COLORS, (col: string) => {
            MacFloat({ lift: -1, radius: 14, showShadow: false }) {
              Stack() {
                Circle({ width: 22, height: 22 })
                  .fill(col)
                if (this.newColor === col) {
                  Circle({ width: 22, height: 22 })
                    .stroke(ThemeStore.textPrimary(this.textLight))
                    .strokeWidth(1.5)
                    .fill(Color.Transparent)
                }
              }
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor(Color.Transparent)
              .hoverEffect(HoverEffect.None)
              .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
              .onClick(() => {
                this.newColor = col;
              })
            }
          }, (col: string) => col + '-' + (this.newColor === col))
          RainbowColorButton({
            currentColor: this.newColor,
            presetColors: PRESET_COLORS,
            dotSize: 22,
            hitSize: 28,
            allowDefault: false,
            defaultLabel: '默认色',
            onColorPicked: (hexColor: string): void => {
              if (hexColor !== '') {
                this.newColor = hexColor;
              }
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 10 }) {
          Text('日期')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Row() {
            Text(this.newDate === '' ? '选择日期' : formatShort(this.newDate))
              .fontSize(12)
              .fontColor(this.newDate === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.pickFormDate())
        }
        .width('100%')

        Row({ space: 10 }) {
          Text('全天')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Toggle({ type: ToggleType.Switch, isOn: this.newIsAllDay })
            .selectedColor(ThemeStore.accent(this.themeId))
            .width(34)
            .height(19)
            .onChange((isOn: boolean) => {
              this.newIsAllDay = isOn;
              this.formError = '';
            })
          Blank()
          if (!this.newIsAllDay) {
            Row() {
              Text(this.newStartTime)
                .fontSize(12)
                .fontColor(ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 12, right: 12 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.pickFormTime(true))
            Text('–')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Row() {
              Text(this.newEndTime)
                .fontSize(12)
                .fontColor(ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 12, right: 12 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.pickFormTime(false))
          }
        }
        .width('100%')

        // 关联项目（可选）
        Row({ space: 8 }) {
          Text('关联项目')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Row({ space: 5 }) {
            Text(this.newProjectId === '' ? '选择项目（可选）' : this.formProjectLabel())
              .fontSize(12)
              .fontColor(this.newProjectId === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph(this.formProjectOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(10)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .layoutWeight(1)
          .onClick(() => {
            this.formProjectOpen = !this.formProjectOpen;
            this.formAttendeeOpen = false;
            this.formCcOpen = false;
          })
        }
        .width('100%')

        if (this.formProjectOpen) {
          Column({ space: 5 }) {
            ForEach(this.projects, (p: Project) => {
              Row({ space: 10 }) {
                Circle({ width: 7, height: 7 })
                  .fill(p.color)
                Text(p.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                if (this.newProjectId === p.id) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(13)
                    .fontColor([ThemeStore.accent(this.themeId)])
                }
              }
              .width('100%')
              .height(34)
              .padding({ left: 12, right: 12 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.toggleFormProject(p.id))
            }, (p: Project) => p.id + '-' + p.name + '-' + (this.newProjectId === p.id))
          }
          .width('100%')
        }

        // 参与者
        Row({ space: 8 }) {
          Text('参与者')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Row({ space: 5 }) {
            Text(this.newAttendees.length === 0 ? '选择联系人（可多选）' : this.personsLabel(this.newAttendees))
              .fontSize(12)
              .fontColor(this.newAttendees.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph(this.formAttendeeOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(10)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .layoutWeight(1)
          .onClick(() => {
            this.formAttendeeOpen = !this.formAttendeeOpen;
            this.formCcOpen = false;
            this.formProjectOpen = false;
          })
        }
        .width('100%')

        if (this.formAttendeeOpen) {
          Column({ space: 5 }) {
            ForEach(this.contacts, (c: Contact) => {
              Row({ space: 10 }) {
                Circle({ width: 7, height: 7 })
                  .fill(this.hasContactRef(this.newAttendees, c.id) ? this.newColor : $r('app.color.gnx_glass_border'))
                Text(c.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .layoutWeight(1)
                  .maxLines(1)
                Text(c.title)
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                if (this.hasContactRef(this.newAttendees, c.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(13)
                    .fontColor([ThemeStore.accent(this.themeId)])
                }
              }
              .width('100%')
              .height(34)
              .padding({ left: 12, right: 12 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.toggleFormAttendee(c))
            }, (c: Contact) => c.id + '-' + c.name + '-' + this.hasContactRef(this.newAttendees, c.id))
            Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
              ForEach(this.newAttendees, (r: PersonRef, idx: number) => {
                if (r.contactId === '') {
                  this.personChip(r.displayName, () => {
                    this.removeFormAttendeeAt(idx);
                  })
                }
              }, (r: PersonRef) => 'f-ext-att-' + r.displayName)
            }
            Row({ space: 6 }) {
              TextInput({ placeholder: '外部联系人姓名', text: this.formExtAttendee })
                .fontSize(11)
                .placeholderFont({ size: 12 })
                .height(30)
                .padding({ left: 10, right: 10 })
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .backgroundColor($r('app.color.gnx_glass_border'))
                .borderRadius(8)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.formExtAttendee = v;
                })
              Row() {
                Text('添加')
                  .fontSize(11)
                  .fontColor(ThemeStore.accent(this.themeId))
              }
              .padding({ left: 10, right: 10 })
              .height(30)
              .justifyContent(FlexAlign.Center)
              .borderRadius(8)
              .backgroundColor($r('app.color.gnx_glass_border'))
              .onClick(() => this.addFormExternalAttendee())
            }
            .width('100%')
          }
          .width('100%')
        }

        // 抄送
        Row({ space: 8 }) {
          Text('抄送')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Row({ space: 5 }) {
            Text(this.newCc.length === 0 ? '选择联系人（可多选）' : this.personsLabel(this.newCc))
              .fontSize(12)
              .fontColor(this.newCc.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph(this.formCcOpen ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(10)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .layoutWeight(1)
          .onClick(() => {
            this.formCcOpen = !this.formCcOpen;
            this.formAttendeeOpen = false;
            this.formProjectOpen = false;
          })
        }
        .width('100%')

        if (this.formCcOpen) {
          Column({ space: 5 }) {
            ForEach(this.contacts, (c: Contact) => {
              Row({ space: 10 }) {
                Circle({ width: 7, height: 7 })
                  .fill(this.hasContactRef(this.newCc, c.id) ? this.newColor : $r('app.color.gnx_glass_border'))
                Text(c.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .layoutWeight(1)
                  .maxLines(1)
                Text(c.title)
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                if (this.hasContactRef(this.newCc, c.id)) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(13)
                    .fontColor([ThemeStore.accent(this.themeId)])
                }
              }
              .width('100%')
              .height(34)
              .padding({ left: 12, right: 12 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.toggleFormCc(c))
            }, (c: Contact) => c.id + '-' + c.name + '-' + this.hasContactRef(this.newCc, c.id))
          }
          .width('100%')
        }

        if (this.formError !== '') {
          Text(this.formError)
            .fontSize(11)
            .fontColor($r('app.color.gnx_error'))
            .width('100%')
        }

        Row({ space: 10 }) {
          Blank()
          MacFloat({ radius: 16 }) {
            Row() {
              Text('取消')
                .fontSize(13)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .padding({ left: 16, right: 16 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.resetForm();
              this.showForm = false;
            })
          }
          MacFloat({ radius: 16 }) {
            Row() {
              Text('添加')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.onAccent(this.themeId))
            }
            .padding({ left: 16, right: 16 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.accent(this.themeId))
            .onClick(() => this.addSchedule())
          }
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  private formProjectLabel(): string {
    for (const p of this.projects) {
      if (p.id === this.newProjectId) {
        return p.name;
      }
    }
    return '已移除的项目';
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('日程')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Blank()
        if (this.selecting) {
          Row({ space: 6 }) {
            Text('已选 ' + this.selectedIds.length)
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            MacFloat({ radius: 14 }) {
              Row() {
                Text('全选')
                  .fontSize(11)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .padding({ left: 10, right: 10 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.selectAllActive())
            }
            MacFloat({ radius: 14 }) {
              Row() {
                Text('取消全选')
                  .fontSize(11)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .padding({ left: 10, right: 10 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.deselectAll())
            }
            MacFloat({ radius: 14 }) {
              Row() {
                Text('完成')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.gnx_success'))
              }
              .padding({ left: 10, right: 10 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.batchComplete())
            }
            MacFloat({ radius: 14 }) {
              Row() {
                Text('删除')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              .padding({ left: 10, right: 10 })
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.confirmBatchDelete())
            }
          }
        } else {
          Row({ space: 6 }) {
            MacFloat({ radius: 15 }) {
              Row() {
                SymbolGlyph($r('sys.symbol.clock'))
                  .fontSize(13)
                  .fontColor([ThemeStore.textSecondary(this.textLight)])
              }
              .width(30)
              .height(30)
              .justifyContent(FlexAlign.Center)
              .borderRadius(15)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.syncToSystemCalendar())
            }
            MacFloat({ radius: 15 }) {
              Row() {
                SymbolGlyph(this.showForm ? $r('sys.symbol.xmark') : $r('sys.symbol.plus'))
                  .fontSize(13)
                  .fontColor([ThemeStore.textSecondary(this.textLight)])
              }
              .width(30)
              .height(30)
              .justifyContent(FlexAlign.Center)
              .borderRadius(15)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.showForm = !this.showForm;
              })
            }
          }
        }
      }
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      if (this.mapMsg !== '') {
        Text(this.mapMsg)
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }

      if (this.calendarMsg !== '') {
        Text(this.calendarMsg)
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }

      if (this.calConflicts().length > 0) {
        GlassCard() {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(15)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.calConflicts().length + ' 条系统日历同步冲突待裁决')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)
            Text(this.calConflictOpen ? '收起' : '处理')
              .fontSize(12)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .width('100%')
          .onClick(() => {
            this.calConflictOpen = !this.calConflictOpen;
          })
        }
      }

      if (this.calConflictOpen) {
        if (this.calConflictMsg !== '') {
          Text(this.calConflictMsg)
            .fontSize(11)
            .fontColor($r('app.color.gnx_error'))
            .width('100%')
        }
        ForEach(this.calConflicts(), (c: CalendarConflict) => {
          this.calendarConflictCard(c)
        }, (c: CalendarConflict) => c.scheduleId + '-' + c.kind + '-' + c.gnxName + '-' + c.sysName + '-' +
          c.gnxDate + '-' + c.sysDate + '-' + c.createdAt)
      }

      if (this.showForm) {
        this.addForm()
      }

      // 日程冲突横幅——有未决冲突时始终可见，点击展开处理面板（四选一裁决）
      if (this.conflictList().length > 0) {
        GlassCard() {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(15)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.conflictList().length + ' 条日程同步冲突待处理')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)
            Text(this.conflictPanelOpen ? '收起' : '处理')
              .fontSize(12)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .width('100%')
          .onClick(() => {
            this.conflictPanelOpen = !this.conflictPanelOpen;
          })
        }
      }

      if (this.conflictPanelOpen) {
        ForEach(this.conflictList(), (c: ConflictItem) => {
          this.conflictCard(c)
        }, (c: ConflictItem) => c.entityId + '-' + c.kind)
      }

      this.proposalSection()

      // PR 1：挂靠在同一项目下的多个日程单独框成一组，方便集中查看与追踪进度
      ForEach(this.groupedActiveSchedules(), (g: ScheduleGroup) => {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Circle({ width: 8, height: 8 })
              .fill(g.project.color)
            Text(g.project.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (isProjectPaused(g.project)) {
              Text('已暂停 · 不提示逾期')
                .fontSize(9)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (g.totalCount > 0) {
              Text(g.doneCount + ' / ' + g.totalCount)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(isProjectPaused(g.project) ? ThemeStore.textSecondary(this.textLight) : g.project.color)
            }
          }
          .width('100%')
          .padding({ left: 4, right: 4 })

          ForEach(g.items, (s: Schedule) => {
            this.scheduleCard(s)
          }, (s: Schedule) => this.scheduleKey(s))
        }
        .width('100%')
        .padding(12)
        .borderRadius(18)
        .backgroundColor(this.textLight === '1' ? '#14FFFFFF' : '#66FFFFFF')
        .border({
          width: 1.2,
          color: g.project.color,
          style: isProjectPaused(g.project) ? BorderStyle.Dashed : BorderStyle.Solid
        })
      }, (g: ScheduleGroup) => g.project.id + '-' + projectStatusOf(g.project) + '-' + g.project.color + '-' +
        g.doneCount + '-' + g.totalCount + '-' + g.items.map((x: Schedule) => this.scheduleKey(x)).join('|'))

      if (this.unlinkedActiveSchedules().length > 0 && this.groupedActiveSchedules().length > 0) {
        Text('独立日程')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
          .padding({ left: 4, top: 4 })
      }

      ForEach(this.unlinkedActiveSchedules(), (s: Schedule) => {
        this.scheduleCard(s)
      }, (s: Schedule) => this.scheduleKey(s))

      this.overdueSection()
      this.doneSection()
      this.cancelledSection()

      if (this.activeSchedules().length === 0 && this.overdueSchedules().length === 0 &&
        this.doneSchedules().length === 0 && this.cancelledSchedules().length === 0 &&
        this.proposals.length === 0 && !this.showForm) {
        Text('暂无日程，点右上角 + 新建')
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .margin({ top: 32 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
