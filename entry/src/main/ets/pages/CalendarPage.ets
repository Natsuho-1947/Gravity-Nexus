import { GlassCard } from '../components/GlassCard';
import { Project, ProjectStore, parseDate, formatShort } from '../model/Project';

class WeekRow {
  days: number[] = [];
  startDay: number = 0;
  endDay: number = 0;
}

@Component
export struct CalendarPage {
  @State displayYear: number = 2026;
  @State displayMonth: number = 11; // 1-12
  @State showPlan: boolean = true;
  @State questExpanded: boolean = true;
  @State projects: Project[] = [];

  private readonly weekLabels: string[] = ['一', '二', '三', '四', '五', '六', '日'];

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    this.projects = ProjectStore.load();
    const now: Date = new Date();
    this.displayYear = now.getFullYear();
    this.displayMonth = now.getMonth() + 1;
  }

  private daysInMonth(): number {
    return new Date(this.displayYear, this.displayMonth, 0).getDate();
  }

  // 周一为首列时，月初的空白数
  private leadingBlanks(): number {
    const wd: number = new Date(this.displayYear, this.displayMonth - 1, 1).getDay(); // 0=周日
    return (wd + 6) % 7;
  }

  private isToday(day: number): boolean {
    const now: Date = new Date();
    return now.getFullYear() === this.displayYear
      && (now.getMonth() + 1) === this.displayMonth
      && now.getDate() === day;
  }

  private monthLabel(): string {
    return this.displayYear + ' 年 ' + this.displayMonth + ' 月';
  }

  private shiftMonth(delta: number): void {
    let m: number = this.displayMonth + delta;
    let y: number = this.displayYear;
    if (m < 1) {
      m = 12;
      y--;
    } else if (m > 12) {
      m = 1;
      y++;
    }
    this.displayMonth = m;
    this.displayYear = y;
  }

  // 逐周拆分当月日期，0 表示空白
  private weeks(): WeekRow[] {
    const dim: number = this.daysInMonth();
    const lead: number = this.leadingBlanks();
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

  // 项目与展示月是否有交集
  private inMonth(p: Project): boolean {
    const start: Date = parseDate(p.startDate);
    const end: Date = parseDate(p.endDate);
    const monthStart: Date = new Date(this.displayYear, this.displayMonth - 1, 1);
    const monthEnd: Date = new Date(this.displayYear, this.displayMonth, 0, 23, 59, 59);
    return start.getTime() <= monthEnd.getTime() && end.getTime() >= monthStart.getTime();
  }

  // 当月展示的项目
  private monthProjects(): Project[] {
    return this.projects.filter((p: Project) => this.inMonth(p));
  }

  // 项目条在展示月的起始日（跨月钳制到 1 号）
  private barStartDay(p: Project): number {
    const d: Date = parseDate(p.startDate);
    if (d.getFullYear() < this.displayYear
      || (d.getFullYear() === this.displayYear && d.getMonth() + 1 < this.displayMonth)) {
      return 1;
    }
    return d.getDate();
  }

  // 项目条在展示月的结束日（跨月钳制到月末）
  private barEndDay(p: Project): number {
    const d: Date = parseDate(p.endDate);
    const dim: number = this.daysInMonth();
    if (d.getFullYear() > this.displayYear
      || (d.getFullYear() === this.displayYear && d.getMonth() + 1 > this.displayMonth)) {
      return dim;
    }
    return Math.min(d.getDate(), dim);
  }

  // 某天在周行中的列索引（0-6）
  private colOfDay(day: number): number {
    return (this.leadingBlanks() + day - 1) % 7;
  }

  private intersects(p: Project, row: WeekRow): boolean {
    return row.startDay > 0 && this.barStartDay(p) <= row.endDay && this.barEndDay(p) >= row.startDay;
  }

  private segStart(p: Project, row: WeekRow): number {
    return Math.max(this.barStartDay(p), row.startDay);
  }

  private segEnd(p: Project, row: WeekRow): number {
    return Math.min(this.barEndDay(p), row.endDay);
  }

  // 条段左端在周行内的偏移（百分比）
  private segLeftPct(p: Project, row: WeekRow): string {
    return (this.colOfDay(this.segStart(p, row)) / 7 * 100).toFixed(2) + '%';
  }

  // 条段横跨的列宽（百分比）
  private segWidthPct(p: Project, row: WeekRow): string {
    const cols: number = this.colOfDay(this.segEnd(p, row)) - this.colOfDay(this.segStart(p, row)) + 1;
    return (cols / 7 * 100).toFixed(2) + '%';
  }

  @Builder
  dayCell(day: number) {
    Column() {
      if (day > 0) {
        Text(String(day))
          .fontSize(13)
          .fontColor(this.isToday(day) ? Color.White : $r('app.color.gnx_text_primary'))
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor(this.isToday(day) ? $r('app.color.gnx_accent') : Color.Transparent)
      }
    }
    .layoutWeight(1)
    .height(34)
    .justifyContent(FlexAlign.Center)
  }

  // 叠在日历上的项目路线条段：横跨起始日到结束日的列
  @Builder
  planSegment(p: Project, row: WeekRow) {
    Row() {
      Column()
        .width(this.segLeftPct(p, row))
        .height('100%')
      Row() {
        if (this.barStartDay(p) >= row.startDay) {
          Text(p.name)
            .fontSize(8)
            .fontColor(Color.White)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 5, right: 5 })
            .width('100%')
        }
      }
      .width(this.segWidthPct(p, row))
      .height(12)
      .borderRadius(3)
      .backgroundColor(p.color)
      .clip(true)
    }
    .width('100%')
    .height(15)
  }

  @Builder
  weekBlock(row: WeekRow) {
    Column({ space: 2 }) {
      Row() {
        ForEach(row.days, (day: number) => {
          this.dayCell(day)
        }, (day: number, idx: number) => this.displayMonth + '-' + idx + '-' + day)
      }
      .width('100%')

      if (this.showPlan) {
        ForEach(this.monthProjects(), (p: Project) => {
          if (this.intersects(p, row)) {
            this.planSegment(p, row)
          }
        }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + this.displayYear + '-' + this.displayMonth + '-' + row.startDay)
      }
    }
    .width('100%')
  }

  // 游戏风任务条目（右侧任务栏）
  @Builder
  questItem(p: Project) {
    Row({ space: 10 }) {
      Column()
        .width(4)
        .height('100%')
        .borderRadius(2)
        .backgroundColor(p.color)
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(p.name)
            .fontSize(12)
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
        }
        .width('100%')

        if (p.desc !== '') {
          Text(p.desc)
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        Text(formatShort(p.startDate) + ' – ' + formatShort(p.endDate))
          .fontSize(9)
          .fontColor($r('app.color.gnx_text_tertiary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
    .alignItems(VerticalAlign.Top)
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
            ForEach(this.projects, (p: Project) => {
              this.questItem(p)
            }, (p: Project) => p.id + '-' + p.name + '-' + p.desc)

            if (this.projects.length === 0) {
              Text('暂无任务')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .margin({ top: 24 })
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 12, bottom: 16 })
        }
        .layoutWeight(1)
        .width('100%')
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
    Row() {
      Scroll() {
        Column({ space: 14 }) {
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

          GlassCard() {
            Column({ space: 8 }) {
              Row() {
                Text(this.monthLabel())
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.gnx_text_primary'))
                Blank()
                Row({ space: 4 }) {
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
                  .onClick(() => this.shiftMonth(-1))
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
                  .onClick(() => this.shiftMonth(1))
                }
              }
              .width('100%')

              Row() {
                ForEach(this.weekLabels, (label: string) => {
                  Text(label)
                    .fontSize(11)
                    .fontColor($r('app.color.gnx_text_tertiary'))
                    .layoutWeight(1)
                    .textAlign(TextAlign.Center)
                }, (label: string) => label)
              }
              .width('100%')

              ForEach(this.weeks(), (row: WeekRow) => {
                this.weekBlock(row)
              }, (row: WeekRow) => this.displayYear + '-' + this.displayMonth + '-r' + row.startDay)
            }
            .width('100%')
            .padding(16)
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .alignItems(HorizontalAlign.Center)
        .padding({ left: 24, right: 24, bottom: 24 })
      }
      .layoutWeight(1)
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Divider()
        .vertical(true)
        .height('100%')
        .color($r('app.color.gnx_separator'))

      this.questPanel()
    }
    .width('100%')
    .height('100%')
  }
}
