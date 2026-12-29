/**
 * 合规弹层与「设置 → 关于软件」组件集合：
 * - PrivacyDocModal：居中卡片弹窗，展示隐私政策或免责声明完整正文；
 * - FirstLaunchPrivacyOverlay：首次安装打开 GNX 时的隐私政策 & 免责声明确认闸门
 *   （不同意直接退出；同意后持久化并预留功能介绍引导页入口 TODO）；
 * - AboutSoftwareSection：「设置 → 关于软件」主面板（版本号、一键解压保存 Sync 端
 *   macOS/Windows 包、隐私政策、免责声明、GitHub 仓库与 AGC 公开链接）。
 */
import { common } from '@kit.AbilityKit';
import { GlassCard } from './GlassCard';
import { MacFloat } from './MacFloat';
import {
  AppVersionInfo,
  DISCLAIMER_TEXT,
  GNX_GITHUB_URL,
  GNX_PRIVACY_DOC_URL,
  PRIVACY_POLICY_SUMMARY,
  PRIVACY_POLICY_TEXT,
  PrivacyConsentStore,
  SyncBundleExporter,
  SyncExportResult
} from '../model/PrivacyPolicy';
import { NoteBoardFileService } from '../model/NoteBoardFileService';
import { WindowCloseController } from '../model/WindowCloseController';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';

@Component
export struct PrivacyDocModal {
  @Prop docKind: string = 'privacy'; // 'privacy' | 'disclaimer'
  onClose: () => void = () => {};
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @State private hostHeightVp: number = 640;
  @State private copyHint: string = '';

  private hostContext(): common.UIAbilityContext | undefined {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_err) {
      return undefined;
    }
  }

  private titleText(): string {
    return this.docKind === 'disclaimer' ? '免责声明' : '隐私政策';
  }

  private bodyText(): string {
    return this.docKind === 'disclaimer' ? DISCLAIMER_TEXT : PRIVACY_POLICY_TEXT;
  }

  private scrollMaxH(): number {
    const raw: number = this.hostHeightVp - 220;
    return raw > 140 ? raw : 140;
  }

  private copyOnlineUrl(): void {
    NoteBoardFileService.copyTextToClipboard(GNX_PRIVACY_DOC_URL)
      .then(() => {
        this.copyHint = '已复制在线链接';
      })
      .catch(() => {
        this.copyHint = '复制失败';
      });
  }

  private openOnlineDoc(): void {
    NoteBoardFileService.openWebUrl(this.hostContext(), GNX_PRIVACY_DOC_URL).catch(() => {});
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#73000000')
        .onClick(() => {
          this.onClose();
        })

      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.doc_plaintext'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text(this.titleText())
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(13)
                .fontColor([ThemeStore.textSecondary(this.textLight)])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.onClose();
            })
          }
        }
        .width('100%')

        Scroll() {
          Text(this.bodyText())
            .fontSize(13)
            .lineHeight(21)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: this.scrollMaxH() })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        Row({ space: 8 }) {
          if (this.docKind !== 'disclaimer') {
            MacFloat({ radius: 9 }) {
              Text('复制在线链接')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.copyOnlineUrl();
                })
            }
            MacFloat({ radius: 9 }) {
              Text('浏览器打开')
                .fontSize(12)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.openOnlineDoc();
                })
            }
          }
          if (this.copyHint !== '') {
            Text(this.copyHint)
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          Blank()
          MacFloat({ radius: 9 }) {
            Text('知道了')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 16, right: 16, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor(ThemeStore.accent(this.themeId))
              .onClick(() => {
                this.onClose();
              })
          }
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 560 })
      .padding(20)
      .borderRadius(18)
      .clip(true)
      .backgroundColor(ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark)
        ? '#E6181C1A' : '#F2FFFFFF')
      .backgroundEffect(ThemeStore.buildGlassEffect(
        this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
        this.wallpaperUri, this.wallpaperLumaDark
      ))
      .linearGradient(ThemeStore.glassGradient(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark
      ))
      .border(ThemeStore.glassBorder(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark
      ))
      .shadow({ radius: 28, color: $r('app.color.gnx_shadow'), offsetY: 10 })
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const h: number = typeof newArea.height === 'number' ? newArea.height : 640;
      if (h > 0) {
        this.hostHeightVp = h;
      }
    })
  }
}

@Component
export struct FirstLaunchPrivacyOverlay {
  onAccepted: () => void = () => {};
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @State private selectedTab: string = 'summary'; // 'summary' | 'privacy' | 'disclaimer'
  @State private hostHeightVp: number = 640;

  private scrollMaxH(): number {
    const raw: number = this.hostHeightVp - 270;
    return raw > 140 ? raw : 140;
  }

  private tabBg(tab: string): string {
    return this.selectedTab === tab ? ThemeStore.navBg(this.themeId) : 'transparent';
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')

      Column({ space: 14 }) {
        Row({ space: 12 }) {
          Image($r('app.media.logo'))
            .width(34)
            .height(34)
            .objectFit(ImageFit.Contain)
          Column({ space: 2 }) {
            Text('欢迎使用 Gravity Nexus（引枢）')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('使用前请先阅读并同意以下隐私政策与免责声明')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 6 }) {
          Text('概要')
            .fontSize(12)
            .fontWeight(this.selectedTab === 'summary' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.selectedTab === 'summary'
              ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor(this.tabBg('summary'))
            .onClick(() => {
              this.selectedTab = 'summary';
            })

          Text('隐私政策')
            .fontSize(12)
            .fontWeight(this.selectedTab === 'privacy' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.selectedTab === 'privacy'
              ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor(this.tabBg('privacy'))
            .onClick(() => {
              this.selectedTab = 'privacy';
            })

          Text('免责声明')
            .fontSize(12)
            .fontWeight(this.selectedTab === 'disclaimer' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.selectedTab === 'disclaimer'
              ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor(this.tabBg('disclaimer'))
            .onClick(() => {
              this.selectedTab = 'disclaimer';
            })
        }
        .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            if (this.selectedTab === 'summary') {
              Text(PRIVACY_POLICY_SUMMARY)
                .fontSize(13)
                .lineHeight(21)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .width('100%')

              Text('点击上方标签可查阅完整《隐私政策》与《免责声明》。日后如需重新查看，可前往「设置 → 关于软件」。')
                .fontSize(12)
                .lineHeight(19)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .width('100%')
            } else if (this.selectedTab === 'privacy') {
              Text(PRIVACY_POLICY_TEXT)
                .fontSize(13)
                .lineHeight(21)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .width('100%')
            } else {
              Text(DISCLAIMER_TEXT)
                .fontSize(13)
                .lineHeight(21)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: this.scrollMaxH() })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        Row({ space: 10 }) {
          MacFloat({ radius: 10 }) {
            Text('不同意并退出')
              .fontSize(13)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .padding({ left: 16, right: 16, top: 9, bottom: 9 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                WindowCloseController.quitApplication().catch(() => {});
              })
          }
          Blank()
          MacFloat({ radius: 10 }) {
            Text('同意并继续')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 20, right: 20, top: 9, bottom: 9 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.accent(this.themeId))
              .onClick(() => {
                PrivacyConsentStore.accept();
                this.onAccepted();
              })
          }
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 540 })
      .padding(22)
      .borderRadius(20)
      .clip(true)
      .backgroundColor(ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark)
        ? '#EB181C1A' : '#F5FFFFFF')
      .backgroundEffect(ThemeStore.buildGlassEffect(
        this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
        this.wallpaperUri, this.wallpaperLumaDark
      ))
      .linearGradient(ThemeStore.glassGradient(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark
      ))
      .border(ThemeStore.glassBorder(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark
      ))
      .shadow({ radius: 32, color: $r('app.color.gnx_shadow'), offsetY: 12 })
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const h: number = typeof newArea.height === 'number' ? newArea.height : 640;
      if (h > 0) {
        this.hostHeightVp = h;
      }
    })
  }
}

@Component
export struct AboutSoftwareSection {
  onOpenDoc: (kind: string) => void = (_kind: string) => {};
  onStatus: (msg: string) => void = (_msg: string) => {};
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @State private selectedPlatform: string = 'macos'; // 'macos' | 'windows'
  @State private macBundled: boolean = false;
  @State private winBundled: boolean = false;
  @State private exporting: boolean = false;
  @State private exportMsg: string = '';
  @State private exportIsError: boolean = false;
  @State private versionInfo: AppVersionInfo = {
    versionName: '1.0.0',
    versionCode: 1000000,
    bundleName: 'Gravity_Nexus.Natsuho.huawei'
  };

  aboutToAppear(): void {
    this.versionInfo = PrivacyConsentStore.getAppVersionInfo();
    this.refreshBundledState();
  }

  private hostContext(): common.UIAbilityContext | undefined {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_err) {
      return undefined;
    }
  }

  private refreshBundledState(): void {
    const ctx: common.UIAbilityContext | undefined = this.hostContext();
    SyncBundleExporter.hasBundledPackage(ctx, 'macos').then((ok: boolean) => {
      this.macBundled = ok;
    });
    SyncBundleExporter.hasBundledPackage(ctx, 'windows').then((ok: boolean) => {
      this.winBundled = ok;
    });
  }

  private currentPlatformBundled(): boolean {
    return this.selectedPlatform === 'windows' ? this.winBundled : this.macBundled;
  }

  private platformBorderColor(platform: string): ResourceColor {
    return this.selectedPlatform === platform
      ? ThemeStore.accent(this.themeId)
      : $r('app.color.gnx_separator');
  }

  private runExport(): void {
    if (this.exporting || this.selectedPlatform === 'windows') {
      return;
    }
    this.exporting = true;
    this.exportMsg = '正在准备选择目标文件夹…';
    this.exportIsError = false;
    SyncBundleExporter.exportAndExtract(this.hostContext(), this.selectedPlatform)
      .then((res: SyncExportResult) => {
        this.exporting = false;
        this.exportMsg = res.message;
        this.exportIsError = !res.ok && !res.cancelled;
        this.onStatus(res.message);
      })
      .catch((err: Error) => {
        this.exporting = false;
        this.exportMsg = '保存失败：' + err.message;
        this.exportIsError = true;
      });
  }

  private copyUrl(url: string, label: string): void {
    NoteBoardFileService.copyTextToClipboard(url)
      .then(() => {
        this.onStatus('已复制' + label);
      })
      .catch(() => {
        this.onStatus('复制失败');
      });
  }

  private openUrl(url: string): void {
    NoteBoardFileService.openWebUrl(this.hostContext(), url).catch(() => {
      this.onStatus('无法打开外部浏览器，已支持点击复制地址');
    });
  }

  @Builder
  linkRow(title: string, subtitle: string, actionLabel: string, onTap: () => void,
    secondaryLabel: string = '', onSecondary: () => void = () => {}) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Text(subtitle)
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (secondaryLabel !== '') {
        MacFloat({ radius: 8 }) {
          Text(secondaryLabel)
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              onSecondary();
            })
        }
      }
      MacFloat({ radius: 8 }) {
        Text(actionLabel)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.accent(this.themeId))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            onTap();
          })
      }
    }
    .width('100%')
  }

  build() {
    Column({ space: 16 }) {
      // 应用信息头卡片
      GlassCard() {
        Row({ space: 14 }) {
          Image($r('app.media.logo'))
            .width(48)
            .height(48)
            .objectFit(ImageFit.Contain)
          Column({ space: 4 }) {
            Text('Gravity Nexus（引枢）')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('版本 v' + this.versionInfo.versionName + '（Build ' + this.versionInfo.versionCode + '）')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            Text(this.versionInfo.bundleName)
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(16)
      }

      // 一键保存 Sync 端配套包
      GlassCard() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.folder_fill'))
              .fontSize(16)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('一键保存 Sync 端')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .layoutWeight(1)
            Text(this.selectedPlatform === 'windows'
              ? '待更新'
              : (this.currentPlatformBundled() ? '已内置' : '待内置'))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.selectedPlatform !== 'windows' && this.currentPlatformBundled()
                ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .borderRadius(99)
              .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          .width('100%')

          Text('选择对应平台后，将内置 Sync 端压缩包直接解压保存到你选择的文件夹（用于电脑端数据同步与转发）。')
            .fontSize(12)
            .lineHeight(18)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            MacFloat({ radius: 9 }) {
              Text('macOS 版')
                .fontSize(12)
                .fontWeight(this.selectedPlatform === 'macos' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.selectedPlatform === 'macos'
                  ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(this.selectedPlatform === 'macos'
                  ? ThemeStore.navBg(this.themeId) : Color.Transparent)
                .border({
                  width: 1,
                  color: this.platformBorderColor('macos')
                })
                .onClick(() => {
                  this.selectedPlatform = 'macos';
                  this.exportMsg = '';
                })
            }
            .margin({ right: 8, bottom: 6 })

            MacFloat({ radius: 9 }) {
              Text('Windows端GNX Sync (待更新)')
                .fontSize(12)
                .fontWeight(this.selectedPlatform === 'windows' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.selectedPlatform === 'windows'
                  ? ThemeStore.textSecondary(this.textLight) : ThemeStore.textTertiary(this.textLight))
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(this.selectedPlatform === 'windows'
                  ? ThemeStore.navBg(this.themeId) : Color.Transparent)
                .border({
                  width: 1,
                  color: this.platformBorderColor('windows')
                })
                .onClick(() => {
                  this.selectedPlatform = 'windows';
                  this.exportMsg = '';
                })
            }
            .margin({ right: 8, bottom: 6 })
          }
          .width('100%')

          Row() {
            Blank()
            MacFloat({ radius: 9 }) {
              Text(this.selectedPlatform === 'windows'
                ? '敬请期待'
                : (this.exporting ? '解压中…' : '选择文件夹并保存'))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.selectedPlatform === 'windows'
                  ? ThemeStore.textTertiary(this.textLight) : '#FFFFFF')
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(this.selectedPlatform === 'windows'
                  ? ThemeStore.navBg(this.themeId) : ThemeStore.accent(this.themeId))
                .opacity(this.exporting ? 0.5 : 1)
                .onClick(() => {
                  this.runExport();
                })
            }
          }
          .width('100%')

          if (this.selectedPlatform === 'windows') {
            Text('Windows 端 GNX Sync 正在规划中，目前请先使用 macOS 版。')
              .fontSize(11)
              .lineHeight(17)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
          } else if (!this.currentPlatformBundled()) {
            Text('提示：当前构建暂未打入 rawfile/' + SyncBundleExporter.rawfileNameOf('macos')
              + '，放入对应 zip 后重新打包即可直接解压导出；目前可前往 GitHub 仓库获取。')
              .fontSize(11)
              .lineHeight(17)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
          }

          if (this.exportMsg !== '') {
            Text(this.exportMsg)
              .fontSize(11)
              .fontColor(this.exportIsError ? $r('app.color.gnx_error') : ThemeStore.accent(this.themeId))
              .width('100%')
          }
        }
        .width('100%')
        .padding(16)
      }

      // 协议与仓库地址
      GlassCard() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.info_circle'))
              .fontSize(16)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('协议与开源地址')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .width('100%')

          this.linkRow(
            '隐私政策',
            '说明权限用途、本地优先原则与数据管理方式',
            '查看',
            () => {
              this.onOpenDoc('privacy');
            },
            '复制链接',
            () => {
              this.copyUrl(GNX_PRIVACY_DOC_URL, '隐私政策链接');
            }
          )

          Divider().color($r('app.color.gnx_separator'))

          this.linkRow(
            '免责声明',
            'AI 提案、自建服务器与数据备份责任说明',
            '查看',
            () => {
              this.onOpenDoc('disclaimer');
            }
          )

          Divider().color($r('app.color.gnx_separator'))

          this.linkRow(
            'GitHub 仓库',
            GNX_GITHUB_URL,
            '打开',
            () => {
              this.openUrl(GNX_GITHUB_URL);
            },
            '复制',
            () => {
              this.copyUrl(GNX_GITHUB_URL, 'GitHub 地址');
            }
          )
        }
        .width('100%')
        .padding(16)
      }
    }
    .width('100%')
  }
}
