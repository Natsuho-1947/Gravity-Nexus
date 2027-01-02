import { Project, ProjectStore, parseDate, formatDate, formatShort, ccLabel, ccSentLabel, isSchedule, projectStatusOf, isProjectArchived, isProjectPaused, PRESET_COLORS } from '../model/Project';
import { DashedHatchBackdrop } from '../components/DashedHatchBackdrop';
import { Schedule, ScheduleStore } from '../model/Schedule';
import { CalendarSync } from '../model/CalendarSync';
import { Contact, ContactStore } from '../model/Contact';
import { loadProjectsAndSchedules, isStandaloneSchedule, questUpdate, questMarkDone, questDelete } from '../model/UnifiedTasks';
import { common } from '@kit.AbilityKit';
import { MapLauncher, MapLaunchResult } from '../model/MapLauncher';
import { MacFloat } from '../components/MacFloat';
import { RainbowColorButton } from '../components/RainbowColorButton';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';

class WeekRow {
  days: number[] = [];
  startDay: number = 0;
  endDay: number = 0;
}

// 月份带中的一项（List 条带中的一格）
class MonthItem {
  year: number = 0;
  month: number = 0; // 1-12
}

// 右侧任务栏渲染项：关联到可见项目的日程紧跟在父项目下方并带拐弯箭头
class QuestRowItem {
  item: Project;
  isLinkedChild: boolean = false;
  parentId: string = '';
  parentColor: string = '';

  constructor(item: Project, isLinkedChild: boolean = false, parentId: string = '', parentColor: string = '') {
    this.item = item;
    this.isLinkedChild = isLinkedChild;
    this.parentId = parentId;
    this.parentColor = parentColor;
  }
}

@Component
export struct CalendarPage {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @State viewYear: number = 2026; // 浏览中的月份（拨动后头部显示）
  @State viewMonth: number = 11; // 1-12
  @State showPlan: boolean = true;
  @State questExpanded: boolean = true;
  @State questExpandedId: string = ''; // 任务栏中展开详情的任务
  @State showHidden: boolean = false; // 任务栏「已隐藏」分组展开
  @State ccPickerId: string = ''; // 正在打开抄送下拉的任务
  @State selecting: boolean = false; // Issue #4：任务栏复选模式（勾选任一条目进入）
  @State selectedIds: string[] = []; // 已勾选任务 id
  @State contacts: Contact[] = [];
  @State projects: Project[] = [];
  private scheduleProjectLinks: Map<string, string> = new Map<string, string>();
  private projectStatusById: Map<string, string> = new Map<string, string>();
  @State selectedDate: string = ''; // 月视图点选的日期（YYYY-MM-DD，空 = 未打开当日详情）
  @State mapMsg: string = ''; // PR #21：日历地图跳转降级提示
  @State tapX: number = 0; // 点选位置在页面内的坐标（vp，卡片缩放原点）
  @State tapY: number = 0;
  private pageW: number = -1; // 页面尺寸（vp，openDay 时测量；-1 = 测量失败）
  private pageH: number = -1;
  private readonly CARD_W: number = 340; // 当日详情卡固定尺寸，缩放原点按此换算
  private readonly CARD_H: number = 380;
  private months: MonthItem[] = []; // 月份带：今日 ±monthSpan 个月，居中为今日所在月
  private listController: ListScroller = new ListScroller();
  private readonly monthSpan: number = 12;
  private readonly centerIndex: number = 12; // 今日所在月在月份带中的索引
  private viewIndex: number = this.centerIndex; // 当前居中的月份索引（箭头步进/吸附用）
  private initialCentered: boolean = false; // 首次布局后是否已把今日所在月居中
  @State private stripReady: boolean = false; // 条带完成初始居中后才显示（遮住无 initialIndex 的开场跳变）
  @State private swiperH: number = 0; // 月份带可视高度（vp），随窗口大小变化

  // 全屏/大窗口用宽行距大字号；小窗口保持紧凑行距
  private isWide(): boolean {
    return this.swiperH >= 600;
  }

  private dayRowH(): number {
    return this.isWide() ? 50 : 34;
  }

  private dayFont(): number {
    return this.isWide() ? 17 : 13;
  }

  private monthLabelFont(): number {
    return this.isWide() ? 14 : 12;
  }

  private todayDiameter(): number {
    return this.isWide() ? 38 : 30;
  }

  private blockSpace(): number {
    return this.isWide() ? 8 : 2;
  }

  private segRowH(): number {
    return this.isWide() ? 18 : 15;
  }

  private segBarH(): number {
    return this.isWide() ? 14 : 12;
  }

  private segFont(): number {
    return this.isWide() ? 9 : 8;
  }

  private weekLabelFont(): number {
    return this.isWide() ? 15 : 11;
  }

  // 相邻月份的间距：细线两侧各留一半，大窗口明显隔开
  private stripGap(): number {
    return this.isWide() ? 48 : 16;
  }

  // 头部圆形按钮尺寸（返回今日/前后月箭头）：全屏放大
  private headerBtnSize(): number {
    return this.isWide() ? 34 : 26;
  }

  // 头部箭头图标字号
  private headerIconFont(): number {
    return this.isWide() ? 18 : 14;
  }

  // 「返回今日」文字字号
  private backTodayFont(): number {
    return this.isWide() ? 13 : 10;
  }

  // 顶/底渐隐遮罩高度（vp）：大窗口更高，把预览的外半侧渐隐掉
  private fadeH(): number {
    return this.isWide() ? 140 : 60;
  }

  // 首次布局完成后把今日所在月居中（无动画，避免开场闪现最早的月份）；完成后揭示条带
  private centerInitially(): void {
    if (this.initialCentered) {
      return;
    }
    this.initialCentered = true;
    try {
      this.listController.scrollToIndex(this.centerIndex, false, ScrollAlign.CENTER);
    } finally {
      this.stripReady = true;
    }
  }

  // 滚动到指定月份并居中（箭头 / 返回今日共用）
  private scrollToListIndex(idx: number): void {
    const target: number = Math.max(0, Math.min(this.months.length - 1, idx));
    this.viewIndex = target;
    this.listController.scrollToIndex(target, true, ScrollAlign.CENTER);
  }

  // 停稳后吸附：取条带中心最近的月份，未正居中则动画回中（滑到哪个月份就稳定居中）
  private snapToNearest(): void {
    try {
      const utils = this.getUIContext().getComponentUtils();
      const stripRect = utils.getRectangleById('calStrip');
      const centerY: number = stripRect.windowOffset.y + stripRect.size.height / 2;
      let bestIdx: number = -1;
      let bestDist: number = Number.MAX_VALUE;
      for (let i = 0; i < this.months.length; i++) {
        try {
          const cellRect = utils.getRectangleById('monthCell-' + i);
          const dist: number = Math.abs(cellRect.windowOffset.y + cellRect.size.height / 2 - centerY);
          if (dist < bestDist) {
            bestDist = dist;
            bestIdx = i;
          }
        } catch (e) {
          // 懒加载尚未渲染的月份：无矩形可查，跳过
        }
      }
      if (bestIdx < 0) {
        return;
      }
      this.viewIndex = bestIdx;
      this.viewYear = this.months[bestIdx].year;
      this.viewMonth = this.months[bestIdx].month;
      if (bestDist > 4) {
        this.listController.scrollToIndex(bestIdx, true, ScrollAlign.CENTER);
      }
    } catch (err) {
      // 测量失败时保持原位
    }
  }

  // 量月份带高度（vp）：Area.height 类型为 Length（可能非 number 导致 Number() 得 NaN），改走 componentUtils 的 px 自洽换算
  private syncStripHeight(): void {
    try {
      const ui = this.getUIContext();
      const rect = ui.getComponentUtils().getRectangleById('calStrip');
      this.swiperH = ui.px2vp(rect.size.height);
    } catch (err) {
      // 测量失败保持原值
    }
  }

  private readonly weekLabels: string[] = ['一', '二', '三', '四', '五', '六', '日'];
  // PR #14 P2-2：数据变更 tick——下行同步/迁移/他页写操作落盘后广播；
  // 日历页挂载期间重载合并读，任务栏/月视图条带随之刷新
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;

  private reloadProjectsAndLinks(): void {
    const linkMap: Map<string, string> = new Map<string, string>();
    const schedules: Schedule[] = ScheduleStore.load();
    for (const s of schedules) {
      if (s.id !== '' && s.projectId !== '') {
        linkMap.set(s.id, s.projectId);
      }
    }
    const statusMap: Map<string, string> = new Map<string, string>();
    for (const proj of ProjectStore.load()) {
      statusMap.set(proj.id, projectStatusOf(proj));
    }
    this.scheduleProjectLinks = linkMap;
    this.projectStatusById = statusMap;
    this.projects = loadProjectsAndSchedules();
  }

  private isArchivedItem(p: Project): boolean {
    if (isProjectArchived(p)) {
      return true;
    }
    const pid: string | undefined = this.scheduleProjectLinks.get(p.id);
    if (pid !== undefined && this.projectStatusById.get(pid) === 'archived') {
      return true;
    }
    return false;
  }

  private isPausedItem(p: Project): boolean {
    if (isProjectPaused(p)) {
      return true;
    }
    const pid: string | undefined = this.scheduleProjectLinks.get(p.id);
    if (pid !== undefined && this.projectStatusById.get(pid) === 'paused') {
      return true;
    }
    return false;
  }

  private onDataTick(): void {
    this.reloadProjectsAndLinks();
  }

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    this.reloadProjectsAndLinks();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    CalendarSync.ensureAutoSync(ScheduleStore.load());
    const now: Date = new Date();
    this.viewYear = now.getFullYear();
    this.viewMonth = now.getMonth() + 1;
    this.months = [];
    for (let off = -this.monthSpan; off <= this.monthSpan; off++) {
      const d: Date = new Date(now.getFullYear(), now.getMonth() + off, 1);
      const mi: MonthItem = new MonthItem();
      mi.year = d.getFullYear();
      mi.month = d.getMonth() + 1;
      this.months.push(mi);
    }
    // 首页「今日行程」跳转交接：直接打开指定日期的当日详情
    const pendingDay: string | undefined = AppStorage.get<string>('gnx_pending_day');
    if (pendingDay !== undefined && pendingDay !== '') {
      AppStorage.setOrCreate<string>('gnx_pending_day', '');
      this.selectedDate = pendingDay;
    }
  }

  private daysInMonth(y: number, m: number): number {
    return new Date(y, m, 0).getDate();
  }

  // 周一为首列时，月初的空白数
  private leadingBlanks(y: number, m: number): number {
    const wd: number = new Date(y, m - 1, 1).getDay(); // 0=周日
    return (wd + 6) % 7;
  }

  private isToday(y: number, m: number, day: number): boolean {
    const now: Date = new Date();
    return now.getFullYear() === y
      && (now.getMonth() + 1) === m
      && now.getDate() === day;
  }

  // 浏览月是否为今日所在月（决定「返回今日」按钮显隐）
  private isViewingToday(): boolean {
    const now: Date = new Date();
    return this.viewYear === now.getFullYear() && this.viewMonth === now.getMonth() + 1;
  }

  // 逐周拆分某月日期，0 表示空白
  private weeks(y: number, m: number): WeekRow[] {
    const dim: number = this.daysInMonth(y, m);
    const lead: number = this.leadingBlanks(y, m);
    const total: number = lead + dim;
    const weekCount: number = Math.ceil(total / 7);
    const rows: WeekRow[] = [];
    for (let w = 0; w < weekCount; w++) {
      const row: WeekRow = new WeekRow();
      for (let d = 0; d < 7; d++) {
        const cell: number = w * 7 + d;
        const day: number = cell < lead || cell >= total ? 0 : cell - lead + 1;
        row.days.push(day);
        if (day > 0) {
          if (row.startDay === 0) {
            row.startDay = day;
          }
          row.endDay = day;
        }
      }
      rows.push(row);
    }
    return rows;
  }

  // 项目与某月是否有交集
  private inMonth(p: Project, y: number, m: number): boolean {
    const start: Date = parseDate(p.startDate);
    const end: Date = parseDate(p.endDate);
    const monthStart: Date = new Date(y, m - 1, 1);
    const monthEnd: Date = new Date(y, m, 0, 23, 59, 59);
    return start.getTime() <= monthEnd.getTime() && end.getTime() >= monthStart.getTime();
  }

  // 某月展示的项目（隐藏/已完成/已归档的不上路线图——PR 1：已归档项目及挂靠日程均隐藏）
  private monthProjects(y: number, m: number): Project[] {
    return this.projects.filter((p: Project) => this.inMonth(p, y, m) && !p.hidden && !p.done && !this.isArchivedItem(p));
  }

  // 项目条在某月的起始日（跨月钳制到 1 号）
  private barStartDay(p: Project, y: number, m: number): number {
    const d: Date = parseDate(p.startDate);
    if (d.getFullYear() < y
      || (d.getFullYear() === y && d.getMonth() + 1 < m)) {
      return 1;
    }
    return d.getDate();
  }

  // 项目条在某月的结束日（跨月钳制到月末）
  private barEndDay(p: Project, y: number, m: number): number {
    const d: Date = parseDate(p.endDate);
    const dim: number = this.daysInMonth(y, m);
    if (d.getFullYear() > y
      || (d.getFullYear() === y && d.getMonth() + 1 > m)) {
      return dim;
    }
    return Math.min(d.getDate(), dim);
  }

  // 某天在周行中的列索引（0-6）
  private colOfDay(day: number, y: number, m: number): number {
    return (this.leadingBlanks(y, m) + day - 1) % 7;
  }

  private intersects(p: Project, row: WeekRow, y: number, m: number): boolean {
    return row.startDay > 0 && this.barStartDay(p, y, m) <= row.endDay && this.barEndDay(p, y, m) >= row.startDay;
  }

  private segStart(p: Project, row: WeekRow, y: number, m: number): number {
    return Math.max(this.barStartDay(p, y, m), row.startDay);
  }

  private segEnd(p: Project, row: WeekRow, y: number, m: number): number {
    return Math.min(this.barEndDay(p, y, m), row.endDay);
  }

  // 条段左端在周行内的偏移（百分比）
  private segLeftPct(p: Project, row: WeekRow, y: number, m: number): string {
    return (this.colOfDay(this.segStart(p, row, y, m), y, m) / 7 * 100).toFixed(2) + '%';
  }

  // 条段横跨的列宽（百分比）
  private segWidthPct(p: Project, row: WeekRow, y: number, m: number): string {
    const cols: number = this.colOfDay(this.segEnd(p, row, y, m), y, m)
      - this.colOfDay(this.segStart(p, row, y, m), y, m) + 1;
    return (cols / 7 * 100).toFixed(2) + '%';
  }

  @Builder
  dayCell(y: number, m: number, day: number) {
    Column() {
      if (day > 0) {
        MacFloat({ lift: -1, radius: this.todayDiameter() / 2 }) {
          Text(String(day))
            .fontSize(this.dayFont())
            .fontColor(this.isToday(y, m, day) ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight))
            .width(this.todayDiameter())
            .height(this.todayDiameter())
            .textAlign(TextAlign.Center)
            .borderRadius(this.todayDiameter() / 2)
            .backgroundColor(this.isToday(y, m, day) ? ThemeStore.accent(this.themeId) : Color.Transparent)
        }
      }
    }
    .id('calDay-' + y + '-' + m + '-' + day)
    .layoutWeight(1)
    .height(this.dayRowH())
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (day > 0) {
        this.openDay(y, m, day);
      }
    })
  }

  // 当日详情：点选日期当天的未隐藏、未完成且未归档项目（Issue #4 / PR 1）
  private dayProjects(): Project[] {
    const d: string = this.selectedDate;
    return this.projects.filter((p: Project) => !p.hidden && !p.done && !this.isArchivedItem(p) && p.startDate <= d && p.endDate >= d);
  }

  // '2026-11-29' -> '11 月 29 日 · 周日'
  private dayTitle(): string {
    const parts: string[] = this.selectedDate.split('-');
    const dt: Date = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]));
    return Number(parts[1]) + ' 月 ' + Number(parts[2]) + ' 日 · 周'
      + this.weekLabels[(dt.getDay() + 6) % 7];
  }

  private selectedIsToday(): boolean {
    return this.selectedDate === formatDate(new Date());
  }

  // 打开当日详情：直接量日期格与页面根的位置算出缩放原点（全部走 componentUtils 的 px 坐标，
  // 自洽换算，避免 ClickEvent 坐标单位与 componentUtils 不一致导致的原点偏移）
  private openDay(y: number, m: number, day: number): void {
    try {
      const ui = this.getUIContext();
      const utils = ui.getComponentUtils();
      const root = utils.getRectangleById('calRoot');
      const cell = utils.getRectangleById('calDay-' + y + '-' + m + '-' + day);
      this.pageW = ui.px2vp(root.size.width);
      this.pageH = ui.px2vp(root.size.height);
      this.tapX = ui.px2vp(cell.windowOffset.x + cell.size.width / 2 - root.windowOffset.x);
      this.tapY = ui.px2vp(cell.windowOffset.y + cell.size.height / 2 - root.windowOffset.y);
    } catch (err) {
      this.pageW = -1;
      this.pageH = -1;
      this.tapX = 0;
      this.tapY = 0;
    }
    this.mapMsg = '';
    this.selectedDate = formatDate(new Date(y, m - 1, day));
  }

  // 关闭当日详情：transition 反向缩回日期格
  private closeDay(): void {
    this.mapMsg = '';
    this.selectedDate = '';
  }

  // 卡片入场缩放原点：点选日期格在「卡片坐标系」内的位置（vp）
  // 卡片在浮层内居中 → 卡片左上角 = 页面中心 - 半宽/半高；点击点 - 左上角 = 卡内坐标
  // 测量失败时退化为中心缩放（centerX/Y 默认 '50%'）
  private cardScaleOpts(): ScaleOptions {
    if (this.pageW > 0) {
      return {
        x: 0.35,
        y: 0.35,
        centerX: this.tapX - (this.pageW - this.CARD_W) / 2,
        centerY: this.tapY - (this.pageH - this.CARD_H) / 2
      };
    }
    return { x: 0.35, y: 0.35 };
  }

  // 当日详情浮层：毛玻璃暗层淡入 + 卡片从点选日期位置放大浮现
  // 注：①不用 bindContentCover —— 模态层内 backdropBlur 采样不到底下页面（实测无毛玻璃）
  //    ②不要给卡片包全屏 wrapper —— 会拦截 scrim 的空白点击；
  //      卡片与 scrim 为兄弟节点：点卡片只测卡片（不透传），点空白落 scrim 关闭
  @Builder
  dayOverlay() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.gnx_scrim'))
        .backdropBlur(20)
        .transition(TransitionEffect.OPACITY.animation({ duration: 250, curve: Curve.Smooth }))
        .onClick(() => {
          this.closeDay();
        })

      this.dayCard()
    }
    .width('100%')
    .height('100%')
  }

  // PR #21：地点 → 地图（降级只提示，不阻塞）
  private openMap(location: string): void {
    const host: Context | undefined = this.getUIContext().getHostContext();
    const ctx: common.UIAbilityContext | null =
      host !== undefined ? host as common.UIAbilityContext : null;
    MapLauncher.open(location, ctx).then((r: MapLaunchResult) => {
      this.mapMsg = r.ok ? '' : MapLauncher.messageOf(r);
    });
  }

  // 当日详情卡片（毛玻璃）
  @Builder
  dayCard() {
    Column() {
        Row({ space: 8 }) {
          Text(this.dayTitle())
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          if (this.selectedIsToday()) {
            Text('今日')
              .fontSize(9)
              .fontColor(ThemeStore.onAccent(this.themeId))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.accent(this.themeId))
          }
          Blank()
          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(13)
                .fontColor([ThemeStore.textSecondary(this.textLight)])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.closeDay();
            })
          }
        }
        .width('100%')

        Divider()
          .color($r('app.color.gnx_separator'))
          .margin({ top: 12, bottom: 4 })

        if (this.mapMsg !== '') {
          Text(this.mapMsg)
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
        }

        if (this.dayProjects().length === 0) {
          Column() {
            Text('当日暂无项目安排')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 12 }) {
                ForEach(this.dayProjects(), (p: Project) => {
                  Row({ space: 10 }) {
                    Circle({ width: 10, height: 10 })
                      .fill(p.color)
                      .margin({ top: 3 })
                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(p.name)
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(ThemeStore.textPrimary(this.textLight))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        Text(isSchedule(p) ? '日程' : '项目')
                          .fontSize(8)
                          .fontColor(isSchedule(p) ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
                          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                          .borderRadius(6)
                          .backgroundColor($r('app.color.gnx_glass_border'))
                        if (p.byAgent) {
                        Text('Agent')
                          .fontSize(8)
                          .fontColor(ThemeStore.accent(this.themeId))
                      }
                      if (p.ccSent.length > 0) {
                        SymbolGlyph($r('sys.symbol.paperplane'))
                          .fontSize(10)
                          .fontColor([ThemeStore.accent(this.themeId)])
                      }
                    }
                    .width('100%')
                    if (p.location !== '') {
                      Row({ space: 3 }) {
                        SymbolGlyph($r('sys.symbol.map'))
                          .fontSize(10)
                          .fontColor([ThemeStore.accent(this.themeId)])
                        Text(p.location)
                          .fontSize(10)
                          .fontColor(ThemeStore.accent(this.themeId))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        Text('地图')
                          .fontSize(10)
                          .fontColor(ThemeStore.accent(this.themeId))
                      }
                      .width('100%')
                      .onClick(() => this.openMap(p.location))
                    }
                    Text(formatShort(p.startDate) + ' – ' + formatShort(p.endDate)
                      + (p.desc !== '' ? ' · ' + p.desc : ''))
                      .fontSize(10)
                      .fontColor(ThemeStore.textSecondary(this.textLight))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (p: Project) => p.id + '-' + p.name + '-' + p.desc + '-' + p.color
                + '-' + p.startDate + '-' + p.endDate + '-' + p.byAgent + '-' + p.ccSent.join(','))
            }
            .width('100%')
            .padding({ top: 8, bottom: 4 })
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width(this.CARD_W)
      .height(this.CARD_H)
      .padding(16)
      .borderRadius(16)
      .backgroundEffect(ThemeStore.buildGlassEffect(
        this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
        this.wallpaperUri, this.wallpaperLumaDark))
      .linearGradient(ThemeStore.glassGradient(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .border(ThemeStore.glassBorder(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .transition(TransitionEffect.scale(this.cardScaleOpts())
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 250, curve: Curve.Smooth }))
  }

  // 叠在日历上的项目路线条段：进行中为实色填充；已暂停（样式 A）为 45° 斜向虚线填充 + 虚线描边
  @Builder
  planSegment(p: Project, row: WeekRow, y: number, m: number) {
    Row() {
      Column()
        .width(this.segLeftPct(p, row, y, m))
        .height('100%')
      if (this.isPausedItem(p)) {
        Stack({ alignContent: Alignment.Start }) {
          DashedHatchBackdrop({
            hatchColor: p.color,
            borderRadiusValue: 3,
            lineGap: 10,
            dashLength: 5,
            dashSpace: 3,
            lineWidth: 1.2,
            bgAlpha: 0.06,
            strokeAlpha: 0.42
          })
          if (this.barStartDay(p, y, m) >= row.startDay) {
            Text(p.name)
              .fontSize(this.segFont())
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .borderRadius(2)
              .backgroundColor(this.textLight === '1' ? '#D91C1C1E' : '#E6FFFFFF')
              .margin({ left: 3, right: 3 })
          }
        }
        .width(this.segWidthPct(p, row, y, m))
        .height(this.segBarH())
        .borderRadius(3)
        .border({ width: 1, color: p.color, style: BorderStyle.Dashed })
        .clip(true)
      } else {
        Row() {
          if (this.barStartDay(p, y, m) >= row.startDay) {
            Text(p.name)
              .fontSize(this.segFont())
              .fontColor(Color.White)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 5, right: 5 })
              .width('100%')
          }
        }
        .width(this.segWidthPct(p, row, y, m))
        .height(this.segBarH())
        .borderRadius(3)
        .backgroundColor(p.color)
        .clip(true)
      }
    }
    .width('100%')
    .height(this.segRowH())
  }

  @Builder
  weekBlock(y: number, m: number, row: WeekRow) {
    Column({ space: this.blockSpace() }) {
      // 月首周：月份标签列（Issue #5）——与 1 号所在列对齐，置于其正上方
      if (row.startDay === 1) {
        Row() {
          ForEach([0, 1, 2, 3, 4, 5, 6], (c: number) => {
            Column() {
              if (c === this.colOfDay(1, y, m)) {
                Text(m + ' 月')
                  .fontSize(this.monthLabelFont())
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.accent(this.themeId))
              }
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }, (c: number) => y + '-' + m + '-ml-' + c)
        }
        .width('100%')
      }
      Row() {
        ForEach(row.days, (day: number) => {
          this.dayCell(y, m, day)
        }, (day: number, idx: number) => y + '-' + m + '-' + idx + '-' + day)
      }
      .width('100%')

      if (this.showPlan) {
        ForEach(this.monthProjects(y, m), (p: Project) => {
          if (this.intersects(p, row, y, m)) {
            this.planSegment(p, row, y, m)
          }
        }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.color + '-' + this.isPausedItem(p) + '-' + y + '-' + m + '-' + row.startDay)
      }
    }
    .width('100%')
  }

  // 月份带中的一格：整月逐周渲染；相邻月之间以细线分隔（间距一半在细线两侧），同条带滚动丝滑过渡
  @Builder
  monthCell(mi: MonthItem, idx: number) {
    Column() {
      if (idx > 0) {
        Divider()
          .color($r('app.color.gnx_separator'))
      }
      Column() {
        ForEach(this.weeks(mi.year, mi.month), (row: WeekRow) => {
          this.weekBlock(mi.year, mi.month, row)
        }, (row: WeekRow) => mi.year + '-' + mi.month + '-r' + row.startDay)
      }
      .width('100%')
      .padding({ top: this.stripGap() / 2, bottom: this.stripGap() / 2 })
    }
    .width('100%')
    .id('monthCell-' + idx)
  }

  // 修改单个项目（D-021：走 updateOne 统一写路径——版本自增、Outbox、审计；
  // PR #14 P1-1：经 questUpdate 按真实存储归属分流——独立日程写 ScheduleStore，
  // 单日/跨天 Project 写 ProjectStore，不以 isSchedule 派生分类猜测归属）
  private mutateProject(id: string, mutate: (p: Project) => void): void {
    questUpdate(id, 'user', mutate);
    this.projects = loadProjectsAndSchedules();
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
    if (hidden && this.questExpandedId === id) {
      this.questExpandedId = '';
    }
  }

  private pickProjectDate(p: Project, isStart: boolean): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: parseDate(isStart ? p.startDate : p.endDate),
      onDateAccept: (value: Date) => {
        const s: string = formatDate(value);
        this.mutateProject(p.id, (t: Project) => {
          if (isSchedule(t)) {
            // 日程：单日属性，改期起止同设
            t.startDate = s;
            t.endDate = s;
          } else if (isStart) {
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

  private removeProject(id: string): void {
    if (this.questExpandedId === id) {
      this.questExpandedId = '';
    }
    questDelete(id, 'user');
    this.projects = loadProjectsAndSchedules();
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
  // PR #14 审查 P3：独立日程无 cc→ccSent 语义（任务栏 CC 区块对日程已隐藏，参与者
  // 走日程页 attendees），跳过检查避免空转 mutateProject 写入
  private collapseCard(p: Project): void {
    if (!isStandaloneSchedule(p.id)) {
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
    }
    this.ccPickerId = '';
    this.questExpandedId = '';
  }

  // Issue #4：任务栏复选与批量操作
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

  private selectAllVisible(): void {
    const ids: string[] = [];
    for (const p of this.visibleProjects()) {
      ids.push(p.id);
    }
    this.selectedIds = ids;
    this.selecting = ids.length > 0;
  }

  private deselectAll(): void {
    this.selectedIds = [];
    this.selecting = false;
  }

  // 标记完成（单条详情内或批量）；已完成的跳过（updateOne 无 diff 即不写，天然幂等）
  // PR #14 P1-1：经 questMarkDone 分流——独立日程写 status='done'+completedAt
  private markDone(id: string): void {
    questMarkDone(id, 'user');
    if (this.questExpandedId === id) {
      this.questExpandedId = '';
    }
  }

  private batchComplete(): void {
    const ids: string[] = this.selectedIds.slice();
    for (const id of ids) {
      questMarkDone(id, 'user');
    }
    this.deselectAll();
    this.questExpandedId = '';
    this.projects = loadProjectsAndSchedules();
  }

  private batchRemove(): void {
    const ids: string[] = this.selectedIds.slice();
    for (const id of ids) {
      if (this.questExpandedId === id) {
        this.questExpandedId = '';
      }
      questDelete(id, 'user');
    }
    this.deselectAll();
    this.projects = loadProjectsAndSchedules();
  }

  // 批量删除前二次确认
  private confirmBatchDelete(): void {
    this.getUIContext().showAlertDialog({
      title: '删除任务',
      message: '确定删除选中的 ' + this.selectedIds.length + ' 个任务吗？删除后不可恢复。',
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

  // Issue #4：任务栏条目左上复选框
  @Builder
  selectBox(p: Project) {
    Stack() {
      Circle({ width: 16, height: 16 })
        .fill(this.isSelected(p.id) ? ThemeStore.accent(this.themeId) : Color.Transparent)
        .stroke(this.isSelected(p.id) ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_glass_border'))
        .strokeWidth(1.5)
      if (this.isSelected(p.id)) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(10)
          .fontColor([ThemeStore.onAccent(this.themeId)])
      }
    }
    .width(20)
    .height(20)
    .onClick(() => this.toggleSelect(p.id))
  }

  // Issue #4 / PR 1：任务栏可见 = 未隐藏、未完成且未归档（已完成/已归档仅在项目栏对应分组可见）
  private visibleProjects(): Project[] {
    return this.projects.filter((p: Project) => !p.hidden && !p.done && !this.isArchivedItem(p));
  }

  // 任务栏层级排序：关联了某个可见项目的日程归到该项目下面，并用拐弯箭头指示关联；
  // 指向已隐藏/已完成/已删项目的日程仍保留在顶层，避免凭空消失。
  private orderedQuestRows(): QuestRowItem[] {
    const visible: Project[] = this.visibleProjects();
    const realProjectIds: Set<string> = new Set<string>();
    const realProjectColors: Map<string, string> = new Map<string, string>();
    for (const p of visible) {
      if (!isSchedule(p)) {
        realProjectIds.add(p.id);
        realProjectColors.set(p.id, p.color);
      }
    }
    const childrenByParent: Map<string, Project[]> = new Map<string, Project[]>();
    const attachedIds: Set<string> = new Set<string>();
    for (const p of visible) {
      if (!isSchedule(p)) {
        continue;
      }
      const pid: string | undefined = this.scheduleProjectLinks.get(p.id);
      if (pid !== undefined && pid !== '' && realProjectIds.has(pid)) {
        let bucket: Project[] | undefined = childrenByParent.get(pid);
        if (bucket === undefined) {
          bucket = [];
          childrenByParent.set(pid, bucket);
        }
        bucket.push(p);
        attachedIds.add(p.id);
      }
    }
    const rows: QuestRowItem[] = [];
    for (const p of visible) {
      if (attachedIds.has(p.id)) {
        continue;
      }
      rows.push(new QuestRowItem(p, false, '', ''));
      if (!isSchedule(p)) {
        const linked: Project[] | undefined = childrenByParent.get(p.id);
        if (linked !== undefined) {
          const pColor: string = realProjectColors.get(p.id) || p.color;
          for (const child of linked) {
            rows.push(new QuestRowItem(child, true, p.id, pColor));
          }
        }
      }
    }
    return rows;
  }

  private hiddenProjects(): Project[] {
    return this.projects.filter((p: Project) => p.hidden);
  }

  // 抄送行 + 联系人多选下拉（PR #14 P1-1 从 questItem 展开——独立日程隐藏该区块，
  // 单日/跨天 Project 原样保留）
  @Builder
  ccPickerRows(p: Project) {
    Row({ space: 8 }) {
      Text('抄送')
        .fontSize(10)
        .fontColor(ThemeStore.textSecondary(this.textLight))
      Row({ space: 4 }) {
        Text(p.cc.length === 0
          ? (p.ccSent.length > 0 ? '追加联系人' : '选择联系人（可多选）') : ccLabel(p))
          .fontSize(10)
          .fontColor(p.cc.length === 0 ? ThemeStore.textTertiary(this.textLight) : ThemeStore.textPrimary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph(this.ccPickerId === p.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
          .fontSize(9)
          .fontColor([ThemeStore.textTertiary(this.textLight)])
      }
      .padding({ left: 10, right: 10 })
      .height(28)
      .justifyContent(FlexAlign.Center)
      .borderRadius(14)
      .backgroundColor(ThemeStore.navBg(this.themeId))
      .onClick(() => {
        this.ccPickerId = this.ccPickerId === p.id ? '' : p.id;
      })
    }
    .width('100%')

    if (this.ccPickerId === p.id) {
      Column({ space: 4 }) {
        ForEach(this.contacts, (c: Contact) => {
          Row({ space: 8 }) {
            Circle({ width: 6, height: 6 })
              .fill(p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0
                ? p.color : $r('app.color.gnx_glass_border'))
            Text(c.name)
              .fontSize(10)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)
              .maxLines(1)
            if (p.ccSent.indexOf(c.name) >= 0) {
              Text('已发送')
                .fontSize(8)
                .fontColor(ThemeStore.accent(this.themeId))
            } else {
              Text(c.title)
                .fontSize(9)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            if (p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(11)
                .fontColor([ThemeStore.accent(this.themeId)])
            }
          }
          .width('100%')
          .height(28)
          .padding({ left: 10, right: 10 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            if (p.ccSent.indexOf(c.name) < 0) {
              this.toggleCc(p, c.name);
            }
          })
        }, (c: Contact) => c.id + '-' + c.name + '-' + (p.cc.indexOf(c.name) >= 0) + '-' + (p.ccSent.indexOf(c.name) >= 0))
        Text('收纳卡片后自动发送，已发送的联系人不可再选')
          .fontSize(8)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }
      .width('100%')
    }
  }

  // 游戏风任务条目（右侧任务栏）：紧凑态，点开展开详情与设置
  @Builder
  questItem(p: Project) {
    if (this.questExpandedId === p.id) {
      // 展开态：颜色设置 / 任务名称 / 起止时间 / 隐藏选项 / 备注 / 抄送 / 删除
      Column({ space: 9 }) {
        Row({ space: 8 }) {
          Circle({ width: 8, height: 8 })
            .fill(p.color)
          if (p.byAgent) {
            Text('Agent')
              .fontSize(8)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          Blank()
          MacFloat({ radius: 11 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.chevron_up'))
                .fontSize(12)
                .fontColor([ThemeStore.textSecondary(this.textLight)])
            }
            .width(22)
            .height(22)
            .justifyContent(FlexAlign.Center)
            .borderRadius(11)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.collapseCard(p);
            })
          }
        }
        .width('100%')

        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          ForEach(PRESET_COLORS, (c: string) => {
            Column() {
              MacFloat({ lift: -1, radius: 11, showShadow: false }) {
                Stack() {
                  Circle({ width: 14, height: 14 })
                    .fill(c)
                  if (p.color === c) {
                    Circle({ width: 14, height: 14 })
                      .stroke(ThemeStore.textPrimary(this.textLight))
                      .strokeWidth(1.5)
                      .fill(Color.Transparent)
                  }
                }
                .width(22)
                .height(22)
                .borderRadius(11)
                .backgroundColor(Color.Transparent)
                .hoverEffect(HoverEffect.None)
                .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
                .onClick(() => this.changeProjectColor(p.id, c))
              }
            }
            .margin({ right: 5, bottom: 5 })
          }, (c: string) => c + '-' + (p.color === c))
          Column() {
            RainbowColorButton({
              currentColor: p.color,
              presetColors: PRESET_COLORS,
              dotSize: 14,
              hitSize: 22,
              allowDefault: false,
              defaultLabel: '默认色',
              onColorPicked: (hexColor: string): void => {
                if (hexColor !== '') {
                  this.changeProjectColor(p.id, hexColor);
                }
              }
            })
          }
          .margin({ bottom: 5 })
        }
        .width('100%')

        TextInput({ text: p.name, placeholder: '任务名称' })
          .fontSize(11)
          .placeholderFont({ size: 10 })
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(8)
          .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
            t.name = v;
          }))

        Row({ space: 8 }) {
          Text(isSchedule(p) ? '日期' : '开始')
            .fontSize(10)
            .fontColor(ThemeStore.textSecondary(this.textLight))
          Row() {
            Text(formatShort(p.startDate))
              .fontSize(10)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 10, right: 10 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.pickProjectDate(p, true))
          if (!isSchedule(p)) {
            Text('截止')
              .fontSize(10)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            Row() {
              Text(formatShort(p.endDate))
                .fontSize(10)
                .fontColor(ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 10, right: 10 })
            .height(28)
            .justifyContent(FlexAlign.Center)
            .borderRadius(14)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.pickProjectDate(p, false))
          }
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('在日历与任务栏隐藏')
            .fontSize(10)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: p.hidden })
            .selectedColor(ThemeStore.accent(this.themeId))
            .width(30)
            .height(17)
            .onChange((isOn: boolean) => this.setHidden(p.id, isOn))
        }
        .width('100%')

        TextArea({ text: p.desc, placeholder: '备注内容' })
          .fontSize(11)
          .placeholderFont({ size: 10 })
          .constraintSize({ minHeight: 32, maxHeight: 120 })
          .padding({ left: 10, right: 10 })
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(8)
          .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
            t.desc = v;
          }))

        // 抄送目标：可多选联系人；收纳卡片后自动发送给 TA 们的 GNX；已发送的不可再选
        // PR #14 P1-1：独立日程（真实存储在 ScheduleStore）隐藏旧版 CC 编辑区块——
        // 日程的参与者语义由 attendees（日程页编辑）承载，此处改写会破坏
        // Schedule.cc 参与者数据；单日 Project（存储仍在 ProjectStore）保留原区块
        if (isStandaloneSchedule(p.id)) {
          Text('日程参与者请在日程页编辑')
            .fontSize(9)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
        } else if (p.ccSent.length > 0) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.paperplane'))
              .fontSize(10)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('已抄送 ' + ccSentLabel(p))
              .fontSize(10)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('已发送')
              .fontSize(8)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .width('100%')
          .padding({ left: 10, right: 10 })
          .height(28)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))

          this.ccPickerRows(p)
        } else {
          this.ccPickerRows(p)
        }

        Row({ space: 6 }) {
          Blank()
          if (!p.done) {
            MacFloat({ radius: 13 }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle'))
                  .fontSize(11)
                  .fontColor([$r('app.color.gnx_success')])
                Text('完成')
                  .fontSize(10)
                  .fontColor($r('app.color.gnx_success'))
              }
              .padding({ left: 10, right: 10 })
              .height(26)
              .justifyContent(FlexAlign.Center)
              .borderRadius(13)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.markDone(p.id);
                this.projects = loadProjectsAndSchedules();
              })
            }
          }
          MacFloat({ radius: 13 }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(11)
                .fontColor([ThemeStore.textTertiary(this.textLight)])
              Text('删除')
                .fontSize(10)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .padding({ left: 10, right: 10 })
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => this.confirmRemove(p))
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(10)
      .backgroundColor(ThemeStore.navBg(this.themeId))
    } else {
      // 紧凑态：复选框 + 色点 + 名称 + 日程/项目角标 + 暂停态虚线填充 + 日期
      MacFloat({ lift: -1, radius: 10 }) {
        if (this.isPausedItem(p)) {
          Row({ space: 8 }) {
            this.questItemContent(p)
          }
          .width('100%')
          .constraintSize({ minHeight: 36 })
          .padding({ left: 10, right: 10 })
          .borderRadius(10)
          .background(this.pausedQuestBg(p.color))
          .border({ width: 1, color: p.color, style: BorderStyle.Dashed })
          .clip(true)
          .onClick(() => {
            this.questExpandedId = p.id;
          })
        } else {
          Row({ space: 8 }) {
            this.questItemContent(p)
          }
          .width('100%')
          .constraintSize({ minHeight: 36 })
          .padding({ left: 10, right: 10 })
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.questExpandedId = p.id;
          })
        }
      }
    }
  }

  @Builder
  pausedQuestBg(color: string) {
    DashedHatchBackdrop({
      hatchColor: color,
      borderRadiusValue: 10,
      lineGap: 11,
      dashLength: 5,
      dashSpace: 3.5,
      lineWidth: 1.3,
      bgAlpha: 0.055,
      strokeAlpha: 0.34
    })
  }

  @Builder
  questItemContent(p: Project) {
    this.selectBox(p)
    Circle({ width: 8, height: 8 })
      .fill(p.color)
    Text(p.name)
      .fontSize(12)
      .fontColor(ThemeStore.textPrimary(this.textLight))
      .maxLines(2)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .layoutWeight(1)
    if (this.isPausedItem(p)) {
      Text('已暂停')
        .fontSize(8)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .borderRadius(6)
        .backgroundColor(this.textLight === '1' ? '#D91C1C1E' : '#EBFFFFFF')
    } else {
      Text(isSchedule(p) ? '日程' : '项目')
        .fontSize(8)
        .fontColor(isSchedule(p) ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
        .padding({ left: 4, right: 4, top: 1, bottom: 1 })
        .borderRadius(6)
        .backgroundColor($r('app.color.gnx_glass_border'))
    }
    Text(isSchedule(p) ? formatShort(p.startDate) : formatShort(p.startDate) + '–' + formatShort(p.endDate))
      .fontSize(9)
      .fontColor(ThemeStore.textTertiary(this.textLight))
    if (p.location !== '') {
      Row() {
        SymbolGlyph($r('sys.symbol.map'))
          .fontSize(11)
          .fontColor([ThemeStore.accent(this.themeId)])
      }
      .width(22)
      .height(22)
      .justifyContent(FlexAlign.Center)
      .borderRadius(11)
      .backgroundColor($r('app.color.gnx_glass_border'))
      .onClick(() => this.openMap(p.location))
    }
    if (p.ccSent.length > 0) {
      SymbolGlyph($r('sys.symbol.paperplane'))
        .fontSize(10)
        .fontColor([ThemeStore.accent(this.themeId)])
    }
  }

  // 已隐藏任务分组（底部，可展开恢复显示）
  @Builder
  hiddenSection() {
    if (this.hiddenProjects().length > 0) {
      MacFloat({ radius: 8 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.showHidden ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(10)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          Text('已隐藏 ' + this.hiddenProjects().length + ' 项')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .width('100%')
        .height(26)
        .padding({ left: 10, right: 10 })
        .borderRadius(8)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.showHidden = !this.showHidden;
        })
      }

      if (this.showHidden) {
        ForEach(this.hiddenProjects(), (p: Project) => {
          Row({ space: 8 }) {
            Circle({ width: 6, height: 6 })
              .fill(p.color)
            Text(p.name)
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            MacFloat({ radius: 11 }) {
              Row() {
                SymbolGlyph($r('sys.symbol.eye'))
                  .fontSize(12)
                  .fontColor([ThemeStore.textSecondary(this.textLight)])
              }
              .width(22)
              .height(22)
              .justifyContent(FlexAlign.Center)
              .borderRadius(11)
              .backgroundColor($r('app.color.gnx_glass_border'))
              .onClick(() => this.setHidden(p.id, false))
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 30 })
          .padding({ left: 10, right: 6 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
        }, (p: Project) => p.id + '-' + p.name)
      }
    }
  }

  // 右侧可收纳任务栏
  @Builder
  questPanel() {
    Column() {
      Row() {
        if (this.questExpanded) {
          Text('任务')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          Blank()
        }
        MacFloat({ radius: 13 }) {
          Row() {
            SymbolGlyph(this.questExpanded ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left'))
              .fontSize(13)
              .fontColor([ThemeStore.textSecondary(this.textLight)])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.questExpanded = !this.questExpanded;
          })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 24, bottom: 10 })

      if (this.questExpanded) {
        Divider()
          .color($r('app.color.gnx_separator'))
          .margin({ left: 10, right: 10 })

        // Issue #4：复选模式下的批量操作栏
        if (this.selecting) {
          Row({ space: 4 }) {
            Text('已选 ' + this.selectedIds.length)
              .fontSize(9)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            MacFloat({ radius: 12 }) {
              Row() {
                Text('全选')
                  .fontSize(10)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .padding({ left: 8, right: 8 })
              .height(24)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.selectAllVisible())
            }
            MacFloat({ radius: 12 }) {
              Row() {
                Text('取消')
                  .fontSize(10)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .padding({ left: 8, right: 8 })
              .height(24)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.deselectAll())
            }
            MacFloat({ radius: 12 }) {
              Row() {
                Text('完成')
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.gnx_success'))
              }
              .padding({ left: 8, right: 8 })
              .height(24)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.batchComplete())
            }
            MacFloat({ radius: 12 }) {
              Row() {
                Text('删除')
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              .padding({ left: 8, right: 8 })
              .height(24)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.confirmBatchDelete())
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8 })
        }

        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.orderedQuestRows(), (row: QuestRowItem) => {
              if (row.isLinkedChild) {
                Row({ space: 4 }) {
                  // 拐弯箭头：指示该日程关联于上方项目
                  Row({ space: 0 }) {
                    Column()
                      .width(10)
                      .height(14)
                      .border({
                        width: { left: 1.5, bottom: 1.5 },
                        color: row.parentColor !== '' ? row.parentColor : ThemeStore.textTertiary(this.textLight)
                      })
                      .borderRadius({ bottomLeft: 5 })
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(8)
                      .fontColor([row.parentColor !== '' ? row.parentColor : ThemeStore.textTertiary(this.textLight)])
                      .margin({ left: -2, top: 10 })
                  }
                  .width(16)
                  .height(26)
                  .margin({ left: 6, top: 2 })
                  .alignItems(VerticalAlign.Top)
                  .opacity(0.8)
                  .flexShrink(0)

                  Column() {
                    this.questItem(row.item)
                  }
                  .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              } else {
                this.questItem(row.item)
              }
            }, (row: QuestRowItem) => row.item.id + '-' + String(row.isLinkedChild) + '-' + row.parentId
              + '-' + row.parentColor + '-' + row.item.startDate + '-' + row.item.endDate
              + '-' + row.item.color + '-' + row.item.cc.join(',') + '-' + row.item.ccSent.join(',')
              + '-' + row.item.done + '-' + String(this.isPausedItem(row.item)) + '-' + (this.questExpandedId === row.item.id)
              + '-' + (this.ccPickerId === row.item.id)
              + '-' + (this.selectedIds.indexOf(row.item.id) >= 0))

            if (this.visibleProjects().length === 0 && this.hiddenProjects().length === 0) {
              Text('暂无任务')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .margin({ top: 24 })
            }

            this.hiddenSection()
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 12, bottom: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width(this.questExpanded ? 264 : 52)
    .height('100%')
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(
      this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .animation({ duration: 250, curve: Curve.Smooth })
  }

  build() {
    Stack() {
      Row() {
        Column() {
          Row({ space: 12 }) {
            Text('日历')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Blank()
            Row({ space: 6 }) {
              Text('计划视图')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
              Toggle({ type: ToggleType.Switch, isOn: this.showPlan })
                .selectedColor(ThemeStore.accent(this.themeId))
                .width(34)
                .height(19)
                .onChange((isOn: boolean) => {
                  this.showPlan = isOn;
                })
            }
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .margin({ top: 28, bottom: 8 })

          // 月历卡（内联玻璃样式，填充剩余高度；月份带可上下拨动）
          Column() {
            Row() {
              Text(this.viewYear + ' 年')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Blank()
              // 三个导航按钮独立成组，按钮间留间隔防误触
              Row({ space: this.isWide() ? 10 : 6 }) {
                if (!this.isViewingToday()) {
                  MacFloat({ radius: this.headerBtnSize() / 2 }) {
                    Row() {
                      Text('返回今日')
                        .fontSize(this.backTodayFont())
                        .fontColor(ThemeStore.accent(this.themeId))
                    }
                    .padding({ left: this.isWide() ? 14 : 10, right: this.isWide() ? 14 : 10 })
                    .height(this.headerBtnSize())
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(this.headerBtnSize() / 2)
                    .backgroundColor(ThemeStore.navBg(this.themeId))
                    .onClick(() => {
                      this.scrollToListIndex(this.centerIndex);
                    })
                  }
                }
                MacFloat({ radius: this.headerBtnSize() / 2 }) {
                  Row() {
                    SymbolGlyph($r('sys.symbol.chevron_left'))
                      .fontSize(this.headerIconFont())
                      .fontColor([ThemeStore.textSecondary(this.textLight)])
                  }
                  .width(this.headerBtnSize())
                  .height(this.headerBtnSize())
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(this.headerBtnSize() / 2)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.scrollToListIndex(this.viewIndex - 1);
                  })
                }
                MacFloat({ radius: this.headerBtnSize() / 2 }) {
                  Row() {
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(this.headerIconFont())
                      .fontColor([ThemeStore.textSecondary(this.textLight)])
                  }
                  .width(this.headerBtnSize())
                  .height(this.headerBtnSize())
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(this.headerBtnSize() / 2)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.scrollToListIndex(this.viewIndex + 1);
                  })
                }
              }
            }
            .width('100%')
            .margin({ bottom: 10 })

            // 星期标题：固定置顶，所有月份共用（列与日格对齐）
            Row() {
              ForEach(this.weekLabels, (label: string) => {
                Text(label)
                  .fontSize(this.weekLabelFont())
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
              }, (label: string) => label)
            }
            .width('100%')
            .margin({ bottom: 4 })

            // 月份带：连续滚动的月份列表，相邻月真实可见、滑动全程不隐藏，
            // 停稳后自动吸附把最近月份居中，卡片上下缘渐隐
            Stack({ alignContent: Alignment.TopStart }) {
              List({ initialIndex: this.centerIndex, scroller: this.listController }) {
                ForEach(this.months, (mi: MonthItem, idx: number) => {
                  ListItem() {
                    this.monthCell(mi, idx)
                  }
                }, (mi: MonthItem) => mi.year + '-' + mi.month)
              }
              .edgeEffect(EdgeEffect.Spring)
              .scrollBar(BarState.Off)
              .width('100%')
              .height('100%')
              .opacity(this.stripReady ? 1 : 0)
              .id('calStrip')
              .onAreaChange(() => {
                this.syncStripHeight();
                this.centerInitially();
              })
              .onScrollIndex((first: number, last: number) => {
                // 滑动中实时更新头部：取可视范围居中的月份
                const mid: number = Math.round((first + last) / 2);
                if (mid >= 0 && mid < this.months.length) {
                  this.viewIndex = mid;
                  this.viewYear = this.months[mid].year;
                  this.viewMonth = this.months[mid].month;
                }
              })
              .onScrollStop(() => {
                this.snapToNearest();
              })
              .fadingEdge(true)
            }
            .width('100%')
            .layoutWeight(1)
          }
          .width('100%')
          .layoutWeight(1)
          .padding(16)
          .borderRadius(16)
          .backgroundEffect(ThemeStore.buildGlassEffect(
            this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
            this.wallpaperUri, this.wallpaperLumaDark))
          .linearGradient(ThemeStore.glassGradient(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
          .border(ThemeStore.glassBorder(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
          .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
        }
        .width('100%')
        .layoutWeight(1)
        .height('100%')
        .padding({ left: 24, right: 24, bottom: 24 })

        Divider()
          .vertical(true)
          .height('100%')
          .color($r('app.color.gnx_separator'))

        this.questPanel()
      }
      .width('100%')
      .height('100%')

      if (this.selectedDate !== '') {
        this.dayOverlay()
      }
    }
    .id('calRoot')
    .width('100%')
    .height('100%')
  }
}
