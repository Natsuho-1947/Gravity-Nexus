import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { ActivityEvent, ActivityExportOptions, SyncStore } from '../model/Sync';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { DEFAULT_TEXT_LIGHT, DEFAULT_THEME_ID, KEY_TEXT_LIGHT, KEY_THEME_ID, ThemeStore } from '../model/ThemeStore';

// D-021 ④：操作历史时间线——按时间倒序的审计日志（非调试控制台），
// 支持按操作者/操作/时间筛选与名称/ID 搜索；点击条目展开详情并可筛选该实体的关联事件。
// 数据源 gnx_activity（环形 500 条，PersistentStorage），@StorageLink 联动实时刷新。
@Component
export struct ActivityPage {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink('gnx_activity') activityJson: string = '';
  @State actorFilter: string = 'all'; // all | user | agent | system
  @State actionFilter: string = 'all'; // all | create | update | delete | restore | sync
  @State timeFilter: string = 'all'; // all | today | week
  @State entityTypeFilter: string = 'all'; // PR #14 P1-3：all | project | schedule
  @State query: string = '';
  @State expandedId: string = ''; // 展开详情的事件 ID
  // D-021⑤：JSONL 导出面板状态
  @State showExportPanel: boolean = false;
  @State redactOn: boolean = true; // 脱敏默认开（D-021：默认脱敏、用户主动发起）
  @State exporting: boolean = false;
  @State exportMsg: string = '';

  private readonly actorLabels: string[] = ['全部', '用户', 'Agent', '系统'];
  private readonly actorValues: string[] = ['all', 'user', 'agent', 'system'];
  private readonly actionLabels: string[] = ['全部', '创建', '更新', '删除', '拒绝', '超时', '同步'];
  private readonly actionValues: string[] = ['all', 'create', 'update', 'delete', 'reject', 'overdue', 'sync'];
  private readonly timeLabels: string[] = ['全部', '今天', '近 7 天'];
  private readonly timeValues: string[] = ['all', 'today', 'week'];
  // PR #14 P1-3：实体类型筛选（日程审计事件落地后区分展示/导出）
  private readonly entityTypeLabels: string[] = ['全部', '项目', '日程'];
  private readonly entityTypeValues: string[] = ['all', 'project', 'schedule'];

  // 读 this.activityJson 保证依赖追踪（drain/downSync 异步写入时列表自动刷新）
  private allEvents(): ActivityEvent[] {
    if (this.activityJson === '') {
      return [];
    }
    const parsed: ActivityEvent[] = JSON.parse(this.activityJson);
    return parsed;
  }

  private filtered(): ActivityEvent[] {
    // GPT 复审问题 3：与导出/预览共用 SyncStore.matchActivityFilter 唯一筛选实现，防两套逻辑漂移
    const opts: ActivityExportOptions = this.exportOpts();
    const now: Date = new Date();
    const list: ActivityEvent[] = this.allEvents().filter((e: ActivityEvent) =>
      SyncStore.matchActivityFilter(e, opts, now));
    // 新→旧（环形缓冲为旧→新追加，直接反转）
    return list.reverse();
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
    if (action === 'reject') {
      return '拒绝';
    }
    if (action === 'overdue') {
      return '超时';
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
    if (action === 'reject') {
      return '#8E8E93'; // PR #16：拒绝走中性灰，区别于创建绿、删除红
    }
    if (action === 'overdue') {
      return '#FF9500'; // Issue #4：超时走警示橙，区别于删除红
    }
    return ThemeStore.accent(this.themeId); // update / restore / 其他走当前主题强调色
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

  // PR #14 P1-3：实体类型中文徽标（事件行/详情用；未知类型原样展示）
  private entityTypeLabel(t: string): string {
    if (t === 'project') {
      return '项目';
    }
    if (t === 'schedule') {
      return '日程';
    }
    return t;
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
    if (f === 'done') {
      return '完成';
    }
    if (f === 'doneAt') {
      return '完成时间';
    }
    if (f === 'byAgent') {
      return 'Agent 分配';
    }
    if (f === 'cc') {
      return '抄送';
    }
    // PR #14 P1-3：日程字段中文映射（ScheduleStore 审计 changedFields）
    if (f === 'date') {
      return '日期';
    }
    if (f === 'isAllDay') {
      return '全天';
    }
    if (f === 'startTime') {
      return '开始时间';
    }
    if (f === 'endTime') {
      return '结束时间';
    }
    if (f === 'status') {
      return '状态';
    }
    if (f === 'completedAt') {
      return '完成时间';
    }
    if (f === 'projectId') {
      return '关联项目';
    }
    if (f === 'attendees') {
      return '参与者';
    }
    if (f === 'legacyCcSent') {
      return '历史抄送';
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

  // ---- D-021⑤：JSONL 导出 ----

  private fileStamp(d: Date): string {
    const mo: number = d.getMonth() + 1;
    const da: number = d.getDate();
    const hh: number = d.getHours();
    const mi: number = d.getMinutes();
    const moS: string = mo < 10 ? '0' + mo : '' + mo;
    const daS: string = da < 10 ? '0' + da : '' + da;
    const hhS: string = hh < 10 ? '0' + hh : '' + hh;
    const miS: string = mi < 10 ? '0' + mi : '' + mi;
    return '' + d.getFullYear() + moS + daS + '-' + hhS + miS;
  }

  // D-021⑤：导出选项快照——预览与最终导出共用同一构造路径，保证同数据/同筛选/同脱敏/同序列化
  private exportOpts(): ActivityExportOptions {
    return {
      redact: this.redactOn,
      actorFilter: this.actorFilter,
      actionFilter: this.actionFilter,
      timeFilter: this.timeFilter,
      query: this.query,
      entityTypeFilter: this.entityTypeFilter
    };
  }

  // D-021⑤：导出内容预览——直接取 exportJsonl 输出的前 4 行（meta + 前 3 条事件）。
  // 与最终导出的唯一差异是 exportedAt 时间戳（以实际导出时刻为准），满足规格第 5 节
  // "导出前必须提供预览与隐私控制"。
  private previewLines(): string[] {
    const jsonl: string = SyncStore.exportJsonl(this.exportOpts());
    if (jsonl.trim() === '') {
      return [];
    }
    const lines: string[] = jsonl.trim().split('\n');
    return lines.slice(0, 4);
  }

  private async doExport(): Promise<void> {
    this.exporting = true;
    this.exportMsg = '';
    try {
      const jsonl: string = SyncStore.exportJsonl(this.exportOpts());
      const lineCount: number = jsonl.trim() === '' ? 0 : jsonl.trim().split('\n').length - 1;
      if (lineCount === 0) {
        this.exportMsg = '当前筛选无匹配事件，未导出';
        this.exporting = false;
        return;
      }
      const saveOpts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = ['gnx-activity-' + this.fileStamp(new Date()) + '.jsonl'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (uris.length === 0) {
        this.exportMsg = '已取消（未选择保存位置）';
        this.exporting = false;
        return;
      }
      const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, jsonl);
      fs.closeSync(file);
      this.exportMsg = '已导出 ' + lineCount + ' 条事件（' + saveOpts.newFileNames[0] + '）';
    } catch (e) {
      this.exportMsg = `导出失败：${e}`;
    }
    this.exporting = false;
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
    if (title === '类型') {
      return this.entityTypeFilter === value;
    }
    return this.timeFilter === value;
  }

  @Builder
  chipRow(title: string, labels: string[], values: string[]) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(11)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width(38)
      ForEach(labels, (label: string, idx: number) => {
        MacFloat({ radius: 11 }) {
          Text(label)
            .fontSize(11)
            .fontWeight(this.isChipOn(title, values[idx]) ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.isChipOn(title, values[idx]) ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(11)
            .backgroundColor(this.isChipOn(title, values[idx]) ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              if (title === '操作者') {
                this.actorFilter = values[idx];
              } else if (title === '操作') {
                this.actionFilter = values[idx];
              } else if (title === '类型') {
                this.entityTypeFilter = values[idx];
              } else {
                this.timeFilter = values[idx];
              }
            })
        }
      }, (label: string) => label)
    }
    .width('100%')
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass'))
        .fontSize(13)
        .fontColor([ThemeStore.textTertiary(this.textLight)])
      TextInput({ placeholder: '搜索名称或实体 ID', text: this.query })
        .fontSize(13)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .placeholderFont({ size: 13 })
        .placeholderColor(ThemeStore.textTertiary(this.textLight))
        .backgroundColor(Color.Transparent)
        .padding(0)
        .layoutWeight(1)
        .onChange((v: string) => {
          this.query = v;
        })
      if (this.query !== '') {
        SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
          .fontSize(13)
          .fontColor([ThemeStore.textTertiary(this.textLight)])
          .onClick(() => {
            this.query = '';
          })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(10)
    .backgroundColor(ThemeStore.navBg(this.themeId))
  }

  @Builder
  eventRow(e: ActivityEvent) {
    MacFloat({ lift: -1, radius: 8 }) {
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
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            // PR #14 P1-3：实体类型徽标（日程审计事件与项目事件视觉区分）
            Text(this.entityTypeLabel(e.entityType))
              .fontSize(9)
              .fontColor(e.entityType === 'schedule' ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(6)
              .backgroundColor($r('app.color.gnx_glass_border'))
            Text('v' + e.revision)
              .fontSize(10)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          .width('100%')

          if (e.changedFields.length > 0) {
            Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
              ForEach(e.changedFields, (f: string) => {
                Text(this.fieldLabel(f))
                  .fontSize(10)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(8)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .margin({ right: 5, bottom: 3 })
              }, (f: string) => f)
            }
            .width('100%')
          }

          Text(this.fmtTime(e.ts) + ' · ' + this.actorLabel(e.actor) + ' · 设备 ' + this.deviceSuffix(e.deviceId))
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))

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
  }

  @Builder
  eventDetail(e: ActivityEvent) {
    Column({ space: 6 }) {
      Divider().color($r('app.color.gnx_separator'))
      Row({ space: 8 }) {
        Text('事件 ID')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width(52)
        Text(e.id)
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        Text('实体 ID')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width(52)
        Text(e.entityId)
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        Text('设备 ID')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width(52)
        Text(e.deviceId)
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row() {
        Blank()
        Text('筛选此实体的关联事件')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.accent(this.themeId))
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

  @Builder
  exportPanel() {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('导出操作历史 · JSONL')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          MacFloat({ radius: 6 }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
              .padding(4)
              .onClick(() => {
                this.showExportPanel = false;
              })
          }
        }
        .width('100%')

        Text('将导出当前筛选匹配的 ' + this.filtered().length + ' 条事件（按上方筛选条件）。事件仅含元数据（ID/字段名/版本号），不含内容与聊天，守 D-020。')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))

        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text('默认脱敏')
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text(this.redactOn ? '已开启：设备 ID 截前 8 位，项目名与搜索词打码' : '已关闭：导出完整设备 ID、项目名与搜索词')
              .fontSize(10)
              .fontColor(this.redactOn ? ThemeStore.textTertiary(this.textLight) : ThemeStore.accent(this.themeId))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.redactOn })
            .selectedColor(ThemeStore.accent(this.themeId))
            .width(34)
            .height(19)
            .onChange((isOn: boolean) => {
              this.redactOn = isOn;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // D-021⑤：内容预览——展示脱敏后的真实导出样本（meta 行 + 前 3 条事件行）
        Text('导出内容预览（前 ' + this.previewLines().length + ' 行 / 共 ' + (this.filtered().length + 1) + ' 行）')
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .width('100%')
        Scroll() {
          Column() {
            ForEach(this.previewLines(), (line: string) => {
              Text(line)
                .fontSize(9)
                .fontFamily('monospace')
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .width('100%')
            }, (line: string, idx: number) => idx + '-' + line)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height(96)
        .borderRadius(8)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .padding(8)
        .align(Alignment.TopStart)
        Text('预览与最终导出同数据、同筛选、同脱敏、同序列化，仅 exportedAt 以实际导出时刻为准。')
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')

        if (this.exportMsg !== '') {
          Text(this.exportMsg)
            .fontSize(11)
            .fontColor(this.exportMsg.indexOf('失败') >= 0 ? $r('app.color.gnx_error') : $r('app.color.gnx_success'))
        }

        Row({ space: 10 }) {
          MacFloat({ radius: 16 }) {
            Button('取消')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .height(32)
              .onClick(() => {
                this.showExportPanel = false;
              })
          }
          MacFloat({ radius: 16 }) {
            Button(this.exporting ? '导出中…' : '导出')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
              .backgroundColor(ThemeStore.accent(this.themeId))
              .height(32)
              .enabled(!this.exporting)
              .onClick(() => {
                this.doExport();
              })
          }
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('操作历史')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Text(this.filtered().length + ' / ' + this.allEvents().length + ' 条')
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .margin({ top: 10 })
        Blank()
        MacFloat({ radius: 8 }) {
          SymbolGlyph($r('sys.symbol.doc_text_badge_arrow_up'))
            .fontSize(18)
            .fontColor([ThemeStore.textSecondary(this.textLight)])
            .padding(4)
            .onClick(() => {
              this.showExportPanel = !this.showExportPanel;
              this.exportMsg = '';
            })
        }
      }
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      // D-021⑤：导出面板（脱敏开关默认开，遵循当前筛选，DocumentViewPicker 保存）
      if (this.showExportPanel) {
        this.exportPanel()
      }

      // 筛选面板：搜索 + 操作者/操作/类型/时间四组筛选（规格第 4 节；
      // PR #14 P1-3 新增"类型"= 实体类型 project/schedule）
      GlassCard() {
        Column({ space: 9 }) {
          this.searchBar()
          this.chipRow('操作者', this.actorLabels, this.actorValues)
          this.chipRow('操作', this.actionLabels, this.actionValues)
          this.chipRow('类型', this.entityTypeLabels, this.entityTypeValues)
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
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .margin({ top: 24 })
      } else {
        Text('暂无操作记录，去项目页做点改动吧')
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .margin({ top: 24 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
