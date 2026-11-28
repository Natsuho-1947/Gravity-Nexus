import { GlassCard } from '../components/GlassCard';

class PlanBar {
  name: string;
  startDay: number;
  endDay: number;
  kind: string; // 'project' | 'schedule'

  constructor(name: string, startDay: number, endDay: number, kind: string) {
    this.name = name;
    this.startDay = startDay;
    this.endDay = endDay;
    this.kind = kind;
  }
}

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

  private readonly weekLabels: string[] = ['一', '二', '三', '四', '五', '六', '日'];

  aboutToAppear(): void {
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

  // 示例计划数据（相对当前展示月）
  private planBars(): PlanBar[] {
    const dim: number = this.daysInMonth();
    return [
      new PlanBar('GNX 客户端开发', Math.min(18, dim), dim, 'project'),
      new PlanBar('OpenClaw 接入', Math.min(24, dim), dim, 'project'),
      new PlanBar('月度复盘会', Math.min(27, dim), Math.min(28, dim), 'schedule')
    ];
  }

  private barColor(kind: string): Resource {
    return kind === 'schedule'
      ? $r('app.color.gnx_success')
      : $r('app.color.gnx_accent');
  }

  // 某天在周行中的列索引（0-6）
  private colOfDay(day: number): number {
    return (this.leadingBlanks() + day - 1) % 7;
  }

  private intersects(bar: PlanBar, row: WeekRow): boolean {
    return row.startDay > 0 && bar.startDay <= row.endDay && bar.endDay >= row.startDay;
  }

  private segStart(bar: PlanBar, row: WeekRow): number {
    return Math.max(bar.startDay, row.startDay);
  }

  private segEnd(bar: PlanBar, row: WeekRow): number {
    return Math.min(bar.endDay, row.endDay);
  }

  // 条段左端在周行内的偏移（百分比）
  private segLeftPct(bar: PlanBar, row: WeekRow): string {
    return (this.colOfDay(this.segStart(bar, row)) / 7 * 100).toFixed(2) + '%';
  }

  // 条段横跨的列宽（百分比）
  private segWidthPct(bar: PlanBar, row: WeekRow): string {
    const cols: number = this.colOfDay(this.segEnd(bar, row)) - this.colOfDay(this.segStart(bar, row)) + 1;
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

  // 叠在日历上的计划条段：横跨起始日到结束日的列
  @Builder
  planSegment(bar: PlanBar, row: WeekRow) {
    Row() {
      Column()
        .width(this.segLeftPct(bar, row))
        .height('100%')
      Row() {
        if (bar.startDay >= row.startDay) {
          Text(bar.name)
            .fontSize(8)
            .fontColor(Color.White)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 5, right: 5 })
            .width('100%')
        }
      }
      .width(this.segWidthPct(bar, row))
      .height(12)
      .borderRadius(3)
      .backgroundColor(this.barColor(bar.kind))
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
        ForEach(this.planBars(), (bar: PlanBar) => {
          if (this.intersects(bar, row)) {
            this.planSegment(bar, row)
          }
        }, (bar: PlanBar) => bar.name + '-' + bar.startDay + '-' + bar.endDay + '-' + row.startDay)
      }
    }
    .width('100%')
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('日历')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.gnx_text_primary'))
        Blank()
        Text('示例数据')
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_tertiary'))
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
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
