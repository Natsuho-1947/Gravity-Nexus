import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { GNX_ANIM_FAST_MS } from '../components/Motion';
import {
  DEFAULT_CALENDAR_SYNC_ENABLED,
  DEFAULT_CLIPBOARD_AUTO_WRITE,
  DEFAULT_CLIPBOARD_NOTIFY_ENABLED,
  DEFAULT_CLIPBOARD_RETENTION_MINUTES,
  DEFAULT_CLIPBOARD_STATE,
  DEFAULT_CLIPBOARD_SYNC_ENABLED,
  DEFAULT_CLOSE_TO_BACKGROUND,
  DEFAULT_FOLLOW_SYSTEM_THEME,
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_LAST_DARK_THEME,
  DEFAULT_LAST_LIGHT_THEME,
  DEFAULT_NOTIFY_ENABLED,
  DEFAULT_NOTIFY_LEAD_MINUTES,
  DEFAULT_NOTIFY_PROPOSALS,
  DEFAULT_PROFILE_AVATAR,
  DEFAULT_PROFILE_DEVICE_LABEL,
  DEFAULT_PROFILE_NAME,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_SERVER_TOKEN,
  DEFAULT_SERVER_URL,
  DEFAULT_TEXT_CONTRAST_MODE,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_BLUR,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_SCRIM,
  DEFAULT_WALLPAPER_URI,
  KEY_CALENDAR_SYNC_ENABLED,
  KEY_CLIPBOARD_AUTO_WRITE,
  KEY_CLIPBOARD_NOTIFY_ENABLED,
  KEY_CLIPBOARD_RETENTION_MINUTES,
  KEY_CLIPBOARD_STATE,
  KEY_CLIPBOARD_SYNC_ENABLED,
  KEY_CLOSE_TO_BACKGROUND,
  KEY_FOLLOW_SYSTEM_THEME,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_LAST_DARK_THEME,
  KEY_LAST_LIGHT_THEME,
  KEY_NOTES_SYNC_ENABLED,
  KEY_NOTIFY_ENABLED,
  KEY_NOTIFY_LEAD_MINUTES,
  KEY_NOTIFY_PROPOSALS,
  KEY_PROFILE_AVATAR,
  KEY_PROFILE_DEVICE_LABEL,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_SERVER_TOKEN,
  KEY_SERVER_URL,
  KEY_TEXT_CONTRAST_MODE,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_BLUR,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_SCRIM,
  KEY_WALLPAPER_URI,
  THEME_PALETTES,
  ThemePalette,
  ThemeStore,
  WALLPAPER_PRESETS,
  WallpaperPreset,
  clampInt,
  isClearGlassStyle
} from '../model/ThemeStore';
import { PhotoImportBridge, PhotoImportResult } from '../net/PhotoImportBridge';
import { WorkspaceClient, WorkspaceStatus } from '../net/WorkspaceClient';
import { ScheduleProposalStore } from '../model/Schedule';
import {
  ClipboardSyncEngine,
  KEY_CLIPBOARD_READ_PERMISSION,
  PersistedClipboardState
} from '../model/ClipboardSync';
import { ClipboardNotifier } from '../model/ClipboardNotifier';
import { BackgroundKeepAlive, KEY_KEEPALIVE_STATUS } from '../model/BackgroundKeepAlive';
import { ClipboardEntry } from '../net/ClipboardClient';
import { KEY_CLIPBOARD_SSE_CONNECTED } from '../net/ClipboardSseClient';
import { NoteSyncEngine } from '../model/NoteStore';
import { KEY_NOTES_SSE_CONNECTED } from '../net/NoteSseClient';
import { KEY_CLOSE_MODE_STATUS, WindowCloseController } from '../model/WindowCloseController';

@Component
struct SettingsSidebarItem {
  label: string = '';
  icon: Resource = $r('sys.symbol.wand_and_stars');
  @Prop active: boolean = false;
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
      SymbolGlyph(this.icon)
        .fontSize(16)
        .fontColor([this.active ? this.accentColor : ThemeStore.textSecondary(this.textLight)])
      Text(this.label)
        .fontSize(13)
        .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.active ? this.accentColor : ThemeStore.textPrimary(this.textLight))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .translate({ y: this.reduceMotion ? 0 : (this.pressed ? 0.5 : (this.hovered ? -1 : 0)) })
    .shadow(this.hovered && !this.pressed && !this.reduceMotion
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: this.reduceMotion ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .width('100%')
    .height(38)
    .padding({ left: 10, right: 10 })
    .borderRadius(9)
    .backgroundColor(this.active ? this.activeBgColor : Color.Transparent)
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

@Component
export struct SettingsPage {
  onOpenTab: (tab: number) => void = (_: number) => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_FOLLOW_SYSTEM_THEME) private followSystem: string = DEFAULT_FOLLOW_SYSTEM_THEME;
  @StorageLink(KEY_LAST_LIGHT_THEME) private lastLightTheme: string = DEFAULT_LAST_LIGHT_THEME;
  @StorageLink(KEY_LAST_DARK_THEME) private lastDarkTheme: string = DEFAULT_LAST_DARK_THEME;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_SCRIM) private wallpaperScrim: string = DEFAULT_WALLPAPER_SCRIM;
  @StorageLink(KEY_WALLPAPER_BLUR) private wallpaperBlur: string = DEFAULT_WALLPAPER_BLUR;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_TEXT_CONTRAST_MODE) private textContrastMode: string = DEFAULT_TEXT_CONTRAST_MODE;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;

  @StorageLink(KEY_PROFILE_NAME) private profileName: string = DEFAULT_PROFILE_NAME;
  @StorageLink(KEY_PROFILE_AVATAR) private profileAvatar: string = DEFAULT_PROFILE_AVATAR;
  @StorageLink(KEY_PROFILE_DEVICE_LABEL) private deviceLabel: string = DEFAULT_PROFILE_DEVICE_LABEL;

  @StorageLink(KEY_SERVER_URL) private serverUrl: string = DEFAULT_SERVER_URL;
  @StorageLink(KEY_SERVER_TOKEN) private serverToken: string = DEFAULT_SERVER_TOKEN;
  @StorageLink(KEY_CALENDAR_SYNC_ENABLED) private calendarSyncRaw: string = DEFAULT_CALENDAR_SYNC_ENABLED;
  @StorageLink(KEY_CLIPBOARD_SYNC_ENABLED) private clipSyncRaw: string = DEFAULT_CLIPBOARD_SYNC_ENABLED;
  @StorageLink(KEY_CLIPBOARD_AUTO_WRITE) private clipAutoWriteRaw: string = DEFAULT_CLIPBOARD_AUTO_WRITE;
  @StorageLink(KEY_CLIPBOARD_NOTIFY_ENABLED) private clipNotifyRaw: string = DEFAULT_CLIPBOARD_NOTIFY_ENABLED;
  @StorageLink(KEY_CLIPBOARD_RETENTION_MINUTES) private clipRetentionRaw: string = DEFAULT_CLIPBOARD_RETENTION_MINUTES;
  @StorageLink(KEY_CLIPBOARD_STATE) private clipStateJson: string = DEFAULT_CLIPBOARD_STATE;
  @StorageLink(KEY_CLIPBOARD_SSE_CONNECTED) private clipSseConnected: boolean = false;
  @StorageLink(KEY_NOTES_SYNC_ENABLED) private notesSyncRaw: string = '1';
  @StorageLink(KEY_NOTES_SSE_CONNECTED) private notesSseConnected: boolean = false;
  @StorageLink(KEY_KEEPALIVE_STATUS) private clipKeepAliveStatus: string = '';
  @StorageLink(KEY_CLIPBOARD_READ_PERMISSION) private clipReadPerm: string = 'unknown';

  @StorageLink(KEY_NOTIFY_ENABLED) private notifyEnabledRaw: string = DEFAULT_NOTIFY_ENABLED;
  @StorageLink(KEY_NOTIFY_PROPOSALS) private notifyProposalsRaw: string = DEFAULT_NOTIFY_PROPOSALS;
  @StorageLink(KEY_NOTIFY_LEAD_MINUTES) private notifyLeadRaw: string = DEFAULT_NOTIFY_LEAD_MINUTES;
  @StorageLink(KEY_CLOSE_TO_BACKGROUND) private closeToBgRaw: string = DEFAULT_CLOSE_TO_BACKGROUND;
  @StorageLink(KEY_CLOSE_MODE_STATUS) private closeModeStatus: string = '';

  @StorageLink('gnx_schedule_proposals') private proposalsJson: string = '';
  @StorageLink('gnx_pending_settings_tick') @Watch('onPendingNavTick') private pendingNavTick: number = 0;

  @State private activeCategory: string = 'appearance'; // appearance | account | sync | notify
  @State private draftName: string = '';
  @State private draftDevice: string = '';
  @State private draftUrl: string = '';
  @State private draftToken: string = '';
  @State private statusMsg: string = '';
  @State private connTesting: boolean = false;
  @State private connResult: string = '';
  @State private connOk: boolean = false;
  @State private pickingImage: boolean = false;
  @State private clipBusy: boolean = false;
  @State private clipLocalHint: string = '';
  @State private confirmQuitApp: boolean = false;
  private detailScroller: Scroller = new Scroller();
  private scrollOffsets: Record<string, number> = {};
  private pendingScrollY: number = 0;
  private needsScrollRestore: boolean = false;
  private pendingScrollToBottom: boolean = false;
  private scrollBottomTimer: number = -1;

  private readonly categories: string[] = ['appearance', 'account', 'sync', 'notify'];
  private readonly categoryLabels: string[] = ['外观与壁纸', '账号与资料', '连接与同步', '提醒与通知'];
  private readonly categoryIcons: Resource[] = [
    $r('sys.symbol.wand_and_stars'),
    $r('sys.symbol.person'),
    $r('sys.symbol.arrow_2_circlepath'),
    $r('sys.symbol.clock')
  ];
  private readonly leadOptions: number[] = [0, 5, 15, 30, 60];
  private readonly clipRetentionOptions: number[] = [15, 60, 360, 1440];
  private readonly contrastModes: string[] = ['auto', 'light_text', 'dark_text'];
  private readonly contrastLabels: string[] = ['自动识别', '浅色文字', '深色文字'];

  aboutToAppear(): void {
    this.draftName = this.profileName;
    this.draftDevice = this.deviceLabel;
    this.draftUrl = this.serverUrl;
    this.draftToken = this.serverToken;
    this.applyPendingNavigation();
    ClipboardSyncEngine.refreshReadPermissionState().catch(() => {});
    if (ThemeStore.clipboardSyncEnabled()) {
      this.pullClipboardNow();
    }
  }

  aboutToDisappear(): void {
    if (this.scrollBottomTimer >= 0) {
      clearTimeout(this.scrollBottomTimer);
      this.scrollBottomTimer = -1;
    }
    this.pendingScrollToBottom = false;
  }

  private onPendingNavTick(): void {
    this.applyPendingNavigation();
  }

  private applyPendingNavigation(): void {
    const cat: string | undefined = AppStorage.get<string>('gnx_pending_settings_category');
    if (cat === 'appearance' || cat === 'account' || cat === 'sync' || cat === 'notify') {
      this.activeCategory = cat;
      AppStorage.setOrCreate<string>('gnx_pending_settings_category', '');
    }
    const focus: string | undefined = AppStorage.get<string>('gnx_pending_settings_focus');
    if (focus === 'clipboard') {
      AppStorage.setOrCreate<string>('gnx_pending_settings_focus', '');
      this.activeCategory = 'sync';
      this.pendingScrollY = 0;
      this.needsScrollRestore = false;
      this.pendingScrollToBottom = true;
      if (this.scrollBottomTimer >= 0) {
        clearTimeout(this.scrollBottomTimer);
      }
      this.scrollBottomTimer = setTimeout(() => {
        this.scrollBottomTimer = -1;
        if (this.pendingScrollToBottom) {
          this.pendingScrollToBottom = false;
          try {
            this.detailScroller.scrollEdge(Edge.Bottom);
          } catch (_err) {
            // 页面未完成绑定或已销毁时静默跳过，避免 100004 崩溃
          }
        }
      }, 90);
    }
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private palette(): ThemePalette {
    return ThemeStore.paletteById(this.themeId);
  }

  private blurValue(): number {
    return clampInt(this.glassBlur, 20, 4, 36);
  }

  private opacityValue(): number {
    return clampInt(this.glassOpacity, 34, 8, 55);
  }

  private wallpaperScrimValue(): number {
    return clampInt(this.wallpaperScrim, 22, 0, 80);
  }

  private wallpaperBlurValue(): number {
    return clampInt(this.wallpaperBlur, 4, 0, 28);
  }

  private pendingProposalCount(): number {
    if (this.proposalsJson === '') {
      return 0;
    }
    return ScheduleProposalStore.load().length;
  }

  private avatarInitial(): string {
    const clean: string = this.profileName.trim();
    if (clean === '') {
      return 'G';
    }
    return clean.substring(0, 1).toUpperCase();
  }

  private leadLabel(minutes: number): string {
    if (minutes === 0) {
      return '准点';
    }
    if (minutes === 60) {
      return '1 小时前';
    }
    return '提前 ' + String(minutes) + ' 分钟';
  }

  private wallpaperSummary(): string {
    if (this.wallpaperUri === '') {
      return '当前：主题原生渐变';
    }
    const preset: WallpaperPreset | null = ThemeStore.presetById(this.wallpaperUri);
    if (preset !== null) {
      return '当前：内置预设 · ' + preset.name;
    }
    return '当前：自定义图库壁纸';
  }

  private contrastHint(): string {
    const surfaceDark: boolean = ThemeStore.surfaceIsDarkOf(
      this.themeId, this.wallpaperUri, this.wallpaperLumaDark
    );
    const lightText: boolean = ThemeStore.textIsLightOf(
      this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode
    );
    const prefix: string = this.textContrastMode === 'auto' ? '自动适配：' : '仅改文字（不动背景）：';
    const bgTag: string = surfaceDark ? '深底' : '浅底';
    const textTag: string = lightText ? '浅色文字' : '深色文字';
    return prefix + bgTag + ' · ' + textTag;
  }

  private followSystemSubtitle(): string {
    const lightName: string = ThemeStore.paletteById(this.lastLightTheme).name;
    const darkName: string = ThemeStore.paletteById(this.lastDarkTheme).name;
    return this.followSystem === '1'
      ? '已开启：浅色「' + lightName + '」 / 深色「' + darkName + '」，点选下方卡片可切回自定义配色'
      : '关闭后固定使用下方选中的自定义配色，不随系统切换深浅';
  }

  private selectCategory(id: string): void {
    if (this.activeCategory === id) {
      return;
    }
    const offset: OffsetResult | undefined = this.detailScroller.currentOffset();
    if (offset !== undefined) {
      this.scrollOffsets[this.activeCategory] = offset.yOffset;
    }
    const savedY: number | undefined = this.scrollOffsets[id];
    this.pendingScrollY = savedY !== undefined ? savedY : 0;
    this.needsScrollRestore = true;
    this.activeCategory = id;
  }

  private isGlassClear(): boolean {
    return isClearGlassStyle(this.glassStyle);
  }

  private async pickAvatar(): Promise<void> {
    if (this.pickingImage) {
      return;
    }
    this.pickingImage = true;
    try {
      const uri: string | null = await PhotoImportBridge.pickAndImportImage(this.hostContext(), 'avatar');
      if (uri !== null) {
        ThemeStore.setProfileAvatar(uri);
        this.statusMsg = '头像已更新并保存到本地';
      }
    } catch (err) {
      this.statusMsg = '头像更新失败：' + (err as Error).message;
    } finally {
      this.pickingImage = false;
    }
  }

  private clearAvatar(): void {
    PhotoImportBridge.deleteManagedImageUri(this.hostContext(), this.profileAvatar);
    ThemeStore.setProfileAvatar('');
    this.statusMsg = '已恢复默认字母头像';
  }

  private async pickWallpaper(): Promise<void> {
    if (this.pickingImage) {
      return;
    }
    this.pickingImage = true;
    try {
      const res: PhotoImportResult | null = await PhotoImportBridge.pickAndImportWithLuminance(
        this.hostContext(), 'wallpaper'
      );
      if (res !== null) {
        ThemeStore.setWallpaperUri(res.uri, this.hostContext(), res.isDark);
        this.statusMsg = res.isDark ? '已换壁纸（深背景·自动切为浅色字）' : '已换壁纸（浅背景·自动切为深色字）';
      }
    } catch (err) {
      this.statusMsg = '壁纸导入失败：' + (err as Error).message;
    } finally {
      this.pickingImage = false;
    }
  }

  private selectWallpaperPreset(uri: string): void {
    if (this.wallpaperUri.startsWith('file://')) {
      PhotoImportBridge.deleteManagedImageUri(this.hostContext(), this.wallpaperUri);
    }
    ThemeStore.setWallpaperUri(uri, this.hostContext());
    this.statusMsg = uri === '' ? '已恢复主题渐变' : '已切换背景预设';
  }

  private saveProfile(): void {
    ThemeStore.setProfileName(this.draftName);
    ThemeStore.setProfileDeviceLabel(this.draftDevice);
    this.draftName = this.profileName;
    this.draftDevice = this.deviceLabel;
    this.statusMsg = '账号显示资料已保存';
  }

  private saveServerConfig(): void {
    ThemeStore.setServerConfig(this.draftUrl, this.draftToken);
    this.draftUrl = this.serverUrl;
    this.draftToken = this.serverToken;
    ClipboardSyncEngine.restartSseSync();
    NoteSyncEngine.restartSseSync();
    this.statusMsg = '服务端连接配置已保存';
  }

  private resetServerConfig(): void {
    ThemeStore.setServerConfig(DEFAULT_SERVER_URL, DEFAULT_SERVER_TOKEN);
    this.draftUrl = DEFAULT_SERVER_URL;
    this.draftToken = DEFAULT_SERVER_TOKEN;
    ClipboardSyncEngine.restartSseSync();
    NoteSyncEngine.restartSseSync();
    this.statusMsg = '已恢复默认本地服务配置';
  }

  private testServerConnection(): void {
    if (this.connTesting) {
      return;
    }
    this.saveServerConfig();
    this.connTesting = true;
    this.connResult = '正在连接 ' + ThemeStore.serverUrl() + ' ...';
    WorkspaceClient.fetchStatus()
      .then((ws: WorkspaceStatus) => {
        this.connOk = true;
        this.connResult = '已连接 · ' + ws.workspaceName + '（' + ws.phase + '）';
      })
      .catch((err: Error) => {
        this.connOk = false;
        this.connResult = '连接失败：' + err.message;
      })
      .finally(() => {
        this.connTesting = false;
      });
  }

  private parsedClipState(): PersistedClipboardState {
    if (this.clipStateJson === '') {
      return ClipboardSyncEngine.loadState();
    }
    return ClipboardSyncEngine.loadState();
  }

  private clipHistoryItems(): ClipboardEntry[] {
    return this.parsedClipState().history.slice(0, 6);
  }

  private clipStatusText(): string {
    if (this.clipLocalHint !== '') {
      return this.clipLocalHint;
    }
    return this.parsedClipState().statusMsg;
  }

  private clipStatusIsError(): boolean {
    return this.parsedClipState().statusIsError;
  }

  private retentionLabel(mins: number): string {
    if (mins < 60) {
      return String(mins) + ' 分钟';
    }
    return String(Math.round(mins / 60)) + ' 小时';
  }

  private pushClipboardViaPasteButton(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    this.clipLocalHint = '';
    ClipboardSyncEngine.pushFromPasteButton()
      .then((st: PersistedClipboardState) => {
        this.clipLocalHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipLocalHint = '上传剪贴板失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  private pullClipboardNow(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    this.clipLocalHint = '';
    ClipboardSyncEngine.pullRemote(true)
      .then((st: PersistedClipboardState) => {
        this.clipLocalHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipLocalHint = '拉取剪贴板失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  private clearCloudClipboard(): void {
    if (this.clipBusy) {
      return;
    }
    this.clipBusy = true;
    ClipboardSyncEngine.clearRemote()
      .then((st: PersistedClipboardState) => {
        this.clipLocalHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipLocalHint = '清空云端失败：' + err.message;
      })
      .finally(() => {
        this.clipBusy = false;
      });
  }

  private copyClipEntry(entry: ClipboardEntry): void {
    ClipboardSyncEngine.copyEntryToLocal(entry)
      .then((st: PersistedClipboardState) => {
        this.clipLocalHint = st.statusMsg;
      })
      .catch((err: Error) => {
        this.clipLocalHint = '复制失败：' + err.message;
      });
  }

  @Builder
  sectionTitle(title: string, subtitle: string) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeStore.textPrimary(this.textLight))
      Text(subtitle)
        .fontSize(12)
        .fontColor(ThemeStore.textSecondary(this.textLight))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  paletteCard(p: ThemePalette) {
    MacFloat({ radius: 12 }) {
      Column({ space: 8 }) {
        Stack({ alignContent: Alignment.BottomStart }) {
          Column()
            .width('100%')
            .height(50)
            .borderRadius(8)
            .linearGradient({
              angle: 145,
              colors: [[p.bgTop, 0], [p.bgBottom, 1]]
            })

          Row({ space: 6 }) {
            Column()
              .width(12)
              .height(30)
              .borderRadius(4)
              .backgroundColor(p.sidebarSolid)
              .border({ width: 0.5, color: p.frostedBorder })
            Column({ space: 4 }) {
              Row()
                .width(22)
                .height(6)
                .borderRadius(3)
                .backgroundColor(p.accent)
              Row()
                .width('72%')
                .height(16)
                .borderRadius(5)
                .backgroundColor(p.previewSurface)
                .border({ width: 0.5, color: p.frostedBorder })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 7 })
        }
        .width('100%')
        .borderRadius(8)
        .clip(true)

        Row({ space: 6 }) {
          Column({ space: 2 }) {
            Text(p.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
            Text(p.subtitle)
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(p.isDark ? '深' : '浅')
            .fontSize(10)
            .fontColor(this.themeId === p.id ? p.accent : ThemeStore.textTertiary(this.textLight))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(this.themeId === p.id ? p.navActiveBg : Color.Transparent)
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(12)
      .backgroundColor(this.themeId === p.id ? p.navActiveBg : $r('app.color.gnx_glass_surface'))
      .border({
        width: this.themeId === p.id ? 1.2 : 0.6,
        color: this.themeId === p.id ? p.accent : $r('app.color.gnx_glass_border')
      })
      .onClick(() => {
        ThemeStore.setThemeId(p.id, this.hostContext());
        this.statusMsg = '已切换配色：' + p.name;
      })
    }
  }

  @Builder
  glassOptionCard(id: string, title: string, desc: string) {
    MacFloat({ radius: 12 }) {
      Row({ space: 10 }) {
        SymbolGlyph(id === 'clear' ? $r('sys.symbol.drop_fill') : $r('sys.symbol.square_grid_2x2'))
          .fontSize(18)
          .fontColor([(id === 'clear' ? this.isGlassClear() : !this.isGlassClear())
            ? this.palette().accent : ThemeStore.textSecondary(this.textLight)])
        Column({ space: 2 }) {
          Text(title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          Text(desc)
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if ((id === 'clear' && this.isGlassClear()) || (id === 'frosted' && !this.isGlassClear())) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
            .fontSize(16)
            .fontColor([this.palette().accent])
        }
      }
      .width('100%')
      .padding(12)
      .borderRadius(12)
      .backgroundColor(((id === 'clear' && this.isGlassClear()) || (id === 'frosted' && !this.isGlassClear()))
        ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
      .border({
        width: ((id === 'clear' && this.isGlassClear()) || (id === 'frosted' && !this.isGlassClear())) ? 1.2 : 0.6,
        color: ((id === 'clear' && this.isGlassClear()) || (id === 'frosted' && !this.isGlassClear()))
          ? this.palette().accent : $r('app.color.gnx_glass_border')
      })
      .onClick(() => {
        ThemeStore.setGlassStyle(id);
        this.statusMsg = '已切换玻璃材质：' + title;
      })
    }
  }

  @Builder
  appearanceSection() {
    Column({ space: 16 }) {
      GlassCard() {
        Column({ space: 14 }) {
          this.sectionTitle('主题配色', '可开启跟随系统自动变换深浅，或关闭后固定使用下方 6 款自定义配色')

          Row() {
            Column({ space: 2 }) {
              Text('跟随系统深浅自动变换配色')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text(this.followSystemSubtitle())
                .fontSize(11)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.followSystem === '1' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setFollowSystem(isOn, this.hostContext());
                this.statusMsg = isOn ? '已开启跟随系统深浅切换' : '已切换为自定义固定配色';
              })
          }
          .width('100%')

          Divider().color($r('app.color.gnx_separator'))

          Grid() {
            ForEach(THEME_PALETTES, (p: ThemePalette) => {
              GridItem() {
                this.paletteCard(p)
              }
            }, (p: ThemePalette) => p.id)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      GlassCard() {
        Column({ space: 12 }) {
          this.sectionTitle('玻璃质感与动态', '磨砂适合密集阅读，清透让首页、日历、日程与项目卡片透出背景光影')

          Row({ space: 10 }) {
            Column() {
              this.glassOptionCard('frosted', '磨砂', '柔和漫反射雾面，稳重静谧')
            }
            .layoutWeight(1)
            Column() {
              this.glassOptionCard('clear', '清透', '低雾高透微折射 + 高光光泽')
            }
            .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 12 }) {
            Text('模糊强度')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width(72)
            Slider({
              value: this.blurValue(),
              min: 4,
              max: 36,
              step: 1,
              style: SliderStyle.OutSet
            })
              .selectedColor(this.palette().accent)
              .layoutWeight(1)
              .onChange((val: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End) {
                  ThemeStore.setGlassBlur(val);
                }
              })
            Text(String(this.blurValue()) + ' vp')
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          Row({ space: 12 }) {
            Text('面板浓度')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width(72)
            Slider({
              value: this.opacityValue(),
              min: 8,
              max: 55,
              step: 1,
              style: SliderStyle.OutSet
            })
              .selectedColor(this.palette().accent)
              .layoutWeight(1)
              .onChange((val: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End) {
                  ThemeStore.setGlassOpacity(val);
                }
              })
            Text(String(this.opacityValue()) + '%')
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('减弱悬浮与侧栏动效')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('关闭微浮位移与阴影过渡，适合静谧专注场景')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.reduceMotion === '1' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setReduceMotion(isOn);
              })
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      GlassCard() {
        Column({ space: 12 }) {
          Row() {
            Column({ space: 2 }) {
              Text('桌面壁纸与文字自适应')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text(this.wallpaperSummary() + ' · ' + this.contrastHint())
                .fontSize(11)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 8 }) {
              MacFloat({ radius: 10 }) {
                Text(this.pickingImage ? '导入中…' : '图库选图')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.onAccent(this.themeId))
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(10)
                  .backgroundColor(this.palette().accent)
                  .onClick(() => {
                    this.pickWallpaper();
                  })
              }
              if (this.wallpaperUri !== '') {
                MacFloat({ radius: 10 }) {
                  Text('恢复默认')
                    .fontSize(12)
                    .fontColor(ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(10)
                    .backgroundColor(ThemeStore.navBg(this.themeId))
                    .onClick(() => {
                      this.selectWallpaperPreset('');
                    })
                }
              }
            }
          }
          .width('100%')

          Row({ space: 8 }) {
            MacFloat({ radius: 10 }) {
              Text('主题渐变')
                .fontSize(11)
                .fontColor(this.wallpaperUri === '' ? this.palette().accent : ThemeStore.textSecondary(this.textLight))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(10)
                .backgroundColor(this.wallpaperUri === '' ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
                .border({
                  width: 0.6,
                  color: this.wallpaperUri === '' ? this.palette().accent : $r('app.color.gnx_glass_border')
                })
                .onClick(() => {
                  this.selectWallpaperPreset('');
                })
            }
            ForEach(WALLPAPER_PRESETS, (wp: WallpaperPreset) => {
              MacFloat({ radius: 10 }) {
                Text(wp.name)
                  .fontSize(11)
                  .fontColor(this.wallpaperUri === wp.id ? this.palette().accent : ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(10)
                  .backgroundColor(this.wallpaperUri === wp.id ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
                  .border({
                    width: 0.6,
                    color: this.wallpaperUri === wp.id ? this.palette().accent : $r('app.color.gnx_glass_border')
                  })
                  .onClick(() => {
                    this.selectWallpaperPreset(wp.id);
                  })
              }
            }, (wp: WallpaperPreset) => wp.id)
          }
          .width('100%')

          // 文字颜色自适应开关
          Row({ space: 8 }) {
            Text('文字颜色')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width(72)
            ForEach(this.contrastModes, (mode: string, idx: number) => {
              MacFloat({ radius: 10 }) {
                Text(this.contrastLabels[idx])
                  .fontSize(11)
                  .fontWeight(this.textContrastMode === mode ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.textContrastMode === mode
                    ? this.palette().accent : ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(10)
                  .backgroundColor(this.textContrastMode === mode
                    ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
                  .border({
                    width: 0.6,
                    color: this.textContrastMode === mode
                      ? this.palette().accent : $r('app.color.gnx_glass_border')
                  })
                  .onClick(() => {
                    ThemeStore.setTextContrastMode(mode, this.hostContext());
                    this.statusMsg = '已切换文字适配：' + this.contrastLabels[idx];
                  })
              }
            }, (mode: string) => mode)
          }
          .width('100%')

          if (this.wallpaperUri !== '') {
            Row({ space: 12 }) {
              Text('背景柔化')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .width(72)
              Slider({
                value: this.wallpaperBlurValue(),
                min: 0,
                max: 28,
                step: 1,
                style: SliderStyle.OutSet
              })
                .selectedColor(this.palette().accent)
                .layoutWeight(1)
                .onChange((val: number, mode: SliderChangeMode) => {
                  if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End) {
                    ThemeStore.setWallpaperBlur(val);
                  }
                })
              Text(String(this.wallpaperBlurValue()) + ' vp')
                .fontSize(12)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .width(44)
                .textAlign(TextAlign.End)
            }
            .width('100%')

            Row({ space: 12 }) {
              Text('遮罩浓度')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .width(72)
              Slider({
                value: this.wallpaperScrimValue(),
                min: 0,
                max: 80,
                step: 2,
                style: SliderStyle.OutSet
              })
                .selectedColor(this.palette().accent)
                .layoutWeight(1)
                .onChange((val: number, mode: SliderChangeMode) => {
                  if (mode === SliderChangeMode.Moving || mode === SliderChangeMode.End) {
                    ThemeStore.setWallpaperScrim(val);
                  }
                })
              Text(String(this.wallpaperScrimValue()) + '%')
                .fontSize(12)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .width(44)
                .textAlign(TextAlign.End)
            }
            .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      GlassCard() {
        Column({ space: 12 }) {
          this.sectionTitle('窗口关闭与桌面托盘', '2in1 关闭按钮（×）默认退到后台保留同步连接，可通过托盘菜单或下方按钮彻底退出')

          Row() {
            Column({ space: 2 }) {
              Text('按关闭按钮 (×) 退到后台，不退出软件')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('优先隐藏主窗口至顶部状态栏托盘（Mode A）；若当前设备不支持隐藏，则自动退入系统后台或最小化（Mode B）')
                .fontSize(11)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.closeToBgRaw !== '0' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setCloseToBackgroundEnabled(isOn);
                this.statusMsg = isOn ? '已启用关闭窗口退到后台（Mode A 托盘优先）' : '已恢复关闭窗口直接退出';
              })
          }
          .width('100%')

          if (this.closeModeStatus !== '') {
            Text('最近隐藏状态：' + this.closeModeStatus)
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
          }

          Divider().color($r('app.color.gnx_separator'))

          Row({ space: 8 }) {
            Text('需要彻底停止后台连接与托盘图标时可使用手动退出')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .layoutWeight(1)

            if (this.confirmQuitApp) {
              MacFloat({ radius: 9 }) {
                Text('取消')
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(9)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.confirmQuitApp = false;
                  })
              }
              MacFloat({ radius: 9 }) {
                Text('确认彻底退出')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(9)
                  .backgroundColor($r('app.color.gnx_error'))
                  .onClick(() => {
                    this.confirmQuitApp = false;
                    WindowCloseController.quitApplication().catch(() => {});
                  })
              }
            } else {
              MacFloat({ radius: 9 }) {
                Text('彻底退出 GNX')
                  .fontSize(12)
                  .fontColor($r('app.color.gnx_error'))
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(9)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.confirmQuitApp = true;
                  })
              }
            }
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }

  @Builder
  accountSection() {
    GlassCard() {
      Column({ space: 14 }) {
        this.sectionTitle('账号与资料', '左下角头像与本机显示标识（本地原子存储于 gnx_store.json）')

        Row({ space: 14 }) {
          if (this.profileAvatar !== '') {
            Image(this.profileAvatar)
              .width(56)
              .height(56)
              .borderRadius(28)
              .objectFit(ImageFit.Cover)
              .border({ width: 1, color: this.palette().accent })
          } else {
            Column() {
              Text(this.avatarInitial())
                .fontSize(22)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.palette().accent)
            }
            .width(56)
            .height(56)
            .borderRadius(28)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.palette().navActiveBg)
            .border({ width: 1, color: this.palette().accent })
          }

          Column({ space: 6 }) {
            Text(this.profileName)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text(this.deviceLabel === '' ? '未设置设备标签' : this.deviceLabel)
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            Row({ space: 8 }) {
              MacFloat({ radius: 9 }) {
                Text('更换头像')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.onAccent(this.themeId))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(9)
                  .backgroundColor(this.palette().accent)
                  .onClick(() => {
                    this.pickAvatar();
                  })
              }
              if (this.profileAvatar !== '') {
                MacFloat({ radius: 9 }) {
                  Text('恢复字母头像')
                    .fontSize(12)
                    .fontColor(ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(9)
                    .backgroundColor(ThemeStore.navBg(this.themeId))
                    .onClick(() => {
                      this.clearAvatar();
                    })
                }
              }
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 10 }) {
          Column({ space: 4 }) {
            Text('显示昵称')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            TextInput({ placeholder: '例如 Natsuho', text: this.draftName })
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .onChange((v: string) => {
                this.draftName = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 4 }) {
            Text('设备标签')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            TextInput({ placeholder: '例如 Fold S 工作台', text: this.draftDevice })
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .onChange((v: string) => {
                this.draftDevice = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Row() {
          Text('云端联邦账号同步接口将在后续版本开放')
            .fontSize(11)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .layoutWeight(1)
          MacFloat({ radius: 9 }) {
            Text('保存资料')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.palette().accent)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(9)
              .backgroundColor(this.palette().navActiveBg)
              .onClick(() => {
                this.saveProfile();
              })
          }
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  syncSection() {
    Column({ space: 14 }) {
      GlassCard() {
        Column({ space: 14 }) {
          this.sectionTitle('服务连接与同步', '统一管理 Agent、任务与文件库共用的后端地址及访问令牌')

          Column({ space: 4 }) {
            Text('后端服务地址 (Base URL)')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            TextInput({ placeholder: DEFAULT_SERVER_URL, text: this.draftUrl })
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .onChange((v: string) => {
                this.draftUrl = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            Text('访问令牌 (Bearer Token)')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            TextInput({ placeholder: DEFAULT_SERVER_TOKEN, text: this.draftToken })
              .type(InputType.Password)
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .onChange((v: string) => {
                this.draftToken = v;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Row({ space: 8 }) {
            MacFloat({ radius: 9 }) {
              Text('保存配置')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.onAccent(this.themeId))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(this.palette().accent)
                .onClick(() => {
                  this.saveServerConfig();
                })
            }
            MacFloat({ radius: 9 }) {
              Text(this.connTesting ? '测试中…' : '测试连接')
                .fontSize(12)
                .fontColor(this.palette().accent)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(this.palette().navActiveBg)
                .onClick(() => {
                  this.testServerConnection();
                })
            }
            MacFloat({ radius: 9 }) {
              Text('恢复默认')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor($r('app.color.gnx_glass_surface'))
                .onClick(() => {
                  this.resetServerConfig();
                })
            }
          }
          .width('100%')

          if (this.connResult !== '') {
            Text(this.connResult)
              .fontSize(12)
              .fontColor(this.connTesting ? ThemeStore.textSecondary(this.textLight)
                : (this.connOk ? $r('app.color.gnx_success') : $r('app.color.gnx_error')))
              .width('100%')
          }

          Divider().color($r('app.color.gnx_separator'))

          Row() {
            Column({ space: 2 }) {
              Text('系统日历自动同步')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('日程写入或回到前台时静默与系统日历保持同步')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.calendarSyncRaw !== '0' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setCalendarSyncEnabled(isOn);
              })
          }
          .width('100%')

          Row() {
            Text('外部同步文件夹路径与离线队列')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .layoutWeight(1)
            MacFloat({ radius: 9 }) {
              Text('前往文件库设置 ›')
                .fontSize(12)
                .fontColor(this.palette().accent)
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(9)
                .backgroundColor(this.palette().navActiveBg)
                .onClick(() => {
                  this.onOpenTab(12);
                })
            }
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      GlassCard() {
        Column({ space: 12 }) {
          Row() {
            Text('跨端剪贴板同步（Mac ↔ Fold S）')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)

            Text(this.clipSyncRaw !== '1'
              ? '已关闭'
              : (this.clipSseConnected ? '实时推送中' : '重连中'))
              .fontSize(11)
              .fontColor(this.clipSyncRaw === '1' ? this.palette().accent : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(this.palette().navActiveBg)
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('启用剪贴板自动同步')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text(this.clipKeepAliveStatus !== ''
                ? this.clipKeepAliveStatus
                : 'SSE 长连接实时推送 + 2in1 后台低功耗保活，防回环去重')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.clipSyncRaw === '1' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setClipboardSyncEnabled(isOn);
                BackgroundKeepAlive.syncWithClipboardSetting(this.hostContext()).catch(() => {});
                if (isOn) {
                  ClipboardSyncEngine.startRealtimeSync();
                  ClipboardSyncEngine.ensureReadPermission(this.hostContext(), true).catch(() => {});
                  this.pullClipboardNow();
                } else {
                  ClipboardSyncEngine.stopRealtimeSync();
                  this.clipLocalHint = '剪贴板同步已关闭';
                }
              })
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('收到远端内容后自动写入系统剪贴板')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('关闭时仍可查看下方历史并手动点击复制')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.clipAutoWriteRaw !== '0' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setClipboardAutoWrite(isOn);
              })
          }
          .width('100%')

          this.clipNotifyToggleRow()

          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('本机剪贴板自动读取权限')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text(this.clipReadPerm === 'granted'
                ? '已授权：在 GNX 内复制或切回窗口时自动上传至 Mac'
                : '需授权 READ_PASTEBOARD，否则仅可通过下方安全“粘贴”按钮手动上传')
                .fontSize(11)
                .fontColor(this.clipReadPerm === 'granted'
                  ? ThemeStore.textTertiary(this.textLight)
                  : '#FF9F0A')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.clipReadPerm === 'granted') {
              Text('已开启')
                .fontSize(11)
                .fontColor(this.palette().accent)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(this.palette().navActiveBg)
            } else {
              MacFloat({ radius: 9 }) {
                Text('一键授权')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.onAccent(this.themeId))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(9)
                  .backgroundColor(this.palette().accent)
                  .onClick(() => {
                    ClipboardSyncEngine.ensureReadPermission(this.hostContext(), true)
                      .then((granted: boolean) => {
                        this.clipLocalHint = granted
                          ? '已授予剪贴板读取权限，可自动双向同步'
                          : '未获得自动读取权限，可前往系统隐私设置允许 GNX 读取剪贴板，或直接点“粘贴”发送';
                      });
                  })
              }
            }
          }
          .width('100%')

          Column({ space: 6 }) {
            Text('云端保留时长')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width('100%')
            Row({ space: 8 }) {
              ForEach(this.clipRetentionOptions, (mins: number) => {
                MacFloat({ radius: 10 }) {
                  Text(this.retentionLabel(mins))
                    .fontSize(11)
                    .fontWeight(this.clipRetentionRaw === String(mins) ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.clipRetentionRaw === String(mins)
                      ? this.palette().accent : ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(10)
                    .backgroundColor(this.clipRetentionRaw === String(mins)
                      ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
                    .border({
                      width: 0.6,
                      color: this.clipRetentionRaw === String(mins)
                        ? this.palette().accent : $r('app.color.gnx_glass_border')
                    })
                    .onClick(() => {
                      ThemeStore.setClipboardRetentionMinutes(mins);
                    })
                }
              }, (mins: number) => String(mins))
            }
            .width('100%')
          }
          .width('100%')

          Row({ space: 8 }) {
            MacFloat({ radius: 14 }) {
              PasteButton({
                icon: PasteIconStyle.LINES,
                text: PasteDescription.PASTE,
                buttonType: ButtonType.Capsule
              })
                .fontSize(12)
                .fontColor(ThemeStore.onAccent(this.themeId))
                .backgroundColor(this.palette().accent)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                  if (result === PasteButtonOnClickResult.SUCCESS) {
                    this.pushClipboardViaPasteButton();
                  } else {
                    this.clipLocalHint = '未获取临时读取授权，请重试点击粘贴按钮';
                  }
                })
            }

            MacFloat({ radius: 9 }) {
              Text(this.clipBusy ? '同步中…' : '拉取云端')
                .fontSize(12)
                .fontColor(this.palette().accent)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(this.palette().navActiveBg)
                .onClick(() => {
                  this.pullClipboardNow();
                })
            }

            if (this.clipHistoryItems().length > 0) {
              MacFloat({ radius: 9 }) {
                Text('清空云端')
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(9)
                  .backgroundColor($r('app.color.gnx_glass_surface'))
                  .onClick(() => {
                    this.clearCloudClipboard();
                  })
              }
            }
          }
          .width('100%')

          if (this.clipStatusText() !== '') {
            Text(this.clipStatusText())
              .fontSize(11)
              .fontColor(this.clipStatusIsError() ? $r('app.color.gnx_error') : ThemeStore.textSecondary(this.textLight))
              .width('100%')
          }

          if (this.clipHistoryItems().length > 0) {
            Divider().color($r('app.color.gnx_separator'))
            Text('最近跨端剪贴板')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width('100%')

            Column({ space: 6 }) {
              ForEach(this.clipHistoryItems(), (entry: ClipboardEntry) => {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(entry.text)
                      .fontSize(12)
                      .fontColor(ThemeStore.textPrimary(this.textLight))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('来自 ' + entry.sourceDevice + '（' + entry.sourcePlatform + '）')
                      .fontSize(10)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  MacFloat({ radius: 8 }) {
                    Text('复制')
                      .fontSize(11)
                      .fontColor(this.palette().accent)
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(8)
                      .backgroundColor(this.palette().navActiveBg)
                      .onClick(() => {
                        this.copyClipEntry(entry);
                      })
                  }
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(10)
                .backgroundColor(ThemeStore.navBg(this.themeId))
              }, (entry: ClipboardEntry) => entry.id + '-' + String(entry.rev))
            }
            .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      GlassCard() {
        Column({ space: 12 }) {
          Row() {
            Text('跨端笔记同步（GNX ↔ Mac）')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)

            Text(this.notesSyncRaw === '0'
              ? '已关闭'
              : (this.notesSseConnected ? '实时推送中' : '自动同步'))
              .fontSize(11)
              .fontColor(this.notesSyncRaw !== '0' ? this.palette().accent : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(this.palette().navActiveBg)
          }
          .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('启用跨端笔记自动同步')
                .fontSize(13)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('支持 GNX 笔记实时同步到 Mac `.md` / Apple 备忘录；受鸿蒙沙箱限制不支持静默读写华为系统备忘录')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.notesSyncRaw !== '0' })
              .selectedColor(this.palette().accent)
              .onChange((isOn: boolean) => {
                ThemeStore.setNotesSyncEnabled(isOn);
                if (isOn) {
                  NoteSyncEngine.onAppForeground();
                } else {
                  NoteSyncEngine.stopRealtimeSync();
                }
              })
          }
          .width('100%')

          Row() {
            Text('在「笔记」页管理瀑布流便签卡片并一键导出到系统备忘录')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .layoutWeight(1)
            MacFloat({ radius: 9 }) {
              Text('前往笔记 ›')
                .fontSize(12)
                .fontColor(this.palette().accent)
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(9)
                .backgroundColor(this.palette().navActiveBg)
                .onClick(() => {
                  this.onOpenTab(4);
                })
            }
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }

  @Builder
  clipNotifyToggleRow() {
    Row() {
      Column({ space: 2 }) {
        Text('跨端剪贴板同步弹窗提醒')
          .fontSize(13)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Text('收到来自 Mac 的剪贴板更新时在前台浮层与后台系统横幅提示')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.clipNotifyRaw !== '0' })
        .selectedColor(this.palette().accent)
        .onChange((isOn: boolean) => {
          ThemeStore.setClipboardNotifyEnabled(isOn);
          if (isOn) {
            ClipboardNotifier.requestPermissionIfNeeded(this.hostContext()).catch(() => {});
          } else {
            ClipboardNotifier.dismissToast();
          }
        })
    }
    .width('100%')
  }

  @Builder
  notifySection() {
    GlassCard() {
      Column({ space: 14 }) {
        this.sectionTitle('信息与日程提醒', '控制新消息、日程提案待审批提示、剪贴板弹窗及提前提醒窗口')

        this.clipNotifyToggleRow()

        Row() {
          Column({ space: 2 }) {
            Text('启用消息与日程提醒')
              .fontSize(13)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('统一控制应用内待办、日程临近与跨设备新消息提醒')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.notifyEnabledRaw !== '0' })
            .selectedColor(this.palette().accent)
            .onChange((isOn: boolean) => {
              ThemeStore.setNotifyEnabled(isOn);
            })
        }
        .width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('Agent 提案待审批提醒')
              .fontSize(13)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('当前待审批提案：' + String(this.pendingProposalCount()) + ' 条')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.notifyProposalsRaw !== '0' })
            .selectedColor(this.palette().accent)
            .onChange((isOn: boolean) => {
              ThemeStore.setNotifyProposals(isOn);
            })
        }
        .width('100%')

        Column({ space: 6 }) {
          Text('日程提前提醒时间')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .width('100%')
          Row({ space: 8 }) {
            ForEach(this.leadOptions, (mins: number) => {
              MacFloat({ radius: 10 }) {
                Text(this.leadLabel(mins))
                  .fontSize(11)
                  .fontWeight(this.notifyLeadRaw === String(mins) ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.notifyLeadRaw === String(mins)
                    ? this.palette().accent : ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(10)
                  .backgroundColor(this.notifyLeadRaw === String(mins)
                    ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
                  .border({
                    width: 0.6,
                    color: this.notifyLeadRaw === String(mins)
                      ? this.palette().accent : $r('app.color.gnx_glass_border')
                  })
                  .onClick(() => {
                    ThemeStore.setNotifyLeadMinutes(mins);
                  })
              }
            }, (mins: number) => String(mins))
          }
          .width('100%')
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Row() {
      // 左侧二级分类导航栏（macOS 系统设置风格，随时一点即切，无需回滚顶部）
      Column({ space: 6 }) {
        Text('设置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .width('100%')
          .padding({ left: 8, bottom: 8 })

        ForEach(this.categories, (id: string, idx: number) => {
          SettingsSidebarItem({
            label: this.categoryLabels[idx],
            icon: this.categoryIcons[idx],
            active: this.activeCategory === id,
            accentColor: this.palette().accent,
            activeBgColor: this.palette().navActiveBg,
            reduceMotion: this.reduceMotion === '1',
            onSelect: (): void => {
              this.selectCategory(id);
            }
          })
        }, (id: string) => id)

        Blank()

        if (this.statusMsg !== '') {
          Text(this.statusMsg)
            .fontSize(11)
            .fontColor(this.palette().accent)
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(this.palette().navActiveBg)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(176)
      .height('100%')
      .padding({ left: 16, right: 12, top: 24, bottom: 20 })
      .alignItems(HorizontalAlign.Start)

      Divider()
        .vertical(true)
        .height('100%')
        .color($r('app.color.gnx_separator'))

      // 右侧独立滚动详情区（切回保留各自滚动位置）
      Scroll(this.detailScroller) {
        Column() {
          if (this.activeCategory === 'appearance') {
            this.appearanceSection()
          } else if (this.activeCategory === 'account') {
            this.accountSection()
          } else if (this.activeCategory === 'sync') {
            this.syncSection()
          } else {
            this.notifySection()
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 740 })
        .padding({ left: 24, right: 28, top: 24, bottom: 32 })
        .alignItems(HorizontalAlign.Start)
        .onAreaChange(() => {
          if (this.pendingScrollToBottom) {
            this.pendingScrollToBottom = false;
            try {
              this.detailScroller.scrollEdge(Edge.Bottom);
            } catch (_err) {
              // ignore scroller unbound
            }
          } else if (this.needsScrollRestore) {
            this.needsScrollRestore = false;
            try {
              this.detailScroller.scrollTo({ xOffset: 0, yOffset: this.pendingScrollY });
            } catch (_err) {
              // ignore scroller unbound
            }
          }
        })
      }
      .layoutWeight(1)
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}
