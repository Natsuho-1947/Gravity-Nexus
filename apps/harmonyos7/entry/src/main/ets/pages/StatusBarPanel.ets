/**
 * 任务栏/状态栏剪贴板快捷面板（runWithMainProcess 模式，与主窗口共享 AppStorage 与实时同步状态）。
 */
import { common, Want } from '@kit.AbilityKit';
import { MacFloat } from '../components/MacFloat';
import { ClipboardSyncEngine, PersistedClipboardState } from '../model/ClipboardSync';
import { WindowCloseController } from '../model/WindowCloseController';
import { ClipboardEntry } from '../net/ClipboardClient';
import { KEY_CLIPBOARD_SSE_CONNECTED } from '../net/ClipboardSseClient';
import {
  DEFAULT_CLIPBOARD_STATE,
  DEFAULT_CLIPBOARD_SYNC_ENABLED,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  KEY_CLIPBOARD_STATE,
  KEY_CLIPBOARD_SYNC_ENABLED,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  ThemePalette,
  ThemeStore
} from '../model/ThemeStore';

@Entry
@Component
struct StatusBarPanel {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_CLIPBOARD_STATE) private clipStateJson: string = DEFAULT_CLIPBOARD_STATE;
  @StorageLink(KEY_CLIPBOARD_SYNC_ENABLED) private clipSyncRaw: string = DEFAULT_CLIPBOARD_SYNC_ENABLED;
  @StorageLink(KEY_CLIPBOARD_SSE_CONNECTED) private clipSseConnected: boolean = false;
  @State private busy: boolean = false;
  @State private hintMsg: string = '';

  aboutToAppear(): void {
    if (ThemeStore.clipboardSyncEnabled()) {
      ClipboardSyncEngine.trySilentPushLocal(true).catch(() => {
        // ignore
      });
    }
  }

  private palette(): ThemePalette {
    return ThemeStore.paletteById(this.themeId);
  }

  private parsedState(): PersistedClipboardState {
    if (this.clipStateJson === '') {
      return ClipboardSyncEngine.loadState();
    }
    return ClipboardSyncEngine.loadState();
  }

  private copyEntry(entry: ClipboardEntry): void {
    ClipboardSyncEngine.copyEntryToLocal(entry)
      .then((st: PersistedClipboardState) => {
        this.hintMsg = st.statusMsg;
      })
      .catch((err: Error) => {
        this.hintMsg = '复制失败：' + err.message;
      });
  }

  private pullNow(): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.hintMsg = '';
    ClipboardSyncEngine.pullRemote(true)
      .then((st: PersistedClipboardState) => {
        this.hintMsg = st.statusMsg;
      })
      .catch((err: Error) => {
        this.hintMsg = '拉取失败：' + err.message;
      })
      .finally(() => {
        this.busy = false;
      });
  }

  private pushViaPaste(): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.hintMsg = '';
    ClipboardSyncEngine.pushFromPasteButton()
      .then((st: PersistedClipboardState) => {
        this.hintMsg = st.statusMsg;
      })
      .catch((err: Error) => {
        this.hintMsg = '上传失败：' + err.message;
      })
      .finally(() => {
        this.busy = false;
      });
  }

  private openMainWindow(): void {
    const ctx: common.UIExtensionContext = this.getUIContext().getHostContext() as common.UIExtensionContext;
    WindowCloseController.restoreToForeground()
      .catch(() => {})
      .finally(() => {
        if (ctx && ctx.extensionAbilityInfo) {
          const want: Want = {
            bundleName: ctx.extensionAbilityInfo.bundleName,
            abilityName: 'EntryAbility'
          };
          ctx.startAbility(want, () => {
            // 打开或前置主窗口
          });
        }
      });
  }

  private quitApplication(): void {
    this.hintMsg = '正在退出 Gravity Nexus…';
    WindowCloseController.quitApplication().catch(() => {});
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.text_clipboard'))
          .fontSize(16)
          .fontColor([this.palette().accent])
        Text('跨端剪贴板')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .layoutWeight(1)
        Text(this.clipSyncRaw !== '1' ? '未开启' : (this.clipSseConnected ? '实时在线' : '重连中'))
          .fontSize(11)
          .fontColor(this.clipSyncRaw === '1' && this.clipSseConnected
            ? this.palette().accent : ThemeStore.textTertiary(this.textLight))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor(this.palette().navActiveBg)
      }
      .width('100%')

      if (this.parsedState().latest !== null) {
        Column({ space: 6 }) {
          Text((this.parsedState().latest as ClipboardEntry).text)
            .fontSize(13)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Row({ space: 8 }) {
            Text('来自 ' + (this.parsedState().latest as ClipboardEntry).sourceDevice
              + ' · ' + (this.parsedState().latest as ClipboardEntry).sourcePlatform)
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .layoutWeight(1)

            MacFloat({ radius: 7 }) {
              Text('复制')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.onAccent(this.themeId))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(7)
                .backgroundColor(this.palette().accent)
                .onClick(() => {
                  this.copyEntry(this.parsedState().latest as ClipboardEntry);
                })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .borderRadius(10)
        .backgroundColor(this.palette().navActiveBg)
      } else {
        Text('暂无跨端剪贴板记录')
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
          .padding({ top: 12, bottom: 12 })
          .textAlign(TextAlign.Center)
      }

      if (this.parsedState().history.length > 1) {
        Column({ space: 4 }) {
          ForEach(this.parsedState().history.slice(1, 3), (entry: ClipboardEntry) => {
            MacFloat({ lift: -1, radius: 8 }) {
              Row({ space: 8 }) {
                Text(entry.text)
                  .fontSize(11)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                MacFloat({ radius: 6 }) {
                  Text('复制')
                    .fontSize(10)
                    .fontColor(this.palette().accent)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .onClick(() => {
                      this.copyEntry(entry);
                    })
                }
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
            }
          }, (entry: ClipboardEntry) => entry.id + '-' + String(entry.rev))
        }
        .width('100%')
      }

      Row({ space: 8 }) {
        MacFloat({ radius: 14 }) {
          PasteButton({
            icon: PasteIconStyle.LINES,
            text: PasteDescription.PASTE,
            buttonType: ButtonType.Capsule
          })
            .fontSize(11)
            .fontColor(ThemeStore.onAccent(this.themeId))
            .backgroundColor(this.palette().accent)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.pushViaPaste();
              } else {
                this.hintMsg = '未授权读取，请重试';
              }
            })
        }

        MacFloat({ radius: 8 }) {
          Text(this.busy ? '拉取中…' : '手动拉取')
            .fontSize(11)
            .fontColor(this.palette().accent)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(8)
            .backgroundColor(this.palette().navActiveBg)
            .onClick(() => {
              this.pullNow();
            })
        }

        Blank()

        Row({ space: 6 }) {
          MacFloat({ radius: 8 }) {
            Text('打开 GNX')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.openMainWindow();
              })
          }

          MacFloat({ radius: 8 }) {
            Text('退出')
              .fontSize(11)
              .fontColor($r('app.color.gnx_error'))
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.quitApplication();
              })
          }
        }
      }
      .width('100%')

      if (this.hintMsg !== '') {
        Text(this.hintMsg)
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height('100%')
    .padding(14)
    .backgroundColor(this.palette().sidebarSolid)
  }
}
