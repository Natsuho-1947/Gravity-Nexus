import { GlassCard } from '../components/GlassCard';
import { Project, ProjectStore, parseDate, formatDate, formatShort, ccLabel, ccSentLabel, PRESET_COLORS } from '../model/Project';
import { Contact, ContactStore } from '../model/Contact';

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
  @State questExpandedId: string = ''; // 任务栏中展开详情的任务
  @State showHidden: boolean = false; // 任务栏「已隐藏」分组展开
  @State ccPickerId: string = ''; // 正在打开抄送下拉的任务
  @State contacts: Contact[] = [];
  @State projects: Project[] = [];
  @State selectedDate: string = ''; // 月视图点选的日期（YYYY-MM-DD，空 = 未打开当日详情）
  @State tapX: number = 0; // 点选位置在页面内的坐标（vp，卡片起飞/回落点）
  @State tapY: number = 0;
  @State cardCX: number = 0; // 卡片中心坐标（vp，动画驱动）
  @State cardCY: number = 0;
  @State cardScale: number = 1;
  private pageW: number = -1; // 页面尺寸（vp，openDay 时测量；-1 = 测量失败）
  private pageH: number = -1;
  private closeTimer: number = -1; // 关闭动画计时器句柄

  private readonly weekLabels: string[] = ['一', '二', '三', '四', '五', '六', '日'];

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    this.projects = ProjectStore.load();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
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

  // 当月展示的项目（隐藏的不上路线图）
  private monthProjects(): Project[] {
    return this.projects.filter((p: Project) => this.inMonth(p) && !p.hidden);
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
    .onClick((event: ClickEvent) => {
      if (day > 0) {
        this.openDay(event, day);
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

  // 打开当日详情：卡片从点选日期格起飞（初始在点击处缩小态），挂载后动画飞至页面中心放大
  private openDay(event: ClickEvent, day: number): void {
    if (this.closeTimer >= 0) {
      clearTimeout(this.closeTimer);
      this.closeTimer = -1;
    }
    try {
      const ui = this.getUIContext();
      const rect = ui.getComponentUtils().getRectangleById('calRoot');
      this.pageW = ui.px2vp(rect.size.width);
      this.pageH = ui.px2vp(rect.size.height);
      this.tapX = ui.px2vp(event.windowX - rect.windowOffset.x);
      this.tapY = ui.px2vp(event.windowY - rect.windowOffset.y);
    } catch (err) {
      this.pageW = -1;
      this.pageH = -1;
      this.tapX = 0;
      this.tapY = 0;
    }
    this.cardCX = this.tapX;
    this.cardCY = this.tapY;
    this.cardScale = 0.35;
    const date: string = formatDate(new Date(this.displayYear, this.displayMonth - 1, day));
    this.selectedDate = date;
    // 等首帧渲染出缩小态后再起飞，避免动画被跳过
    setTimeout(() => {
      if (this.selectedDate === date && this.closeTimer < 0) {
        this.getUIContext().animateTo({ duration: 250, curve: Curve.Smooth }, () => {
          if (this.pageW > 0) {
            this.cardCX = this.pageW / 2;
            this.cardCY = this.pageH / 2;
          }
          this.cardScale = 1;
        });
      }
    }, 30);
  }

  // 关闭当日详情：卡片缩回点选的日期格，动画结束后卸载
  private closeDay(): void {
    if (this.selectedDate === '' || this.closeTimer >= 0) {
      return;
    }
    this.getUIContext().animateTo({ duration: 250, curve: Curve.Smooth }, () => {
      this.cardCX = this.tapX;
      this.cardCY = this.tapY;
      this.cardScale = 0.35;
    });
    this.closeTimer = setTimeout(() => {
      this.closeTimer = -1;
      this.selectedDate = '';
    }, 260);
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
          Text('当日暂无项目安排')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .margin({ top: 12, bottom: 12 })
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
          .constraintSize({ maxHeight: 320 })
          .width('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width(340)
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.gnx_glass_surface'))
      .backdropBlur(30)
      .borderWidth(0.5)
      .borderColor($r('app.color.gnx_glass_border'))
      .markAnchor({ x: '50%', y: '50%' })
      .position({ x: this.cardCX, y: this.cardCY })
      .scale({ x: this.cardScale, y: this.cardScale })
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
        }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.color + '-' + this.displayYear + '-' + this.displayMonth + '-' + row.startDay)
      }
    }
    .width('100%')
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

    if (this.selectedDate !== '') {
      this.dayOverlay()
    }
  }
  .id('calRoot')
  .width('100%')
  .height('100%')
  }
}
