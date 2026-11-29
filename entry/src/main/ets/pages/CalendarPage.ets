import { Project, ProjectStore, parseDate, formatDate, formatShort, ccLabel, ccSentLabel, PRESET_COLORS } from '../model/Project';
import { Contact, ContactStore } from '../model/Contact';

class WeekRow {
  days: number[] = [];
  startDay: number = 0;
  endDay: number = 0;
}

// 月份带中的一项（Swiper 里的一页）
class MonthItem {
  year: number = 0;
  month: number = 0; // 1-12
}

@Component
export struct CalendarPage {
  @State viewYear: number = 2026; // 浏览中的月份（拨动后头部显示）
  @State viewMonth: number = 11; // 1-12
  @State showPlan: boolean = true;
  @State questExpanded: boolean = true;
  @State questExpandedId: string = ''; // 任务栏中展开详情的任务
  @State showHidden: boolean = false; // 任务栏「已隐藏」分组展开
  @State ccPickerId: string = ''; // 正在打开抄送下拉的任务
  @State contacts: Contact[] = [];
  @State projects: Project[] = [];
  @State selectedDate: string = ''; // 月视图点选的日期（YYYY-MM-DD，空 = 未打开当日详情）
  @State tapX: number = 0; // 点选位置在页面内的坐标（vp，卡片缩放原点）
  @State tapY: number = 0;
  private pageW: number = -1; // 页面尺寸（vp，openDay 时测量；-1 = 测量失败）
  private pageH: number = -1;
  private readonly CARD_W: number = 340; // 当日详情卡固定尺寸，缩放原点按此换算
  private readonly CARD_H: number = 380;
  private months: MonthItem[] = []; // 月份带：今日 ±monthSpan 个月，居中为今日所在月
  private swiperController: SwiperController = new SwiperController();
  private readonly monthSpan: number = 12;
  private readonly centerIndex: number = 12; // 今日所在月在月份带中的索引
  @State private swiperH: number = 0; // 月份带可视高度（vp），随窗口大小变化
  @State private pageMoving: boolean = false; // 拖动/翻页动画进行中：隐藏相邻月预览，避免滑动时同一月出现两次
  private touchStartY: number = -1; // 触摸起点（windowY，vp），位移超阈值才算拖动

  // 全屏/大窗口用宽行距大字号；小窗口保持紧凑行距
  private isWide(): boolean {
    return this.swiperH >= 600;
  }

  private dayRowH(): number {
    return this.isWide() ? 46 : 34;
  }

  private dayFont(): number {
    return this.isWide() ? 15 : 13;
  }

  private todayDiameter(): number {
    return this.isWide() ? 36 : 30;
  }

  private blockSpace(): number {
    return this.isWide() ? 5 : 2;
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
    return this.isWide() ? 12 : 11;
  }

  // 上下月预览与当月的间距：大窗口明显隔开
  private previewGap(): number {
    return this.isWide() ? 32 : 12;
  }

  // 顶/底渐隐遮罩高度（vp）：大窗口更高，把预览的外半侧渐隐掉
  private fadeH(): number {
    return this.isWide() ? 140 : 60;
  }

  // 相邻月预览周数：窗口越高露出越多，最多半月（其余靠边缘渐隐不可见），矮窗口退到 0 只看当月
  private previewWeeks(): number {
    if (this.pageMoving) {
      return 0;
    }
    if (this.swiperH <= 0) {
      return 1;
    }
    return Math.max(0, Math.min(3, Math.floor((this.swiperH / 2 - 120) / 48)));
  }

  private prevMonthOf(y: number, m: number): MonthItem {
    const mi: MonthItem = new MonthItem();
    mi.year = m === 1 ? y - 1 : y;
    mi.month = m === 1 ? 12 : m - 1;
    return mi;
  }

  private nextMonthOf(y: number, m: number): MonthItem {
    const mi: MonthItem = new MonthItem();
    mi.year = m === 12 ? y + 1 : y;
    mi.month = m === 12 ? 1 : m + 1;
    return mi;
  }

  // 预览行：tail=上月末尾几周，false=下月开头几周；单月最多露一半
  private previewRows(target: MonthItem, tail: boolean): WeekRow[] {
    const rows: WeekRow[] = this.weeks(target.year, target.month);
    const k: number = Math.min(this.previewWeeks(), Math.ceil(rows.length / 2));
    return tail ? rows.slice(rows.length - k) : rows.slice(0, k);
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

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    this.projects = ProjectStore.load();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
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

  // 某月展示的项目（隐藏的不上路线图）
  private monthProjects(y: number, m: number): Project[] {
    return this.projects.filter((p: Project) => this.inMonth(p, y, m) && !p.hidden);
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
  dayCell(y: number, m: number, day: number, ghost: boolean) {
    Column() {
      if (day > 0) {
        Text(String(day))
          .fontSize(this.dayFont())
          .fontColor(this.isToday(y, m, day) ? Color.White : $r('app.color.gnx_text_primary'))
          .width(this.todayDiameter())
          .height(this.todayDiameter())
          .textAlign(TextAlign.Center)
          .borderRadius(this.todayDiameter() / 2)
          .backgroundColor(this.isToday(y, m, day) ? $r('app.color.gnx_accent') : Color.Transparent)
      }
    }
    .id((ghost ? 'ghostDay-' : 'calDay-') + y + '-' + m + '-' + day)
    .layoutWeight(1)
    .height(this.dayRowH())
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (day > 0) {
        this.openDay(y, m, day);
      }
    })
  }

  // 当日详情：点选日期当天的未隐藏项目
  private dayProjects(): Project[] {
    const d: string = this.selectedDate;
    return this.projects.filter((p: Project) => !p.hidden && p.startDate <= d && p.endDate >= d);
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
    this.selectedDate = formatDate(new Date(y, m - 1, day));
  }

  // 关闭当日详情：transition 反向缩回日期格
  private closeDay(): void {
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

  // 当日详情卡片（毛玻璃）
  @Builder
  dayCard() {
    Column() {
        Row({ space: 8 }) {
          Text(this.dayTitle())
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
          if (this.selectedIsToday()) {
            Text('今日')
              .fontSize(9)
              .fontColor(Color.White)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor($r('app.color.gnx_accent'))
          }
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(13)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.closeDay();
          })
        }
        .width('100%')

        Divider()
          .color($r('app.color.gnx_separator'))
          .margin({ top: 12, bottom: 4 })

        if (this.dayProjects().length === 0) {
          Column() {
            Text('当日暂无项目安排')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_tertiary'))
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
                        .fontColor($r('app.color.gnx_text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      if (p.byAgent) {
                        Text('Agent')
                          .fontSize(8)
                          .fontColor($r('app.color.gnx_accent'))
                      }
                      if (p.ccSent.length > 0) {
                        SymbolGlyph($r('sys.symbol.paperplane'))
                          .fontSize(10)
                          .fontColor([$r('app.color.gnx_accent')])
                      }
                    }
                    .width('100%')
                    Text(formatShort(p.startDate) + ' – ' + formatShort(p.endDate)
                      + (p.desc !== '' ? ' · ' + p.desc : ''))
                      .fontSize(10)
                      .fontColor($r('app.color.gnx_text_secondary'))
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
      .backgroundColor($r('app.color.gnx_glass_surface'))
      .backdropBlur(30)
      .borderWidth(0.5)
      .borderColor($r('app.color.gnx_glass_border'))
      .transition(TransitionEffect.scale(this.cardScaleOpts())
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 250, curve: Curve.Smooth }))
  }

  // 叠在日历上的项目路线条段：横跨起始日到结束日的列
  @Builder
  planSegment(p: Project, row: WeekRow, y: number, m: number) {
    Row() {
      Column()
        .width(this.segLeftPct(p, row, y, m))
        .height('100%')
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
    .width('100%')
    .height(this.segRowH())
  }

  @Builder
  weekBlock(y: number, m: number, row: WeekRow, ghost: boolean) {
    Column({ space: this.blockSpace() }) {
      Row() {
        ForEach(row.days, (day: number) => {
          this.dayCell(y, m, day, ghost)
        }, (day: number, idx: number) => y + '-' + m + '-' + idx + '-' + day)
      }
      .width('100%')

      if (this.showPlan) {
        ForEach(this.monthProjects(y, m), (p: Project) => {
          if (this.intersects(p, row, y, m)) {
            this.planSegment(p, row, y, m)
          }
        }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.color + '-' + y + '-' + m + '-' + row.startDay)
      }
    }
    .width('100%')
  }

  // 相邻月预览条：ghost 单元格减淡显示（无 calDay id，避免影响当日详情缩放原点测量）
  @Builder
  monthPreview(target: MonthItem, tail: boolean) {
    Column({ space: this.blockSpace() }) {
      ForEach(this.previewRows(target, tail), (row: WeekRow) => {
        this.weekBlock(target.year, target.month, row, true)
      }, (row: WeekRow) => target.year + '-' + target.month + (tail ? '-t' : '-h') + row.startDay)
    }
    .width('100%')
    .opacity(0.6)
    .margin(tail ? { bottom: this.previewGap() } : { top: this.previewGap() })
    .transition(TransitionEffect.OPACITY.animation({ duration: 150, curve: Curve.Smooth }))
  }

  // 月份带中的一页：上月尾几周 + 当月（逐周日期计划条，星期标题统一置顶在卡片上）+ 下月头几周，整簇垂直居中
  @Builder
  monthItem(mi: MonthItem) {
    Column() {
      if (this.previewWeeks() > 0) {
        this.monthPreview(this.prevMonthOf(mi.year, mi.month), true)
      }

      ForEach(this.weeks(mi.year, mi.month), (row: WeekRow) => {
        this.weekBlock(mi.year, mi.month, row, false)
      }, (row: WeekRow) => mi.year + '-' + mi.month + '-r' + row.startDay)

      if (this.previewWeeks() > 0) {
        this.monthPreview(this.nextMonthOf(mi.year, mi.month), false)
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .clip(true)
  }

  private refreshProjects(list: Project[]): void {
    ProjectStore.save(list);
    this.projects = list;
  }

  // 修改单个项目并保存刷新
  private mutateProject(id: string, mutate: (p: Project) => void): void {
    const list: Project[] = ProjectStore.load();
    for (const p of list) {
      if (p.id === id) {
        mutate(p);
      }
    }
    this.refreshProjects(list);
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

  private removeProject(id: string): void {
    const list: Project[] = ProjectStore.load().filter((p: Project) => p.id !== id);
    if (this.questExpandedId === id) {
      this.questExpandedId = '';
    }
    this.refreshProjects(list);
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
    this.questExpandedId = '';
  }

  private visibleProjects(): Project[] {
    return this.projects.filter((p: Project) => !p.hidden);
  }

  private hiddenProjects(): Project[] {
    return this.projects.filter((p: Project) => p.hidden);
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
              .fontColor($r('app.color.gnx_accent'))
          }
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_up'))
              .fontSize(12)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(22)
          .height(22)
          .justifyContent(FlexAlign.Center)
          .borderRadius(11)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.collapseCard(p);
          })
        }
        .width('100%')

        Row({ space: 6 }) {
          ForEach(PRESET_COLORS, (c: string) => {
            Stack() {
              Circle({ width: 14, height: 14 })
                .fill(c)
              if (p.color === c) {
                Circle({ width: 14, height: 14 })
                  .stroke($r('app.color.gnx_text_primary'))
                  .strokeWidth(1.5)
                  .fill(Color.Transparent)
              }
            }
            .width(18)
            .height(18)
            .onClick(() => this.changeProjectColor(p.id, c))
          }, (c: string) => c + '-' + (p.color === c))
        }
        .width('100%')

        TextInput({ text: p.name, placeholder: '任务名称' })
          .fontSize(11)
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontColor($r('app.color.gnx_text_primary'))
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .borderRadius(8)
          .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
            t.name = v;
          }))

        Row({ space: 8 }) {
          Text('开始')
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
          Row() {
            Text(formatShort(p.startDate))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_primary'))
          }
          .padding({ left: 10, right: 10 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.pickProjectDate(p, true))
          Text('截止')
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
          Row() {
            Text(formatShort(p.endDate))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_primary'))
          }
          .padding({ left: 10, right: 10 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.pickProjectDate(p, false))
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('在日历与任务栏隐藏')
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: p.hidden })
            .selectedColor($r('app.color.gnx_accent'))
            .width(30)
            .height(17)
            .onChange((isOn: boolean) => this.setHidden(p.id, isOn))
        }
        .width('100%')

        TextInput({ text: p.desc, placeholder: '备注内容' })
          .fontSize(11)
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontColor($r('app.color.gnx_text_primary'))
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .borderRadius(8)
          .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
            t.desc = v;
          }))

        // 抄送目标：可多选联系人；收纳卡片后自动发送给 TA 们的 GNX；已发送的不可再选
        if (p.ccSent.length > 0) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.paperplane'))
              .fontSize(10)
              .fontColor([$r('app.color.gnx_accent')])
            Text('已抄送 ' + ccSentLabel(p))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('已发送')
              .fontSize(8)
              .fontColor($r('app.color.gnx_accent'))
          }
          .width('100%')
          .padding({ left: 10, right: 10 })
          .height(28)
          .borderRadius(8)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
        }

        Row({ space: 8 }) {
          Text('抄送')
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
          Row({ space: 4 }) {
            Text(p.cc.length === 0
              ? (p.ccSent.length > 0 ? '追加联系人' : '选择联系人（可多选）') : ccLabel(p))
              .fontSize(10)
              .fontColor(p.cc.length === 0 ? $r('app.color.gnx_text_tertiary') : $r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph(this.ccPickerId === p.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(9)
              .fontColor([$r('app.color.gnx_text_tertiary')])
          }
          .padding({ left: 10, right: 10 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
                  .fontColor($r('app.color.gnx_text_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                if (p.ccSent.indexOf(c.name) >= 0) {
                  Text('已发送')
                    .fontSize(8)
                    .fontColor($r('app.color.gnx_accent'))
                } else {
                  Text(c.title)
                    .fontSize(9)
                    .fontColor($r('app.color.gnx_text_tertiary'))
                }
                if (p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(11)
                    .fontColor([$r('app.color.gnx_accent')])
                }
              }
              .width('100%')
              .height(28)
              .padding({ left: 10, right: 10 })
              .borderRadius(8)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .onClick(() => {
                if (p.ccSent.indexOf(c.name) < 0) {
                  this.toggleCc(p, c.name);
                }
              })
            }, (c: Contact) => c.id + '-' + c.name + '-' + (p.cc.indexOf(c.name) >= 0) + '-' + (p.ccSent.indexOf(c.name) >= 0))
            Text('收纳卡片后自动发送，已发送的联系人不可再选')
              .fontSize(8)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
          }
          .width('100%')
        }

        Row() {
          Blank()
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.trash'))
              .fontSize(11)
              .fontColor([$r('app.color.gnx_text_tertiary')])
            Text('删除')
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_tertiary'))
          }
          .padding({ left: 10, right: 10 })
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.removeProject(p.id))
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(10)
      .backgroundColor($r('app.color.gnx_nav_active_bg'))
    } else {
      // 紧凑态：色点 + 名称 + 日期
      Row({ space: 8 }) {
        Circle({ width: 8, height: 8 })
          .fill(p.color)
        Text(p.name)
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(formatShort(p.startDate) + '–' + formatShort(p.endDate))
          .fontSize(9)
          .fontColor($r('app.color.gnx_text_tertiary'))
        if (p.ccSent.length > 0) {
          SymbolGlyph($r('sys.symbol.paperplane'))
            .fontSize(10)
            .fontColor([$r('app.color.gnx_accent')])
        }
      }
      .width('100%')
      .height(36)
      .padding({ left: 10, right: 10 })
      .borderRadius(10)
      .backgroundColor($r('app.color.gnx_nav_active_bg'))
      .onClick(() => {
        this.questExpandedId = p.id;
      })
    }
  }

  // 已隐藏任务分组（底部，可展开恢复显示）
  @Builder
  hiddenSection() {
    if (this.hiddenProjects().length > 0) {
      Row({ space: 6 }) {
        SymbolGlyph(this.showHidden ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(10)
          .fontColor([$r('app.color.gnx_text_tertiary')])
        Text('已隐藏 ' + this.hiddenProjects().length + ' 项')
          .fontSize(10)
          .fontColor($r('app.color.gnx_text_tertiary'))
      }
      .width('100%')
      .height(26)
      .padding({ left: 10, right: 10 })
      .borderRadius(8)
      .backgroundColor($r('app.color.gnx_nav_active_bg'))
      .onClick(() => {
        this.showHidden = !this.showHidden;
      })

      if (this.showHidden) {
        ForEach(this.hiddenProjects(), (p: Project) => {
          Row({ space: 8 }) {
            Circle({ width: 6, height: 6 })
              .fill(p.color)
            Text(p.name)
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Row() {
              SymbolGlyph($r('sys.symbol.eye'))
                .fontSize(12)
                .fontColor([$r('app.color.gnx_text_secondary')])
            }
            .width(22)
            .height(22)
            .justifyContent(FlexAlign.Center)
            .borderRadius(11)
            .backgroundColor($r('app.color.gnx_glass_border'))
            .onClick(() => this.setHidden(p.id, false))
          }
          .width('100%')
          .height(30)
          .padding({ left: 10, right: 6 })
          .borderRadius(8)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
            .fontColor($r('app.color.gnx_text_primary'))
          Blank()
        }
        Row() {
          SymbolGlyph(this.questExpanded ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left'))
            .fontSize(13)
            .fontColor([$r('app.color.gnx_text_secondary')])
        }
        .width(26)
        .height(26)
        .justifyContent(FlexAlign.Center)
        .borderRadius(13)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.questExpanded = !this.questExpanded;
        })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 24, bottom: 10 })

      if (this.questExpanded) {
        Divider()
          .color($r('app.color.gnx_separator'))
          .margin({ left: 10, right: 10 })

        Scroll() {
          Column({ space: 10 }) {
            ForEach(this.visibleProjects(), (p: Project) => {
              this.questItem(p)
            }, (p: Project) => p.id + '-' + p.startDate + '-' + p.endDate + '-' + p.color + '-' + p.cc.join(',') + '-' + p.ccSent.join(',') + '-' + (this.questExpandedId === p.id) + '-' + (this.ccPickerId === p.id))

            if (this.visibleProjects().length === 0 && this.hiddenProjects().length === 0) {
              Text('暂无任务')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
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
    .backgroundColor($r('app.color.gnx_sidebar_bg'))
    .backdropBlur(30)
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
              .fontColor($r('app.color.gnx_text_primary'))
            Blank()
            Row({ space: 6 }) {
              Text('计划视图')
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_secondary'))
              Toggle({ type: ToggleType.Switch, isOn: this.showPlan })
                .selectedColor($r('app.color.gnx_accent'))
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
              Text(this.viewYear + ' 年 ' + this.viewMonth + ' 月')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
              Blank()
              if (!this.isViewingToday()) {
                Row() {
                  Text('返回今日')
                    .fontSize(10)
                    .fontColor($r('app.color.gnx_accent'))
                }
                .padding({ left: 10, right: 10 })
                .height(26)
                .justifyContent(FlexAlign.Center)
                .borderRadius(13)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
                .onClick(() => {
                  this.swiperController.changeIndex(this.centerIndex, true);
                })
              }
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_left'))
                  .fontSize(14)
                  .fontColor([$r('app.color.gnx_text_secondary')])
              }
              .width(26)
              .height(26)
              .justifyContent(FlexAlign.Center)
              .borderRadius(13)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .onClick(() => {
                this.swiperController.showPrevious();
              })
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(14)
                  .fontColor([$r('app.color.gnx_text_secondary')])
              }
              .width(26)
              .height(26)
              .justifyContent(FlexAlign.Center)
              .borderRadius(13)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .onClick(() => {
                this.swiperController.showNext();
              })
            }
            .width('100%')
            .margin({ bottom: 10 })

            // 星期标题：固定置顶，所有月份共用（列与日格对齐）
            Row() {
              ForEach(this.weekLabels, (label: string) => {
                Text(label)
                  .fontSize(this.weekLabelFont())
                  .fontColor($r('app.color.gnx_text_tertiary'))
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)
              }, (label: string) => label)
            }
            .width('100%')
            .margin({ bottom: 4 })

            // 月份带：垂直 Swiper 逐月翻页（页内含相邻月预览条），卡片上下缘渐隐
            Stack({ alignContent: Alignment.TopStart }) {
              Swiper(this.swiperController) {
                ForEach(this.months, (mi: MonthItem) => {
                  this.monthItem(mi)
                }, (mi: MonthItem) => mi.year + '-' + mi.month)
              }
              .vertical(true)
              .index(this.centerIndex)
              .loop(false)
              .indicator(false)
              .duration(300)
              .width('100%')
              .height('100%')
              .id('calStrip')
              .onAreaChange(() => {
                this.syncStripHeight();
              })
              .onTouch((event: TouchEvent) => {
                // 位移超阈值才算拖动（点击日期格的轻微抖动不隐藏预览）
                if (event.type === TouchType.Down) {
                  this.touchStartY = event.touches[0].windowY;
                } else if (event.type === TouchType.Move && this.touchStartY >= 0
                  && Math.abs(event.touches[0].windowY - this.touchStartY) > 8) {
                  this.pageMoving = true;
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.touchStartY = -1;
                }
              })
              .onAnimationStart((_: number, __: number) => {
                this.pageMoving = true;
              })
              .onAnimationEnd((_: number) => {
                this.pageMoving = false;
              })
              .onChange((idx: number) => {
                this.viewYear = this.months[idx].year;
                this.viewMonth = this.months[idx].month;
              })

              // 顶缘渐隐：只在边缘消隐露出的上一月尾部
              Column()
                .width('100%')
                .height(this.fadeH())
                .linearGradient({
                  angle: 180,
                  colors: [[$r('app.color.gnx_calendar_fade_solid'), 0], [$r('app.color.gnx_calendar_fade_clear'), 1]]
                })
                .hitTestBehavior(HitTestMode.None)

              // 底缘渐隐：只在边缘消隐露出的下一月头部
              Column()
                .width('100%')
                .height(this.fadeH())
                .linearGradient({
                  angle: 180,
                  colors: [[$r('app.color.gnx_calendar_fade_clear'), 0], [$r('app.color.gnx_calendar_fade_solid'), 1]]
                })
                .hitTestBehavior(HitTestMode.None)
                .position({ x: 0, y: '100%' })
                .markAnchor({ x: 0, y: '100%' })
            }
            .width('100%')
            .layoutWeight(1)
          }
          .width('100%')
          .layoutWeight(1)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.gnx_glass_surface'))
          .backdropBlur(8)
          .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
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
