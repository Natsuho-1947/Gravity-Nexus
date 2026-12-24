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
import { BreadcrumbSegment, breadcrumbsOf, formatFileSize } from '../model/FileWorkspace';
import { normalizeRelPath } from '../model/SyncFolderFs';
import {
  BOARD_NODE_SHAPE_CARD,
  BOARD_NODE_SHAPE_DIAMOND,
  BOARD_NODE_SHAPE_NOTE,
  BOARD_NODE_SHAPE_PILL,
  boardShapeLabel,
  isBoardImageName,
  MindBoardFileRef,
  MindBoardPack
} from '../model/NoteBoardModel';
import { Contact, ContactStore } from '../model/Contact';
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

class BoardPickerEntry {
  key: string = '';
  isFolder: boolean = false;
  name: string = '';
  relPath: string = '';
  parentDir: string = '';
  childCount: number = 0;
  meta: FileMeta | null = null;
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
  @State private currentDir: string = '';
  @State private overlayH: number = 640;

  private cardMaxH(): number {
    return Math.max(260, this.overlayH - 28);
  }

  private scrollMaxH(): number {
    return Math.max(110, this.cardMaxH() - 168);
  }

  private enterDir(relDir: string): void {
    this.currentDir = normalizeRelPath(relDir);
  }

  private goUpDir(): void {
    if (this.currentDir === '') {
      return;
    }
    const idx: number = this.currentDir.lastIndexOf('/');
    this.currentDir = idx >= 0 ? this.currentDir.substring(0, idx) : '';
  }

  private baseNameOf(relPath: string): string {
    const idx: number = relPath.lastIndexOf('/');
    return idx >= 0 ? relPath.substring(idx + 1) : relPath;
  }

  private parentDirOf(relPath: string): string {
    const idx: number = relPath.lastIndexOf('/');
    return idx >= 0 ? relPath.substring(0, idx) : '';
  }

  private pickerEntries(): BoardPickerEntry[] {
    const q: string = this.query.trim().toLowerCase();
    if (q !== '') {
      // 搜索时跨全部文件夹匹配，并在副标题显示所属目录
      const found: BoardPickerEntry[] = [];
      for (const f of this.files) {
        const norm: string = normalizeRelPath(f.name);
        if (norm === '' || norm.toLowerCase().indexOf(q) < 0) {
          continue;
        }
        const entry: BoardPickerEntry = new BoardPickerEntry();
        entry.key = 'f:' + f.id + ':' + String(f.rev);
        entry.isFolder = false;
        entry.name = this.baseNameOf(norm);
        entry.relPath = norm;
        entry.parentDir = this.parentDirOf(norm);
        entry.meta = f;
        found.push(entry);
      }
      found.sort((a: BoardPickerEntry, b: BoardPickerEntry) =>
        a.name.toLowerCase() < b.name.toLowerCase() ? -1 : (a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0));
      return found;
    }

    const normDir: string = normalizeRelPath(this.currentDir);
    const prefix: string = normDir === '' ? '' : (normDir + '/');
    const folderMap: Map<string, BoardPickerEntry> = new Map<string, BoardPickerEntry>();
    const fileList: BoardPickerEntry[] = [];

    for (const f of this.files) {
      const norm: string = normalizeRelPath(f.name);
      if (norm === '') {
        continue;
      }
      if (prefix !== '' && norm.indexOf(prefix) !== 0) {
        continue;
      }
      const tail: string = prefix === '' ? norm : norm.substring(prefix.length);
      if (tail === '') {
        continue;
      }
      const slash: number = tail.indexOf('/');
      if (slash >= 0) {
        const folderName: string = tail.substring(0, slash);
        const folderRel: string = prefix + folderName;
        let existing: BoardPickerEntry | undefined = folderMap.get(folderRel);
        if (existing === undefined) {
          existing = new BoardPickerEntry();
          existing.key = 'd:' + folderRel;
          existing.isFolder = true;
          existing.name = folderName;
          existing.relPath = folderRel;
          existing.childCount = 0;
          folderMap.set(folderRel, existing);
        }
        existing.childCount += 1;
      } else {
        const entry: BoardPickerEntry = new BoardPickerEntry();
        entry.key = 'f:' + f.id + ':' + String(f.rev);
        entry.isFolder = false;
        entry.name = tail;
        entry.relPath = norm;
        entry.parentDir = normDir;
        entry.meta = f;
        fileList.push(entry);
      }
    }

    const folders: BoardPickerEntry[] = [];
    folderMap.forEach((v: BoardPickerEntry) => {
      folders.push(v);
    });
    folders.sort((a: BoardPickerEntry, b: BoardPickerEntry) =>
      a.name.toLowerCase() < b.name.toLowerCase() ? -1 : (a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0));
    fileList.sort((a: BoardPickerEntry, b: BoardPickerEntry) =>
      a.name.toLowerCase() < b.name.toLowerCase() ? -1 : (a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0));

    const out: BoardPickerEntry[] = [];
    for (const d of folders) out.push(d);
    for (const f of fileList) out.push(f);
    return out;
  }

  private fileSubtitle(entry: BoardPickerEntry): string {
    const sizeText: string = entry.meta !== null ? formatFileSize(entry.meta.size) : '';
    if (this.query.trim() !== '' && entry.parentDir !== '') {
      return entry.parentDir + ' · ' + sizeText;
    }
    return sizeText;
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

        TextInput({ text: this.query, placeholder: '搜索全部文件…' })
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

        // 面包屑导航条（搜索时显示搜索提示）
        if (this.query.trim() === '') {
          Row({ space: 4 }) {
            if (this.currentDir !== '') {
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_left'))
                  .fontSize(11)
                  .fontColor([ThemeStore.textSecondary(this.textLight)])
              }
              .width(22)
              .height(22)
              .justifyContent(FlexAlign.Center)
              .borderRadius(6)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.goUpDir();
              })
            }

            Scroll() {
              Row({ space: 2 }) {
                ForEach(breadcrumbsOf(this.currentDir), (seg: BreadcrumbSegment, sIdx: number) => {
                  if (sIdx > 0) {
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(9)
                      .fontColor([ThemeStore.textTertiary(this.textLight)])
                  }
                  Text(seg.relPath === '' ? '全部文件' : seg.label)
                    .fontSize(11)
                    .fontWeight(seg.relPath === this.currentDir ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(seg.relPath === this.currentDir
                      ? ThemeStore.accent(this.themeId)
                      : ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 5, right: 5, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .onClick(() => {
                      this.enterDir(seg.relPath);
                    })
                }, (seg: BreadcrumbSegment) => seg.relPath + '_' + String(seg.relPath === this.currentDir))
              }
              .alignItems(VerticalAlign.Center)
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .layoutWeight(1)
          }
          .width('100%')
        } else {
          Text('跨目录搜索结果（共 ' + String(this.pickerEntries().length) + ' 项）')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
        }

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
        } else if (this.pickerEntries().length === 0) {
          Text(this.files.length === 0
            ? '文件库暂时为空，可先在「文件」或笔记上传文件'
            : (this.query.trim() !== '' ? '没有匹配的文件' : '此文件夹为空'))
            .fontSize(12)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 24, bottom: 24 })
        } else {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(this.pickerEntries(), (entry: BoardPickerEntry) => {
                if (entry.isFolder) {
                  Row({ space: 8 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      SymbolGlyph($r('sys.symbol.folder_fill'))
                        .fontSize(20)
                        .fontColor([ThemeStore.accent(this.themeId)])
                    }
                    .width(34)
                    .height(34)
                    .borderRadius(8)
                    .backgroundColor($r('app.color.gnx_surface'))

                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(ThemeStore.textPrimary(this.textLight))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Text(String(entry.childCount) + ' 项')
                        .fontSize(10)
                        .fontColor(ThemeStore.textTertiary(this.textLight))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(12)
                      .fontColor([ThemeStore.textTertiary(this.textLight)])
                      .margin({ right: 2 })
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.enterDir(entry.relPath);
                  })
                } else if (entry.meta !== null) {
                  Row({ space: 8 }) {
                    Stack({ alignContent: Alignment.Center }) {
                      FileThumbnailView({
                        fileId: entry.meta.id,
                        fileName: entry.meta.name,
                        mimeType: entry.meta.mimeType,
                        fileSize: entry.meta.size,
                        thumbW: 34,
                        thumbH: 34,
                        cornerRadius: 7,
                        fallbackIcon: NoteBoardFileService.isBoardPackFile(entry.meta.name)
                          ? $r('sys.symbol.square_grid_2x2')
                          : (NoteBoardFileService.isImageFile(entry.meta.name, entry.meta.mimeType)
                            ? $r('sys.symbol.picture')
                            : $r('sys.symbol.doc_plaintext')),
                        fallbackColor: ThemeStore.accent(this.themeId),
                        fallbackSize: 18
                      })
                    }
                    .width(34)
                    .height(34)
                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(ThemeStore.textPrimary(this.textLight))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Text(this.fileSubtitle(entry))
                        .fontSize(10)
                        .fontColor(ThemeStore.textTertiary(this.textLight))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (NoteBoardFileService.isBoardPackFile(entry.meta.name)) {
                      Text('导入画板')
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(ThemeStore.onAccent(this.themeId))
                        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                        .borderRadius(8)
                        .backgroundColor(ThemeStore.accent(this.themeId))
                        .onClick(() => {
                          if (entry.meta !== null) {
                            this.onImportPack(entry.meta);
                          }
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
                          if (entry.meta !== null) {
                            this.onPickFile(entry.meta);
                          }
                        })
                    }
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                }
              }, (entry: BoardPickerEntry) => entry.key + '_' + String(entry.childCount))
            }
            .width('100%')
            .padding({ right: 2 })
          }
          .width('100%')
          .constraintSize({ maxHeight: this.scrollMaxH() })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('92%')
      .constraintSize({ maxWidth: 440, maxHeight: this.cardMaxH() })
      .clip(true)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, now: Area) => {
      const h: number = Number(now.height);
      if (h > 0 && Math.abs(h - this.overlayH) > 2) {
        this.overlayH = h;
      }
    })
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
  @Prop initialTitle: string = '思维画板分享';
  @Prop hasSelection: boolean = false;
  @Prop selectedCount: number = 0;
  @Prop totalNodeCount: number = 0;
  @Prop packEdgeCount: number = 0;
  @Prop packFileRefCount: number = 0;
  @Prop packFileRefs: MindBoardFileRef[] = [];
  @Prop busy: boolean = false;
  @Prop statusMsg: string = '';
  onScopeChange: (useSelection: boolean) => void = (_u: boolean) => {
  };
  onSendToContacts: (
    title: string,
    contactIds: string[],
    password: string,
    ttlHours: number
  ) => void = (_t: string, _c: string[], _p: string, _h: number) => {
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

  @State private tab: string = 'send'; // 'send' | 'library'
  @State private packTitle: string = '思维画板分享';
  @State private useSelection: boolean = true;
  @State private contacts: Contact[] = [];
  @State private selectedContactIds: string[] = [];
  @State private enablePassword: boolean = false;
  @State private passwordDraft: string = '';
  @State private ttlHours: number = 24;
  @State private importDraft: string = '';
  @State private overlayH: number = 640;

  private readonly ttlOptions: number[] = [0, 1, 6, 24, 72, 168];

  private cardMaxH(): number {
    return Math.max(240, this.overlayH - 24);
  }

  private scrollMaxH(): number {
    const statusReserve: number = this.statusMsg !== '' ? 32 : 0;
    return Math.max(88, this.cardMaxH() - 172 - statusReserve);
  }

  aboutToAppear(): void {
    this.useSelection = this.hasSelection;
    this.packTitle = this.initialTitle.trim() !== '' ? this.initialTitle.trim() : '思维画板分享';
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
  }

  private ttlLabel(h: number): string {
    if (h <= 0) return '不限';
    if (h === 168) return '7d';
    return String(h) + 'h';
  }

  private isContactSelected(id: string): boolean {
    return this.selectedContactIds.indexOf(id) >= 0;
  }

  private toggleContact(id: string): void {
    const idx: number = this.selectedContactIds.indexOf(id);
    if (idx >= 0) {
      const next: string[] = [];
      for (const item of this.selectedContactIds) {
        if (item !== id) next.push(item);
      }
      this.selectedContactIds = next;
    } else {
      this.selectedContactIds = this.selectedContactIds.concat([id]);
    }
  }

  private canSend(): boolean {
    if (this.busy || this.selectedContactIds.length === 0) {
      return false;
    }
    if (this.enablePassword && this.passwordDraft.trim() === '') {
      return false;
    }
    return true;
  }

  private fileChipLabel(ref: MindBoardFileRef): string {
    if (isBoardImageName(ref.name, ref.mime)) return '图片 · ' + ref.name;
    const lowerMime: string = ref.mime.toLowerCase();
    if (lowerMime.startsWith('audio/')) return '音频 · ' + ref.name;
    return '文件 · ' + ref.name;
  }

  @Builder
  ttlChip(hours: number) {
    Text(this.ttlLabel(hours))
      .fontSize(11)
      .fontWeight(this.ttlHours === hours ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.ttlHours === hours
        ? ThemeStore.onAccent(this.themeId)
        : ThemeStore.textSecondary(this.textLight))
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .margin({ right: 6, bottom: 4 })
      .borderRadius(8)
      .backgroundColor(this.ttlHours === hours
        ? ThemeStore.accent(this.themeId)
        : ThemeStore.navBg(this.themeId))
      .onClick(() => {
        this.ttlHours = hours;
      })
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
          SymbolGlyph($r('sys.symbol.paperplane'))
            .fontSize(15)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('打包发送给联系人')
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
          Text('发给联系人')
            .fontSize(12)
            .fontWeight(this.tab === 'send' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'send'
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.tab === 'send'
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.tab = 'send';
            })

          Text('文件库备份 / 导入')
            .fontSize(12)
            .fontWeight(this.tab === 'library' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'library'
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.tab === 'library'
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.tab = 'library';
            })
        }
        .width('100%')

        if (this.tab === 'send') {
          Scroll() {
            Column({ space: 10 }) {
            TextInput({ text: this.packTitle, placeholder: '分享名称（将显示在联系人消息卡片上）' })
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

            Column({ space: 4 }) {
              Text('随包打包 ' + String(this.useSelection && this.hasSelection ? this.selectedCount : this.totalNodeCount)
                + ' 个节点 · ' + String(this.packEdgeCount) + ' 条连线 · '
                + String(this.packFileRefCount) + ' 个随包文件/图片/音频快照')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .width('100%')

              if (this.packFileRefs.length > 0) {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
                  ForEach(this.packFileRefs.slice(0, 6), (ref: MindBoardFileRef) => {
                    Text(this.fileChipLabel(ref))
                      .fontSize(10)
                      .fontColor(ThemeStore.textSecondary(this.textLight))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: 165 })
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .margin({ right: 6, bottom: 4 })
                      .borderRadius(6)
                      .backgroundColor(ThemeStore.navBg(this.themeId))
                  }, (ref: MindBoardFileRef) => ref.fileId + '-' + ref.name)
                  if (this.packFileRefs.length > 6) {
                    Text('+' + String(this.packFileRefs.length - 6))
                      .fontSize(10)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                      .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                      .margin({ bottom: 4 })
                  }
                }
                .width('100%')
              }
            }
            .width('100%')

            // 联系人多选
            Column({ space: 6 }) {
              Text('选择联系人')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .width('100%')

              if (this.contacts.length === 0) {
                Text('暂无联系人，请先在「联系人」页添加')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                  .width('100%')
              } else {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
                  ForEach(this.contacts, (c: Contact) => {
                    Row({ space: 6 }) {
                      Stack() {
                        Circle({ width: 20, height: 20 })
                          .fill(this.isContactSelected(c.id)
                            ? ThemeStore.accent(this.themeId)
                            : $r('app.color.gnx_surface'))
                        Text(c.name.substring(0, 1))
                          .fontSize(10)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.isContactSelected(c.id)
                            ? ThemeStore.onAccent(this.themeId)
                            : ThemeStore.textSecondary(this.textLight))
                      }
                      .width(20)
                      .height(20)
                      Text(c.name)
                        .fontSize(12)
                        .fontColor(this.isContactSelected(c.id)
                          ? ThemeStore.accent(this.themeId)
                          : ThemeStore.textPrimary(this.textLight))
                    }
                    .padding({ left: 6, right: 10, top: 4, bottom: 4 })
                    .margin({ right: 6, bottom: 6 })
                    .borderRadius(14)
                    .backgroundColor(ThemeStore.navBg(this.themeId))
                    .border({
                      width: this.isContactSelected(c.id) ? 1.2 : 0.6,
                      color: this.isContactSelected(c.id)
                        ? ThemeStore.accent(this.themeId)
                        : $r('app.color.gnx_glass_border')
                    })
                    .onClick(() => {
                      this.toggleContact(c.id);
                    })
                  }, (c: Contact) => c.id + '-' + String(this.isContactSelected(c.id)))
                }
                .width('100%')
              }
            }
            .width('100%')

            // 访问密码（可选）
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.lock_fill'))
                  .fontSize(13)
                  .fontColor([this.enablePassword ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight)])
                Text('访问密码保护')
                  .fontSize(12)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.enablePassword })
                  .selectedColor(ThemeStore.accent(this.themeId))
                  .onChange((on: boolean) => {
                    this.enablePassword = on;
                    if (!on) {
                      this.passwordDraft = '';
                    }
                  })
              }
              .width('100%')

              if (this.enablePassword) {
                TextInput({ text: this.passwordDraft, placeholder: '设置打开密码' })
                  .type(InputType.Password)
                  .height(34)
                  .fontSize(12)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .placeholderColor(ThemeStore.textTertiary(this.textLight))
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .borderRadius(9)
                  .padding({ left: 10, right: 10 })
                  .maxLength(64)
                  .onChange((v: string) => {
                    this.passwordDraft = v;
                  })
              }
            }
            .width('100%')

            // 有效期（到期自动销毁）
            Column({ space: 6 }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.clock'))
                  .fontSize(12)
                  .fontColor([ThemeStore.textSecondary(this.textLight)])
                Text('有效期（到期自动销毁）')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
              }
              .width('100%')

              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
                ForEach(this.ttlOptions, (h: number) => {
                  this.ttlChip(h)
                }, (h: number) => String(h) + '-' + String(this.ttlHours === h))
              }
              .width('100%')
            }
            .width('100%')
            }
            .width('100%')
            .padding({ right: 4, bottom: 4 })
          }
          .width('100%')
          .constraintSize({ maxHeight: this.scrollMaxH() })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)

          Row({ space: 8 }) {
            Blank()
            Text('取消')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .onClick(() => {
                this.onClose();
              })

            MacFloat({ radius: 9, showShadow: false }) {
              Text(this.busy ? '打包发送中…' : '发送给联系人')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.canSend()
                  ? ThemeStore.onAccent(this.themeId)
                  : ThemeStore.textTertiary(this.textLight))
                .padding({ left: 16, right: 16, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor(this.canSend()
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  if (this.canSend()) {
                    this.onSendToContacts(
                      this.packTitle,
                      this.selectedContactIds.slice(),
                      this.enablePassword ? this.passwordDraft : '',
                      this.ttlHours
                    );
                  }
                })
            }
          }
          .width('100%')
        } else {
          Scroll() {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text('可将当前画板备份为 .gnxboard.json 存入文件库，或粘贴外部包导入还原。')
                  .fontSize(11)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
                  .layoutWeight(1)
                MacFloat({ radius: 9, showShadow: false }) {
                  Text(this.busy ? '上传中…' : '存入文件库')
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(ThemeStore.onAccent(this.themeId))
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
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

              TextArea({
                text: this.importDraft,
                placeholder: '粘贴 .gnxboard.json 内容导入到当前画板…'
              })
                .width('100%')
                .height(104)
                .fontSize(11)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .placeholderColor(ThemeStore.textTertiary(this.textLight))
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .borderRadius(10)
                .padding(8)
                .onChange((val: string) => {
                  this.importDraft = val;
                })
            }
            .width('100%')
            .padding({ right: 2, bottom: 2 })
          }
          .width('100%')
          .constraintSize({ maxHeight: this.scrollMaxH() })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)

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

        if (this.statusMsg !== '') {
          Text(this.statusMsg)
            .fontSize(11)
            .fontColor(ThemeStore.accent(this.themeId))
            .width('100%')
        }
      }
      .width('92%')
      .constraintSize({ maxWidth: 420, maxHeight: this.cardMaxH() })
      .clip(true)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, now: Area) => {
      const h: number = Number(now.height);
      if (h > 0 && Math.abs(h - this.overlayH) > 2) {
        this.overlayH = h;
      }
    })
  }
}
