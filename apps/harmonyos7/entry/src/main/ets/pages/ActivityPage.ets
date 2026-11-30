import { GlassCard } from '../components/GlassCard';
import { ActivityEvent } from '../model/Sync';

// D-021 ④：操作历史时间线——按时间倒序的审计日志（非调试控制台），
// 支持按操作者/操作/时间筛选与名称/ID 搜索；点击条目展开详情并可筛选该实体的关联事件。
// 数据源 gnx_activity（环形 500 条，PersistentStorage），@StorageLink 联动实时刷新。
@Component
export struct ActivityPage {
  @StorageLink('gnx_activity') activityJson: string = '';
  @State actorFilter: string = 'all'; // all | user | agent | system
  @State actionFilter: string = 'all'; // all | create | update | delete | restore | sync
  @State timeFilter: string = 'all'; // all | today | week
  @State query: string = '';
  @State expandedId: string = ''; // 展开详情的事件 ID

  private readonly actorLabels: string[] = ['全部', '用户', 'Agent', '系统'];
  private readonly actorValues: string[] = ['all', 'user', 'agent', 'system'];
  private readonly actionLabels: string[] = ['全部', '创建', '更新', '删除', '同步'];
  private readonly actionValues: string[] = ['all', 'create', 'update', 'delete', 'sync'];
  private readonly timeLabels: string[] = ['全部', '今天', '近 7 天'];
  private readonly timeValues: string[] = ['all', 'today', 'week'];

  // 读 this.activityJson 保证依赖追踪（drain/downSync 异步写入时列表自动刷新）
  private allEvents(): ActivityEvent[] {
    if (this.activityJson === '') {
      return [];
    }
    const parsed: ActivityEvent[] = JSON.parse(this.activityJson);
    return parsed;
  }

  private filtered(): ActivityEvent[] {
    const q: string = this.query.trim().toLowerCase();
    const now: Date = new Date();
    const list: ActivityEvent[] = this.allEvents().filter((e: ActivityEvent) => {
      if (this.actorFilter !== 'all' && e.actor !== this.actorFilter) {
        return false;
      }
      if (this.actionFilter !== 'all' && e.action !== this.actionFilter) {
        return false;
      }
      if (this.timeFilter === 'today' && !this.sameDay(e.ts, now)) {
        return false;
      }
      if (this.timeFilter === 'week' && now.getTime() - new Date(e.ts).getTime() > 7 * 86400000) {
        return false;
      }
      if (q !== '' && e.entityName.toLowerCase().indexOf(q) < 0 && e.entityId.toLowerCase().indexOf(q) < 0) {
        return false;
      }
      return true;
    });
    // 新→旧（环形缓冲为旧→新追加，直接反转）
    return list.reverse();
  }

  private sameDay(ts: string, ref: Date): boolean {
    const d: Date = new Date(ts);
    return d.getFullYear() === ref.getFullYear() && d.getMonth() === ref.getMonth() && d.getDate() === ref.getDate();
  }

  // ---- 展示映射 ----

  private actionLabel(action: string): string {
    if (action === 'create') {
      return '创建';
    }
    if (action === 'update') {
      return '更新';
    }
    if (action === 'delete') {
      return '删除';
    }
    if (action === 'restore') {
      return '恢复';
    }
    if (action === 'sync') {
      return '同步';
    }
    return action;
  }

  private actionColor(action: string): string {
    if (action === 'create') {
      return '#34C759';
    }
    if (action === 'delete') {
      return '#FF3B30';
    }
    if (action === 'sync') {
      return '#007AFF';
    }
    return '#B8860B'; // update / restore / 其他走品牌金
  }

  private actorLabel(actor: string): string {
    if (actor === 'user') {
      return '用户';
    }
    if (actor === 'agent') {
      return 'Agent';
    }
    if (actor === 'system') {
      return '系统';
    }
    return actor;
  }

  private fieldLabel(f: string): string {
    if (f === 'name') {
      return '名称';
    }
    if (f === 'desc') {
      return '内容';
    }
    if (f === 'color') {
      return '颜色';
    }
    if (f === 'startDate') {
      return '开始日期';
    }
    if (f === 'endDate') {
      return '结束日期';
    }
    if (f === 'hidden') {
      return '隐藏开关';
    }
    if (f === 'byAgent') {
      return 'Agent 分配';
    }
    if (f === 'cc') {
      return '抄送';
    }
    return f;
  }

  private fmtTime(ts: string): string {
    const d: Date = new Date(ts);
    const mo: number = d.getMonth() + 1;
    const da: number = d.getDate();
    const hh: number = d.getHours();
    const mi: number = d.getMinutes();
    const moS: string = mo < 10 ? '0' + mo : '' + mo;
    const daS: string = da < 10 ? '0' + da : '' + da;
    const hhS: string = hh < 10 ? '0' + hh : '' + hh;
    const miS: string = mi < 10 ? '0' + mi : '' + mi;
    return moS + '-' + daS + ' ' + hhS + ':' + miS;
  }

  private deviceSuffix(deviceId: string): string {
    if (deviceId.length > 8) {
      return deviceId.substring(0, 8);
    }
    return deviceId;
  }

  // ---- UI 片段 ----

  // 选中判定：@Builder 值传参不会随状态刷新（chipRow 曾用 current 参数，
  // 点击后筛选生效但 chip 高亮不动——ArkUI @Builder 按值传递不追踪依赖），
  // 必须在 builder 内直接读 @State 才会联动重渲染。
  private isChipOn(title: string, value: string): boolean {
    if (title === '操作者') {
      return this.actorFilter === value;
    }
    if (title === '操作') {
      return this.actionFilter === value;
    }
    return this.timeFilter === value;
  }

  @Builder
  chipRow(title: string, labels: string[], values: string[]) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(11)
        .fontColor($r('app.color.gnx_text_tertiary'))
        .width(38)
      ForEach(labels, (label: string, idx: number) => {
        Text(label)
          .fontSize(11)
          .fontWeight(this.isChipOn(title, values[idx]) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.isChipOn(title, values[idx]) ? Color.White : $r('app.color.gnx_text_secondary'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(11)
          .backgroundColor(this.isChipOn(title, values[idx]) ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            if (title === '操作者') {
              this.actorFilter = values[idx];
            } else if (title === '操作') {
              this.actionFilter = values[idx];
            } else {
              this.timeFilter = values[idx];
            }
          })
      }, (label: string) => label)
    }
    .width('100%')
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(13)
        .fontColor([$r('app.color.gnx_text_tertiary')])
      TextInput({ placeholder: '搜索名称或实体 ID', text: this.query })
        .fontSize(13)
        .fontColor($r('app.color.gnx_text_primary'))
        .placeholderFont({ size: 13 })
        .placeholderColor($r('app.color.gnx_text_tertiary'))
        .backgroundColor(Color.Transparent)
        .padding(0)
        .layoutWeight(1)
        .onChange((v: string) => {
          this.query = v;
        })
      if (this.query !== '') {
        SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
          .fontSize(13)
          .fontColor([$r('app.color.gnx_text_tertiary')])
          .onClick(() => {
            this.query = '';
          })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
  }

  @Builder
  eventRow(e: ActivityEvent) {
    Row({ space: 12 }) {
      // 左轨：动作色点。
      // 注意不能用 layoutWeight(1) 连线：页面在 Scroll 的无界高度约束内，
      // layoutWeight 会把行撑满整个剩余视口（每条占满一屏），后续行被推出屏外。
      Column() {
        Circle({ width: 8, height: 8 })
          .fill(this.actionColor(e.action))
          .margin({ top: 5 })
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)

      Column({ space: 5 }) {
        Row({ space: 8 }) {
          Text(this.actionLabel(e.action) + '了 · ' + (e.entityName !== '' ? e.entityName : '未命名'))
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('v' + e.revision)
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
        }
        .width('100%')

        if (e.changedFields.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
            ForEach(e.changedFields, (f: string) => {
              Text(this.fieldLabel(f))
                .fontSize(10)
                .fontColor($r('app.color.gnx_text_secondary'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
                .margin({ right: 5, bottom: 3 })
            }, (f: string) => f)
          }
          .width('100%')
        }

        Text(this.fmtTime(e.ts) + ' · ' + this.actorLabel(e.actor) + ' · 设备 ' + this.deviceSuffix(e.deviceId))
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_tertiary'))

        if (this.expandedId === e.id) {
          this.eventDetail(e)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 6, bottom: 5, left: 4, right: 4 })
    .onClick(() => {
      this.expandedId = this.expandedId === e.id ? '' : e.id;
    })
  }

  @Builder
  eventDetail(e: ActivityEvent) {
    Column({ space: 6 }) {
      Divider().color($r('app.color.gnx_separator'))
      Row({ space: 8 }) {
        Text('事件 ID')
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .width(52)
        Text(e.id)
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        Text('实体 ID')
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .width(52)
        Text(e.entityId)
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        Text('设备 ID')
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .width(52)
        Text(e.deviceId)
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row() {
        Blank()
        Text('筛选此实体的关联事件')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.gnx_accent'))
          .onClick(() => {
            this.query = e.entityId;
            this.expandedId = '';
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: 4 })
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('操作历史')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.gnx_text_primary'))
        Text(this.filtered().length + ' / ' + this.allEvents().length + ' 条')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 10 })
        Blank()
      }
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      // 筛选面板：搜索 + 操作者/操作/时间三组筛选（规格第 4 节）
      GlassCard() {
        Column({ space: 9 }) {
          this.searchBar()
          this.chipRow('操作者', this.actorLabels, this.actorValues)
          this.chipRow('操作', this.actionLabels, this.actionValues)
          this.chipRow('时间', this.timeLabels, this.timeValues)
        }
        .width('100%')
      }

      // 时间线：单卡内多行，左轨色点+连线，点击行展开详情
      if (this.filtered().length > 0) {
        GlassCard() {
          Column() {
            ForEach(this.filtered(), (e: ActivityEvent) => {
              this.eventRow(e)
            }, (e: ActivityEvent) => e.id + '-' + (this.expandedId === e.id))
          }
          .width('100%')
        }
      } else if (this.allEvents().length > 0) {
        Text('无匹配事件，试试调整筛选条件')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 24 })
      } else {
        Text('暂无操作记录，去项目页做点改动吧')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 24 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
