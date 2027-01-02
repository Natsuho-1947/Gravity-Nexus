import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { RainbowColorButton } from '../components/RainbowColorButton';
import { DashedHatchBackdrop } from '../components/DashedHatchBackdrop';
import { LinkedSpineFrame } from '../components/LinkedResourceSpine';
import {
  Project, ProjectStore, parseDate, formatDate, formatShort, ccLabel, ccSentLabel, isSchedule,
  PRESET_COLORS, projectStatusOf, projectStatusLabel, isProjectPaused, isProjectArchived, isProjectDone,
  projectLinkedCount
} from '../model/Project';
import { Schedule, ScheduleStore, addDaysToDateString, scheduleCountdownLabel } from '../model/Schedule';
import { Contact, ContactStore } from '../model/Contact';
import { ConflictItem, SyncStore, entityResolved } from '../model/Sync';
import { RemoteTaskRecord } from '../net/AgentClient';
import { DEFAULT_TEXT_LIGHT, DEFAULT_THEME_ID, KEY_TEXT_LIGHT, KEY_THEME_ID, ThemeStore } from '../model/ThemeStore';

@Component
export struct ProjectsPage {
  onOpenLinkedResources: (id: string, openPicker: boolean) => void = () => {};
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @State projects: Project[] = [];
  @State schedules: Schedule[] = [];
  @State contacts: Contact[] = [];
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;
  @State showForm: boolean = false;
  @State newName: string = '';
  @State newDesc: string = '';
  @State newColor: string = '#B8860B';
  @State newStart: string = '';
  @State newEnd: string = '';
  @State expandedId: string = ''; // 展开设置的项目卡
  @State ccPickerId: string = ''; // 正在打开抄送下拉的项目
  @State conflictPanelOpen: boolean = false; // D-021③：冲突处理面板
  @StorageLink('gnx_conflicts') conflictsJson: string = ''; // 冲突列表（drain/downSync 异步写入，联动横幅）
  @State selecting: boolean = false; // Issue #4：复选模式（勾选任一卡片进入，清空勾选自动退出）
  @State selectedIds: string[] = []; // 已勾选项目 id
  @State showDone: boolean = false; // (已完成)分组展开
  @State showArchived: boolean = false; // PR 1：(已归档)分组展开
  @State showOverdue: boolean = false; // (超时)分组展开
  @State sectionDetailId: string = ''; // 分组条目（超时/已完成/已归档）点开的只读详情行

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    this.refresh();
  }

  private onDataTick(): void {
    this.projects = ProjectStore.load();
    this.schedules = ScheduleStore.load();
  }

  private refresh(): void {
    this.projects = ProjectStore.load();
    this.schedules = ScheduleStore.load();
  }

  // 条目归属：项目页收跨天/无日期项目（单日日程由日程页负责）
  private typeMatches(p: Project): boolean {
    return !isSchedule(p);
  }

  // Issue #4 / PR 1：超时判断——已完成、已暂停、已归档均不提示逾期
  private isOverdue(p: Project): boolean {
    if (isProjectDone(p) || isProjectPaused(p) || isProjectArchived(p)) {
      return false;
    }
    return p.endDate !== '' && p.endDate < formatDate(new Date());
  }

  // Issue #4：超时天数（今天 - 截止日/日期）
  private overdueDays(p: Project): number {
    const diff: number = parseDate(formatDate(new Date())).getTime() - parseDate(p.endDate).getTime();
    return Math.floor(diff / 86400000);
  }

  // Issue #4 / PR 1：进行中与暂停（主列表，暂停用样式 A 虚线填充）/ 超时项 / 已归档 / 已完成
  private activeProjects(): Project[] {
    return this.projects.filter((p: Project) =>
      !isProjectDone(p) && !isProjectArchived(p) && !this.isOverdue(p) && this.typeMatches(p));
  }

  private overdueProjects(): Project[] {
    return this.projects.filter((p: Project) => this.isOverdue(p) && this.typeMatches(p));
  }

  private archivedProjects(): Project[] {
    return this.projects.filter((p: Project) => isProjectArchived(p) && this.typeMatches(p));
  }

  private doneProjects(): Project[] {
    return this.projects.filter((p: Project) => isProjectDone(p) && this.typeMatches(p));
  }

  // PR 1：挂靠日程与自动进度条（已完成日程 / 挂靠日程总数，零冗余子任务表）
  private linkedSchedulesOf(projectId: string): Schedule[] {
    const list: Schedule[] = [];
    for (const s of this.schedules) {
      if (s.projectId === projectId && s.status !== 'cancelled') {
        list.push(s);
      }
    }
    list.sort((a: Schedule, b: Schedule): number => {
      if (a.status === 'done' && b.status !== 'done') {
        return 1;
      }
      if (a.status !== 'done' && b.status === 'done') {
        return -1;
      }
      if (a.date !== b.date) {
        return a.date < b.date ? -1 : 1;
      }
      return 0;
    });
    return list;
  }

  private linkedDoneCount(list: Schedule[]): number {
    let n: number = 0;
    for (const s of list) {
      if (s.status === 'done') {
        n++;
      }
    }
    return n;
  }

  private linkedProgressKey(projectId: string): string {
    const list: Schedule[] = this.linkedSchedulesOf(projectId);
    const parts: string[] = [];
    for (const s of list) {
      parts.push(s.id + ':' + s.status + ':' + s.date);
    }
    return parts.join('|');
  }

  private completeLinkedSchedule(id: string): void {
    ScheduleStore.updateOne(id, 'user', (t: Schedule) => {
      if (t.status !== 'done') {
        t.status = 'done';
        t.completedAt = new Date().toISOString();
      }
    });
    this.refresh();
  }

  private postponeLinkedSchedule(s: Schedule, days: number): void {
    ScheduleStore.updateOne(s.id, 'user', (t: Schedule) => {
      t.date = addDaysToDateString(t.date, days);
    });
    this.refresh();
  }

  private setProjectStatus(id: string, nextStatus: string): void {
    ProjectStore.updateOne(id, 'user', (p: Project) => {
      p.status = nextStatus;
      if (nextStatus === 'done') {
        p.done = true;
        if (p.doneAt === '') {
          p.doneAt = new Date().toISOString();
        }
      } else {
        p.done = false;
        p.doneAt = '';
      }
    });
    if (nextStatus === 'archived' || nextStatus === 'done') {
      this.expandedId = '';
    }
    this.refresh();
  }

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
    for (const p of this.activeProjects()) {
      ids.push(p.id);
    }
    this.selectedIds = ids;
    this.selecting = ids.length > 0;
  }

  private deselectAll(): void {
    this.selectedIds = [];
    this.selecting = false;
  }

  // D-021③：从联动状态派生冲突列表（读 this.conflictsJson 保证依赖追踪）。
  // PR #11 审查修复③：复合键落地后冲突列表可能同时含项目/日程两类记录
  // （entityId 不再全局去重），项目页只展示解析为 'project' 的冲突
  private conflictList(): ConflictItem[] {
    if (this.conflictsJson === '') {
      return [];
    }
    const parsed: ConflictItem[] = JSON.parse(this.conflictsJson);
    const out: ConflictItem[] = [];
    for (const c of parsed) {
      if (entityResolved(c.entityType) === 'project') {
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
  private currentLocal(entityId: string): Project | null {
    for (const p of this.projects) {
      if (p.id === entityId) {
        return p;
      }
    }
    return null;
  }

  private conflictTitle(c: ConflictItem): string {
    const local: Project | null = this.currentLocal(c.entityId);
    if (local !== null) {
      return local.name;
    }
    if (c.localJson !== '') {
      const snap: Project = JSON.parse(c.localJson) as Project;
      return snap.name;
    }
    if (c.remoteJson !== '') {
      const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
      return r.name;
    }
    return c.entityId;
  }

  private conflictKindLabel(c: ConflictItem): string {
    if (c.kind === 'delete') {
      return '远端已删除，本地仍有记录';
    }
    if (c.remoteJson === '') {
      return '本地与远端版本不一致';
    }
    const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
    return r.deleted ? '本地与远端删除状态不一致' : '本地与远端版本不一致';
  }

  // 四选一：保留本地（rebase 重放）
  private resolveKeep(c: ConflictItem): void {
    ProjectStore.resolveKeepLocal(c.entityId);
    this.refresh();
    if (this.conflictList().length === 0) {
      this.conflictPanelOpen = false;
    }
  }

  // 四选一：采用远端（覆盖/删除本地）
  private resolveTake(c: ConflictItem): void {
    ProjectStore.resolveTakeRemote(c.entityId);
    this.refresh();
    if (this.conflictList().length === 0) {
      this.conflictPanelOpen = false;
    }
  }

  // 四选一：手动合并——展开本地卡片直接编辑，保存时走冲突感知 rebase（保留本地语义）
  private resolveMerge(c: ConflictItem): void {
    this.conflictPanelOpen = false;
    this.expandedId = c.entityId;
  }

  // 四选一：稍后处理
  private resolveLater(): void {
    this.conflictPanelOpen = false;
  }

  // 修改单个项目（D-021：走 updateOne 统一写路径——版本自增、Outbox、审计）
  private mutateProject(id: string, mutate: (p: Project) => void): void {
    ProjectStore.updateOne(id, 'user', mutate);
    this.refresh();
  }

  private changeProjectColor(id: string, color: string): void {
    this.mutateProject(id, (p: Project) => {
      p.color = color;
    });
  }

  private setHidden(id: string, hidden: boolean): void {
    this.mutateProject(id, (p: Project) => {
      p.hidden = hidden;
    });
  }

  private pickProjectDate(p: Project, isStart: boolean): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: parseDate(isStart ? p.startDate : p.endDate),
      onDateAccept: (value: Date) => {
        const s: string = formatDate(value);
        this.mutateProject(p.id, (t: Project) => {
          if (isStart) {
            t.startDate = s;
            if (t.endDate < s) {
              t.endDate = s;
            }
          } else {
            t.endDate = s;
            if (s < t.startDate) {
              t.startDate = s;
            }
          }
        });
      }
    });
  }

  // 抄送多选：加入/移除联系人
  private toggleCc(p: Project, name: string): void {
    this.mutateProject(p.id, (t: Project) => {
      const idx: number = t.cc.indexOf(name);
      if (idx >= 0) {
        t.cc.splice(idx, 1);
      } else {
        t.cc.push(name);
      }
    });
  }

  // 收纳卡片：新勾选的抄送目标自动发送（并入 ccSent 锁定，不可撤回；可再追加新人）
  private collapseCard(p: Project): void {
    const fresh: string[] = [];
    for (const name of p.cc) {
      if (p.ccSent.indexOf(name) < 0) {
        fresh.push(name);
      }
    }
    if (fresh.length > 0) {
      this.mutateProject(p.id, (t: Project) => {
        t.ccSent = t.ccSent.concat(fresh);
        t.cc = [];
      });
    }
    this.ccPickerId = '';
    this.expandedId = '';
  }

  private removeProject(id: string): void {
    if (this.expandedId === id) {
      this.expandedId = '';
    }
    ProjectStore.deleteOne(id, 'user');
    this.refresh();
  }

  // 删除前二次确认，防止误删
  private confirmRemove(p: Project): void {
    this.getUIContext().showAlertDialog({
      title: '删除项目',
      message: '确定删除「' + p.name + '」吗？删除后不可恢复。',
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
          this.removeProject(p.id);
        }
      }
    });
  }

  // Issue #4：标记完成（单卡详情内或批量）；已完成的跳过（updateOne 无 diff 即不写，天然幂等）
  private markDone(id: string): void {
    ProjectStore.updateOne(id, 'user', (p: Project) => {
      if (!p.done || p.status !== 'done') {
        p.done = true;
        p.status = 'done';
        p.doneAt = new Date().toISOString();
      }
    });
  }

  // Issue #4 / PR 1：恢复进行中
  private restoreDone(id: string): void {
    this.mutateProject(id, (p: Project) => {
      if (p.done || p.status !== 'active') {
        p.done = false;
        p.status = 'active';
        p.doneAt = '';
      }
    });
  }

  // ---------- 分组条目只读详情（超时/已完成：点击展开完整字段，不可修改，须先恢复） ----------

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

  private statusLabelOf(p: Project): string {
    const st: string = projectStatusOf(p);
    if (st === 'done' || p.done) {
      return '已完成';
    }
    if (st === 'paused') {
      return '已暂停（不提示逾期）';
    }
    if (st === 'archived') {
      return '已归档';
    }
    return this.isOverdue(p) ? '已超时' : '进行中';
  }

  private flagsLabel(p: Project): string {
    const parts: string[] = [];
    if (p.hidden) {
      parts.push('已隐藏');
    }
    if (p.byAgent) {
      parts.push('Agent 创建');
    }
    return parts.join('、');
  }

  // 超时条目恢复：截止日期顺延至今日（分组按日期派生，不改日期则恢复后仍落回超时组，无法编辑）
  private confirmRestoreOverdue(p: Project): void {
    const today: string = formatDate(new Date());
    this.getUIContext().showAlertDialog({
      title: '恢复项目',
      message: '将「' + p.name + '」的截止日期从 ' + p.endDate + ' 顺延至今天（' + today +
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
          this.restoreOverdue(p.id);
        }
      }
    });
  }

  private restoreOverdue(id: string): void {
    const today: string = formatDate(new Date());
    this.mutateProject(id, (t: Project) => {
      t.endDate = today;
      if (t.startDate > today) {
        t.startDate = today;
      }
    });
    this.sectionDetailId = '';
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
      ProjectStore.deleteOne(id, 'user');
    }
    this.deselectAll();
    this.refresh();
  }

  // 批量删除前二次确认
  private confirmBatchDelete(): void {
    this.getUIContext().showAlertDialog({
      title: '删除项目',
      message: '确定删除选中的 ' + this.selectedIds.length + ' 个项目吗？删除后不可恢复。',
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

  // 清空已完成前二次确认
  private confirmClearDone(): void {
    this.getUIContext().showAlertDialog({
      title: '清空已完成',
      message: '确定删除全部 ' + this.doneProjects().length + ' 个已完成项目吗？删除后不可恢复。',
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

  // Issue #4：清空已完成——走 deleteOne 统一删除路径（同步 + 审计一致），存储文件随全量重写自然缩小
  private clearDone(): void {
    const ids: string[] = [];
    for (const p of this.doneProjects()) {
      ids.push(p.id);
    }
    for (const id of ids) {
      ProjectStore.deleteOne(id, 'user');
    }
    this.refresh();
  }

  // 清除超时前二次确认
  private confirmClearOverdue(): void {
    this.getUIContext().showAlertDialog({
      title: '清除超时',
      message: '确定删除全部 ' + this.overdueProjects().length + ' 个' +
        ('超时项目') + '吗？删除后不可恢复。',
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

  // 清除全部超时——与清空已完成同路径（deleteOne 统一删除，同步 + 审计一致）
  private clearOverdue(): void {
    const ids: string[] = [];
    for (const p of this.overdueProjects()) {
      ids.push(p.id);
    }
    for (const id of ids) {
      ProjectStore.deleteOne(id, 'user');
    }
    this.refresh();
  }

  private addProject(): void {
    if (this.newName.trim() === '' || this.newStart === '') {
      return;
    }
    // 日程 = 单日：起止同日；项目 = 跨天：需显式结束日
    const end: string = this.newEnd;
    if (end === '' || end < this.newStart) {
      return;
    }
    // PR #11 审查修复⑤：UUID 生成 ID（保留 'p-' 前缀）——Date.now() 在快速连续
    // 创建时会同毫秒碰撞；UUID 无时间依赖，已有 ID 不受影响
    const p: Project = new Project('p-' + SyncStore.newId(), this.newName.trim(), this.newDesc.trim(),
      this.newColor, this.newStart, end, false, [], [], false);
    ProjectStore.createOne(p, 'user');
    this.newName = '';
    this.newDesc = '';
    this.newStart = '';
    this.newEnd = '';
    this.showForm = false;
    this.refresh();
  }

  private pickDate(isStart: boolean): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: new Date(),
      onDateAccept: (value: Date) => {
        const s: string = formatDate(value);
        if (isStart) {
          this.newStart = s;
          if (this.newEnd !== '' && this.newEnd < s) {
            this.newEnd = s;
          }
        } else {
          this.newEnd = s;
          if (this.newStart !== '' && s < this.newStart) {
            this.newStart = s;
          }
        }
      }
    });
  }

  // Issue #4：左上复选框（玻璃风：空心圆 ↔ 实心勾选）
  @Builder
  selectBox(p: Project) {
    Stack() {
      Circle({ width: 18, height: 18 })
        .fill(this.isSelected(p.id) ? ThemeStore.accent(this.themeId) : Color.Transparent)
        .stroke(this.isSelected(p.id) ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_glass_border'))
        .strokeWidth(1.5)
      if (this.isSelected(p.id)) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(11)
          .fontColor([ThemeStore.onAccent(this.themeId)])
      }
    }
    .width(22)
    .height(22)
    .onClick(() => this.toggleSelect(p.id))
  }

  // 超时项折叠分组——超时日程/超时项目与主列表分离展示；单项删除 + 整组清除
  @Builder
  overdueSection() {
    if (this.overdueProjects().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showOverdue ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('超时 ' + this.overdueProjects().length + ' 项')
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
        ForEach(this.overdueProjects(), (p: Project) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
                  .fontSize(13)
                  .fontColor([$r('app.color.gnx_error')])
                Text(p.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                Text('超时 ' + this.overdueDays(p) + ' 天')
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
                  .onClick(() => this.confirmRemove(p))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === p.id ? '' : p.id;
              })
            }

            if (this.sectionDetailId === p.id) {
              this.readOnlyDetail(p)
            }
          }
          .width('100%')
        }, (p: Project) => p.id + '-' + p.name + '-' + p.endDate + '-' + (this.sectionDetailId === p.id))
      }
    }
  }

  // Issue #4：(已完成)折叠分组——仅项目栏可见；单项恢复 + 整组清空
  @Builder
  doneSection() {
    if (this.doneProjects().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showDone ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('已完成 ' + this.doneProjects().length + ' 项')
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
        ForEach(this.doneProjects(), (p: Project) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle'))
                  .fontSize(13)
                  .fontColor([$r('app.color.gnx_success')])
                Text(p.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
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
                  .onClick(() => this.restoreDone(p.id))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === p.id ? '' : p.id;
              })
            }

            if (this.sectionDetailId === p.id) {
              this.readOnlyDetail(p)
            }
          }
          .width('100%')
        }, (p: Project) => p.id + '-' + p.name + '-' + p.doneAt + '-' + (this.sectionDetailId === p.id))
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
  readOnlyDetail(p: Project) {
    Column({ space: 5 }) {
      Text('完整信息（只读）——如需修改，请先恢复')
        .fontSize(10)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
      this.detailField('状态', this.statusLabelOf(p) + (!p.done && this.isOverdue(p) ?
        '（超时 ' + this.overdueDays(p) + ' 天）' : ''))
      this.detailField('起止日期',
        p.startDate + ' 至 ' + p.endDate)
      this.detailField('备注', p.desc)
      this.detailField('抄送', ccLabel(p))
      this.detailField('已发送', ccSentLabel(p))
      this.detailColorField(p.color)
      this.detailField('标记', this.flagsLabel(p))
      if (p.done) {
        this.detailField('完成时间', this.formatIso(p.doneAt))
      }
      this.detailField('更新时间', this.formatIso(p.updatedAt))
      this.detailField('版本', 'v' + p.revision)
      Row({ space: 8 }) {
        if (!p.done) {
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
              this.markDone(p.id);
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
            .onClick(() => this.confirmRestoreOverdue(p))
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
              this.restoreDone(p.id);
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
          .onClick(() => this.confirmRemove(p))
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

  // PR 1：已归档分组（日历/首页不可见且不提示逾期，仅在项目页可查看并一键恢复）
  @Builder
  archivedSection() {
    if (this.archivedProjects().length > 0) {
      MacFloat({ lift: -1, radius: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showArchived ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('已归档 ' + this.archivedProjects().length + ' 项')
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
          this.showArchived = !this.showArchived;
        })
      }

      if (this.showArchived) {
        ForEach(this.archivedProjects(), (p: Project) => {
          Column({ space: 6 }) {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 8 }) {
                Circle({ width: 7, height: 7 })
                  .fill(p.color)
                Text(p.name)
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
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
                  .onClick(() => this.setProjectStatus(p.id, 'active'))
                }
              }
              .width('100%')
              .constraintSize({ minHeight: 34 })
              .padding({ left: 12, right: 6 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.sectionDetailId = this.sectionDetailId === p.id ? '' : p.id;
              })
            }

            if (this.sectionDetailId === p.id) {
              this.readOnlyDetail(p)
            }
          }
          .width('100%')
        }, (p: Project) => p.id + '-' + p.name + '-' + projectStatusOf(p) + '-' + (this.sectionDetailId === p.id))
      }
    }
  }

  // PR 1：自动进度条（已完成挂靠日程 / 挂靠日程总数）
  @Builder
  progressBarRow(p: Project) {
    if (this.linkedSchedulesOf(p.id).length > 0) {
      Column({ space: 4 }) {
        Row() {
          Text('日程进度')
            .fontSize(10)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Blank()
          Text(this.linkedDoneCount(this.linkedSchedulesOf(p.id)) + ' / ' + this.linkedSchedulesOf(p.id).length)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(isProjectPaused(p) ? ThemeStore.textSecondary(this.textLight) : p.color)
        }
        .width('100%')

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(5)
            .borderRadius(2.5)
            .backgroundColor($r('app.color.gnx_glass_border'))
          Row()
            .width(Math.round(this.linkedDoneCount(this.linkedSchedulesOf(p.id)) * 100 /
              Math.max(1, this.linkedSchedulesOf(p.id).length)) + '%')
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(isProjectPaused(p) ? ThemeStore.textTertiary(this.textLight) : p.color)
        }
        .width('100%')
        .height(5)
      }
      .width('100%')
    }
  }

  // PR 1：展开卡内状态切换 + 检查清单（挂靠日程快捷「完成 / 延期 +1天」）
  @Builder
  statusAndChecklistSection(p: Project) {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text('状态')
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .width(34)
        ForEach(['active', 'paused', 'archived'], (st: string) => {
          MacFloat({ radius: 12 }) {
            Row() {
              Text(projectStatusLabel(st))
                .fontSize(10)
                .fontWeight(projectStatusOf(p) === st ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(projectStatusOf(p) === st ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
            }
            .padding({ left: 10, right: 10 })
            .height(24)
            .justifyContent(FlexAlign.Center)
            .borderRadius(12)
            .backgroundColor(projectStatusOf(p) === st ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
            .onClick(() => this.setProjectStatus(p.id, st))
          }
        }, (st: string) => st + '-' + (projectStatusOf(p) === st))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.linkedSchedulesOf(p.id).length > 0) {
        Column({ space: 6 }) {
          this.progressBarRow(p)
          Text('检查清单（挂靠日程）')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
          ForEach(this.linkedSchedulesOf(p.id), (s: Schedule) => {
            Row({ space: 8 }) {
              if (s.status === 'done') {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(14)
                  .fontColor([$r('app.color.gnx_success')])
              } else {
                Circle({ width: 14, height: 14 })
                  .fill(Color.Transparent)
                  .stroke(p.color)
                  .strokeWidth(1.5)
              }
              Column({ space: 2 }) {
                Text(s.name)
                  .fontSize(12)
                  .fontColor(s.status === 'done' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
                  .decoration({ type: s.status === 'done' ? TextDecorationType.LineThrough : TextDecorationType.None })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(formatShort(s.date) + (scheduleCountdownLabel(s, isProjectPaused(p) || isProjectArchived(p)) !== ''
                  ? ' · ' + scheduleCountdownLabel(s, isProjectPaused(p) || isProjectArchived(p)) : ''))
                  .fontSize(9)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (s.status !== 'done') {
                MacFloat({ radius: 11 }) {
                  Row() {
                    Text('完成')
                      .fontSize(10)
                      .fontColor($r('app.color.gnx_success'))
                  }
                  .padding({ left: 8, right: 8 })
                  .height(22)
                  .borderRadius(11)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.completeLinkedSchedule(s.id))
                }
                MacFloat({ radius: 11 }) {
                  Row() {
                    Text('延期+1天')
                      .fontSize(10)
                      .fontColor(ThemeStore.textSecondary(this.textLight))
                  }
                  .padding({ left: 8, right: 8 })
                  .height(22)
                  .borderRadius(11)
                  .backgroundColor($r('app.color.gnx_glass_border'))
                  .onClick(() => this.postponeLinkedSchedule(s, 1))
                }
              }
            }
            .width('100%')
            .padding({ left: 10, right: 8, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
          }, (s: Schedule) => s.id + '-' + s.status + '-' + s.date + '-' + s.name)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  pausedCardBg(color: string) {
    DashedHatchBackdrop({
      hatchColor: color,
      borderRadiusValue: 16,
      lineGap: 13,
      dashLength: 5.5,
      dashSpace: 4,
      lineWidth: 1.4,
      bgAlpha: 0.05,
      strokeAlpha: 0.30
    })
  }

  // 大卡：紧凑态点开展开设置（暂停态使用样式 A：45° 斜向虚线填充 + 虚线边框；
  // PR 2：有关联文件/笔记时左侧一体展开方案 2 磨砂书脊轨，无关联时保持原样零噪音）
  @Builder
  projectCard(p: Project) {
    if (isProjectPaused(p)) {
      Column() {
        Column() {
          LinkedSpineFrame({
            itemColor: p.color,
            count: projectLinkedCount(p),
            spineWidth: 38,
            compact: false,
            radius: 16,
            onOpenSpine: (): void => {
              this.onOpenLinkedResources(p.id, false);
            }
          }) {
            if (this.expandedId === p.id) {
              this.expandedCard(p)
            } else {
              this.collapsedCard(p)
            }
          }
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor(this.textLight === '1' ? '#B81C1C1E' : '#C8FFFFFF')
      }
      .width('100%')
      .borderRadius(16)
      .background(this.pausedCardBg(p.color))
      .border({ width: 1.2, color: p.color, style: BorderStyle.Dashed })
      .clip(true)
    } else if (projectLinkedCount(p) > 0) {
      GlassCard({ interactive: this.expandedId !== p.id, flush: true }) {
        LinkedSpineFrame({
          itemColor: p.color,
          count: projectLinkedCount(p),
          spineWidth: 38,
          compact: false,
          radius: 16,
          onOpenSpine: (): void => {
            this.onOpenLinkedResources(p.id, false);
          }
        }) {
          if (this.expandedId === p.id) {
            this.expandedCard(p)
          } else {
            this.collapsedCard(p)
          }
        }
      }
    } else {
      GlassCard({ interactive: this.expandedId !== p.id }) {
        if (this.expandedId === p.id) {
          this.expandedCard(p)
        } else {
          this.collapsedCard(p)
        }
      }
    }
  }

  // 紧凑态：复选框 + 色条 + 名称 + 徽章 + 内容 + 日期，整卡点击展开
  @Builder
  collapsedCard(p: Project) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        this.selectBox(p)
        if (projectLinkedCount(p) === 0) {
          Column()
            .width(4)
            .height(52)
            .borderRadius(2)
            .backgroundColor(p.color)
        }
        Column({ space: 5 }) {
          Row({ space: 8 }) {
            Text(p.name)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.conflictForEntity(p.id) !== null) {
              Text('冲突')
                .fontSize(9)
                .fontColor('#FF3B30')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (isProjectPaused(p)) {
              Text('已暂停 · 不提示逾期')
                .fontSize(9)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (this.isOverdue(p)) {
              Text('超时 ' + this.overdueDays(p) + ' 天')
                .fontSize(9)
                .fontColor($r('app.color.gnx_error'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (p.byAgent) {
              Text('Agent 分配')
                .fontSize(9)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (p.ccSent.length > 0) {
              Row({ space: 3 }) {
                SymbolGlyph($r('sys.symbol.paperplane'))
                  .fontSize(9)
                  .fontColor([ThemeStore.accent(this.themeId)])
                Text('已抄送')
                  .fontSize(9)
                  .fontColor(ThemeStore.accent(this.themeId))
              }
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
            }
            if (p.hidden) {
              Text('已隐藏')
                .fontSize(9)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }
          }
          .width('100%')

          if (p.desc !== '') {
            Text(p.desc)
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Text((formatShort(p.startDate) + ' – ' + formatShort(p.endDate))
            + (p.cc.length > 0 ? ' · 抄送：' + ccLabel(p)
              : (p.ccSent.length > 0 ? ' · 已抄送：' + ccSentLabel(p) : '')))
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          this.progressBarRow(p)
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
      this.expandedId = p.id;
    })
  }

  // 展开态：颜色 / 名称 / 内容 / 日期 / 抄送 / 隐藏 / 删除
  @Builder
  expandedCard(p: Project) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        if (projectLinkedCount(p) === 0) {
          Column()
            .width(4)
            .height(44)
            .borderRadius(2)
            .backgroundColor(p.color)
        }
        Row({ space: 8 }) {
          Text(p.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.conflictForEntity(p.id) !== null) {
            Text('冲突')
              .fontSize(9)
              .fontColor('#FF3B30')
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          if (this.isOverdue(p)) {
            Text('超时 ' + this.overdueDays(p) + ' 天')
              .fontSize(9)
              .fontColor($r('app.color.gnx_error'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          if (p.byAgent) {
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
            this.collapseCard(p);
          })
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')

      Row({ space: 8 }) {
        ForEach(PRESET_COLORS, (c: string) => {
          MacFloat({ lift: -1, radius: 13, showShadow: false }) {
            Stack() {
              Circle({ width: 18, height: 18 })
                .fill(c)
              if (p.color === c) {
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
            .onClick(() => this.changeProjectColor(p.id, c))
          }
        }, (c: string) => c + '-' + (p.color === c))
        RainbowColorButton({
          currentColor: p.color,
          presetColors: PRESET_COLORS,
          dotSize: 18,
          hitSize: 26,
          allowDefault: false,
          defaultLabel: '默认色',
          onColorPicked: (hexColor: string): void => {
            if (hexColor !== '') {
              this.changeProjectColor(p.id, hexColor);
            }
          }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      TextInput({ text: p.name, placeholder: '项目名称' })
        .fontSize(13)
        .placeholderFont({ size: 12 })
        .height(38)
        .padding({ left: 12, right: 12 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(10)
        .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
          t.name = v;
        }))

      TextArea({ text: p.desc, placeholder: '任务内容（可选）' })
        .fontSize(13)
        .constraintSize({ minHeight: 38, maxHeight: 160 })
        .padding({ left: 12, right: 12 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(10)
        .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
          t.desc = v;
        }))

      Row({ space: 10 }) {
        Text('日期')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Row() {
          Text(formatShort(p.startDate))
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => this.pickProjectDate(p, true))
        Text('至')
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
        Row() {
          Text(formatShort(p.endDate))
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => this.pickProjectDate(p, false))
      }
      .width('100%')

      // 抄送目标：可多选联系人；收纳卡片后自动发送给 TA 们的 GNX；已发送的不可再选
      if (p.ccSent.length > 0) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.paperplane'))
            .fontSize(12)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('已抄送 ' + ccSentLabel(p))
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('已发送 · 不可撤回')
            .fontSize(9)
            .fontColor(ThemeStore.accent(this.themeId))
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .height(34)
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
      }

      Row({ space: 8 }) {
        Text('抄送')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
        Row({ space: 5 }) {
          Text(p.cc.length === 0
            ? (p.ccSent.length > 0 ? '追加联系人' : '选择联系人（可多选）') : ccLabel(p))
            .fontSize(12)
            .fontColor(p.cc.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph(this.ccPickerId === p.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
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
          this.ccPickerId = this.ccPickerId === p.id ? '' : p.id;
        })
      }
      .width('100%')

      if (this.ccPickerId === p.id) {
        Column({ space: 5 }) {
          ForEach(this.contacts, (c: Contact) => {
            Row({ space: 10 }) {
              Circle({ width: 7, height: 7 })
                .fill(p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0
                  ? p.color : $r('app.color.gnx_glass_border'))
              Text(c.name)
                .fontSize(12)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .layoutWeight(1)
                .maxLines(1)
              if (p.ccSent.indexOf(c.name) >= 0) {
                Text('已发送')
                  .fontSize(9)
                  .fontColor(ThemeStore.accent(this.themeId))
              } else {
                Text(c.title)
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              if (p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0) {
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
              if (p.ccSent.indexOf(c.name) < 0) {
                this.toggleCc(p, c.name);
              }
            })
          }, (c: Contact) => c.id + '-' + c.name + '-' + (p.cc.indexOf(c.name) >= 0) + '-' + (p.ccSent.indexOf(c.name) >= 0))
          Text('收纳卡片后自动发送，已发送的联系人不可再选')
            .fontSize(9)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
        }
        .width('100%')
      }

      Row({ space: 10 }) {
        Text('在日历与任务栏隐藏')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: p.hidden })
          .selectedColor(ThemeStore.accent(this.themeId))
          .width(34)
          .height(19)
          .onChange((isOn: boolean) => this.setHidden(p.id, isOn))
      }
      .width('100%')

      this.statusAndChecklistSection(p)

      Row({ space: 8 }) {
        MacFloat({ radius: 15 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.link'))
              .fontSize(12)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(projectLinkedCount(p) > 0 ? '关联资料 (' + projectLinkedCount(p) + ')' : '关联文件/笔记')
              .fontSize(11)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .padding({ left: 12, right: 12 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.onOpenLinkedResources(p.id, projectLinkedCount(p) === 0);
          })
        }
        Blank()
        if (!p.done) {
          MacFloat({ radius: 15 }) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.checkmark_circle'))
                .fontSize(13)
                .fontColor([$r('app.color.gnx_success')])
              Text('完成')
                .fontSize(12)
                .fontColor($r('app.color.gnx_success'))
            }
            .padding({ left: 14, right: 14 })
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(15)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.markDone(p.id);
              this.expandedId = '';
              this.refresh();
            })
          }
        }
        MacFloat({ radius: 15 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(13)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
            Text('删除项目')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .padding({ left: 14, right: 14 })
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.confirmRemove(p))
        }
      }
      .width('100%')
    }
    .width('100%')
  }

  // D-021③：单条冲突卡——本地 vs 远端并排对比 + 四选一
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
    if (this.localExists(c.entityId)) {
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
      Text(this.localField(c.entityId, 'dates'))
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

  // 本地当前记录是否存在 / 取字段（避免在 UI 里用非空断言）
  private localExists(entityId: string): boolean {
    return this.currentLocal(entityId) !== null;
  }

  private localField(entityId: string, field: string): string {
    const p: Project | null = this.currentLocal(entityId);
    if (p === null) {
      return '';
    }
    if (field === 'name') {
      return p.name;
    }
    if (field === 'desc') {
      return p.desc;
    }
    return formatShort(p.startDate) + ' – ' + formatShort(p.endDate);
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
      Text(this.remoteField(c, 'dates'))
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

  // 远端字段取值（墓碑或缺失字段的容错展示）
  private remoteField(c: ConflictItem, field: string): string {
    if (c.remoteJson === '') {
      return '';
    }
    const r: RemoteTaskRecord = JSON.parse(c.remoteJson) as RemoteTaskRecord;
    if (r.deleted) {
      return field === 'name' ? '（远端已删除此任务）' : '';
    }
    if (field === 'name') {
      return r.name === '' ? '（未命名）' : r.name;
    }
    if (field === 'desc') {
      return r.desc;
    }
    return formatShort(r.startDate) + ' – ' + formatShort(r.endDate);
  }

  @Builder
  addForm() {
    GlassCard() {
      Column({ space: 12 }) {
        Text('新建项目')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .width('100%')

        TextInput({ placeholder: '项目名称', text: this.newName })
          .fontSize(13)
          .placeholderFont({ size: 12 })
          .height(38)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newName = v;
          })

        TextInput({ placeholder: '任务内容（可选）', text: this.newDesc })
          .fontSize(13)
          .height(38)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newDesc = v;
          })

        Text('颜色')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .width('100%')
        Row({ space: 10 }) {
          ForEach(PRESET_COLORS, (c: string) => {
            MacFloat({ lift: -1, radius: 14, showShadow: false }) {
              Stack() {
                Circle({ width: 22, height: 22 })
                  .fill(c)
                if (this.newColor === c) {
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
                this.newColor = c;
              })
            }
          }, (c: string) => c + '-' + (this.newColor === c))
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
          MacFloat({ radius: 16 }) {
            Row() {
              Text(this.newStart === '' ? '开始日期' : formatShort(this.newStart))
                .fontSize(12)
                .fontColor(this.newStart === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 12, right: 12 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.pickDate(true))
          }
          Text('至')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          MacFloat({ radius: 16 }) {
            Row() {
              Text(this.newEnd === '' ? '结束日期' : formatShort(this.newEnd))
                .fontSize(12)
                .fontColor(this.newEnd === '' ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 12, right: 12 })
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.pickDate(false))
          }
        }
        .width('100%')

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
            .onClick(() => this.addProject())
          }
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('项目')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Blank()
        if (this.selecting) {
          // Issue #4：复选模式下右上角批量操作栏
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
          MacFloat({ radius: 15 }) {
            Row({ space: 6 }) {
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
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      if (this.showForm) {
        this.addForm()
      }

      // D-021③：冲突横幅——有未决冲突时始终可见，点击展开处理面板
      // （onClick 挂内部 Row：自定义组件不能链式 onClick）
      if (this.conflictList().length > 0) {
        GlassCard() {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(15)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.conflictList().length + ' 条同步冲突待处理')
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

      ForEach(this.activeProjects(), (p: Project) => {
        this.projectCard(p)
      }, (p: Project) => p.id + '-' + p.color + '-' + p.startDate + '-' + p.endDate + '-' + projectStatusOf(p) + '-' + p.cc.join(',') + '-' + p.ccSent.join(',') + '-' + p.hidden + '-' + p.linkedNoteIds.join(',') + '|' + p.linkedFilePaths.join(',') + '-' + this.linkedProgressKey(p.id) + '-' + (this.expandedId === p.id) + '-' + (this.ccPickerId === p.id) + '-' + (this.conflictForEntity(p.id) !== null) + '-' + (this.selectedIds.indexOf(p.id) >= 0))

      // 超时项折叠分组（日程栏/项目栏同构）
      this.overdueSection()

      // PR 1：已归档折叠分组（日历/首页隐藏，不提示逾期）
      this.archivedSection()

      // Issue #4：已完成折叠分组（仅项目栏可见，任务栏/日历/首页不再显示已完成项）
      this.doneSection()

      if (this.activeProjects().length === 0 && this.overdueProjects().length === 0 &&
        this.archivedProjects().length === 0 && this.doneProjects().length === 0 && !this.showForm) {
        Text('暂无项目，点右上角 + 新建')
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
