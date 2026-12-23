/**
 * 无限思维画板浮层卡片组件集合（统一采用 sibling scrim 玻璃卡片，零系统弹窗崩溃风险）：
 * 1. BoardTextEditorOverlay：编辑节点文字/形状或连线标注
 * 2. BoardFilePickerOverlay：从 GNX 文件库选文件贴到画板（或直接导入 .gnxboard.json）
 * 3. BoardFilePreviewOverlay：画板内文本文件只读预览 + 一键截取节选卡片 + 系统打开
 * 4. BoardPackOverlay：框选/整张画板一键打包发送（复制 / 上传文件库）与粘贴导入还原
 */
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import { FileMeta } from '../net/StorageClient';
import { formatFileSize } from '../model/FileWorkspace';
import {
  BOARD_NODE_SHAPE_CARD,
  BOARD_NODE_SHAPE_DIAMOND,
  BOARD_NODE_SHAPE_NOTE,
  BOARD_NODE_SHAPE_PILL,
  boardShapeLabel,
  MindBoardFileRef,
  MindBoardPack
} from '../model/NoteBoardModel';
import { NoteBoardFileService } from '../model/NoteBoardFileService';
import { FileThumbnailView } from './FileThumbnailView';
import { MacFloat } from './MacFloat';

@Component
export struct BoardTextEditorOverlay {
  @Prop mode: string = 'node'; // 'node' | 'edge'
  @Prop @Watch('syncDraft') initialText: string = '';
  @Prop @Watch('syncDraft') initialShape: string = BOARD_NODE_SHAPE_CARD;
  @Prop showShapePicker: boolean = true;
  @Prop @Watch('syncDraft') sessionKey: number = 0;
  onConfirm: (text: string, shape: string) => void = (_t: string, _s: string) => {
  };
  onCancel: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private draftText: string = '';
  @State private draftShape: string = BOARD_NODE_SHAPE_CARD;

  aboutToAppear(): void {
    this.syncDraft();
  }

  private syncDraft(): void {
    this.draftText = this.initialText;
    this.draftShape = this.initialShape;
  }

  @Builder
  shapeChip(shapeKey: string) {
    Text(boardShapeLabel(shapeKey))
      .fontSize(11)
      .fontWeight(this.draftShape === shapeKey ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.draftShape === shapeKey
        ? ThemeStore.onAccent(this.themeId)
        : ThemeStore.textSecondary(this.textLight))
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .borderRadius(8)
      .backgroundColor(this.draftShape === shapeKey
        ? ThemeStore.accent(this.themeId)
        : ThemeStore.navBg(this.themeId))
      .onClick(() => {
        this.draftShape = shapeKey;
      })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text(this.mode === 'edge' ? '编辑连线标注' : '编辑节点内容')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onCancel();
            })
        }
        .width('100%')

        if (this.mode === 'node' && this.showShapePicker) {
          Row({ space: 6 }) {
            this.shapeChip(BOARD_NODE_SHAPE_CARD)
            this.shapeChip(BOARD_NODE_SHAPE_PILL)
            this.shapeChip(BOARD_NODE_SHAPE_NOTE)
            this.shapeChip(BOARD_NODE_SHAPE_DIAMOND)
          }
          .width('100%')
        }

        if (this.mode === 'edge') {
          TextInput({
            text: this.draftText,
            placeholder: '输入简短关系标签（留空清除）'
          })
            .height(38)
            .fontSize(13)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(10)
            .padding({ left: 12, right: 12 })
            .maxLength(40)
            .onChange((val: string) => {
              this.draftText = val;
            })
            .onSubmit(() => {
              this.onConfirm(this.draftText, this.draftShape);
            })
        } else {
          TextArea({
            text: this.draftText,
            placeholder: '输入主题或思路（支持换行）'
          })
            .width('100%')
            .height(110)
            .fontSize(13)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(10)
            .padding(10)
            .maxLength(800)
            .onChange((val: string) => {
              this.draftText = val;
            })
        }

        Row({ space: 8 }) {
          Blank()
          Text('取消')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.onCancel();
            })
          MacFloat({ radius: 9, showShadow: false }) {
            Text('完成')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
              .padding({ left: 16, right: 16, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor(ThemeStore.accent(this.themeId))
              .onClick(() => {
                this.onConfirm(this.draftText, this.draftShape);
              })
          }
        }
        .width('100%')
      }
      .width(340)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct BoardFilePickerOverlay {
  @Prop files: FileMeta[] = [];
  @Prop loading: boolean = false;
  @Prop errorMsg: string = '';
  onRefresh: () => void = () => {
  };
  onPickFile: (meta: FileMeta) => void = (_m: FileMeta) => {
  };
  onImportPack: (meta: FileMeta) => void = (_m: FileMeta) => {
  };
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private query: string = '';

  private filteredFiles(): FileMeta[] {
    const q: string = this.query.trim().toLowerCase();
    if (q === '') {
      return this.files;
    }
    const out: FileMeta[] = [];
    for (const f of this.files) {
      if (f.name.toLowerCase().indexOf(q) >= 0) {
        out.push(f);
      }
    }
    return out;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onClose();
        })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.folder_fill'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('从文件库贴入画板')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.arrow_2_circlepath'))
            .fontSize(14)
            .fontColor([ThemeStore.textSecondary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onRefresh();
            })
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')

        TextInput({ text: this.query, placeholder: '搜索文件名…' })
          .height(34)
          .fontSize(12)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(9)
          .padding({ left: 10, right: 10 })
          .onChange((val: string) => {
            this.query = val;
          })

        if (this.loading) {
          Text('正在加载文件库…')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 24, bottom: 24 })
        } else if (this.errorMsg !== '') {
          Text(this.errorMsg)
            .fontSize(12)
            .fontColor($r('app.color.gnx_error'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 20, bottom: 20 })
        } else if (this.filteredFiles().length === 0) {
          Text(this.files.length === 0 ? '文件库暂时为空，可先在「文件」或笔记上传文件' : '没有匹配的文件')
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 24, bottom: 24 })
        } else {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(this.filteredFiles(), (item: FileMeta) => {
                Row({ space: 8 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    FileThumbnailView({
                      fileId: item.id,
                      fileName: item.name,
                      mimeType: item.mimeType,
                      fileSize: item.size,
                      thumbW: 34,
                      thumbH: 34,
                      cornerRadius: 7,
                      fallbackIcon: NoteBoardFileService.isBoardPackFile(item.name)
                        ? $r('sys.symbol.square_grid_2x2')
                        : (NoteBoardFileService.isImageFile(item.name, item.mimeType)
                          ? $r('sys.symbol.picture')
                          : $r('sys.symbol.doc_plaintext')),
                      fallbackColor: ThemeStore.accent(this.themeId),
                      fallbackSize: 18
                    })
                  }
                  .width(34)
                  .height(34)
                  Column({ space: 2 }) {
                    Text(item.name)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ThemeStore.textPrimary(this.textLight))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(formatFileSize(item.size))
                      .fontSize(10)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (NoteBoardFileService.isBoardPackFile(item.name)) {
                    Text('导入画板')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ThemeStore.onAccent(this.themeId))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(8)
                      .backgroundColor(ThemeStore.accent(this.themeId))
                      .onClick(() => {
                        this.onImportPack(item);
                      })
                  } else {
                    Text('贴入')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ThemeStore.accent(this.themeId))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(8)
                      .backgroundColor(ThemeStore.navBg(this.themeId))
                      .onClick(() => {
                        this.onPickFile(item);
                      })
                  }
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(10)
                .backgroundColor(ThemeStore.navBg(this.themeId))
              }, (item: FileMeta) => item.id + '_' + String(item.rev))
            }
            .width('100%')
          }
          .constraintSize({ maxHeight: 280 })
          .scrollBar(BarState.Auto)
        }
      }
      .width(400)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct BoardFilePreviewOverlay {
  @Prop fileRef: MindBoardFileRef = { fileId: '', name: '', mime: '', size: 0 };
  @Prop previewText: string = '';
  @Prop loading: boolean = false;
  @Prop errorMsg: string = '';
  @Prop localPath: string = '';
  onOpenExternal: () => void = () => {
  };
  onCreateExcerpt: (excerptText: string) => void = (_t: string) => {
  };
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private excerptDraft: string = '';

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.36)')
        .onClick(() => {
          this.onClose();
        })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.doc_plaintext'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          Column({ space: 1 }) {
            Text(this.fileRef.name)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text('画板内预览 · 可截取片段生成节选卡片')
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.localPath !== '') {
            Text('系统打开')
              .fontSize(11)
              .fontColor(ThemeStore.accent(this.themeId))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.onOpenExternal();
              })
          }

          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')

        if (this.loading) {
          Text('正在校验并读取文件内容…')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 32, bottom: 32 })
        } else if (this.errorMsg !== '') {
          Text(this.errorMsg)
            .fontSize(12)
            .fontColor($r('app.color.gnx_error'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 24, bottom: 24 })
        } else if (NoteBoardFileService.isImageFile(this.fileRef.name, this.fileRef.mime) && this.localPath !== '') {
          Stack({ alignContent: Alignment.Center }) {
            Image('file://' + this.localPath)
              .width('100%')
              .height(220)
              .objectFit(ImageFit.Contain)
              .borderRadius(10)
          }
          .width('100%')
          .padding(6)
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
        } else {
          Scroll() {
            Text(this.previewText === '' ? '（文件内容为空）' : this.previewText)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
          }
          .width('100%')
          .height(210)
          .padding(10)
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .scrollBar(BarState.Auto)
        }

        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text('节选到画板')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .layoutWeight(1)
            if (this.previewText.trim() !== '') {
              Text('填入前段')
                .fontSize(10)
                .fontColor(ThemeStore.accent(this.themeId))
                .onClick(() => {
                  this.excerptDraft = this.previewText.trim().slice(0, 220);
                })
            }
          }
          .width('100%')

          TextArea({
            text: this.excerptDraft,
            placeholder: '从上方复制粘贴要节选的句子，或手动输入摘要…'
          })
            .width('100%')
            .height(68)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(10)
            .padding(8)
            .maxLength(800)
            .onChange((val: string) => {
              this.excerptDraft = val;
            })

          Row({ space: 8 }) {
            Blank()
            MacFloat({ radius: 9, showShadow: false }) {
              Text('生成节选卡片')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.excerptDraft.trim() !== ''
                  ? ThemeStore.onAccent(this.themeId)
                  : ThemeStore.textTertiary(this.textLight))
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(this.excerptDraft.trim() !== ''
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  if (this.excerptDraft.trim() !== '') {
                    this.onCreateExcerpt(this.excerptDraft.trim());
                    this.excerptDraft = '';
                  }
                })
            }
          }
          .width('100%')
        }
        .width('100%')
      }
      .width(460)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct BoardPackOverlay {
  @Prop hasSelection: boolean = false;
  @Prop selectedCount: number = 0;
  @Prop totalNodeCount: number = 0;
  @Prop packEdgeCount: number = 0;
  @Prop packFileRefCount: number = 0;
  @Prop busy: boolean = false;
  @Prop statusMsg: string = '';
  onScopeChange: (useSelection: boolean) => void = (_u: boolean) => {
  };
  onCopyPack: (title: string) => void = (_t: string) => {
  };
  onUploadPack: (title: string) => void = (_t: string) => {
  };
  onImportJson: (rawJson: string) => void = (_j: string) => {
  };
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private tab: string = 'export'; // 'export' | 'import'
  @State private packTitle: string = '思维画板片段';
  @State private useSelection: boolean = true;
  @State private importDraft: string = '';

  aboutToAppear(): void {
    this.useSelection = this.hasSelection;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onClose();
        })

      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text('打包发送 / 导入')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')

        Row({ space: 6 }) {
          Text('打包发送')
            .fontSize(12)
            .fontWeight(this.tab === 'export' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'export'
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.tab === 'export'
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.tab = 'export';
            })

          Text('导入画板包')
            .fontSize(12)
            .fontWeight(this.tab === 'import' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'import'
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.tab === 'import'
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.tab = 'import';
            })
        }
        .width('100%')

        if (this.tab === 'export') {
          Column({ space: 8 }) {
            TextInput({ text: this.packTitle, placeholder: '分享包标题' })
              .height(36)
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .placeholderColor(ThemeStore.textTertiary(this.textLight))
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .borderRadius(9)
              .padding({ left: 10, right: 10 })
              .maxLength(80)
              .onChange((val: string) => {
                this.packTitle = val;
              })

            if (this.hasSelection) {
              Row({ space: 6 }) {
                Text('仅框选 (' + String(this.selectedCount) + ')')
                  .fontSize(11)
                  .fontColor(this.useSelection
                    ? ThemeStore.accent(this.themeId)
                    : ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .border({
                    width: this.useSelection ? 1 : 0,
                    color: ThemeStore.accent(this.themeId)
                  })
                  .onClick(() => {
                    this.useSelection = true;
                    this.onScopeChange(true);
                  })

                Text('整张画板 (' + String(this.totalNodeCount) + ')')
                  .fontSize(11)
                  .fontColor(!this.useSelection
                    ? ThemeStore.accent(this.themeId)
                    : ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .border({
                    width: !this.useSelection ? 1 : 0,
                    color: ThemeStore.accent(this.themeId)
                  })
                  .onClick(() => {
                    this.useSelection = false;
                    this.onScopeChange(false);
                  })
              }
              .width('100%')
            }

            Text('将打包 ' + String(this.useSelection && this.hasSelection ? this.selectedCount : this.totalNodeCount)
              + ' 个节点 · ' + String(this.packEdgeCount) + ' 条连线 · ' + String(this.packFileRefCount) + ' 个关联文件引用')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')

            Row({ space: 8 }) {
              Text('复制分享包')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .layoutWeight(1)
                .textAlign(TextAlign.Center)
                .onClick(() => {
                  if (!this.busy) {
                    this.onCopyPack(this.packTitle);
                  }
                })

              MacFloat({ radius: 9, showShadow: false }) {
                Text(this.busy ? '上传中…' : '存入文件库')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.onAccent(this.themeId))
                  .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                  .borderRadius(9)
                  .backgroundColor(ThemeStore.accent(this.themeId))
                  .onClick(() => {
                    if (!this.busy) {
                      this.onUploadPack(this.packTitle);
                    }
                  })
              }
            }
            .width('100%')
          }
          .width('100%')
        } else {
          Column({ space: 8 }) {
            TextArea({
              text: this.importDraft,
              placeholder: '粘贴联系人发来的 .gnxboard.json 分享包内容…'
            })
              .width('100%')
              .height(120)
              .fontSize(11)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .placeholderColor(ThemeStore.textTertiary(this.textLight))
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .borderRadius(10)
              .padding(8)
              .onChange((val: string) => {
                this.importDraft = val;
              })

            Row({ space: 8 }) {
              Blank()
              MacFloat({ radius: 9, showShadow: false }) {
                Text('还原到画板')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.importDraft.trim() !== ''
                    ? ThemeStore.onAccent(this.themeId)
                    : ThemeStore.textTertiary(this.textLight))
                  .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                  .borderRadius(9)
                  .backgroundColor(this.importDraft.trim() !== ''
                    ? ThemeStore.accent(this.themeId)
                    : ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    if (this.importDraft.trim() !== '') {
                      this.onImportJson(this.importDraft);
                    }
                  })
              }
            }
            .width('100%')
          }
          .width('100%')
        }

        if (this.statusMsg !== '') {
          Text(this.statusMsg)
            .fontSize(11)
            .fontColor(ThemeStore.accent(this.themeId))
            .width('100%')
        }
      }
      .width(380)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}
