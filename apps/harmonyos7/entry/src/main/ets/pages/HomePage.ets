import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { WorkspaceClient, WorkspaceStatus } from '../net/WorkspaceClient';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { Project, ProjectStore, formatDate, formatShort, parseDate, isSchedule, isProjectPaused, isProjectArchived } from '../model/Project';
import { loadProjectsAndSchedules } from '../model/UnifiedTasks';
import { Schedule, ScheduleStore, ScheduleProposalStore } from '../model/Schedule';
import { MapLauncher, MapLaunchResult } from '../model/MapLauncher';
import {
  DEFAULT_CLIPBOARD_STATE,
  DEFAULT_CLIPBOARD_SYNC_ENABLED,
  DEFAULT_GLASS_STYLE,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_CLIPBOARD_STATE,
  KEY_CLIPBOARD_SYNC_ENABLED,
  KEY_GLASS_STYLE,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import { ClipboardSyncEngine, PersistedClipboardState } from '../model/ClipboardSync';
import { ClipboardEntry } from '../net/ClipboardClient';
import { KEY_CLIPBOARD_SSE_CONNECTED } from '../net/ClipboardSseClient';
import { GNX_ANIM_FAST_MS } from '../components/Motion';

const DOMAIN = 0x0011;
const TAG = 'GNX';

@Component
struct ClipActionEdgeButton {
  @Prop expanded: boolean = false;
  @Prop btnHeight: number = 52;
  isRightEdge: boolean = false;
  icon: Resource = $r('sys.symbol.arrow_2_circlepath');
  label: string = '';
  isDanger: boolean = false;
  @Prop themeId: string = DEFAULT_THEME_ID;
  @Prop reduceMotion: boolean = false;
  onHoverStateChange: (isHover: boolean) => void = (_isHover: boolean) => {
  };
  onPressStateChange: (isPressed: boolean) => void = (_isPressed: boolean) => {
  };
  onAction: () => void = () => {
  };

  build() {
    Column({ space: 2 }) {
      SymbolGlyph(this.icon)
        .fontSize(12)
        .fontColor([this.isDanger ? $r('app.color.gnx_error') : ThemeStore.accent(this.themeId)])
      if (this.expanded) {
        Text(this.label)
          .fontSize(9)
          .fontColor(this.isDanger ? $r('app.color.gnx_error') : ThemeStore.accent(this.themeId))
          .maxLines(1)
      }
    }
    .width(this.expanded ? 48 : 22)
    .animation({ duration: this.reduceMotion ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .height(this.btnHeight)
    .justifyContent(FlexAlign.Center)
    .borderRadius(this.isRightEdge ? { topRight: 10, bottomRight: 10 } : 0)
    .backgroundColor(this.expanded ? ThemeStore.navBg(this.themeId) : $r('app.color.gnx_glass_border'))
    .clip(true)
    .onHover((isHover: boolean) => {
      this.onHoverStateChange(isHover);
    })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.onPressStateChange(true);
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.onPressStateChange(false);
      }
    })
    .onClick(() => {
      this.onAction();
    })
  }
}

@Component
export struct HomePage {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_CLIPBOARD_STATE) private clipStateJson: string = DEFAULT_CLIPBOARD_STATE;
  @StorageLink(KEY_CLIPBOARD_SYNC_ENABLED) private clipSyncRaw: string = DEFAULT_CLIPBOARD_SYNC_ENABLED;
  @StorageLink(KEY_CLIPBOARD_SSE_CONNECTED) private clipSseConnected: boolean = false;
  onOpenTab: (tab: number) => void = (_: number) => {
  }; // 点击卡片跳转到指定侧栏页（由 Index 注入）
  @State connState: number = 0; // 0 connecting / 1 online / 2 offline
  @State statusName: string = '';
  @State statusPhase: string = '';
  @State statusTime: string = '';
  @State todayProjects: Project[] = []; // 今日行程：今天在排期内的项目
  @State openProjects: Project[] = []; // 待办：尚未结束（进行中 + 未开始）的项目
  @State overdueProjects: Project[] = []; // Issue #4：超时项——已过截止但未点完成（日程/项目）
  @State mapMsg: string = ''; // PR #21：首页地图跳转降级提示
  @State hoverRowId: string = ''; // 右侧地图边条悬停展开的行
  @State hoveredClipBtn: string = ''; // 'pull' | 'clear' | ''
  @State clipRowHeight: number = 52;
  @State clipBusy: boolean = false;
  @State clipActionHint: string = '';
  @State proposals: Schedule[] = []; // PR #16 收尾：Agent 待审批日程提案（首页「待审批」卡）
  private mapPressedRowKey: string = '';
  private hoverCollapseTimer: number = -1;
  private pressReleaseTimer: number = -1;
  private clipPressedKey: string = '';
  private clipHoverCollapseTimer: number = -1;
  private clipPressReleaseTimer: number = -1;
  private clipBtnPinnedUntil: number = 0;
  // Issue #4：应用回前台（EntryAbility.onForeground）广播的 tick——
  // 首页停留可见时跨过截止日/跨午夜后，回前台立即按新日期重算超时/行程列表。
  @StorageLink('gnx_foreground_tick') @Watch('onForegroundTick') foregroundTick: number = 0;
  // PR #14 P2-2：数据变更 tick——任意写路径（增删改、下行合并、迁移完成）落盘后
  // 广播；首页挂载期间其他页面/后台同步改了数据，切回首页前列表已是最新
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;

  // PR #21：今日行程条目上的地图入口——失败仅轻提示，不阻塞跳转
  private openMap(location: string): void {
    const host: Context | undefined = this.getUIContext().getHostContext();
    const ctx: common.UIAbilityContext | null =
      host !== undefined ? host as common.UIAbilityContext : null;
    MapLauncher.open(location, ctx).then((r: MapLaunchResult) => {
      this.mapMsg = r.ok ? '' : MapLauncher.messageOf(r);
    });
  }

  private onDataTick(): void {
    this.loadProjects();
  }

  private onForegroundTick(): void {
    this.loadProjects();
  }

  aboutToAppear(): void {
    this.refreshStatus();
    this.loadProjects();
  }

  aboutToDisappear(): void {
    this.clearHoverTimer();
    this.clearPressTimer();
    this.clearClipBtnTimer();
  }

  private clearClipBtnTimer(): void {
    if (this.clipHoverCollapseTimer !== -1) {
      clearTimeout(this.clipHoverCollapseTimer);
      this.clipHoverCollapseTimer = -1;
    }
    if (this.clipPressReleaseTimer !== -1) {
      clearTimeout(this.clipPressReleaseTimer);
      this.clipPressReleaseTimer = -1;
    }
    this.clipPressedKey = '';
    this.clipBtnPinnedUntil = 0;
  }

  private handleClipBtnHover(key: string, isHover: boolean): void {
    if (isHover) {
      if (this.clipHoverCollapseTimer !== -1) {
        clearTimeout(this.clipHoverCollapseTimer);
        this.clipHoverCollapseTimer = -1;
      }
      this.hoveredClipBtn = key;
      return;
    }
    if (this.clipHoverCollapseTimer !== -1) {
      clearTimeout(this.clipHoverCollapseTimer);
      this.clipHoverCollapseTimer = -1;
    }
    // 复用首页地图边条的已验证方案：延迟 220ms 收起，防止 M-Pencil 悬停转落笔瞬间的 onHover(false) 提前缩回
    this.clipHoverCollapseTimer = setTimeout(() => {
      this.clipHoverCollapseTimer = -1;
      if (this.hoveredClipBtn === key && this.clipPressedKey !== key && Date.now() >= this.clipBtnPinnedUntil) {
        this.hoveredClipBtn = '';
      }
    }, 220);
  }

  private handleClipBtnPress(key: string, isPressed: boolean): void {
    if (isPressed) {
      if (this.clipHoverCollapseTimer !== -1) {
        clearTimeout(this.clipHoverCollapseTimer);
        this.clipHoverCollapseTimer = -1;
      }
      if (this.clipPressReleaseTimer !== -1) {
        clearTimeout(this.clipPressReleaseTimer);
        this.clipPressReleaseTimer = -1;
      }
      this.clipPressedKey = key;
      return;
    }
    if (this.clipPressReleaseTimer !== -1) {
      clearTimeout(this.clipPressReleaseTimer);
      this.clipPressReleaseTimer = -1;
    }
    // 抬笔后保留 120ms 锁定窗口，保证 onClick 读取到展开状态
    this.clipPressReleaseTimer = setTimeout(() => {
      this.clipPressReleaseTimer = -1;
      if (this.clipPressedKey === key) {
        this.clipPressedKey = '';
      }
    }, 120);
  }

  private clearHoverTimer(): void {
    if (this.hoverCollapseTimer !== -1) {
      clearTimeout(this.hoverCollapseTimer);
      this.hoverCollapseTimer = -1;
    }
  }

  private clearPressTimer(): void {
    if (this.pressReleaseTimer !== -1) {
      clearTimeout(this.pressReleaseTimer);
      this.pressReleaseTimer = -1;
    }
  }

  private handleRowHover(rowKey: string, isHover: boolean): void {
    if (isHover) {
      this.clearHoverTimer();
      this.hoverRowId = rowKey;
      return;
    }
    this.clearHoverTimer();
    // 延迟收起避免 M-Pencil 悬停转落笔瞬间的 onHover(false) 把已展开的地图按钮提前缩回
    this.hoverCollapseTimer = setTimeout(() => {
      this.hoverCollapseTimer = -1;
      if (this.hoverRowId === rowKey && this.mapPressedRowKey !== rowKey) {
        this.hoverRowId = '';
      }
    }, 220);
  }

  // 首页每次切入都会重建（条件渲染），此时重读最新项目数据保证同步
  private loadProjects(): void {
    ProjectStore.ensureSeeded();
    this.proposals = ScheduleProposalStore.load();
    const today: string = formatDate(new Date());
    const allProjects: Project[] = ProjectStore.load();
    const pausedIds: Set<string> = new Set<string>();
    const archivedIds: Set<string> = new Set<string>();
    for (const proj of allProjects) {
      if (isProjectPaused(proj)) {
        pausedIds.add(proj.id);
      } else if (isProjectArchived(proj)) {
        archivedIds.add(proj.id);
      }
    }
    const linkMap: Map<string, string> = new Map<string, string>();
    for (const sc of ScheduleStore.load()) {
      if (sc.id !== '' && sc.projectId !== '') {
        linkMap.set(sc.id, sc.projectId);
      }
    }
    const isArchivedItem = (p: Project): boolean => {
      if (isProjectArchived(p)) {
        return true;
      }
      const pid: string | undefined = linkMap.get(p.id);
      return pid !== undefined && archivedIds.has(pid);
    };
    const isPausedItem = (p: Project): boolean => {
      if (isProjectPaused(p)) {
        return true;
      }
      const pid: string | undefined = linkMap.get(p.id);
      return pid !== undefined && pausedIds.has(pid);
    };
    // Issue #4：已完成的不再进首页任何列表（只在项目栏(已完成)分组可见）
    // PR 1：已归档项目及挂靠日程在首页隐藏；已暂停项目及挂靠日程不提示逾期
    const visible: Project[] = loadProjectsAndSchedules().filter(
      (p: Project) => !p.hidden && !p.done && !isArchivedItem(p));
    this.todayProjects = visible.filter((p: Project) => p.startDate <= today && p.endDate >= today);
    this.openProjects = visible.filter((p: Project) => p.endDate >= today);
    // 无截止日期（''）不算超时——与 checkOverdue 排空 endDate 的语义一致（GPT 终审 R4）
    this.overdueProjects = visible.filter((p: Project) => !isPausedItem(p) && p.endDate !== '' && p.endDate < today);
  }

  private refreshStatus(): void {
    this.connState = 0;
    this.statusName = '';
    this.statusPhase = '';
    this.statusTime = '';
    WorkspaceClient.fetchStatus()
      .then((status: WorkspaceStatus) => {
        hilog.info(DOMAIN, TAG, 'workspace status fetched: %{public}s', status.serverTime);
        this.connState = 1;
        this.statusName = status.workspaceName + ' · ' + status.version;
        this.statusPhase = status.phase;
        this.statusTime = status.serverTime;
      })
      .catch((err: Error) => {
        hilog.error(DOMAIN, TAG, 'workspace status failed: %{public}s', err.message);
        this.connState = 2;
      });
  }

  @Builder
  statusTile() {
    GlassCard({ interactive: true }) {
      Column() {
        Row({ space: 8 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.connState === 1 ? $r('app.color.gnx_success') :
              (this.connState === 2 ? $r('app.color.gnx_error') : ThemeStore.textTertiary(this.textLight)))
          Text('后端状态')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        Blank()
        Text(this.connState === 1 ? '已连接' : (this.connState === 2 ? '未连接 · 点击重试' : '连接中…'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        if (this.connState === 1) {
          Text(this.statusName)
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .margin({ top: 3 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.statusPhase + ' · ' + this.statusTime)
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .margin({ top: 2 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .height(148)
      .onClick(() => {
        this.refreshStatus();
      })
    }
  }

  // PR #16 收尾：待审批摘要——真实数量 + 首条提案名；为空保持占位文案
  private approvalSummary(): string {
    if (this.proposals.length === 0) {
      return '暂无待审批事项';
    }
    const first: Schedule = this.proposals[0];
    const name: string = first.name !== '' ? first.name : '未命名日程';
    if (this.proposals.length === 1) {
      return name;
    }
    return this.proposals.length + ' 项 · ' + name;
  }

  // 待审批卡：与信息位同构，但可点击跳转日程页（tab 14）处理提案
  @Builder
  approvalTile() {
    GlassCard({ interactive: true }) {
      Column() {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.seal'))
            .fontSize(20)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('待审批')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        Blank()
        Text(this.approvalSummary())
          .fontSize(12)
          .fontColor(this.proposals.length > 0 ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .onClick(() => {
        this.hoverRowId = '';
        this.onOpenTab(14);
      })
    }
  }

  @Builder
  infoTile(icon: Resource, title: string, value: string) {
    GlassCard() {
      Column() {
        Row({ space: 8 }) {
          SymbolGlyph(icon)
            .fontSize(20)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text(title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
        }
        Blank()
        Text(value)
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .height(148)
    }
  }

  // 日程/项目左侧竖排边条：占满行高，字竖排（日程=金色，项目=次要色）
  @Builder
  sideTag(p: Project) {
    Column() {
      Text(isSchedule(p) ? '日\n程' : '项\n目')
        .fontSize(9)
        .lineHeight(13)
        .textAlign(TextAlign.Center)
        .fontColor(isSchedule(p) ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
    }
    .width(16)
    .height(46)
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.gnx_glass_border'))
    .borderRadius({ topLeft: 8, bottomLeft: 8 })
  }

  // 右侧地图边条：默认窄条（仅图标），鼠标/M-Pencil 悬停或首点展开为「地图」
  // 贴齐外层 Row 右边缘且不使用 offset()，确保视觉区域与触控命中区 100% 重合（修复手写笔点偏误触行跳转）
  @Builder
  mapEdgeBar(p: Project, rowKey: string) {
    Column({ space: 2 }) {
      SymbolGlyph($r('sys.symbol.map'))
        .fontSize(12)
        .fontColor([ThemeStore.accent(this.themeId)])
      if (this.hoverRowId === rowKey) {
        Text('地图')
          .fontSize(9)
          .fontColor(ThemeStore.accent(this.themeId))
      }
    }
    .width(this.hoverRowId === rowKey ? 44 : 24)
    .animation({ duration: ThemeStore.isReduceMotion() ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .height(46)
    .justifyContent(FlexAlign.Center)
    .borderRadius({ topRight: 10, bottomRight: 10 })
    .backgroundColor(this.hoverRowId === rowKey ? ThemeStore.navBg(this.themeId) : $r('app.color.gnx_glass_border'))
    .clip(true)
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.clearHoverTimer();
        this.clearPressTimer();
        this.mapPressedRowKey = rowKey;
      } else if (ev.type === TouchType.Cancel) {
        this.clearPressTimer();
        if (this.mapPressedRowKey === rowKey) {
          this.mapPressedRowKey = '';
        }
      } else if (ev.type === TouchType.Up) {
        this.clearPressTimer();
        this.pressReleaseTimer = setTimeout(() => {
          this.pressReleaseTimer = -1;
          if (this.mapPressedRowKey === rowKey) {
            this.mapPressedRowKey = '';
          }
        }, 120);
      }
    })
    .onClick(() => {
      this.clearHoverTimer();
      this.clearPressTimer();
      this.mapPressedRowKey = '';
      // 鼠标/M-Pencil 悬停整行已展开，点击即打开地图；
      // 纯触屏无悬停时：首次精准点击边条展开，展开后再次点击打开地图
      if (this.hoverRowId !== rowKey) {
        this.hoverRowId = rowKey;
        return;
      }
      this.hoverRowId = '';
      this.openMap(p.location);
    })
  }

  // 今日行程 / 待办任务共用条目行：左侧竖排边条 + 色点 + 名称 + 日期/状态 + 右侧贴边地图条
  @Builder
  taskRow(p: Project, rowKey: string, dateText: string, onRowTap: () => void) {
    MacFloat({ lift: -1, radius: 10 }) {
      Row({ space: 0 }) {
        this.sideTag(p)
        Row({ space: 10 }) {
          Circle({ width: 10, height: 10 })
            .fill(p.color)
          Text(p.name)
            .fontSize(15)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(dateText)
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .layoutWeight(1)
        .padding({ left: 10, right: p.location !== '' ? 8 : 12 })
        .alignItems(VerticalAlign.Center)

        if (p.location !== '') {
          this.mapEdgeBar(p, rowKey)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 46 })
      .padding({ left: 0, right: 0 })
      .borderRadius(10)
      .clip(true)
      .backgroundColor(ThemeStore.navBg(this.themeId))
      .border(ThemeStore.rowBorder(this.themeId, this.glassStyle, this.wallpaperUri, this.wallpaperLumaDark))
      .onHover((isHover: boolean) => {
        this.handleRowHover(rowKey, isHover);
      })
      .onClick(onRowTap)
    }
  }

  private openTodayCalendar(): void {
    this.hoverRowId = '';
    AppStorage.setOrCreate<string>('gnx_pending_day', formatDate(new Date()));
    this.onOpenTab(2);
  }

  // 今日行程大卡：列出今天的行程，点开跳日历并打开今日详情
  @Builder
  scheduleCard() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.clock'))
            .fontSize(22)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('今日行程')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          Text(this.todayProjects.length > 0 ? this.todayProjects.length + ' 个行程' : '')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .width('100%')

        if (this.todayProjects.length === 0) {
          Text('暂无日程')
            .fontSize(14)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .padding({ top: 6, bottom: 6 })
        } else {
          ForEach(this.todayProjects.slice(0, 4), (p: Project) => {
            this.taskRow(
              p,
              'today-' + p.id,
              isSchedule(p) ? formatShort(p.startDate) : formatShort(p.startDate) + ' ~ ' + formatShort(p.endDate),
              () => this.openTodayCalendar()
            )
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color + '-' + p.location)
          if (this.todayProjects.length > 4) {
            Text('还有 ' + (this.todayProjects.length - 4) + ' 个行程未展示')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onClick(() => this.openTodayCalendar())
    }
  }

  // 待办大卡：列出尚未结束的任务，点开跳项目/日程页（带与今日行程一致的右侧地图边条）
  @Builder
  todoCard() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.list_checkmark'))
            .fontSize(22)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('待办任务')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          Text(this.openProjects.length > 0 ? this.openProjects.length + ' 个任务' : '')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .width('100%')

        if (this.openProjects.length === 0) {
          Text('暂无任务')
            .fontSize(14)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .padding({ top: 6, bottom: 6 })
        } else {
          ForEach(this.openProjects.slice(0, 4), (p: Project) => {
            this.taskRow(
              p,
              'todo-' + p.id,
              p.startDate <= formatDate(new Date()) ? '进行中' : formatShort(p.startDate) + ' 开始',
              () => {
                // 条目级分流：日程 → 日程页，项目 → 项目页
                this.hoverRowId = '';
                this.onOpenTab(isSchedule(p) ? 14 : 3);
              }
            )
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color + '-' + p.location)
          if (this.openProjects.length > 4) {
            Text('还有 ' + (this.openProjects.length - 4) + ' 个任务未展示')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  // Issue #4：超时天数（今天 - 截止日）
  private overdueDays(p: Project): number {
    const diff: number = parseDate(formatDate(new Date())).getTime() - parseDate(p.endDate).getTime();
    return Math.floor(diff / 86400000);
  }

  // Issue #4：超时项卡——到期没点完成的条目（日程/项目）集中提示，点开跳对应页处理
  @Builder
  overdueCard() {
    if (this.overdueProjects.length > 0) {
      GlassCard() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(22)
              .fontColor([$r('app.color.gnx_error')])
            Text('超时项')
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)
            Text(this.overdueProjects.length + ' 个超时')
              .fontSize(12)
              .fontColor($r('app.color.gnx_error'))
          }
          .width('100%')

          ForEach(this.overdueProjects.slice(0, 4), (p: Project) => {
            MacFloat({ lift: -1, radius: 10 }) {
              Row({ space: 0 }) {
                this.sideTag(p)
                Row({ space: 10 }) {
                  Circle({ width: 10, height: 10 })
                    .fill(p.color)
                  Text(p.name)
                    .fontSize(15)
                    .fontColor(ThemeStore.textPrimary(this.textLight))
                    .layoutWeight(1)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.overdueDays(p) > 0 ? '超时 ' + this.overdueDays(p) + ' 天' : '今日截止')
                    .fontSize(12)
                    .fontColor($r('app.color.gnx_error'))
                }
                .layoutWeight(1)
                .padding({ left: 12, right: 12 })
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 46 })
              .padding({ left: 0, right: 12 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .border(ThemeStore.rowBorder(this.themeId, this.glassStyle, this.wallpaperUri, this.wallpaperLumaDark))
              .onClick(() => {
                // 条目级分流：超时日程 → 日程页，超时项目 → 项目页
                this.onOpenTab(isSchedule(p) ? 14 : 3);
              })
            }
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color)
          if (this.overdueProjects.length > 4) {
            Text('还有 ' + (this.overdueProjects.length - 4) + ' 个超时项未展示')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }

  build() {
    Column({ space: 12 }) {
      Text('首页')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .width('100%')
        .margin({ top: 28, bottom: 8 })

      if (this.mapMsg !== '') {
        Text(this.mapMsg)
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }

      this.scheduleCard()
      this.todoCard()
      this.clipboardCard()
      this.overdueCard()

      // 优先级最低的两个信息位：审批在前、后端状态在后
      Row({ space: 12 }) {
        Column() {
          this.approvalTile()
        }
        .layoutWeight(1)

        Column() {
          this.statusTile()
        }
        .layoutWeight(1)
      }
      .width('100%')
      .onClick(() => {
        // 触屏点击页面空白处收起地图侧边条与剪贴板按钮
        this.hoverRowId = '';
        this.hoveredClipBtn = '';
      })
    }
    .width('100%')
    .padding({ left: 24, right: 24, bottom: 24 })
    .onClick(() => {
      // 触屏点击页面任意空白区域（含顶部留白）收起地图侧边条与剪贴板按钮
      this.hoverRowId = '';
      this.hoveredClipBtn = '';
    })
  }

  private parsedClipState(): PersistedClipboardState {
    if (this.clipStateJson === '') {
      return ClipboardSyncEngine.loadState();
    }
    return ClipboardSyncEngine.loadState();
  }

  private clipServerBadgeLabel(): string {
    if (this.clipSyncRaw !== '1') {
      return this.connState === 1 ? '服务器已连 · 同步关' : '同步未开启';
    }
    if (this.clipSseConnected) {
      return '已连接同步服务器';
    }
    return this.connState === 1 ? '服务器在线 · 重连中' : '同步服务器未连接';
  }

  private clipServerBadgeDotColor(): ResourceColor {
    if (this.clipSyncRaw !== '1') {
      return this.connState === 1 ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight);
    }
    if (this.clipSseConnected) {
      return '#34C759';
    }
    return this.connState === 1 ? '#FF9F0A' : $r('app.color.gnx_error');
  }

  private openClipboardSettings(): void {
    this.hoverRowId = '';
    this.hoveredClipBtn = '';
    AppStorage.setOrCreate<string>('gnx_pending_settings_category', 'sync');
    AppStorage.setOrCreate<string>('gnx_pending_settings_focus', 'clipboard');
    AppStorage.setOrCreate<number>('gnx_pending_settings_tick', Date.now());
    this.onOpenTab(15);
  }

  private pullClipboardFromHome(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    this.clipActionHint = '拉取中…';
    ClipboardSyncEngine.pullRemote(true)
      .then((st: PersistedClipboardState) => {
        this.clipActionHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipActionHint = '拉取失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  private pushClipboardFromHome(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    this.clipActionHint = '推送中…';
    ClipboardSyncEngine.pushFromPasteButton()
      .then((st: PersistedClipboardState) => {
        this.clipActionHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipActionHint = '推送失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  private clearClipboardFromHome(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    this.clipActionHint = '清空中…';
    ClipboardSyncEngine.clearRemote()
      .then((st: PersistedClipboardState) => {
        this.clipActionHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipActionHint = '清空失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  @Builder
  clipActionEdgePill(key: string, icon: Resource, label: string, isDanger: boolean, isRightEdge: boolean,
    onAction: () => void) {
    ClipActionEdgeButton({
      expanded: this.hoveredClipBtn === key,
      btnHeight: this.clipRowHeight,
      isRightEdge: isRightEdge,
      icon: icon,
      label: label,
      isDanger: isDanger,
      themeId: this.themeId,
      reduceMotion: ThemeStore.isReduceMotion(),
      onHoverStateChange: (isHover: boolean): void => {
        this.handleClipBtnHover(key, isHover);
      },
      onPressStateChange: (isPressed: boolean): void => {
        this.handleClipBtnPress(key, isPressed);
      },
      onAction: (): void => {
        // 复用地图边条逻辑：悬停/靠近已展开则直接执行；
        // 非危险操作（手动拉取）单次点击也直接执行；
        // 危险操作（清空云端）若未展开则展开并锁定 3s，避免抬笔瞬缩。
        if (!isDanger || this.hoveredClipBtn === key) {
          this.clearClipBtnTimer();
          this.hoveredClipBtn = '';
          onAction();
          return;
        }
        this.clearClipBtnTimer();
        this.hoveredClipBtn = key;
        this.clipBtnPinnedUntil = Date.now() + 3000;
        this.clipHoverCollapseTimer = setTimeout(() => {
          this.clipHoverCollapseTimer = -1;
          this.clipBtnPinnedUntil = 0;
          if (this.hoveredClipBtn === key && this.clipPressedKey !== key) {
            this.hoveredClipBtn = '';
          }
        }, 3000);
      }
    })
  }

  @Builder
  clipboardCard() {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.text_clipboard'))
            .fontSize(22)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('最近剪贴板')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)

          MacFloat({ radius: 14 }) {
            PasteButton({
              icon: PasteIconStyle.LINES,
              text: PasteDescription.PASTE,
              buttonType: ButtonType.Capsule
            })
              .fontSize(11)
              .fontColor(ThemeStore.onAccent(this.themeId))
              .backgroundColor(ThemeStore.accent(this.themeId))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.pushClipboardFromHome();
                } else {
                  this.clipActionHint = '未获取粘贴授权，请重试';
                }
              })
          }

          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 })
              .fill(this.clipServerBadgeDotColor())
            Text(this.clipServerBadgeLabel())
              .fontSize(11)
              .fontColor(this.clipSseConnected && this.clipSyncRaw === '1'
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.textSecondary(this.textLight))
          }
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .border(ThemeStore.rowBorder(this.themeId, this.glassStyle, this.wallpaperUri, this.wallpaperLumaDark))
        }
        .width('100%')

        MacFloat({ lift: -1, radius: 10 }) {
          Row({ space: 0 }) {
            Column({ space: 3 }) {
              if (this.parsedClipState().latest !== null) {
                Text((this.parsedClipState().latest as ClipboardEntry).text)
                  .fontSize(14)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('来自 ' + (this.parsedClipState().latest as ClipboardEntry).sourceDevice
                  + ' · ' + (this.parsedClipState().latest as ClipboardEntry).sourcePlatform)
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              } else {
                Text('暂无云端剪贴板记录')
                  .fontSize(14)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                Text('点击卡片前往跨端剪贴板同步设置')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .padding({ left: 10, right: 8, top: 7, bottom: 7 })
            .onAreaChange((_oldArea: Area, newArea: Area) => {
              const measured: number = typeof newArea.height === 'number' ? newArea.height : 52;
              const nextH: number = measured > 52 ? measured : 52;
              if (Math.abs(nextH - this.clipRowHeight) > 0.5) {
                this.clipRowHeight = nextH;
              }
            })

            Row({ space: 1 }) {
              this.clipActionEdgePill(
                'pull',
                $r('sys.symbol.arrow_2_circlepath'),
                '手动拉取',
                false,
                false,
                () => {
                  this.pullClipboardFromHome();
                }
              )
              this.clipActionEdgePill(
                'clear',
                $r('sys.symbol.trash'),
                '清空云端',
                true,
                true,
                () => {
                  this.clearClipboardFromHome();
                }
              )
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: 0, right: 0 })
          .borderRadius(10)
          .clip(true)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .border(ThemeStore.rowBorder(this.themeId, this.glassStyle, this.wallpaperUri, this.wallpaperLumaDark))
        }

        if (this.clipActionHint !== '') {
          Text(this.clipActionHint)
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        this.openClipboardSettings();
      })
    }
  }
}
