import { common } from '@kit.AbilityKit';
import { HomePage } from './HomePage';
import { AgentPage } from './AgentPage';
import { CalendarPage } from './CalendarPage';
import { ProjectsPage } from './ProjectsPage';
import { SchedulePage } from './SchedulePage';
import { NotesPage } from './NotesPage';
import { ScheduledTasksPage } from './ScheduledTasksPage';
import { TeamPage } from './TeamPage';
import { GroupsPage } from './GroupsPage';
import { ModelsPage } from './ModelsPage';
import { OpenClawPage } from './OpenClawPage';
import { SkillsPage } from './SkillsPage';
import { TerminalPage } from './TerminalPage';
import { FilesPage } from './FilesPage';
import { ActivityPage } from './ActivityPage';
import { SettingsPage } from './SettingsPage';
import { Project, ProjectStore, isSchedule, bumpDataTick, cleanStringList } from '../model/Project';
import { Schedule, ScheduleStore } from '../model/Schedule';
import { Contact, ContactStore } from '../model/Contact';
import { loadProjectsAndSchedules, runMigrationIfReconciled } from '../model/UnifiedTasks';
import { SyncCoordinator } from '../model/SyncCoordinator';
import { SyncSchema } from '../model/SyncSchema';
import { ClipboardSyncEngine } from '../model/ClipboardSync';
import { NoteSyncEngine } from '../model/NoteStore';
import { ClipboardNotifier, ClipboardToastPayload, KEY_CLIPBOARD_TOAST_JSON } from '../model/ClipboardNotifier';
import { ClipboardSseManager } from '../net/ClipboardSseClient';
import { FolderSyncEngine } from '../model/FolderSync';
import { PrivacyConsentStore } from '../model/PrivacyPolicy';
import { FirstLaunchPrivacyOverlay } from '../components/PrivacyAndAboutViews';
import { LinkedResourcesModal } from '../components/LinkedResourcesModal';
import {
  KEY_IMMERSIVE_DECOR_ACTIVE,
  KEY_TITLE_BAR_HEIGHT_VP,
  KEY_TITLE_BTN_RESERVED_VP,
  WindowCloseController
} from '../model/WindowCloseController';
import {
  DEFAULT_GLASS_STYLE,
  DEFAULT_PROFILE_AVATAR,
  DEFAULT_PROFILE_DEVICE_LABEL,
  DEFAULT_PROFILE_NAME,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_BLUR,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_SCRIM,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_STYLE,
  KEY_PROFILE_AVATAR,
  KEY_PROFILE_DEVICE_LABEL,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_BLUR,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_SCRIM,
  KEY_WALLPAPER_URI,
  ThemePalette,
  ThemeStore,
  clampInt,
  rgbaHex
} from '../model/ThemeStore';
import { PhotoImportBridge } from '../net/PhotoImportBridge';
import { GNX_ANIM_FAST_MS, GNX_ANIM_SIDEBAR_MS } from '../components/Motion';
import { MacFloat } from '../components/MacFloat';

@Component
struct SidebarNavItem {
  label: string = '';
  iconActive: Resource = $r('sys.symbol.house_fill');
  iconNormal: Resource = $r('sys.symbol.house');
  @Prop active: boolean = false;
  @Prop sidebarExpanded: boolean = true;
  @Prop accentColor: string = '#B8860B';
  @Prop activeBgColor: string = '#14B8860B';
  @Prop reduceMotion: boolean = false;
  onSelect: () => void = () => {
  };
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Row({ space: 10 }) {
      SymbolGlyph(this.active ? this.iconActive : this.iconNormal)
        .fontSize(20)
        .fontColor([this.active ? this.accentColor : ThemeStore.textSecondary(this.textLight)])
      if (this.sidebarExpanded) {
        Text(this.label)
          .fontSize(14)
          .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.active ? this.accentColor : ThemeStore.textSecondary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .translate({ y: this.reduceMotion ? 0 : (this.pressed ? 0 : (this.hovered ? -1 : 0)) })
    .shadow(this.hovered && !this.pressed && !this.reduceMotion
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: this.reduceMotion ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .width('100%')
    .height(44)
    .padding({ left: 10, right: 10 })
    .borderRadius(10)
    .backgroundColor(this.active ? this.activeBgColor : Color.Transparent)
    .justifyContent(this.sidebarExpanded ? FlexAlign.Start : FlexAlign.Center)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressed = true;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      this.onSelect();
    })
  }
}

/**
 * 侧栏右边缘垂直分割条 + 收起/展开小竖条手柄（< / >）。
 * hover/press 状态下沉在自身组件内，不触发整页重建。
 */
@Component
struct SidebarEdgeHandle {
  @Prop expanded: boolean = true;
  @Prop sidebarSolid: string = '#F4F4F6';
  @Prop accentColor: string = '#B8860B';
  @Prop reduceMotion: boolean = false;
  onToggle: () => void = () => {
  };
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Divider()
        .vertical(true)
        .height('100%')
        .color($r('app.color.gnx_separator'))

      Column() {
        SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
          .fontSize(10)
          .fontColor([this.hovered ? this.accentColor : ThemeStore.textSecondary(this.textLight)])
      }
      .translate({ y: this.reduceMotion ? 0 : (this.pressed ? 0.5 : (this.hovered ? -1 : 0)) })
      .shadow(this.hovered && !this.pressed && !this.reduceMotion
        ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
        : { radius: 3, color: $r('app.color.gnx_shadow'), offsetY: 1 })
      .animation({ duration: this.reduceMotion ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
      .width(14)
      .height(48)
      .borderRadius(7)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .backgroundColor(this.sidebarSolid)
      .border({ width: 0.6, color: $r('app.color.gnx_separator') })
      .onHover((isHover: boolean) => {
        this.hovered = isHover;
      })
      .onTouch((ev: TouchEvent) => {
        if (ev.type === TouchType.Down) {
          this.pressed = true;
        } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick(() => {
        this.onToggle();
      })
    }
    .width(14)
    .height('100%')
  }
}

class SearchResult {
  label: string = '';
  kind: string = ''; // '项目' | '联系人'
  tab: number = 0;
  contactId: string = '';

  constructor(label: string, kind: string, tab: number, contactId: string) {
    this.label = label;
    this.kind = kind;
    this.tab = tab;
    this.contactId = contactId;
  }
}

@Entry
@Component
struct Index {
  @State currentTab: number = 0;
  @State sidebarExpanded: boolean = true;
  @State searchQuery: string = '';
  @State searchProjects: Project[] = [];
  @State searchContacts: Contact[] = [];
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_SCRIM) private wallpaperScrim: string = DEFAULT_WALLPAPER_SCRIM;
  @StorageLink(KEY_WALLPAPER_BLUR) private wallpaperBlur: string = DEFAULT_WALLPAPER_BLUR;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_TEXT_LIGHT) @Watch('onDecorThemeChange') private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;
  @StorageLink(KEY_IMMERSIVE_DECOR_ACTIVE) private immersiveDecorActive: boolean = false;
  @StorageLink(KEY_TITLE_BAR_HEIGHT_VP) private titleBarHeightVp: number = 40;
  @StorageLink(KEY_TITLE_BTN_RESERVED_VP) private titleBtnReservedVp: number = 0;
  private lastTitleBarDownMs: number = 0;
  @StorageLink(KEY_PROFILE_NAME) private profileName: string = DEFAULT_PROFILE_NAME;
  @StorageLink(KEY_PROFILE_AVATAR) private profileAvatar: string = DEFAULT_PROFILE_AVATAR;
  @StorageLink(KEY_PROFILE_DEVICE_LABEL) private profileDeviceLabel: string = DEFAULT_PROFILE_DEVICE_LABEL;
  // PR #14 P2-2：数据变更 tick——任意写路径（页面增删改、下行合并、迁移完成）
  // 落盘后广播；侧边栏搜索源（searchProjects）按最新数据重载，解决冷启动异步
  // 同步/迁移完成后搜索仍显示旧数据的问题
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;
  @StorageLink('gnx_pending_tab_tick') @Watch('onPendingTabTick') private pendingTabTick: number = 0;
  @StorageLink(KEY_CLIPBOARD_TOAST_JSON) @Watch('onClipToastJson') private clipToastJson: string = '';
  @State private clipToast: ClipboardToastPayload | null = null;
  @State private privacyAccepted: boolean = PrivacyConsentStore.isAccepted();
  // PR 2：项目 / 日程关联资料液态玻璃悬浮窗（挂载根 Stack，滚动列表后也始终居中于视口）
  @State private linkedModalKind: string = ''; // '' | 'project' | 'schedule'
  @State private linkedModalId: string = '';
  @State private linkedModalStartPicker: boolean = false;
  @State private linkedModalRev: number = 0;
  private clipToastTimer: number = -1;
  private clipToastActionTimer: number = -1;
  private clipToastActionPending: boolean = false;
  private syncPollTimer: number = -1;
  private syncPollTicks: number = 0;

  private onClipToastJson(): void {
    if (this.clipToastJson === '') {
      this.clipToast = null;
      this.clipToastActionPending = false;
      return;
    }
    try {
      const parsed: ClipboardToastPayload = JSON.parse(this.clipToastJson) as ClipboardToastPayload;
      if (parsed && typeof parsed.preview === 'string') {
        this.clipToastActionPending = false;
        this.clipToast = parsed;
        if (this.clipToastTimer >= 0) {
          clearTimeout(this.clipToastTimer);
        }
        this.clipToastTimer = setTimeout(() => {
          this.dismissClipToast();
        }, 4000);
      }
    } catch (e) {
      // ignore invalid toast json
    }
  }

  private clearClipToastTimers(): void {
    if (this.clipToastTimer >= 0) {
      clearTimeout(this.clipToastTimer);
      this.clipToastTimer = -1;
    }
    if (this.clipToastActionTimer >= 0) {
      clearTimeout(this.clipToastActionTimer);
      this.clipToastActionTimer = -1;
    }
  }

  private dismissClipToast(): void {
    this.clearClipToastTimers();
    this.clipToastActionPending = false;
    this.clipToast = null;
    ClipboardNotifier.dismissToast();
  }

  private scheduleDismissClipToast(): void {
    if (this.clipToastActionPending) {
      return;
    }
    this.clipToastActionPending = true;
    this.clearClipToastTimers();
    this.clipToastActionTimer = setTimeout(() => {
      this.clipToastActionTimer = -1;
      this.dismissClipToast();
    }, 40);
  }

  private scheduleOpenClipToastSettings(): void {
    if (this.clipToastActionPending) {
      return;
    }
    this.clipToastActionPending = true;
    this.clearClipToastTimers();
    this.clipToastActionTimer = setTimeout(() => {
      this.clipToastActionTimer = -1;
      this.dismissClipToast();
      AppStorage.setOrCreate<string>('gnx_pending_settings_category', 'sync');
      AppStorage.setOrCreate<string>('gnx_pending_settings_focus', 'clipboard');
      AppStorage.setOrCreate<number>('gnx_pending_settings_tick', Date.now());
      this.currentTab = 15;
    }, 40);
  }

  private onDataTick(): void {
    this.searchProjects = loadProjectsAndSchedules();
  }

  private onDecorThemeChange(): void {
    WindowCloseController.syncDecorColorMode(this.textLight === '1');
  }

  private titleButtonReservedVp(): number {
    if (this.titleBtnReservedVp > 0) {
      return this.titleBtnReservedVp;
    }
    return 132;
  }

  private handleTitleStripTouch(event: TouchEvent): void {
    if (event.type !== TouchType.Down) {
      return;
    }
    const now: number = Date.now();
    if (this.lastTitleBarDownMs > 0 && now - this.lastTitleBarDownMs <= 320) {
      this.lastTitleBarDownMs = 0;
      WindowCloseController.toggleMaximize();
      return;
    }
    this.lastTitleBarDownMs = now;
    WindowCloseController.startWindowMoving();
  }

  private onPendingTabTick(): void {
    const tabVal: number | undefined = AppStorage.get<number>('gnx_pending_tab_value');
    if (tabVal !== undefined && tabVal >= 0) {
      AppStorage.setOrCreate<number>('gnx_pending_tab_value', -1);
      this.currentTab = tabVal;
    }
  }

  private startForegroundSyncPolling(): void {
    if (this.syncPollTimer >= 0) {
      return;
    }
    this.syncPollTimer = setInterval(() => {
      const inFg: boolean | undefined = AppStorage.get<boolean>('gnx_app_in_foreground');
      if (inFg === false) {
        return;
      }
      this.syncPollTicks += 1;
      if (ThemeStore.clipboardSyncEnabled()) {
        // 本地剪贴板上传独立于 SSE 连接态：按 changeCount 轻量防重检测，只要变动立即静默上传
        ClipboardSyncEngine.trySilentPushLocal(false).catch(() => {
          // ignore
        });
        if (!ClipboardSseManager.isConnected() && this.syncPollTicks % 10 === 0) {
          // SSE 断线重连期间以 15s 频率兜底拉取对账
          ClipboardSyncEngine.triggerBackground();
        }
      }
      if (this.syncPollTicks % 20 === 0) {
        FolderSyncEngine.triggerBackground(this.hostContext());
      }
    }, 1500);
  }

  aboutToDisappear(): void {
    if (this.syncPollTimer >= 0) {
      clearInterval(this.syncPollTimer);
      this.syncPollTimer = -1;
    }
    this.clearClipToastTimers();
  }

  aboutToAppear(): void {
    this.privacyAccepted = PrivacyConsentStore.isAccepted();
    ProjectStore.ensureSeeded();
    ContactStore.ensureSeeded();
    this.searchProjects = loadProjectsAndSchedules();
    this.searchContacts = ContactStore.load();
    this.startForegroundSyncPolling();
    // Issue #7 v8 阶段三 + PR #11 审查修复②：旧式单日日程迁移到 ScheduleStore
    // 必须先完成"下行同步 + 旧 Project 操作有效对账"，再基于最新远端状态执行——
    // 迁移在 downSync 成功（远端状态已知）后进行，否则本轮推迟到下次联网启动
    // （避免旧本地数据迁移出副本后与远端更新形成重复）。
    // PR #11 三轮 P1-1：对账必须"有效"——drainOutbox 的 Promise settle ≠ 投递成功
    // （网络失败 catch 兜底、服务端 conflict 均正常 settle），runMigrationIfReconciled
    // 显式区分 网络失败/未解决冲突/仍有待处理旧 Project 操作，非 RECONCILED 一律
    // 推迟本轮迁移（Outbox 与本地数据保持原样，迁移幂等，下次启动重试）。
    // PR #11 四轮：invalid（协议拒绝）≠ 成功对账（REJECTED，条目隔离保留）；
    // 五轮：状态机上线前的旧版迁移副本与旧版 started 记录均由迁移门经远端登记表
    // 核对（本地 Activity/revision 不足为凭），远端不可达/类型版本不匹配 →
    // 迁移推迟、本地数据保留。
    // 同步暂停（Schema 高于客户端）时迁移一并推迟：无法核对远端状态前不迁移，
    // 恢复兼容客户端后下次启动自然执行（迁移幂等，推迟无副作用）。
    if (SyncSchema.syncSuspended()) {
      return;
    }
    SyncCoordinator.downSync() // PR #14 P1-2：启动时下行同步（协调器统一分发 project/schedule；失败 reject → 迁移推迟）
      .then(() => runMigrationIfReconciled('user')) // 三轮 P1-1 迁移门：有效对账通过才执行迁移
      .then((migrated: boolean) => {
        if (migrated) {
          SyncCoordinator.drainOutbox(); // 迁移产生的 upsert/delete op 补投递（发起即可）
          // PR #14 审查 P3：迁移落盘同样广播 tick，首页/日历等已挂载页面同步刷新
          bumpDataTick();
          this.searchProjects = loadProjectsAndSchedules();
        }
      })
      .catch(() => {
        // 下行失败（离线/服务端不可达）：迁移推迟到下次联网启动
      });
  }

  private searchResults(): SearchResult[] {
    const q: string = this.searchQuery.trim().toLowerCase();
    if (q === '') {
      return [];
    }
    const out: SearchResult[] = [];
    for (const p of this.searchProjects) {
      if (p.name.toLowerCase().indexOf(q) >= 0 || p.desc.toLowerCase().indexOf(q) >= 0) {
        // 日程（单日）与项目（跨天）分属不同页签
        out.push(new SearchResult(p.name, isSchedule(p) ? '日程' : '项目', isSchedule(p) ? 14 : 3, ''));
      }
    }
    for (const c of this.searchContacts) {
      if (c.name.toLowerCase().indexOf(q) >= 0 || c.title.toLowerCase().indexOf(q) >= 0) {
        out.push(new SearchResult(c.name, '联系人', 6, c.id));
      }
    }
    for (const n of NoteSyncEngine.listVisibleNotes('', q)) {
      out.push(new SearchResult(n.title === '' ? '无标题笔记' : n.title, '笔记', 4, n.id));
    }
    return out.slice(0, 8);
  }

  private toggleSidebar(expand: boolean): void {
    const duration: number = this.reduceMotion === '1' ? 0 : GNX_ANIM_SIDEBAR_MS;
    this.getUIContext().animateTo({ duration: duration, curve: Curve.Smooth }, () => {
      this.sidebarExpanded = expand;
    });
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private activePalette(): ThemePalette {
    return ThemeStore.paletteById(this.themeId);
  }

  private effectiveSidebarSolid(): string {
    return ThemeStore.adaptiveSidebarSolid(
      this.themeId, this.wallpaperUri, this.wallpaperLumaDark
    );
  }

  private effectiveScrimColor(): string {
    const rgb: string = ThemeStore.adaptiveScrimRgb(
      this.themeId, this.wallpaperUri, this.wallpaperLumaDark
    );
    return rgbaHex(rgb, clampInt(this.wallpaperScrim, 22, 0, 80));
  }

  private avatarInitial(): string {
    const clean: string = this.profileName.trim();
    if (clean === '') {
      return 'G';
    }
    return clean.substring(0, 1).toUpperCase();
  }

  private pickAvatarFromMenu(): void {
    PhotoImportBridge.pickAndImportImage(this.hostContext(), 'avatar')
      .then((uri: string | null) => {
        if (uri !== null) {
          ThemeStore.setProfileAvatar(uri);
        }
      })
      .catch(() => {
        // 图库取消或异常时保持现有头像
      });
  }

  private resetAvatarFromMenu(): void {
    PhotoImportBridge.deleteManagedImageUri(this.hostContext(), this.profileAvatar);
    ThemeStore.setProfileAvatar('');
  }

  @Builder
  avatarMenu() {
    Menu() {
      MenuItem({ content: '更换头像' })
        .onClick(() => {
          this.pickAvatarFromMenu();
        })
      if (this.profileAvatar !== '') {
        MenuItem({ content: '恢复默认头像' })
          .onClick(() => {
            this.resetAvatarFromMenu();
          })
      }
      MenuItem({ content: '设置' })
        .onClick(() => {
          this.currentTab = 15;
          this.searchQuery = '';
        })
    }
  }

  @Builder
  accountFooter() {
    Column() {
      MacFloat({ radius: 10 }) {
        Row({ space: 10 }) {
          if (this.profileAvatar !== '') {
            Image(this.profileAvatar)
              .width(30)
              .height(30)
              .borderRadius(15)
              .objectFit(ImageFit.Cover)
              .border({ width: 0.8, color: this.activePalette().accent })
          } else {
            Column() {
              Text(this.avatarInitial())
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.activePalette().accent)
            }
            .width(30)
            .height(30)
            .borderRadius(15)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.activePalette().navActiveBg)
            .border({ width: 0.8, color: this.activePalette().accent })
          }

          if (this.sidebarExpanded) {
            Column({ space: 1 }) {
              Text(this.profileName)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.profileDeviceLabel === '' ? '个人工作台' : this.profileDeviceLabel)
                .fontSize(10)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            SymbolGlyph($r('sys.symbol.chevron_up'))
              .fontSize(11)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
        }
        .width('100%')
        .height(46)
        .padding({ left: 8, right: 8 })
        .borderRadius(10)
        .justifyContent(this.sidebarExpanded ? FlexAlign.Start : FlexAlign.Center)
        .backgroundColor(this.currentTab === 15 ? this.activePalette().navActiveBg : Color.Transparent)
        .bindMenu(this.avatarMenu(), { placement: Placement.TopLeft, showInSubWindow: false })
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 8, bottom: 10 })
  }

  private openLinkedModal(kind: string, id: string, startPicker: boolean): void {
    this.linkedModalKind = kind;
    this.linkedModalId = id;
    this.linkedModalStartPicker = startPicker;
    this.linkedModalRev += 1;
  }

  private closeLinkedModal(): void {
    this.linkedModalKind = '';
    this.linkedModalId = '';
    this.linkedModalStartPicker = false;
  }

  private currentLinkedProject(): Project | null {
    if (this.linkedModalKind !== 'project' || this.linkedModalId === '') {
      return null;
    }
    for (const p of ProjectStore.load()) {
      if (p.id === this.linkedModalId) {
        return p;
      }
    }
    return null;
  }

  private currentLinkedSchedule(): Schedule | null {
    if (this.linkedModalKind !== 'schedule' || this.linkedModalId === '') {
      return null;
    }
    return ScheduleStore.scheduleById(this.linkedModalId);
  }

  private currentLinkedTitle(): string {
    const _rev: number = this.linkedModalRev;
    if (this.linkedModalKind === 'project') {
      const p: Project | null = this.currentLinkedProject();
      return p !== null ? p.name : '';
    }
    if (this.linkedModalKind === 'schedule') {
      const s: Schedule | null = this.currentLinkedSchedule();
      return s !== null ? s.name : '';
    }
    return _rev >= 0 ? '' : '';
  }

  private currentLinkedColor(): string {
    const _rev: number = this.linkedModalRev;
    if (this.linkedModalKind === 'project') {
      const p: Project | null = this.currentLinkedProject();
      return p !== null && p.color !== '' ? p.color : '#B8860B';
    }
    if (this.linkedModalKind === 'schedule') {
      const s: Schedule | null = this.currentLinkedSchedule();
      return s !== null && s.color !== '' ? s.color : '#B8860B';
    }
    return _rev >= 0 ? '#B8860B' : '#B8860B';
  }

  private currentLinkedNoteIds(): string[] {
    const _rev: number = this.linkedModalRev;
    if (this.linkedModalKind === 'project') {
      const p: Project | null = this.currentLinkedProject();
      return p !== null ? cleanStringList(p.linkedNoteIds) : [];
    }
    if (this.linkedModalKind === 'schedule') {
      const s: Schedule | null = this.currentLinkedSchedule();
      return s !== null ? cleanStringList(s.linkedNoteIds) : [];
    }
    return _rev >= 0 ? [] : [];
  }

  private currentLinkedFilePaths(): string[] {
    const _rev: number = this.linkedModalRev;
    if (this.linkedModalKind === 'project') {
      const p: Project | null = this.currentLinkedProject();
      return p !== null ? cleanStringList(p.linkedFilePaths) : [];
    }
    if (this.linkedModalKind === 'schedule') {
      const s: Schedule | null = this.currentLinkedSchedule();
      return s !== null ? cleanStringList(s.linkedFilePaths) : [];
    }
    return _rev >= 0 ? [] : [];
  }

  private toggleLinkedItem(isNote: boolean, value: string): void {
    const clean: string = value.trim();
    if (clean === '' || this.linkedModalId === '') {
      return;
    }
    if (this.linkedModalKind === 'project') {
      ProjectStore.updateOne(this.linkedModalId, 'user', (p: Project) => {
        const list: string[] = isNote ? cleanStringList(p.linkedNoteIds) : cleanStringList(p.linkedFilePaths);
        const idx: number = list.indexOf(clean);
        if (idx >= 0) {
          list.splice(idx, 1);
        } else {
          list.push(clean);
        }
        if (isNote) {
          p.linkedNoteIds = list;
        } else {
          p.linkedFilePaths = list;
        }
      });
    } else if (this.linkedModalKind === 'schedule') {
      ScheduleStore.updateOne(this.linkedModalId, 'user', (s: Schedule) => {
        const list: string[] = isNote ? cleanStringList(s.linkedNoteIds) : cleanStringList(s.linkedFilePaths);
        const idx: number = list.indexOf(clean);
        if (idx >= 0) {
          list.splice(idx, 1);
        } else {
          list.push(clean);
        }
        if (isNote) {
          s.linkedNoteIds = list;
        } else {
          s.linkedFilePaths = list;
        }
      });
    }
    this.linkedModalRev += 1;
  }

  private openResult(r: SearchResult): void {
    if (r.kind === '联系人') {
      AppStorage.setOrCreate<string>('gnx_pending_contact', r.contactId);
    } else if (r.kind === '笔记') {
      AppStorage.setOrCreate<string>('gnx_pending_note_id', r.contactId);
    }
    this.currentTab = r.tab;
    this.searchQuery = '';
  }

  @Builder
  navItem(label: string, iconActive: Resource, iconNormal: Resource, index: number) {
    SidebarNavItem({
      label: label,
      iconActive: iconActive,
      iconNormal: iconNormal,
      active: this.currentTab === index,
      sidebarExpanded: this.sidebarExpanded,
      accentColor: this.activePalette().accent,
      activeBgColor: this.activePalette().navActiveBg,
      reduceMotion: this.reduceMotion === '1',
      onSelect: (): void => {
        this.currentTab = index;
      }
    })
  }

  @Builder
  navSection(title: string) {
    if (this.sidebarExpanded) {
      Text(title)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeStore.textTertiary(this.textLight))
        .width('100%')
        .maxLines(1)
        .padding({ left: 22, top: 14, bottom: 2 })
    }
  }

  @Builder
  searchBar() {
    if (this.sidebarExpanded) {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(10)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          TextInput({ placeholder: '搜索项目 / 联系人', text: this.searchQuery })
            .fontSize(11)
            .placeholderFont({ size: 11 })
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(28)
            .borderRadius(0)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.searchQuery = v;
            })
        }
        .width('100%')
        .height(28)
        .padding({ left: 8, right: 8 })
        .borderRadius(9)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .alignItems(VerticalAlign.Center)

        if (this.searchQuery.trim() !== '') {
          Scroll() {
            Column({ space: 4 }) {
              ForEach(this.searchResults(), (r: SearchResult) => {
                MacFloat({ radius: 8 }) {
                  Row({ space: 8 }) {
                    SymbolGlyph(r.kind === '联系人' ? $r('sys.symbol.person')
                      : (r.kind === '笔记' ? $r('sys.symbol.square_and_pencil')
                        : (r.kind === '日程' ? $r('sys.symbol.clock') : $r('sys.symbol.rectangle_grid_1x2'))))
                      .fontSize(13)
                      .fontColor([ThemeStore.textSecondary(this.textLight)])
                    Text(r.label)
                      .fontSize(12)
                      .fontColor(ThemeStore.textPrimary(this.textLight))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    Text(r.kind)
                      .fontSize(9)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                  .width('100%')
                  .height(32)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(8)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => this.openResult(r))
                }
              }, (r: SearchResult) => r.kind + '-' + r.label + '-' + r.contactId)

              if (this.searchResults().length === 0) {
                Text('无匹配结果')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 6, bottom: 6 })
              }
            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ maxHeight: 260 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 12, bottom: 12 })
    } else {
      Column() {
        MacFloat({ radius: 13 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(14)
              .fontColor([ThemeStore.textSecondary(this.textLight)])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.toggleSidebar(true);
          })
        }
      }
      .margin({ top: 10 })
    }
  }

  @Builder
  sidebarHeader() {
    if (this.sidebarExpanded) {
      Row({ space: 10 }) {
        Image($r('app.media.logo'))
          .width(28)
          .height(28)
          .objectFit(ImageFit.Contain)
        Column({ space: 2 }) {
          Text('Gravity Nexus')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          Text('引枢 · GNX')
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
        }
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: this.immersiveDecorActive ? 28 : 22, bottom: 18 })
    } else {
      Column() {
        Image($r('app.media.logo'))
          .width(30)
          .height(30)
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ top: this.immersiveDecorActive ? 28 : 22, bottom: 18 })
    }
  }

  @Builder
  backgroundBackdrop() {
    if (this.wallpaperUri.startsWith('file://')) {
      Image(this.wallpaperUri)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .blur(clampInt(this.wallpaperBlur, 4, 0, 28))
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.effectiveScrimColor())
    } else if (ThemeStore.presetById(this.wallpaperUri) !== null) {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 150,
          colors: [
            [ThemeStore.presetById(this.wallpaperUri)!.topColor, 0],
            [ThemeStore.presetById(this.wallpaperUri)!.midColor, 0.52],
            [ThemeStore.presetById(this.wallpaperUri)!.bottomColor, 1]
          ]
        })
      // ArkUI 规则：同一组件同时设置 position 与 offset 时 offset 会被忽略！
      // 必须改用 markAnchor 按圆心定位，配合全屏单次大半径高斯模糊，才能均匀铺开且无裁切缝/无色阶环
      Stack({ alignContent: Alignment.TopStart }) {
        Circle({ width: 420, height: 420 })
          .fill(ThemeStore.presetById(this.wallpaperUri)!.glowA)
          .position({ x: '52%', y: 210 })
          .markAnchor({ x: 210, y: 210 })
        Circle({ width: 340, height: 340 })
          .fill(ThemeStore.presetById(this.wallpaperUri)!.glowB)
          .position({ x: '66%', y: 440 })
          .markAnchor({ x: 170, y: 170 })
      }
      .width('100%')
      .height('100%')
      .blur(130)

      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.effectiveScrimColor())
    } else {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 180,
          colors: [[this.activePalette().bgTop, 0], [this.activePalette().bgBottom, 1]]
        })
      Stack({ alignContent: Alignment.TopStart }) {
        Circle({ width: 360, height: 360 })
          .fill(this.activePalette().blobPrimary)
          .position({ x: '56%', y: 220 })
          .markAnchor({ x: 180, y: 180 })
        Circle({ width: 320, height: 320 })
          .fill(this.activePalette().blobSecondary)
          .position({ x: '62%', y: 400 })
          .markAnchor({ x: 160, y: 160 })
      }
      .width('100%')
      .height('100%')
      .blur(120)
    }
  }

  @Builder
  clipToastOverlay() {
    if (this.clipToast !== null) {
      Column() {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.text_clipboard'))
            .fontSize(18)
            .fontColor([this.activePalette().accent])

          Column({ space: 2 }) {
            Text('已同步来自 ' + this.clipToast.sourceDevice + ' 的剪贴板')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.clipToast.preview === '' ? '剪贴板内容已更新' : this.clipToast.preview)
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(13)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .borderRadius(6)
            .onClick(() => {
              this.scheduleDismissClipToast();
            })
        }
        .width(320)
        .padding({ left: 14, right: 10, top: 10, bottom: 10 })
        .borderRadius(14)
        .backgroundColor(this.effectiveSidebarSolid())
        .border(ThemeStore.glassBorder(
          this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark
        ))
        .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
        .onClick(() => {
          this.scheduleOpenClipToastSettings();
        })
      }
      .margin({ top: this.immersiveDecorActive ? this.titleBarHeightVp + 8 : 18, right: 20 })
      .zIndex(50)
    }
  }

  // 方案 A：顶部透明拖动热区（左侧覆盖到三键区左边缘，按住拖动窗口 / 双击最大化还原）
  @Builder
  windowDragStrip() {
    if (this.immersiveDecorActive) {
      Row() {
        Row()
          .layoutWeight(1)
          .height(28)
          .backgroundColor(Color.Transparent)
          .onTouch((event: TouchEvent) => {
            this.handleTitleStripTouch(event);
          })
        Row()
          .width(this.titleButtonReservedVp())
          .height(28)
          .hitTestBehavior(HitTestMode.None)
      }
      .width('100%')
      .height(28)
      .hitTestBehavior(HitTestMode.Transparent)
      .zIndex(40)
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.backgroundBackdrop()

      Row() {
        Column() {
          this.sidebarHeader()
          Divider()
            .color($r('app.color.gnx_separator'))
            .margin({ left: 12, right: 12 })

          this.searchBar()

          Scroll() {
            Column({ space: 4 }) {
              this.navItem('首页', $r('sys.symbol.house_fill'), $r('sys.symbol.house'), 0)

              this.navSection('工作站')
              this.navItem('Agent', $r('sys.symbol.message_fill'), $r('sys.symbol.message'), 1)
              this.navItem('日历', $r('sys.symbol.calendar_fill'), $r('sys.symbol.calendar'), 2)
              this.navItem('日程', $r('sys.symbol.clock_fill'), $r('sys.symbol.clock'), 14)
              this.navItem('项目', $r('sys.symbol.rectangle_grid_1x2'), $r('sys.symbol.rectangle_grid_1x2'), 3)
              this.navItem('笔记', $r('sys.symbol.square_and_pencil'), $r('sys.symbol.square_and_pencil'), 4)
              this.navItem('任务', $r('sys.symbol.timer'), $r('sys.symbol.timer'), 5)
              this.navItem('操作历史', $r('sys.symbol.clock_arrow_2_circlepath_fill'), $r('sys.symbol.clock_arrow_2_circlepath'), 13)

              this.navSection('团队')
              this.navItem('联系人', $r('sys.symbol.person_2_fill'), $r('sys.symbol.person_2'), 6)
              this.navItem('群组', $r('sys.symbol.person_3_fill'), $r('sys.symbol.person_3'), 7)

              this.navSection('资源')
              this.navItem('大模型', $r('sys.symbol.bolt_fill'), $r('sys.symbol.bolt'), 8)
              this.navItem('OpenClaw', $r('sys.symbol.gearshape_fill'), $r('sys.symbol.gearshape'), 9)
              this.navItem('技能', $r('sys.symbol.wand_and_stars'), $r('sys.symbol.wand_and_stars'), 10)
              this.navItem('终端', $r('sys.symbol.doc_plaintext'), $r('sys.symbol.doc_plaintext'), 11)
              this.navItem('文件库', $r('sys.symbol.folder_fill'), $r('sys.symbol.folder'), 12)
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)

          Divider()
            .color($r('app.color.gnx_separator'))
            .margin({ left: 12, right: 12 })

          this.accountFooter()
        }
        .width(this.sidebarExpanded ? 192 : 64)
        .height('100%')
        .backgroundColor(this.effectiveSidebarSolid())

        SidebarEdgeHandle({
          expanded: this.sidebarExpanded,
          sidebarSolid: this.effectiveSidebarSolid(),
          accentColor: this.activePalette().accent,
          reduceMotion: this.reduceMotion === '1',
          onToggle: (): void => {
            this.toggleSidebar(!this.sidebarExpanded);
          }
        })

        Column() {
          if (this.currentTab === 12) {
            Column() {
              FilesPage()
            }
            .width('100%')
            .layoutWeight(1)
          } else if (this.currentTab === 4) {
            Column() {
              NotesPage()
            }
            .width('100%')
            .layoutWeight(1)
          } else if (this.currentTab === 15) {
            Column() {
              SettingsPage({
                onOpenTab: (tab: number): void => {
                  this.currentTab = tab;
                }
              })
            }
            .width('100%')
            .layoutWeight(1)
          } else {
            Scroll() {
              Column() {
                if (this.currentTab === 0) {
                  HomePage({
                    onOpenTab: (tab: number): void => {
                      this.currentTab = tab;
                    }
                  })
                } else if (this.currentTab === 1) {
                  AgentPage()
                } else if (this.currentTab === 2) {
                  CalendarPage()
                } else if (this.currentTab === 3) {
                  ProjectsPage({
                    onOpenLinkedResources: (id: string, openPicker: boolean): void => {
                      this.openLinkedModal('project', id, openPicker);
                    }
                  })
                } else if (this.currentTab === 14) {
                  // Issue #7 阶段三：日程页切换为独立 Schedule 实体（ScheduleStore），
                  // 侧边栏入口/tab 号/首页与搜索分流保持 PR #8 行为不变
                  SchedulePage({
                    onOpenLinkedResources: (id: string, openPicker: boolean): void => {
                      this.openLinkedModal('schedule', id, openPicker);
                    }
                  })
                } else if (this.currentTab === 5) {
                  ScheduledTasksPage()
                } else if (this.currentTab === 6) {
                  Column() {
                    TeamPage()
                  }
                  .width('100%')
                  .height('100%')
                } else if (this.currentTab === 7) {
                  GroupsPage()
                } else if (this.currentTab === 8) {
                  ModelsPage()
                } else if (this.currentTab === 9) {
                  OpenClawPage()
                } else if (this.currentTab === 10) {
                  SkillsPage()
                } else if (this.currentTab === 11) {
                  TerminalPage()
                } else {
                  ActivityPage()
                }
              }
              .width('100%')
              .constraintSize({ minHeight: '100%' })
              .alignItems(HorizontalAlign.Center)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          }
        }
        .layoutWeight(1)
        .height('100%')
        .padding({ top: this.immersiveDecorActive ? 18 : 0 })
      }
      .width('100%')
      .height('100%')

      this.windowDragStrip()
      this.clipToastOverlay()

      if (this.linkedModalKind !== '' && this.linkedModalId !== '') {
        LinkedResourcesModal({
          targetTitle: this.currentLinkedTitle(),
          itemColor: this.currentLinkedColor(),
          linkedNoteIds: this.currentLinkedNoteIds(),
          linkedFilePaths: this.currentLinkedFilePaths(),
          startInPicker: this.linkedModalStartPicker,
          onToggleNote: (noteId: string): void => {
            this.toggleLinkedItem(true, noteId);
          },
          onToggleFile: (relPath: string): void => {
            this.toggleLinkedItem(false, relPath);
          },
          onOpenNote: (noteId: string): void => {
            AppStorage.setOrCreate<string>('gnx_pending_note_id', noteId);
            this.currentTab = 4;
          },
          onOpenFilesTab: (): void => {
            this.currentTab = 12;
          },
          onClose: (): void => {
            this.closeLinkedModal();
          }
        })
          .zIndex(180)
      }

      if (!this.privacyAccepted) {
        FirstLaunchPrivacyOverlay({
          onAccepted: (): void => {
            this.privacyAccepted = true;
            // TODO: 功能介绍引导页（后续接入）
          }
        })
          .zIndex(200)
      }
    }
    .width('100%')
    .height('100%')
  }
}
