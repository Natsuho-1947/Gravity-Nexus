/**
 * 笔记音频附件与实时录音区块组件（挂载于「文字备忘」编辑区正文下方）。
 *
 * 包含：
 * - 实时录音状态条（开始/暂停/继续/完成保存/取消）
 * - 音频附件卡片（内联播放/暂停、可拖动进度条、时长/大小、同步状态与重试上传、删除、预留「转文字」入口）
 */
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  ThemeStore
} from '../model/ThemeStore';
import {
  formatAudioDuration,
  formatAudioSize,
  NoteAudioAttachment
} from '../model/NoteRichText';
import { MacFloat } from './MacFloat';

@Component
export struct NoteAudioSection {
  @Prop attachments: NoteAudioAttachment[] = [];
  @Prop recordingState: string = 'idle'; // 'idle' | 'recording' | 'paused'
  @Prop recordingSec: number = 0;
  @Prop playingId: string = '';
  @Prop playingState: string = 'idle'; // 'idle' | 'loading' | 'playing' | 'paused'
  @Prop playCurrentMs: number = 0;
  @Prop playDurationMs: number = 0;
  @Prop importing: boolean = false;
  @Prop statusHint: string = '';

  onImportAudio: () => void = () => {
  };
  onStartRecord: () => void = () => {
  };
  onPauseRecord: () => void = () => {
  };
  onResumeRecord: () => void = () => {
  };
  onStopRecord: () => void = () => {
  };
  onCancelRecord: () => void = () => {
  };
  onTogglePlay: (att: NoteAudioAttachment) => void = (_a: NoteAudioAttachment) => {
  };
  onSeek: (attId: string, targetMs: number) => void = (_id: string, _ms: number) => {
  };
  onRetryUpload: (att: NoteAudioAttachment) => void = (_a: NoteAudioAttachment) => {
  };
  onRemoveAttachment: (attId: string) => void = (_id: string) => {
  };
  onTranscribePlaceholder: (att: NoteAudioAttachment) => void = (_a: NoteAudioAttachment) => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  private statusLabel(att: NoteAudioAttachment): string {
    if (att.status === 'uploading') return '上传中…';
    if (att.status === 'synced') return '已同步';
    if (att.status === 'error') return '上传失败 · 重试';
    return '仅本地';
  }

  private statusColor(att: NoteAudioAttachment): ResourceColor {
    if (att.status === 'synced') return $r('app.color.gnx_success');
    if (att.status === 'error') return $r('app.color.gnx_error');
    if (att.status === 'uploading') return ThemeStore.accent(this.themeId);
    return ThemeStore.textTertiary(this.textLight);
  }

  private displayDurationMs(att: NoteAudioAttachment): number {
    if (this.playingId === att.id && this.playDurationMs > 0) {
      return this.playDurationMs;
    }
    return Math.max(0, att.durationSec * 1000);
  }

  private displayCurrentMs(att: NoteAudioAttachment): number {
    if (this.playingId === att.id) {
      return Math.max(0, this.playCurrentMs);
    }
    return 0;
  }

  private isPlayingThis(attId: string): boolean {
    return this.playingId === attId && this.playingState === 'playing';
  }

  private isLoadingThis(attId: string): boolean {
    return this.playingId === attId && this.playingState === 'loading';
  }

  @Builder
  recordingBar() {
    Row({ space: 10 }) {
      Circle({ width: 10, height: 10 })
        .fill(this.recordingState === 'recording' ? $r('app.color.gnx_error') : '#FF9F0A')

      Text(this.recordingState === 'recording' ? '正在录音' : '已暂停')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeStore.textPrimary(this.textLight))

      Text(formatAudioDuration(this.recordingSec))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.recordingState === 'recording'
          ? $r('app.color.gnx_error')
          : ThemeStore.textSecondary(this.textLight))

      Blank()

      MacFloat({ radius: 8 }) {
        Text(this.recordingState === 'recording' ? '暂停' : '继续')
          .fontSize(11)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            if (this.recordingState === 'recording') {
              this.onPauseRecord();
            } else {
              this.onResumeRecord();
            }
          })
      }

      MacFloat({ radius: 8 }) {
        Text('取消')
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.onCancelRecord();
          })
      }

      MacFloat({ radius: 8 }) {
        Row({ space: 4 }) {
          Row()
            .width(8)
            .height(8)
            .borderRadius(1.5)
            .backgroundColor('#FFFFFF')
          Text('停止保存')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
        }
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(8)
        .backgroundColor($r('app.color.gnx_error'))
        .onClick(() => {
          this.onStopRecord();
        })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor(this.recordingState === 'recording' ? 'rgba(217, 48, 37, 0.10)' : ThemeStore.navBg(this.themeId))
    .border({
      width: 0.8,
      color: this.recordingState === 'recording' ? 'rgba(217, 48, 37, 0.35)' : $r('app.color.gnx_glass_border')
    })
  }

  @Builder
  attachmentCard(att: NoteAudioAttachment) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        // 播放/暂停圆形按钮
        MacFloat({ radius: 17, showShadow: false }) {
          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 34, height: 34 })
              .fill(ThemeStore.accent(this.themeId))
            if (this.isLoadingThis(att.id)) {
              Text('…')
                .fontSize(12)
                .fontColor(ThemeStore.onAccent(this.themeId))
            } else if (this.isPlayingThis(att.id)) {
              Row({ space: 3 }) {
                Row()
                  .width(3.5)
                  .height(11)
                  .borderRadius(1)
                  .backgroundColor(ThemeStore.onAccent(this.themeId))
                Row()
                  .width(3.5)
                  .height(11)
                  .borderRadius(1)
                  .backgroundColor(ThemeStore.onAccent(this.themeId))
              }
            } else {
              SymbolGlyph($r('sys.symbol.play_circle_fill'))
                .fontSize(20)
                .fontColor([ThemeStore.onAccent(this.themeId)])
            }
          }
          .width(34)
          .height(34)
          .borderRadius(17)
          .backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.None)
          .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
          .onClick(() => {
            this.onTogglePlay(att);
          })
        }

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(att.name)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            Text(this.statusLabel(att))
              .fontSize(10)
              .fontColor(this.statusColor(att))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                if (att.status === 'error' || att.status === 'local') {
                  this.onRetryUpload(att);
                }
              })
          }
          .width('100%')

          Row({ space: 8 }) {
            Text(formatAudioSize(att.size))
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Text('·')
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Text(formatAudioDuration(this.displayDurationMs(att) / 1000))
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Blank()
            MacFloat({ radius: 7, showShadow: false }) {
              Text('转文字')
                .fontSize(10)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(7)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.onTranscribePlaceholder(att);
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // 删除按钮
        MacFloat({ radius: 13, showShadow: false }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.None)
          .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
          .onClick(() => {
            this.onRemoveAttachment(att.id);
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 进度条（播放中或有已知时长时展示）
      if (this.playingId === att.id || att.durationSec > 0) {
        Row({ space: 8 }) {
          Text(formatAudioDuration(this.displayCurrentMs(att) / 1000))
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width(34)

          Slider({
            value: this.displayDurationMs(att) > 0
              ? Math.min(this.displayDurationMs(att), this.displayCurrentMs(att))
              : 0,
            min: 0,
            max: Math.max(1000, this.displayDurationMs(att)),
            step: 500
          })
            .selectedColor(ThemeStore.accent(this.themeId))
            .layoutWeight(1)
            .onChange((val: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.onSeek(att.id, val);
              }
            })

          Text(formatAudioDuration(this.displayDurationMs(att) / 1000))
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width(34)
            .textAlign(TextAlign.End)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      if (att.transcript !== undefined && att.transcript.trim() !== '') {
        Text(att.transcript)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .width('100%')
          .padding(8)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(ThemeStore.navBg(this.themeId))
    .border({ width: 0.6, color: $r('app.color.gnx_glass_border') })
  }

  build() {
    Column({ space: 10 }) {
      Divider()
        .color($r('app.color.gnx_separator'))
        .width('100%')

      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.music_fill'))
          .fontSize(13)
          .fontColor([ThemeStore.accent(this.themeId)])
        Text('音频附件 ' + String(this.attachments.length))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textSecondary(this.textLight))

        Blank()

        if (this.recordingState === 'idle') {
          MacFloat({ radius: 8 }) {
            Row({ space: 4 }) {
              Circle({ width: 7, height: 7 })
                .fill($r('app.color.gnx_error'))
              Text('开始录音')
                .fontSize(11)
                .fontColor(ThemeStore.textPrimary(this.textLight))
            }
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.onStartRecord();
            })
          }
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(11)
              .fontColor([ThemeStore.textPrimary(this.textLight)])
            Text(this.importing ? '导入中…' : '导入音频')
              .fontSize(11)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .opacity(this.importing ? 0.5 : 1.0)
          .onClick(() => {
            if (!this.importing) {
              this.onImportAudio();
            }
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.statusHint !== '') {
        Text(this.statusHint)
          .fontSize(11)
          .fontColor(ThemeStore.accent(this.themeId))
          .width('100%')
      }

      if (this.recordingState !== 'idle') {
        this.recordingBar()
      }

      ForEach(this.attachments, (att: NoteAudioAttachment) => {
        this.attachmentCard(att)
      }, (att: NoteAudioAttachment) =>
        att.id + '_' + (att.status !== undefined ? att.status : 'local') + '_' + String(att.durationSec) + '_' +
        (this.playingId === att.id ? (this.playingState + '_' + String(Math.floor(this.playCurrentMs / 250)) + '_' + String(this.playDurationMs)) : 'idle')
      )
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 14 })
  }
}
