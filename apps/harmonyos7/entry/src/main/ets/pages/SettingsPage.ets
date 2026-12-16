import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import {
  DEFAULT_CALENDAR_SYNC_ENABLED,
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_NOTIFY_ENABLED,
  DEFAULT_NOTIFY_LEAD_MINUTES,
  DEFAULT_NOTIFY_PROPOSALS,
  DEFAULT_PROFILE_AVATAR,
  DEFAULT_PROFILE_DEVICE_LABEL,
  DEFAULT_PROFILE_NAME,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_SERVER_TOKEN,
  DEFAULT_SERVER_URL,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_BLUR,
  DEFAULT_WALLPAPER_SCRIM,
  DEFAULT_WALLPAPER_URI,
  KEY_CALENDAR_SYNC_ENABLED,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_NOTIFY_ENABLED,
  KEY_NOTIFY_LEAD_MINUTES,
  KEY_NOTIFY_PROPOSALS,
  KEY_PROFILE_AVATAR,
  KEY_PROFILE_DEVICE_LABEL,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_SERVER_TOKEN,
  KEY_SERVER_URL,
  KEY_THEME_ID,
  KEY_WALLPAPER_BLUR,
  KEY_WALLPAPER_SCRIM,
  KEY_WALLPAPER_URI,
  THEME_PALETTES,
  ThemePalette,
  ThemeStore,
  WALLPAPER_PRESETS,
  WallpaperPreset,
  clampInt
} from '../model/ThemeStore';
import { PhotoImportBridge } from '../net/PhotoImportBridge';
import { WorkspaceClient, WorkspaceStatus } from '../net/WorkspaceClient';
import { ScheduleProposalStore } from '../model/Schedule';

@Component
export struct SettingsPage {
  onOpenTab: (tab: number) => void = (_: number) => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_SCRIM) private wallpaperScrim: string = DEFAULT_WALLPAPER_SCRIM;
  @StorageLink(KEY_WALLPAPER_BLUR) private wallpaperBlur: string = DEFAULT_WALLPAPER_BLUR;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;

  @StorageLink(KEY_PROFILE_NAME) private profileName: string = DEFAULT_PROFILE_NAME;
  @StorageLink(KEY_PROFILE_AVATAR) private profileAvatar: string = DEFAULT_PROFILE_AVATAR;
  @StorageLink(KEY_PROFILE_DEVICE_LABEL) private deviceLabel: string = DEFAULT_PROFILE_DEVICE_LABEL;

  @StorageLink(KEY_SERVER_URL) private serverUrl: string = DEFAULT_SERVER_URL;
  @StorageLink(KEY_SERVER_TOKEN) private serverToken: string = DEFAULT_SERVER_TOKEN;
  @StorageLink(KEY_CALENDAR_SYNC_ENABLED) private calendarSyncRaw: string = DEFAULT_CALENDAR_SYNC_ENABLED;

  @StorageLink(KEY_NOTIFY_ENABLED) private notifyEnabledRaw: string = DEFAULT_NOTIFY_ENABLED;
  @StorageLink(KEY_NOTIFY_PROPOSALS) private notifyProposalsRaw: string = DEFAULT_NOTIFY_PROPOSALS;
  @StorageLink(KEY_NOTIFY_LEAD_MINUTES) private notifyLeadRaw: string = DEFAULT_NOTIFY_LEAD_MINUTES;

  @StorageLink('gnx_schedule_proposals') private proposalsJson: string = '';

  @State private activeCategory: string = 'all'; // all | appearance | account | sync | notify
  @State private draftName: string = '';
  @State private draftDevice: string = '';
  @State private draftUrl: string = '';
  @State private draftToken: string = '';
  @State private statusMsg: string = '';
  @State private connTesting: boolean = false;
  @State private connResult: string = '';
  @State private connOk: boolean = false;
  @State private pickingImage: boolean = false;

  private readonly categories: string[] = ['all', 'appearance', 'account', 'sync', 'notify'];
  private readonly categoryLabels: string[] = ['全部', '外观与玻璃', '账号资料', '连接与同步', '提醒'];
  private readonly leadOptions: number[] = [0, 5, 15, 30, 60];

  aboutToAppear(): void {
    this.draftName = this.profileName;
    this.draftDevice = this.deviceLabel;
    this.draftUrl = this.serverUrl;
    this.draftToken = this.serverToken;
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private palette(): ThemePalette {
    return ThemeStore.paletteById(this.themeId);
  }

  private blurValue(): number {
    return clampInt(this.glassBlur, 16, 4, 32);
  }

  private opacityValue(): number {
    return clampInt(this.glassOpacity, 28, 10, 55);
  }

  private wallpaperScrimValue(): number {
    return clampInt(this.wallpaperScrim, 32, 0, 80);
  }

  private wallpaperBlurValue(): number {
    return clampInt(this.wallpaperBlur, 8, 0, 28);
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
      return '默认随配色主题渐变';
    }
    const preset: WallpaperPreset | null = ThemeStore.presetById(this.wallpaperUri);
    if (preset !== null) {
      return '内置预设 · ' + preset.name;
    }
    return '自定义图库壁纸（已缩放缓存）';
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
      const uri: string | null = await PhotoImportBridge.pickAndImportImage(this.hostContext(), 'wallpaper');
      if (uri !== null) {
        ThemeStore.setWallpaperUri(uri);
        this.statusMsg = '壁纸已更新';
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
    ThemeStore.setWallpaperUri(uri);
    this.statusMsg = uri === '' ? '已恢复主题默认背景' : '已切换背景预设';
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
    this.statusMsg = '服务端连接配置已保存';
  }

  private resetServerConfig(): void {
    ThemeStore.setServerConfig(DEFAULT_SERVER_URL, DEFAULT_SERVER_TOKEN);
    this.draftUrl = DEFAULT_SERVER_URL;
    this.draftToken = DEFAULT_SERVER_TOKEN;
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

  @Builder
  categoryChip(id: string, label: string) {
    MacFloat({ radius: 14 }) {
      Text(label)
        .fontSize(12)
        .fontWeight(this.activeCategory === id ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activeCategory === id ? this.palette().accent : $r('app.color.gnx_text_secondary'))
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.activeCategory === id ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
        .border({ width: 0.5, color: this.activeCategory === id ? this.palette().accent : $r('app.color.gnx_glass_border') })
        .onClick(() => {
          this.activeCategory = id;
        })
    }
  }

  @Builder
  sectionTitle(title: string, subtitle: string) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.gnx_text_primary'))
      Text(subtitle)
        .fontSize(12)
        .fontColor($r('app.color.gnx_text_secondary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  paletteCard(p: ThemePalette) {
    MacFloat({ radius: 12 }) {
      Column({ space: 8 }) {
        // 缩略桌面预览窗：真实展示背景渐变 + 玻璃块 + 强调色锚点
        Stack({ alignContent: Alignment.BottomStart }) {
          Column()
            .width('100%')
            .height(54)
            .borderRadius(8)
            .linearGradient({
              angle: 145,
              colors: [[p.bgTop, 0], [p.bgBottom, 1]]
            })

          Row({ space: 6 }) {
            Column()
              .width(14)
              .height(34)
              .borderRadius(4)
              .backgroundColor(p.sidebarSolid)
              .border({ width: 0.5, color: p.frostedBorder })
            Column({ space: 4 }) {
              Row()
                .width(24)
                .height(6)
                .borderRadius(3)
                .backgroundColor(p.accent)
              Row()
                .width('72%')
                .height(18)
                .borderRadius(5)
                .backgroundColor(p.previewSurface)
                .border({ width: 0.5, color: p.frostedBorder })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 8 })
        }
        .width('100%')
        .borderRadius(8)
        .clip(true)

        Row({ space: 6 }) {
          Column({ space: 2 }) {
            Text(p.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
            Text(p.subtitle)
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(p.isDark ? '深' : '浅')
            .fontSize(10)
            .fontColor(this.themeId === p.id ? p.accent : $r('app.color.gnx_text_tertiary'))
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
        SymbolGlyph(id === 'liquid' ? $r('sys.symbol.drop_fill') : $r('sys.symbol.wand_and_stars'))
          .fontSize(18)
          .fontColor([this.glassStyle === id ? this.palette().accent : $r('app.color.gnx_text_secondary')])
        Column({ space: 2 }) {
          Text(title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
          Text(desc)
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.glassStyle === id) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
            .fontSize(16)
            .fontColor([this.palette().accent])
        }
      }
      .width('100%')
      .padding(12)
      .borderRadius(12)
      .backgroundColor(this.glassStyle === id ? this.palette().navActiveBg : $r('app.color.gnx_glass_surface'))
      .border({
        width: this.glassStyle === id ? 1.2 : 0.6,
        color: this.glassStyle === id ? this.palette().accent : $r('app.color.gnx_glass_border')
      })
      .onClick(() => {
        ThemeStore.setGlassStyle(id);
        this.statusMsg = '已切换卡片材质：' + title;
      })
    }
  }

  @Builder
  appearanceSection() {
    GlassCard() {
      Column({ space: 16 }) {
        this.sectionTitle('配色方案、玻璃质感与桌面壁纸', '6 款克制简约科技风配色，支持毛玻璃与液态玻璃材质切换')

        // 1. 配色网格（3x2 on wide screen, wraps cleanly on narrow screen）
        Column({ space: 8 }) {
          Text('主题配色')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_secondary'))
            .width('100%')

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

        Divider().color($r('app.color.gnx_separator'))

        // 2. 玻璃质感：仅保留经典毛玻璃 & 液态玻璃
        Column({ space: 10 }) {
          Text('玻璃质感')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_secondary'))
            .width('100%')

          Row({ space: 10 }) {
            Column() {
              this.glassOptionCard('frosted', '经典毛玻璃', '细腻磨砂雾化，均匀柔和漫反射')
            }
            .layoutWeight(1)
            Column() {
              this.glassOptionCard('liquid', '液态玻璃', '高通透高饱和折射 + 光学高光镶边')
            }
            .layoutWeight(1)
          }
          .width('100%')

          // 模糊强度滑块
          Row({ space: 12 }) {
            Text('模糊强度')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_secondary'))
              .width(72)
            Slider({
              value: this.blurValue(),
              min: 4,
              max: 32,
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
              .fontColor($r('app.color.gnx_text_primary'))
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          // 面板浓度滑块
          Row({ space: 12 }) {
            Text('面板浓度')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_secondary'))
              .width(72)
            Slider({
              value: this.opacityValue(),
              min: 10,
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
              .fontColor($r('app.color.gnx_text_primary'))
              .width(44)
              .textAlign(TextAlign.End)
          }
          .width('100%')

          // 减弱动效
          Row() {
            Column({ space: 2 }) {
              Text('减弱悬浮与侧栏动效')
                .fontSize(13)
                .fontColor($r('app.color.gnx_text_primary'))
              Text('关闭微浮位移与阴影过渡，适合静谧专注场景')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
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

        Divider().color($r('app.color.gnx_separator'))

        // 3. 自定义壁纸与预设
        Column({ space: 10 }) {
          Row() {
            Column({ space: 2 }) {
              Text('自定义壁纸')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_secondary'))
              Text(this.wallpaperSummary())
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 8 }) {
              MacFloat({ radius: 10 }) {
                Text(this.pickingImage ? '导入中…' : '从图库选择壁纸')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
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
                    .fontColor($r('app.color.gnx_text_secondary'))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(10)
                    .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
                .fontColor(this.wallpaperUri === '' ? this.palette().accent : $r('app.color.gnx_text_secondary'))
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
                  .fontColor(this.wallpaperUri === wp.id ? this.palette().accent : $r('app.color.gnx_text_secondary'))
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

          if (this.wallpaperUri !== '') {
            Row({ space: 12 }) {
              Text('背景柔化')
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_secondary'))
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
                .fontColor($r('app.color.gnx_text_primary'))
                .width(44)
                .textAlign(TextAlign.End)
            }
            .width('100%')

            Row({ space: 12 }) {
              Text('可读性遮罩')
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_secondary'))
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
                .fontColor($r('app.color.gnx_text_primary'))
                .width(44)
                .textAlign(TextAlign.End)
            }
            .width('100%')
          }
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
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
              .fontColor($r('app.color.gnx_text_primary'))
            Text(this.deviceLabel === '' ? '未设置设备标签' : this.deviceLabel)
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_secondary'))
            Row({ space: 8 }) {
              MacFloat({ radius: 9 }) {
                Text('更换头像')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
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
                    .fontColor($r('app.color.gnx_text_secondary'))
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(9)
                    .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
              .fontColor($r('app.color.gnx_text_secondary'))
            TextInput({ placeholder: '例如 Natsuho', text: this.draftName })
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .fontColor($r('app.color.gnx_text_primary'))
              .onChange((v: string) => {
                this.draftName = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 4 }) {
            Text('设备标签')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_secondary'))
            TextInput({ placeholder: '例如 Fold S 工作台', text: this.draftDevice })
              .fontSize(13)
              .height(36)
              .borderRadius(9)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .fontColor($r('app.color.gnx_text_primary'))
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
            .fontColor($r('app.color.gnx_text_tertiary'))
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
    GlassCard() {
      Column({ space: 14 }) {
        this.sectionTitle('服务连接与同步', '统一管理 Agent、任务与文件库共用的后端地址及访问令牌')

        Column({ space: 4 }) {
          Text('后端服务地址 (Base URL)')
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
          TextInput({ placeholder: DEFAULT_SERVER_URL, text: this.draftUrl })
            .fontSize(13)
            .height(36)
            .borderRadius(9)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .fontColor($r('app.color.gnx_text_primary'))
            .onChange((v: string) => {
              this.draftUrl = v;
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column({ space: 4 }) {
          Text('访问令牌 (Bearer Token)')
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
          TextInput({ placeholder: DEFAULT_SERVER_TOKEN, text: this.draftToken })
            .type(InputType.Password)
            .fontSize(13)
            .height(36)
            .borderRadius(9)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .fontColor($r('app.color.gnx_text_primary'))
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
              .fontColor(Color.White)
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
              .fontColor($r('app.color.gnx_text_secondary'))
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
            .fontColor(this.connTesting ? $r('app.color.gnx_text_secondary')
              : (this.connOk ? $r('app.color.gnx_success') : $r('app.color.gnx_error')))
            .width('100%')
        }

        Divider().color($r('app.color.gnx_separator'))

        Row() {
          Column({ space: 2 }) {
            Text('系统日历自动同步')
              .fontSize(13)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('日程写入或回到前台时静默与系统日历保持同步')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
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
            .fontColor($r('app.color.gnx_text_secondary'))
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
  }

  @Builder
  notifySection() {
    GlassCard() {
      Column({ space: 14 }) {
        this.sectionTitle('信息与日程提醒', '控制新消息、日程提案待审批提示及提前提醒窗口')

        Row() {
          Column({ space: 2 }) {
            Text('启用消息与日程提醒')
              .fontSize(13)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('统一控制应用内待办、日程临近与跨设备新消息提醒')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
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
              .fontColor($r('app.color.gnx_text_primary'))
            Text('当前待审批提案：' + String(this.pendingProposalCount()) + ' 条')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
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
            .fontColor($r('app.color.gnx_text_secondary'))
            .width('100%')
          Row({ space: 8 }) {
            ForEach(this.leadOptions, (mins: number) => {
              MacFloat({ radius: 10 }) {
                Text(this.leadLabel(mins))
                  .fontSize(11)
                  .fontWeight(this.notifyLeadRaw === String(mins) ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.notifyLeadRaw === String(mins)
                    ? this.palette().accent : $r('app.color.gnx_text_secondary'))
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
    Column({ space: 16 }) {
      Row() {
        Column({ space: 4 }) {
          Text('设置')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.gnx_text_primary'))
          Text('配色风格 · 毛玻璃 / 液态玻璃 · 自定义壁纸 · 账号与连接')
            .fontSize(13)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.statusMsg !== '') {
          Text(this.statusMsg)
            .fontSize(12)
            .fontColor(this.palette().accent)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(10)
            .backgroundColor(this.palette().navActiveBg)
        }
      }
      .width('100%')

      Row({ space: 8 }) {
        ForEach(this.categories, (id: string, idx: number) => {
          this.categoryChip(id, this.categoryLabels[idx])
        }, (id: string) => id)
      }
      .width('100%')

      if (this.activeCategory === 'all' || this.activeCategory === 'appearance') {
        this.appearanceSection()
      }
      if (this.activeCategory === 'all' || this.activeCategory === 'account') {
        this.accountSection()
      }
      if (this.activeCategory === 'all' || this.activeCategory === 'sync') {
        this.syncSection()
      }
      if (this.activeCategory === 'all' || this.activeCategory === 'notify') {
        this.notifySection()
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 820 })
    .padding({ left: 28, right: 28, top: 24, bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }
}
