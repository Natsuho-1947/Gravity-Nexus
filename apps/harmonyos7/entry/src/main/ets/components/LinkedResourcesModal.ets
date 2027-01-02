/**
 * PR 2：液态玻璃关联资料悬浮窗 + 层级文件/笔记选择器。
 * Liquid Glass modal displaying linked Notes/Boards & Files with direct jump/open,
 * unlink, and a collapsible folder-hierarchy picker for adding new links.
 */
import { common } from '@kit.AbilityKit';
import { MacFloat } from './MacFloat';
import { contrastInkHex, tintRgba } from './LinkedResourceSpine';
import { LocalNoteItem, NoteSyncEngine, PersistedNotesState } from '../model/NoteStore';
import { FileBaselineStore, FolderSyncConfig, FolderSyncEngine } from '../model/FolderSync';
import { getSyncFolderFs, LocalFileEntry, normalizeRelPath, resolveSyncFileTarget } from '../model/SyncFolderFs';
import { BreadcrumbSegment, breadcrumbsOf, detectFileKind } from '../model/FileWorkspace';
import { FileOpener, FileOpenResult } from '../model/FileOpener';
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  ThemeStore
} from '../model/ThemeStore';

class PickerFolderRow {
  name: string;
  relPath: string;
  count: number;

  constructor(name: string, relPath: string, count: number) {
    this.name = name;
    this.relPath = relPath;
    this.count = count;
  }
}

class PickerFileRow {
  name: string;
  relPath: string;
  kind: string;

  constructor(name: string, relPath: string, kind: string) {
    this.name = name;
    this.relPath = relPath;
    this.kind = kind;
  }
}

@Component
export struct LinkedResourcesModal {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  @Prop targetTitle: string = '';
  @Prop itemColor: string = '#B8860B';
  @Prop linkedNoteIds: string[] = [];
  @Prop linkedFilePaths: string[] = [];
  @Prop startInPicker: boolean = false;

  onToggleNote: (noteId: string) => void = () => {};
  onToggleFile: (relPath: string) => void = () => {};
  onOpenNote: (noteId: string) => void = () => {};
  onOpenFilesTab: () => void = () => {};
  onClose: () => void = () => {};

  @State private showPicker: boolean = false;
  @State private pickerTab: number = 0; // 0 = 笔记/画板, 1 = 文件库
  @State private allNotes: LocalNoteItem[] = [];
  @State private allFilePaths: string[] = [];
  @State private currentDir: string = '';
  @State private statusTip: string = '';
  @State private loadingFiles: boolean = false;

  aboutToAppear(): void {
    this.showPicker = this.startInPicker || (this.linkedNoteIds.length === 0 && this.linkedFilePaths.length === 0);
    this.loadNotesAndFiles();
  }

  private isDark(): boolean {
    return this.textLight === '1';
  }

  private inkColor(): string {
    return contrastInkHex(this.itemColor, this.isDark());
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (_e) {
      return undefined;
    }
  }

  private setToSortedArray(set: Set<string>): string[] {
    const out: string[] = [];
    set.forEach((v: string) => {
      out.push(v);
    });
    out.sort();
    return out;
  }

  private loadNotesAndFiles(): void {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const activeNotes: LocalNoteItem[] = [];
    for (const n of state.notes) {
      if (!n.deleted && !n.pendingDelete) {
        activeNotes.push(n);
      }
    }
    activeNotes.sort((a: LocalNoteItem, b: LocalNoteItem): number => {
      if (a.pinned !== b.pinned) {
        return a.pinned ? -1 : 1;
      }
      return a.updatedAt > b.updatedAt ? -1 : (a.updatedAt < b.updatedAt ? 1 : 0);
    });
    this.allNotes = activeNotes;

    const merged: Set<string> = new Set<string>();
    for (const b of FileBaselineStore.load()) {
      const p: string = normalizeRelPath(b.relPath);
      if (p !== '') {
        merged.add(p);
      }
    }
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.hostContext());
    if (cfg.rootDir !== '') {
      this.loadingFiles = true;
      getSyncFolderFs().listFiles(cfg.rootDir)
        .then((locals: LocalFileEntry[]) => {
          for (const entry of locals) {
            if (entry.size > 0) {
              const p: string = normalizeRelPath(entry.relPath);
              if (p !== '') {
                merged.add(p);
              }
            }
          }
          this.allFilePaths = this.setToSortedArray(merged);
          this.loadingFiles = false;
        })
        .catch(() => {
          this.allFilePaths = this.setToSortedArray(merged);
          this.loadingFiles = false;
        });
    } else {
      this.allFilePaths = this.setToSortedArray(merged);
    }
  }

  private noteById(id: string): LocalNoteItem | null {
    for (const n of this.allNotes) {
      if (n.id === id) {
        return n;
      }
    }
    return NoteSyncEngine.getNoteById(id);
  }

  private noteKindOf(id: string): string {
    const n: LocalNoteItem | null = this.noteById(id);
    return n !== null ? n.kind : 'markdown';
  }

  private noteKindLabel(kind: string): string {
    if (kind === 'board') {
      return '画板';
    }
    if (kind === 'sketch') {
      return '手写';
    }
    return '笔记';
  }

  private noteKindColor(kind: string): string {
    if (kind === 'board') {
      return '#B8860B';
    }
    if (kind === 'sketch') {
      return '#AF52DE';
    }
    return '#007AFF';
  }

  private fileBaseName(relPath: string): string {
    const clean: string = normalizeRelPath(relPath);
    const idx: number = clean.lastIndexOf('/');
    return idx >= 0 ? clean.substring(idx + 1) : clean;
  }

  private fileParentLabel(relPath: string): string {
    const clean: string = normalizeRelPath(relPath);
    const idx: number = clean.lastIndexOf('/');
    return idx >= 0 ? '/' + clean.substring(0, idx) : '根目录';
  }

  private fileKindLabel(name: string): string {
    const kind: string = detectFileKind(name, '');
    if (kind === 'image') {
      return '图片';
    }
    if (kind === 'pdf') {
      return 'PDF';
    }
    if (kind === 'audio') {
      return '音频';
    }
    if (kind === 'video') {
      return '视频';
    }
    if (kind === 'doc') {
      return '文档';
    }
    return '文件';
  }

  private foldersInCurrentDir(): PickerFolderRow[] {
    const prefix: string = this.currentDir === '' ? '' : this.currentDir + '/';
    const counts: Map<string, number> = new Map<string, number>();
    for (const raw of this.allFilePaths) {
      const p: string = normalizeRelPath(raw);
      if (prefix !== '' && !p.startsWith(prefix)) {
        continue;
      }
      const rest: string = prefix === '' ? p : p.substring(prefix.length);
      const slash: number = rest.indexOf('/');
      if (slash > 0) {
        const subName: string = rest.substring(0, slash);
        const prev: number = counts.get(subName) || 0;
        counts.set(subName, prev + 1);
      }
    }
    const rows: PickerFolderRow[] = [];
    counts.forEach((cnt: number, name: string) => {
      rows.push(new PickerFolderRow(name, prefix + name, cnt));
    });
    rows.sort((a: PickerFolderRow, b: PickerFolderRow): number => a.name < b.name ? -1 : (a.name > b.name ? 1 : 0));
    return rows;
  }

  private filesInCurrentDir(): PickerFileRow[] {
    const prefix: string = this.currentDir === '' ? '' : this.currentDir + '/';
    const rows: PickerFileRow[] = [];
    for (const raw of this.allFilePaths) {
      const p: string = normalizeRelPath(raw);
      if (prefix !== '' && !p.startsWith(prefix)) {
        continue;
      }
      const rest: string = prefix === '' ? p : p.substring(prefix.length);
      if (rest.indexOf('/') < 0 && rest !== '') {
        rows.push(new PickerFileRow(rest, p, this.fileKindLabel(rest)));
      }
    }
    rows.sort((a: PickerFileRow, b: PickerFileRow): number => a.name < b.name ? -1 : (a.name > b.name ? 1 : 0));
    return rows;
  }

  private openLinkedFile(relPath: string): void {
    const name: string = this.fileBaseName(relPath);
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.hostContext());
    const target: string = resolveSyncFileTarget(cfg.rootDir, relPath);
    if (target === '') {
      this.statusTip = '未找到本地同步目录，正在跳转文件库…';
      this.onClose();
      this.onOpenFilesTab();
      return;
    }
    FileOpener.openPathOrUri(this.hostContext(), target, name)
      .then((res: FileOpenResult) => {
        if (res.ok) {
          this.statusTip = '';
        } else {
          this.statusTip = res.message !== '' ? res.message : '无法直接预览，可前往文件库查看';
        }
      })
      .catch(() => {
        this.statusTip = '打开文件失败，可前往文件库查看';
      });
  }

  private totalLinkedCount(): number {
    return this.linkedNoteIds.length + this.linkedFilePaths.length;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 半透明背板：点击空白关闭
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.isDark() ? '#70000000' : '#40000000')
        .onClick(() => this.onClose())

      // 液态玻璃主体弹窗
      Column({ space: 12 }) {
        // 顶栏：书签图标 + 标题 + 数量 + 关闭
        Row({ space: 10 }) {
          Polygon({ width: 13, height: 18 })
            .points([[0, 0], [13, 0], [13, 18], [6.5, 13.5], [0, 18]])
            .fill(this.itemColor)
          Column({ space: 2 }) {
            Row({ space: 6 }) {
              Text('关联资料')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text(String(this.totalLinkedCount()))
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.inkColor())
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(9)
                .backgroundColor(tintRgba(this.itemColor, this.isDark() ? 0.28 : 0.16))
            }
            if (this.targetTitle !== '') {
              Text(this.targetTitle)
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(11)
                .fontColor([ThemeStore.textSecondary(this.textLight)])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor($r('app.color.gnx_glass_border'))
            .onClick(() => this.onClose())
          }
        }
        .width('100%')

        if (this.statusTip !== '') {
          Text(this.statusTip)
            .fontSize(11)
            .fontColor(ThemeStore.accent(this.themeId))
            .width('100%')
        }

        // 可滚动内容区（小窗口也不截断）
        Scroll() {
          Column({ space: 10 }) {
            if (this.totalLinkedCount() === 0 && !this.showPicker) {
              Text('暂未关联笔记或文件，点下方按钮添加')
                .fontSize(12)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .padding({ top: 16, bottom: 16 })
            }

            // 已关联的笔记 / 画板
            ForEach(this.linkedNoteIds, (noteId: string) => {
              this.linkedNoteRow(noteId)
            }, (noteId: string) => 'ln-' + noteId)

            // 已关联的文件
            ForEach(this.linkedFilePaths, (relPath: string) => {
              this.linkedFileRow(relPath)
            }, (relPath: string) => 'lf-' + relPath)

            // 折叠式添加面板（支持笔记/画板 + 层级文件库）
            if (this.showPicker) {
              Column({ space: 10 }) {
                Divider()
                  .color($r('app.color.gnx_separator'))
                  .margin({ top: 4 })

                Row({ space: 8 }) {
                  this.pickerTabBtn('笔记 / 画板', 0)
                  this.pickerTabBtn('文件库', 1)
                  Blank()
                  Text('收起')
                    .fontSize(11)
                    .fontColor(ThemeStore.textTertiary(this.textLight))
                    .onClick(() => {
                      this.showPicker = false;
                    })
                }
                .width('100%')

                if (this.pickerTab === 0) {
                  this.notesPickerList()
                } else {
                  this.filesPickerBrowser()
                }
              }
              .width('100%')
            }
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        // 底部主操作栏
        if (!this.showPicker) {
          MacFloat({ radius: 11 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(12)
                .fontColor([this.inkColor()])
              Text('添加关联文件 / 笔记')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.inkColor())
            }
            .width('100%')
            .height(36)
            .justifyContent(FlexAlign.Center)
            .borderRadius(11)
            .backgroundColor(tintRgba(this.itemColor, this.isDark() ? 0.24 : 0.14))
            .border({ width: 1, color: tintRgba(this.itemColor, 0.30) })
            .onClick(() => {
              this.showPicker = true;
            })
          }
        }
      }
      .width('90%')
      .constraintSize({ maxWidth: 440, maxHeight: '82%', minHeight: 260 })
      .padding(18)
      .borderRadius(20)
      .backgroundColor(this.isDark() ? '#D91E1E22' : '#E8FFFFFF')
      .backgroundBlurStyle(BlurStyle.Thin)
      .border({ width: 1.2, color: tintRgba(this.itemColor, this.isDark() ? 0.38 : 0.26) })
      .shadow({ radius: 28, color: '#26000000', offsetX: 0, offsetY: 12 })
    }
    .width('100%')
    .height('100%')
    .zIndex(900)
  }

  @Builder
  linkedNoteRow(noteId: string) {
    Row({ space: 10 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(14)
          .fontColor([this.noteKindColor(this.noteKindOf(noteId))])
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .borderRadius(9)
      .backgroundColor(tintRgba(this.noteKindColor(this.noteKindOf(noteId)), 0.14))

      Column({ space: 2 }) {
        Text(this.noteById(noteId) !== null
          ? (this.noteById(noteId)!.title !== '' ? this.noteById(noteId)!.title : '无标题笔记')
          : '已移除或未同步笔记')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.noteKindLabel(this.noteKindOf(noteId)) + ' · 点击跳转打开')
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row() {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(10)
          .fontColor([ThemeStore.textTertiary(this.textLight)])
      }
      .width(24)
      .height(24)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor($r('app.color.gnx_glass_border'))
      .onClick(() => this.onToggleNote(noteId))
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor(this.isDark() ? '#26FFFFFF' : '#CCFFFFFF')
    .border({ width: 1, color: $r('app.color.gnx_glass_border') })
    .onClick(() => {
      if (this.noteById(noteId) !== null) {
        this.onClose();
        this.onOpenNote(noteId);
      } else {
        this.statusTip = '该笔记在本地不存在或已被删除';
      }
    })
  }

  @Builder
  linkedFileRow(relPath: string) {
    Row({ space: 10 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.doc_plaintext'))
          .fontSize(14)
          .fontColor(['#34A853'])
      }
      .width(34)
      .height(34)
      .justifyContent(FlexAlign.Center)
      .borderRadius(9)
      .backgroundColor(tintRgba('#34A853', 0.14))

      Column({ space: 2 }) {
        Text(this.fileBaseName(relPath))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.fileKindLabel(this.fileBaseName(relPath)) + ' · ' + this.fileParentLabel(relPath))
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row() {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(10)
          .fontColor([ThemeStore.textTertiary(this.textLight)])
      }
      .width(24)
      .height(24)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor($r('app.color.gnx_glass_border'))
      .onClick(() => this.onToggleFile(relPath))
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor(this.isDark() ? '#26FFFFFF' : '#CCFFFFFF')
    .border({ width: 1, color: $r('app.color.gnx_glass_border') })
    .onClick(() => this.openLinkedFile(relPath))
  }

  @Builder
  pickerTabBtn(label: string, idx: number) {
    Row() {
      Text(label)
        .fontSize(11)
        .fontWeight(this.pickerTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.pickerTab === idx ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
    }
    .padding({ left: 10, right: 10 })
    .height(26)
    .borderRadius(13)
    .backgroundColor(this.pickerTab === idx ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
    .onClick(() => {
      this.pickerTab = idx;
    })
  }

  @Builder
  notesPickerList() {
    Column({ space: 6 }) {
      if (this.allNotes.length === 0) {
        Text('暂无可关联笔记，可先在笔记页新建')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .padding({ top: 8, bottom: 8 })
      } else {
        ForEach(this.allNotes, (n: LocalNoteItem) => {
          Row({ space: 8 }) {
            Circle({ width: 7, height: 7 })
              .fill(this.linkedNoteIds.indexOf(n.id) >= 0 ? this.itemColor : $r('app.color.gnx_glass_border'))
            Text(n.title !== '' ? n.title : '无标题笔记')
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(this.noteKindLabel(n.kind))
              .fontSize(9)
              .fontColor(this.noteKindColor(n.kind))
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(6)
              .backgroundColor(tintRgba(this.noteKindColor(n.kind), 0.14))
            if (this.linkedNoteIds.indexOf(n.id) >= 0) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(12)
                .fontColor([this.inkColor()])
            }
          }
          .width('100%')
          .height(34)
          .padding({ left: 10, right: 10 })
          .borderRadius(9)
          .backgroundColor(this.linkedNoteIds.indexOf(n.id) >= 0
            ? tintRgba(this.itemColor, this.isDark() ? 0.20 : 0.10)
            : ThemeStore.navBg(this.themeId))
          .onClick(() => this.onToggleNote(n.id))
        }, (n: LocalNoteItem) => n.id + '-' + String(this.linkedNoteIds.indexOf(n.id) >= 0))
      }
    }
    .width('100%')
  }

  @Builder
  filesPickerBrowser() {
    Column({ space: 6 }) {
      // 文件夹面包屑（与文件库一致，按层级找文件不杂乱）
      Row({ space: 4 }) {
        Text('文件库')
          .fontSize(10)
          .fontWeight(this.currentDir === '' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.currentDir === '' ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
          .onClick(() => {
            this.currentDir = '';
          })
        ForEach(breadcrumbsOf(this.currentDir), (seg: BreadcrumbSegment) => {
          Row({ space: 4 }) {
            Text('›')
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Text(seg.label)
              .fontSize(10)
              .fontWeight(seg.relPath === this.currentDir ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(seg.relPath === this.currentDir ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight))
              .onClick(() => {
                this.currentDir = seg.relPath;
              })
          }
        }, (seg: BreadcrumbSegment) => seg.relPath)
      }
      .width('100%')
      .padding({ left: 4, bottom: 2 })

      if (this.loadingFiles) {
        Text('正在扫描同步目录…')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .padding({ top: 8, bottom: 8 })
      } else if (this.foldersInCurrentDir().length === 0 && this.filesInCurrentDir().length === 0) {
        Text('当前目录暂无文件')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .padding({ top: 8, bottom: 8 })
      } else {
        // 先列子文件夹
        ForEach(this.foldersInCurrentDir(), (f: PickerFolderRow) => {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(13)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(f.name)
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(f.count + ' 项')
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(11)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
          }
          .width('100%')
          .height(34)
          .padding({ left: 10, right: 10 })
          .borderRadius(9)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.currentDir = f.relPath;
          })
        }, (f: PickerFolderRow) => 'dir-' + f.relPath + '-' + f.count)

        // 再列当前目录文件
        ForEach(this.filesInCurrentDir(), (file: PickerFileRow) => {
          Row({ space: 8 }) {
            Circle({ width: 7, height: 7 })
              .fill(this.linkedFilePaths.indexOf(file.relPath) >= 0 ? this.itemColor : $r('app.color.gnx_glass_border'))
            Text(file.name)
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(file.kind)
              .fontSize(9)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            if (this.linkedFilePaths.indexOf(file.relPath) >= 0) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(12)
                .fontColor([this.inkColor()])
            }
          }
          .width('100%')
          .height(34)
          .padding({ left: 10, right: 10 })
          .borderRadius(9)
          .backgroundColor(this.linkedFilePaths.indexOf(file.relPath) >= 0
            ? tintRgba(this.itemColor, this.isDark() ? 0.20 : 0.10)
            : ThemeStore.navBg(this.themeId))
          .onClick(() => this.onToggleFile(file.relPath))
        }, (file: PickerFileRow) => 'f-' + file.relPath + '-' + String(this.linkedFilePaths.indexOf(file.relPath) >= 0))
      }
    }
    .width('100%')
  }
}
