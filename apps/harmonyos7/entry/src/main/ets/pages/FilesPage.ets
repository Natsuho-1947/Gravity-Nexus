import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { FileThumbnailView } from '../components/FileThumbnailView';
import { GNX_ANIM_FAST_MS } from '../components/Motion';
import { StorageClient, FileMeta, DownloadResult } from '../net/StorageClient';
import { StorageClientChunked, UploadConflictError, VersionMeta } from '../net/StorageClient';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';
import { FileBaselineStore, FileConflictRecord, FileConflictStore, FileOutboxOp, FileOutboxStore,
  FileSyncBaseline, FolderSyncConfig, FolderSyncEngine, FolderSyncSummary } from '../model/FolderSync';
import { folderDisplayNameFromUri, LocalFileEntry, normalizeRelPath, resolveSyncFileTarget,
  tryPersistFolderUri } from '../model/SyncFolderFs';
import { FileOpener, FileOpenResult } from '../model/FileOpener';
import { BreadcrumbSegment, breadcrumbsOf, buildWorkspaceItems, FileClipboardItem,
  FileClipboardStore, WorkspaceItem } from '../model/FileWorkspace';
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
struct FinderTileView {
  name: string = '';
  fileId: string = '';
  fileSize: number = 0;
  isImage: boolean = false;
  iconRes: Resource = $r('sys.symbol.doc');
  iconCol: ResourceColor = Color.Gray;
  showBadge: boolean = false;
  badgeRes: Resource = $r('sys.symbol.checkmark');
  badgeCol: ResourceColor = Color.Green;
  @Prop selected: boolean = false;
  @State private hovered: boolean = false;
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          if (this.isImage && this.fileId !== '') {
            FileThumbnailView({
              fileId: this.fileId,
              fileName: this.name,
              fileSize: this.fileSize,
              thumbW: 54,
              thumbH: 50,
              cornerRadius: 9,
              fallbackIcon: this.iconRes,
              fallbackColor: this.iconCol,
              fallbackSize: 44
            })
          } else {
            SymbolGlyph(this.iconRes)
              .fontSize(48)
              .fontColor([this.iconCol])
          }
        }
        .width(62)
        .height(54)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)

        if (this.showBadge) {
          Row() {
            SymbolGlyph(this.badgeRes)
              .fontSize(11)
              .fontColor([this.badgeCol])
          }
          .width(18)
          .height(18)
          .justifyContent(FlexAlign.Center)
          .borderRadius(9)
          .backgroundColor($r('app.color.gnx_surface'))
          .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
        }
      }
      .width(64)
      .height(56)

      Text(this.name)
        .fontSize(13)
        .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .translate({ y: this.hovered ? -1 : 0 })
    .shadow(this.hovered
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .width(112)
    .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    .borderRadius(10)
    .backgroundColor(this.selected ? ThemeStore.navBg(this.themeId) : Color.Transparent)
    .border({
      width: this.selected ? 1 : 0,
      color: this.selected ? ThemeStore.accent(this.themeId) : Color.Transparent
    })
    .alignItems(HorizontalAlign.Center)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
  }
}

@Component
struct FinderRowView {
  name: string = '';
  fileId: string = '';
  fileSize: number = 0;
  isImage: boolean = false;
  iconRes: Resource = $r('sys.symbol.doc');
  iconCol: ResourceColor = Color.Gray;
  statusText: string = '';
  statusCol: ResourceColor = Color.Gray;
  metaText: string = '';
  timeText: string = '';
  @Prop selected: boolean = false;
  @State private hovered: boolean = false;
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Column() {
      Row({ space: 10 }) {
        if (this.isImage && this.fileId !== '') {
          FileThumbnailView({
            fileId: this.fileId,
            fileName: this.name,
            fileSize: this.fileSize,
            thumbW: 24,
            thumbH: 24,
            cornerRadius: 5,
            fallbackIcon: this.iconRes,
            fallbackColor: this.iconCol,
            fallbackSize: 20
          })
        } else {
          SymbolGlyph(this.iconRes)
            .fontSize(20)
            .fontColor([this.iconCol])
        }
        Text(this.name)
          .fontSize(14)
          .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Text(this.statusText)
          .fontSize(12)
          .fontColor(this.statusCol)
          .width(72)
          .textAlign(TextAlign.End)

        Text(this.metaText)
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width(72)
          .textAlign(TextAlign.End)

        Text(this.timeText)
          .fontSize(12)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width(92)
          .textAlign(TextAlign.End)
      }
      .translate({ y: this.hovered ? -1 : 0 })
      .shadow(this.hovered
        ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
        : { radius: 0, color: Color.Transparent, offsetY: 0 })
      .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(8)
      .backgroundColor(this.selected ? ThemeStore.navBg(this.themeId) : Color.Transparent)

      Divider()
        .height(0.5)
        .color($r('app.color.gnx_separator'))
    }
    .width('100%')
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
  }
}

/**
 * Phase 4 文件管理器工作区：
 * - 文件与目录以工作区卡片（网格/列表）展示，按文件种类匹配独立图标与配色；
 * - 每个条目明确标注同步状态（已同步 / 待同步 / 仅云端 / 冲突）；
 * - 右键 / 触屏长按 / ⋯ 打开上下文菜单（复制→跨目录粘贴、下载、更新、版本历史、属性、冲突处理、删除）；
 * - 同步目录配置与离线队列收纳在工作区右上角「设置」菜单面板中。
 */
@Component
export struct FilesPage {
  @StorageLink('gnx_files_tick') @Watch('onFilesTick') filesTick: number = 0;
  @StorageLink('gnx_file_clipboard') @Watch('onGlobalClipboardChange') clipboardRaw: string = '';
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State files: FileMeta[] = [];
  @State localFiles: LocalFileEntry[] = [];
  @State localDirs: string[] = [];
  @State baselines: FileSyncBaseline[] = [];
  @State syncOutbox: FileOutboxOp[] = [];
  @State syncConflicts: FileConflictRecord[] = [];
  @State syncConfig: FolderSyncConfig = new FolderSyncConfig();

  @State workspaceItems: WorkspaceItem[] = [];
  @State bottomTotal: number = 0;
  @State bottomSynced: number = 0;
  @State bottomUnsynced: number = 0;

  @State currentDir: string = '';
  @State viewMode: string = 'grid'; // 'grid' | 'list'
  @State statusFilter: string = 'all'; // 'all' | 'synced' | 'unsynced' | 'conflict'
  @State sortBy: string = 'name'; // 'name' | 'time' | 'size'
  @State searchQuery: string = '';

  @State loading: boolean = false;
  @State busy: boolean = false;
  @State busyLabel: string = '';
  @State syncBusy: boolean = false;
  @State message: string = '';
  @State messageIsError: boolean = false;

  @State showSettings: boolean = false;
  @State editingFolder: boolean = false;
  @State folderInput: string = '';
  @State showConflicts: boolean = false;

  @State creatingFolder: boolean = false;
  @State createFolderParent: string = '';
  @State newFolderInput: string = '';

  @State selectedKey: string = '';
  @State activeMenuKey: string = '';
  @State showBlankMenu: boolean = false;
  @State clipboard: FileClipboardItem | null = null;
  @State detailItem: WorkspaceItem | null = null;

  @State versionsForId: string = '';
  @State versionsForName: string = '';
  @State versions: VersionMeta[] = [];
  @State conflictFileName: string = '';
  @State conflictBaseRev: number = 0;
  private lastTapKey: string = '';
  private lastTapTime: number = 0;

  aboutToAppear(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.folderInput = this.syncConfig.rootDir;
    this.clipboard = FileClipboardStore.load();
    this.recomputeWorkspaceView();
    this.refreshWorkspace(true);
  }

  private onGlobalClipboardChange(): void {
    this.clipboard = FileClipboardStore.load();
  }

  private onFilesTick(): void {
    this.refreshWorkspace(false);
  }

  private ctx(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private showMessage(text: string, isError: boolean): void {
    this.message = text;
    this.messageIsError = isError;
  }

  private recomputeWorkspaceView(): void {
    const items: WorkspaceItem[] = buildWorkspaceItems(
      this.currentDir,
      this.localFiles,
      this.localDirs,
      this.files,
      this.baselines,
      this.syncOutbox,
      this.syncConflicts,
      this.searchQuery,
      this.statusFilter,
      this.sortBy
    );
    this.workspaceItems = items;
    this.bottomTotal = items.length;
    this.bottomSynced = this.countSyncedItems(items);
    this.bottomUnsynced = this.countUnsyncedItems(items);
    this.detailItem = this.findSelectedItem(items);
  }

  private reloadSyncStores(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.baselines = FileBaselineStore.load();
    this.syncOutbox = FileOutboxStore.load();
    this.syncConflicts = FileConflictStore.load();
    if (this.syncConflicts.length === 0) {
      this.showConflicts = false;
    }
    this.recomputeWorkspaceView();
  }

  private refreshLocalSnapshot(): void {
    this.reloadSyncStores();
    FolderSyncEngine.readLocalSnapshot(this.ctx()).then((snap) => {
      this.localFiles = snap.files;
      this.localDirs = snap.dirs;
      this.recomputeWorkspaceView();
    }).catch((err: Error) => {
      this.showMessage('读取本地同步目录失败：' + err.message, true);
    });
  }

  private refreshWorkspace(showSpinner: boolean): void {
    if (showSpinner) {
      this.loading = true;
    }
    this.refreshLocalSnapshot();
    StorageClient.list().then((list: FileMeta[]) => {
      this.files = list;
      this.loading = false;
      this.recomputeWorkspaceView();
      if (this.messageIsError) {
        this.message = '';
        this.messageIsError = false;
      }
    }).catch((err: Error) => {
      this.loading = false;
      this.files = [];
      this.recomputeWorkspaceView();
      this.showMessage('未连接云端存储（仅展示本地目录）：' + err.message, true);
    });
  }

  private dismissMenus(): void {
    this.activeMenuKey = '';
    this.showBlankMenu = false;
  }

  private openItemMenu(item: WorkspaceItem): void {
    this.showBlankMenu = false;
    this.selectedKey = item.key;
    this.detailItem = item;
    this.activeMenuKey = item.key;
  }

  private openBlankContextMenu(): void {
    this.activeMenuKey = '';
    this.selectedKey = '';
    this.detailItem = null;
    this.showBlankMenu = true;
  }

  private clearWorkspaceSelection(): void {
    this.selectedKey = '';
    this.detailItem = null;
    this.dismissMenus();
  }

  private enterDir(relDir: string): void {
    this.currentDir = normalizeRelPath(relDir);
    this.selectedKey = '';
    this.dismissMenus();
    this.detailItem = null;
    this.lastTapKey = '';
    this.lastTapTime = 0;
    this.recomputeWorkspaceView();
  }

  private handleItemTap(item: WorkspaceItem): void {
    this.dismissMenus();
    const now: number = Date.now();
    const isDoubleTap: boolean = this.lastTapKey === item.key && (now - this.lastTapTime) < 350;
    this.lastTapKey = item.key;
    this.lastTapTime = now;
    this.selectedKey = item.key;
    this.detailItem = item;
    if (isDoubleTap) {
      this.lastTapKey = '';
      this.lastTapTime = 0;
      if (item.isFolder) {
        this.enterDir(item.relPath);
      } else {
        this.openWorkspaceFile(item);
      }
    }
  }

  private openWorkspaceFile(item: WorkspaceItem): void {
    if (item.syncStatus !== 'remote_only') {
      const target: string = resolveSyncFileTarget(this.syncConfig.rootDir, item.relPath);
      if (target === '') {
        this.showMessage('暂无可用本地路径，请先配置同步目录', true);
        return;
      }
      FileOpener.openPathOrUri(this.ctx(), target, item.name).then((res: FileOpenResult) => {
        if (!res.ok) {
          this.showMessage(res.message, false);
        } else if (this.messageIsError) {
          this.message = '';
          this.messageIsError = false;
        }
      });
      return;
    }
    if (item.fileId === '') {
      this.showMessage('无可用打开方式：仅云端记录缺少 fileId', true);
      return;
    }
    this.showMessage('正在下载并打开「' + item.name + '」…', false);
    StorageClient.download(item.fileId).then((out: DownloadResult) => {
      FilePickerBridge.saveBytes(this.ctx(), item.name, out.bytes).then((savedPath: string) => {
        FileOpener.openPathOrUri(this.ctx(), savedPath, item.name).then((res: FileOpenResult) => {
          if (!res.ok) {
            this.showMessage(res.message, false);
          } else {
            this.showMessage('已打开：' + item.name, false);
          }
        });
      }).catch((err: Error) => {
        this.showMessage('保存临时预览文件失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.showMessage('下载打开失败：' + err.message, true);
    });
  }

  private navigateUp(): void {
    if (this.currentDir === '') {
      return;
    }
    const idx: number = this.currentDir.lastIndexOf('/');
    this.enterDir(idx >= 0 ? this.currentDir.substring(0, idx) : '');
  }

  private openCreateFolder(parentDir: string): void {
    this.createFolderParent = normalizeRelPath(parentDir);
    this.newFolderInput = '';
    this.creatingFolder = true;
  }

  private confirmCreateFolder(): void {
    const cleanName: string = normalizeRelPath(this.newFolderInput).replace(/\//g, '_');
    if (cleanName === '') {
      this.showMessage('文件夹名称不能为空', true);
      return;
    }
    const targetRel: string = this.createFolderParent === ''
      ? cleanName
      : this.createFolderParent + '/' + cleanName;
    FolderSyncEngine.createFolder(this.ctx(), targetRel).then((created: string) => {
      this.creatingFolder = false;
      this.newFolderInput = '';
      this.refreshLocalSnapshot();
      this.showMessage('已新建文件夹：' + created, false);
    }).catch((err: Error) => {
      this.showMessage('新建文件夹失败：' + err.message, true);
    });
  }

  private copyWorkspaceFile(item: WorkspaceItem): void {
    const isRemoteOnly: boolean = item.syncStatus === 'remote_only';
    const next: FileClipboardItem = new FileClipboardItem(
      item.relPath,
      item.name,
      item.fileId,
      isRemoteOnly,
      item.size,
      item.sha256,
      item.kind
    );
    FileClipboardStore.set(next);
    this.clipboard = next;
    this.showMessage('已复制「' + item.name + '」', false);
  }

  private collectKnownRelPaths(): Set<string> {
    const known: Set<string> = new Set<string>();
    for (const lf of this.localFiles) {
      known.add(normalizeRelPath(lf.relPath));
    }
    for (const rf of this.files) {
      known.add(normalizeRelPath(rf.name));
    }
    return known;
  }

  private pasteClipboardToDir(destDir: string): void {
    const clip: FileClipboardItem | null = this.clipboard;
    if (clip === null || this.syncBusy || this.busy) {
      return;
    }
    this.syncBusy = true;
    const known: Set<string> = this.collectKnownRelPaths();
    FolderSyncEngine.copyAndPasteFile(
      this.ctx(),
      clip.relPath,
      clip.fileId,
      destDir,
      clip.name,
      clip.isRemoteOnly,
      known
    ).then((destRelPath: string) => {
      this.syncBusy = false;
      this.reloadSyncStores();
      this.refreshLocalSnapshot();
      this.showMessage('已粘贴至：' + destRelPath + (this.syncConfig.enabled ? '（已加入同步队列）' : ''), false);
      if (this.syncConfig.enabled) {
        this.runSyncNow();
      }
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('粘贴失败：' + err.message, true);
    });
  }

  // 小/大文件统一走分块流式上传；fileId/baseRev 非空表示更新已有文件
  private uploadStreamFromPicker(fileId: string, baseRev: number): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.busyLabel = '选择文件…';
    FilePickerBridge.pickStream(this.ctx()).then((stream: FileStream | null) => {
      if (stream === null) {
        this.busy = false;
        this.busyLabel = '';
        this.showMessage('已取消选择文件', false);
        return;
      }
      this.busyLabel = '上传中（分块' + (fileId === '' ? '新建' : '更新') + '）…';
      StorageClientChunked.uploadStream(stream, 512 * 1024, fileId, baseRev).then(() => {
        stream.close();
        this.busy = false;
        this.busyLabel = '';
        this.showMessage((fileId === '' ? '已上传：' : '已更新：') + stream.name, false);
        this.versionsForId = '';
        this.refreshWorkspace(false);
      }).catch((err: Error) => {
        stream.close();
        this.busy = false;
        this.busyLabel = '';
        if (err instanceof UploadConflictError && fileId !== '') {
          this.conflictFileName = stream.name;
          this.conflictBaseRev = baseRev;
          this.askConflictResolution(fileId);
          return;
        }
        this.showMessage('上传失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.busy = false;
      this.busyLabel = '';
      this.showMessage('选择文件失败：' + err.message, true);
    });
  }

  private askConflictResolution(fileId: string): void {
    this.getUIContext().showAlertDialog({
      title: '版本冲突',
      message: '「' + this.conflictFileName + '」已被其他设备修改。请选择处理方式：',
      autoCancel: false,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '放弃并刷新',
        action: () => {
          this.showMessage('已放弃本次更新，列表已刷新为服务端最新版本', false);
          this.refreshWorkspace(false);
        }
      },
      secondaryButton: {
        value: '强制覆盖新版',
        fontColor: $r('app.color.gnx_error'),
        action: () => {
          this.forceOverwrite(fileId);
        }
      }
    });
  }

  private forceOverwrite(fileId: string): void {
    this.showMessage('正在获取服务端最新版本…', false);
    StorageClient.list().then((list: FileMeta[]) => {
      this.files = list;
      let latestRev: number = 0;
      for (const f of list) {
        if (f.id === fileId) {
          latestRev = f.rev;
        }
      }
      if (latestRev <= 0) {
        this.showMessage('文件已被其他端删除，已中止强制覆盖', true);
        return;
      }
      this.showMessage('正在以最新版本（v' + latestRev + '）强制覆盖…', false);
      this.uploadStreamFromPicker(fileId, latestRev);
    }).catch((err: Error) => {
      this.showMessage('获取服务端最新版本失败：' + err.message, true);
    });
  }

  private downloadWorkspaceFile(item: WorkspaceItem): void {
    if (item.fileId === '') {
      this.showMessage('该文件尚未同步到云端，已在本地文件夹中', false);
      return;
    }
    StorageClient.download(item.fileId).then((out: DownloadResult) => {
      FilePickerBridge.saveBytes(this.ctx(), item.name, out.bytes).then((path: string) => {
        this.showMessage('已下载并校验通过：' + path, false);
      }).catch((err: Error) => {
        this.showMessage('保存失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.showMessage('下载失败：' + err.message, true);
    });
  }

  private downloadVersion(fileId: string, fileName: string, rev: number): void {
    StorageClientChunked.downloadVersion(fileId, rev).then((out: DownloadResult) => {
      const name: string = fileName + '-v' + rev;
      FilePickerBridge.saveBytes(this.ctx(), name, out.bytes).then((path: string) => {
        this.showMessage('历史版本 v' + rev + ' 已下载并校验通过：' + path, false);
      }).catch((err: Error) => {
        this.showMessage('保存历史版本失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.showMessage('下载历史版本失败：' + err.message, true);
    });
  }

  private loadVersionsById(fileId: string, fileName: string): void {
    if (fileId === '') {
      return;
    }
    if (this.versionsForId === fileId) {
      this.versionsForId = '';
      this.versionsForName = '';
      this.versions = [];
      return;
    }
    this.versionsForId = fileId;
    this.versionsForName = fileName;
    this.versions = [];
    StorageClientChunked.listVersions(fileId).then((list: VersionMeta[]) => {
      this.versions = list;
    }).catch((err: Error) => {
      this.showMessage('获取版本历史失败：' + err.message, true);
    });
  }

  private isVersionTargetDeletedBy(item: WorkspaceItem): boolean {
    const verId: string = this.versionsForId;
    if (verId === '') {
      return false;
    }
    if (!item.isFolder) {
      return verId === item.fileId;
    }
    const files: FileMeta[] = this.files;
    for (const rf of files) {
      if (rf.id === verId && FolderSyncEngine.isWithinFolder(rf.name, item.relPath)) {
        return true;
      }
    }
    return false;
  }

  private parentDirOf(relPath: string): string {
    const norm: string = normalizeRelPath(relPath);
    const idx: number = norm.lastIndexOf('/');
    return idx >= 0 ? norm.substring(0, idx) : '';
  }

  private confirmDeleteItem(item: WorkspaceItem): void {
    const isFolder: boolean = item.isFolder;
    let scopeHint: string = '';
    if (isFolder) {
      scopeHint = item.childCount > 0
        ? '将同步删除文件夹及其内 ' + item.childCount + ' 项的本地副本与云端记录，该操作不可恢复。'
        : '将从本地同步目录删除该空文件夹，该操作不可恢复。';
    } else {
      scopeHint = item.fileId !== ''
        ? '将同步删除本地副本、云端文件及历史版本，该操作不可恢复。'
        : '将从本地同步目录删除该待同步文件，该操作不可恢复。';
    }
    this.getUIContext().showAlertDialog({
      title: isFolder ? '删除文件夹' : '删除文件',
      message: '确定删除「' + item.name + '」吗？' + scopeHint,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.gnx_error'),
        action: () => {
          const deleteTask: Promise<void> = isFolder
            ? FolderSyncEngine.deleteWorkspaceFolder(this.ctx(), item.relPath, this.files)
            : FolderSyncEngine.deleteWorkspaceFile(this.ctx(), item.relPath, item.fileId);
          deleteTask.then(() => {
            if (this.isVersionTargetDeletedBy(item)) {
              this.versionsForId = '';
              this.versions = [];
            }
            if ((this.detailItem !== null && this.detailItem.key === item.key) || this.selectedKey === item.key) {
              this.detailItem = null;
              this.selectedKey = '';
            }
            if (this.clipboard !== null && (isFolder
              ? FolderSyncEngine.isWithinFolder(this.clipboard.relPath, item.relPath)
              : this.clipboard.relPath === item.relPath)) {
              FileClipboardStore.clear();
              this.clipboard = null;
            }
            if (isFolder && FolderSyncEngine.isWithinFolder(this.currentDir, item.relPath)) {
              this.currentDir = this.parentDirOf(item.relPath);
            }
            this.showMessage((isFolder ? '已删除文件夹：' : '已删除：') + item.name, false);
            this.refreshWorkspace(false);
          }).catch((err: Error) => {
            this.showMessage('删除失败：' + err.message, true);
          });
        }
      }
    });
  }

  private importToSyncFolder(targetDir: string): void {
    if (this.syncBusy || this.busy) {
      return;
    }
    this.syncBusy = true;
    FilePickerBridge.pickStream(this.ctx()).then((stream: FileStream | null) => {
      if (stream === null) {
        this.syncBusy = false;
        this.showMessage('已取消导入', false);
        return;
      }
      FolderSyncEngine.importStreamToSyncFolder(this.ctx(), stream, targetDir).then((relPath: string) => {
        stream.close();
        this.syncBusy = false;
        this.reloadSyncStores();
        this.refreshLocalSnapshot();
        this.showMessage('已导入同步目录并入队：' + relPath, false);
        if (this.syncConfig.enabled) {
          this.runSyncNow();
        }
      }).catch((err: Error) => {
        stream.close();
        this.syncBusy = false;
        this.showMessage('导入同步目录失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('选择文件失败：' + err.message, true);
    });
  }

  private toggleSyncEnabled(enabled: boolean): void {
    if (this.syncBusy || enabled === this.syncConfig.enabled) {
      return;
    }
    this.syncBusy = true;
    FolderSyncEngine.setEnabled(this.ctx(), enabled).then((cfg: FolderSyncConfig) => {
      this.syncConfig = cfg;
      this.syncBusy = false;
      this.reloadSyncStores();
      if (enabled) {
        this.runSyncNow();
      } else {
        this.showMessage('已暂停指定文件夹同步（待同步队列与本地文件保留）', false);
      }
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('切换同步目录状态失败：' + err.message, true);
    });
  }

  private scanSyncFolder(): void {
    if (this.syncBusy) {
      return;
    }
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    if (cfg.rootDir === '') {
      this.showMessage('同步目录路径为空', true);
      return;
    }
    this.syncBusy = true;
    FolderSyncEngine.scanAndEnqueue(cfg.rootDir).then((res: number[]) => {
      this.syncBusy = false;
      this.refreshLocalSnapshot();
      const emptyNote: string = res[1] > 0 ? '（跳过 ' + res[1] + ' 个空文件）' : '';
      this.showMessage('目录扫描完成，离线队列待同步 ' + res[0] + ' 项' + emptyNote, false);
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('扫描同步目录失败：' + err.message, true);
    });
  }

  private runSyncNow(): void {
    if (this.syncBusy) {
      return;
    }
    this.syncBusy = true;
    FolderSyncEngine.syncNow(this.ctx()).then((res: FolderSyncSummary) => {
      this.syncBusy = false;
      this.reloadSyncStores();
      if (!res.enabled) {
        this.showMessage('同步开关未开启：可点击右上角「设置」开启自动同步', false);
        this.refreshWorkspace(false);
        return;
      }
      if (res.offline) {
        this.showMessage('当前离线：已保留 ' + res.queued + ' 项在离线队列，恢复后自动排空', true);
        this.refreshWorkspace(false);
        return;
      }
      const parts: string[] = [
        '上传 ' + res.uploaded,
        '下载 ' + res.downloaded,
        '删远端 ' + res.deletedRemote,
        '清本地 ' + res.deletedLocal
      ];
      if (res.conflicts > 0) {
        parts.push('待裁决冲突 ' + res.conflicts);
        this.showConflicts = true;
      }
      if (res.queued > 0) {
        parts.push('队列剩余 ' + res.queued);
      }
      this.showMessage('目录同步完成：' + parts.join(' · '), res.conflicts > 0);
      this.refreshWorkspace(false);
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.reloadSyncStores();
      this.showMessage('目录同步失败：' + err.message, true);
    });
  }

  private pickFolder(): void {
    const ctx: common.Context | undefined = this.ctx();
    if (ctx === undefined) {
      this.showMessage('缺少上下文，无法选择目录', true);
      return;
    }
    const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    viewPicker.select(options).then((uris: string[]) => {
      if (uris.length === 0) {
        this.showMessage('已取消选择目录', false);
        return;
      }
      const selectedUri: string = uris[0];
      this.folderInput = selectedUri;
      this.editingFolder = true;
      tryPersistFolderUri(selectedUri).then((persisted: boolean) => {
        if (persisted) {
          this.showMessage('已授权外部目录（持久化），请点击「保存路径」应用', false);
        } else {
          this.showMessage('已选择外部目录（当前会话授权），请点击「保存路径」校验可读性', false);
        }
      });
    }).catch((err: Error) => {
      this.showMessage('选择目录失败：' + err.message, true);
    });
  }

  private applyFolderPath(pathText: string, label: string): void {
    if (this.syncBusy) {
      this.showMessage('同步进行中，请稍候再保存目录', true);
      return;
    }
    const trimmed: string = pathText.trim();
    if (trimmed === '') {
      this.showMessage('目录路径为空，请先选择目录', true);
      return;
    }
    const resolvedLabel: string = trimmed.indexOf('file://') === 0 && label === '自定义同步目录'
      ? '外部目录 (' + folderDisplayNameFromUri(trimmed) + ')' : label;
    this.syncBusy = true;
    FolderSyncEngine.setRootDir(this.ctx(), trimmed, resolvedLabel).then((cfg: FolderSyncConfig) => {
      this.syncConfig = cfg;
      this.folderInput = cfg.rootDir;
      this.editingFolder = false;
      this.syncBusy = false;
      this.currentDir = '';
      this.refreshWorkspace(false);
      this.showMessage('已更新同步目录：' + cfg.rootDir, false);
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('设置同步目录失败：' + err.message, true);
    });
  }

  private resolveSyncConflict(c: FileConflictRecord, action: string): void {
    if (this.syncBusy) {
      return;
    }
    this.syncBusy = true;
    FolderSyncEngine.resolveConflict(this.ctx(), c.id, action).then(() => {
      this.syncBusy = false;
      this.reloadSyncStores();
      this.showMessage('冲突已处理：' + c.relPath, false);
      this.refreshWorkspace(false);
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('处理冲突失败：' + err.message, true);
    });
  }

  private sizeLabel(size: number): string {
    if (size < 1024) {
      return size + ' B';
    }
    if (size < 1024 * 1024) {
      return (size / 1024).toFixed(1) + ' KB';
    }
    return (size / (1024 * 1024)).toFixed(2) + ' MB';
  }

  private shaShort(sha: string): string {
    return sha === '' ? '—' : sha.substring(0, 10) + '…' + sha.substring(sha.length - 4);
  }

  private shortTime(iso: string): string {
    if (iso === '') {
      return '待同步';
    }
    if (iso.length < 16) {
      return iso;
    }
    return iso.substring(5, 16).replace('T', ' ');
  }

  private kindIcon(kind: string): Resource {
    if (kind === 'folder') {
      return $r('sys.symbol.folder_fill');
    }
    if (kind === 'image') {
      return $r('sys.symbol.picture');
    }
    if (kind === 'video') {
      return $r('sys.symbol.play_circle_fill');
    }
    if (kind === 'audio') {
      return $r('sys.symbol.music_fill');
    }
    if (kind === 'pdf') {
      return $r('sys.symbol.pdf_doc');
    }
    if (kind === 'doc') {
      return $r('sys.symbol.doc_plaintext');
    }
    if (kind === 'sheet') {
      return $r('sys.symbol.list_bullet_square');
    }
    if (kind === 'code') {
      return $r('sys.symbol.code');
    }
    if (kind === 'archive') {
      return $r('sys.symbol.doc_zipper_fill');
    }
    return $r('sys.symbol.doc');
  }

  private kindColor(kind: string): ResourceColor {
    if (kind === 'folder' || kind === 'code') {
      return ThemeStore.accent(this.themeId);
    }
    if (kind === 'image' || kind === 'video') {
      return '#2E7D32';
    }
    if (kind === 'audio') {
      return '#7E57C2';
    }
    if (kind === 'pdf') {
      return $r('app.color.gnx_error');
    }
    if (kind === 'sheet') {
      return $r('app.color.gnx_success');
    }
    if (kind === 'doc') {
      return '#1565C0';
    }
    return ThemeStore.textSecondary(this.textLight);
  }

  private kindLabel(kind: string): string {
    if (kind === 'folder') {
      return '文件夹';
    }
    if (kind === 'image') {
      return '图片';
    }
    if (kind === 'video') {
      return '视频';
    }
    if (kind === 'audio') {
      return '音频';
    }
    if (kind === 'pdf') {
      return 'PDF 文档';
    }
    if (kind === 'doc') {
      return '文档';
    }
    if (kind === 'sheet') {
      return '表格';
    }
    if (kind === 'code') {
      return '代码/配置';
    }
    if (kind === 'archive') {
      return '压缩包';
    }
    return '通用文件';
  }

  private statusBadgeText(item: WorkspaceItem): string {
    if (item.isFolder) {
      if (item.conflictCount > 0) {
        return '⚠ ' + item.conflictCount;
      }
      if (item.unsyncedCount > 0) {
        return '↑ ' + item.unsyncedCount;
      }
      return item.childCount > 0 ? '✓ ' + item.childCount : '空目录';
    }
    if (item.syncStatus === 'synced') {
      return '✓ 已同步';
    }
    if (item.syncStatus === 'pending') {
      return '↑ 未同步';
    }
    if (item.syncStatus === 'remote_only') {
      return '☁ 仅云端';
    }
    if (item.syncStatus === 'conflict') {
      return '⚠ 冲突';
    }
    return '';
  }

  private statusBadgeColor(item: WorkspaceItem): ResourceColor {
    if (item.isFolder) {
      if (item.conflictCount > 0) {
        return $r('app.color.gnx_error');
      }
      if (item.unsyncedCount > 0) {
        return ThemeStore.accent(this.themeId);
      }
      return item.childCount > 0 ? $r('app.color.gnx_success') : ThemeStore.textTertiary(this.textLight);
    }
    if (item.syncStatus === 'synced') {
      return $r('app.color.gnx_success');
    }
    if (item.syncStatus === 'pending') {
      return ThemeStore.accent(this.themeId);
    }
    if (item.syncStatus === 'remote_only') {
      return ThemeStore.textSecondary(this.textLight);
    }
    return $r('app.color.gnx_error');
  }

  private headerSyncPillText(): string {
    if (this.syncConflicts.length > 0) {
      return '⚠ ' + this.syncConflicts.length + ' 冲突';
    }
    if (this.syncOutbox.length > 0) {
      return '↑ ' + this.syncOutbox.length + ' 待同步';
    }
    if (!this.syncConfig.enabled) {
      return '同步已暂停';
    }
    return '✓ 已同步';
  }

  private headerSyncPillColor(): ResourceColor {
    if (this.syncConflicts.length > 0) {
      return $r('app.color.gnx_error');
    }
    if (this.syncOutbox.length > 0) {
      return ThemeStore.accent(this.themeId);
    }
    if (!this.syncConfig.enabled) {
      return ThemeStore.textTertiary(this.textLight);
    }
    return $r('app.color.gnx_success');
  }

  private conflictTypeLabel(kind: string): string {
    if (kind === 'remote_deleted') {
      return '远端已删除（本地有修改）';
    }
    if (kind === 'delete_conflict') {
      return '本地已删除（远端有更新）';
    }
    return '双端同时变更';
  }

  private hasCornerBadge(item: WorkspaceItem): boolean {
    if (item.isFolder) {
      return item.conflictCount > 0 || item.unsyncedCount > 0 || item.childCount > 0;
    }
    return true;
  }

  private badgeIcon(item: WorkspaceItem): Resource {
    if (item.isFolder) {
      if (item.conflictCount > 0) {
        return $r('sys.symbol.exclamationmark_triangle');
      }
      if (item.unsyncedCount > 0) {
        return $r('sys.symbol.arrow_up_circle_fill');
      }
      return $r('sys.symbol.checkmark_circle_fill');
    }
    if (item.syncStatus === 'synced') {
      return $r('sys.symbol.checkmark_circle_fill');
    }
    if (item.syncStatus === 'pending') {
      return $r('sys.symbol.arrow_up_circle_fill');
    }
    if (item.syncStatus === 'remote_only') {
      return $r('sys.symbol.cloud');
    }
    return $r('sys.symbol.exclamationmark_triangle');
  }

  private badgeColor(item: WorkspaceItem): ResourceColor {
    return this.statusBadgeColor(item);
  }

  private sortLabel(): string {
    if (this.sortBy === 'time') {
      return '时间';
    }
    if (this.sortBy === 'size') {
      return '大小';
    }
    return '名称';
  }

  private findSelectedItem(items: WorkspaceItem[]): WorkspaceItem | null {
    if (this.selectedKey === '') {
      return null;
    }
    for (const it of items) {
      if (it.key === this.selectedKey) {
        return it;
      }
    }
    return null;
  }

  private countSyncedItems(items: WorkspaceItem[]): number {
    let total: number = 0;
    for (const it of items) {
      if (!it.isFolder && it.syncStatus === 'synced') {
        total++;
      } else if (it.isFolder && it.conflictCount === 0 && it.unsyncedCount === 0 && it.childCount > 0) {
        total++;
      }
    }
    return total;
  }

  private countUnsyncedItems(items: WorkspaceItem[]): number {
    let total: number = 0;
    for (const it of items) {
      if (!it.isFolder && (it.syncStatus === 'pending' || it.syncStatus === 'remote_only' || it.syncStatus === 'conflict')) {
        total++;
      } else if (it.isFolder && (it.unsyncedCount > 0 || it.conflictCount > 0)) {
        total++;
      }
    }
    return total;
  }

  @Builder
  sortMenu() {
    Menu() {
      MenuItem({ content: '按名称' })
        .onClick(() => {
          this.sortBy = 'name';
          this.recomputeWorkspaceView();
        })
      MenuItem({ content: '按时间' })
        .onClick(() => {
          this.sortBy = 'time';
          this.recomputeWorkspaceView();
        })
      MenuItem({ content: '按大小' })
        .onClick(() => {
          this.sortBy = 'size';
          this.recomputeWorkspaceView();
        })
    }
  }

  @Builder
  chip(label: string, color: ResourceColor, onTap: () => void) {
    MacFloat({ radius: 14 }) {
      Row() {
        Text(label)
          .fontSize(12)
          .fontColor(color)
      }
      .padding({ left: 10, right: 10 })
      .height(28)
      .justifyContent(FlexAlign.Center)
      .borderRadius(14)
      .backgroundColor(ThemeStore.navBg(this.themeId))
      .onClick(onTap)
    }
  }

  @Builder
  addActionsMenu() {
    Menu() {
      MenuItem({ content: '新建文件夹' })
        .onClick(() => {
          this.openCreateFolder(this.currentDir);
        })
      MenuItem({ content: '导入文件' })
        .onClick(() => {
          this.importToSyncFolder(this.currentDir);
        })
      MenuItem({ content: '上传文件' })
        .onClick(() => {
          this.uploadStreamFromPicker('', -1);
        })
      if (this.clipboard !== null) {
        MenuItem({ content: '粘贴「' + this.clipboard.name + '」' })
          .contentFontColor(ThemeStore.accent(this.themeId))
          .onClick(() => {
            this.pasteClipboardToDir(this.currentDir);
          })
      }
    }
  }

  @Builder
  blankWorkspaceMenu() {
    Menu() {
      if (this.clipboard !== null) {
        MenuItem({ content: '粘贴「' + this.clipboard.name + '」' })
          .contentFontColor(ThemeStore.accent(this.themeId))
          .onClick(() => {
            this.showBlankMenu = false;
            this.pasteClipboardToDir(this.currentDir);
          })
      }
      MenuItem({ content: '新建文件夹' })
        .onClick(() => {
          this.showBlankMenu = false;
          this.openCreateFolder(this.currentDir);
        })
      MenuItem({ content: '导入文件' })
        .onClick(() => {
          this.showBlankMenu = false;
          this.importToSyncFolder(this.currentDir);
        })
      MenuItem({ content: '刷新' })
        .onClick(() => {
          this.showBlankMenu = false;
          this.refreshWorkspace(true);
        })
    }
  }

  @Builder
  workspaceItemMenu(item: WorkspaceItem) {
    Menu() {
      if (item.isFolder) {
        MenuItem({ content: '打开' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.enterDir(item.relPath);
          })
        if (this.clipboard !== null) {
          MenuItem({ content: '粘贴「' + this.clipboard.name + '」' })
            .contentFontColor(ThemeStore.accent(this.themeId))
            .onClick(() => {
              this.activeMenuKey = '';
              this.pasteClipboardToDir(item.relPath);
            })
        }
        MenuItem({ content: '导入文件' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.importToSyncFolder(item.relPath);
          })
        MenuItem({ content: '新建子文件夹' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.openCreateFolder(item.relPath);
          })
        MenuItem({ content: '显示简介' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.selectedKey = item.key;
            this.detailItem = item;
          })
        MenuItem({ content: '删除' })
          .contentFontColor($r('app.color.gnx_error'))
          .onClick(() => {
            this.activeMenuKey = '';
            this.confirmDeleteItem(item);
          })
      } else {
        MenuItem({ content: '打开' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.openWorkspaceFile(item);
          })
        if (item.fileId !== '') {
          MenuItem({ content: '下载' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.downloadWorkspaceFile(item);
            })
        }
        MenuItem({ content: '复制' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.copyWorkspaceFile(item);
          })
        if (this.clipboard !== null) {
          MenuItem({ content: '粘贴「' + this.clipboard.name + '」' })
            .contentFontColor(ThemeStore.accent(this.themeId))
            .onClick(() => {
              this.activeMenuKey = '';
              this.pasteClipboardToDir(this.currentDir);
            })
        }
        if (item.fileId !== '') {
          MenuItem({ content: '更新版本' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.uploadStreamFromPicker(item.fileId, item.rev);
            })
          MenuItem({ content: this.versionsForId === item.fileId ? '收起版本' : '历史版本' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.loadVersionsById(item.fileId, item.name);
            })
        }
        if (item.syncStatus === 'pending') {
          MenuItem({ content: '立即上传' })
            .contentFontColor(ThemeStore.accent(this.themeId))
            .onClick(() => {
              this.activeMenuKey = '';
              this.runSyncNow();
            })
        }
        if (item.conflict !== null) {
          MenuItem({ content: '解决冲突' })
            .contentFontColor($r('app.color.gnx_error'))
            .onClick(() => {
              this.activeMenuKey = '';
              this.showConflicts = true;
            })
        }
        MenuItem({ content: '显示简介' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.selectedKey = item.key;
            this.detailItem = item;
          })
        MenuItem({ content: '删除' })
          .contentFontColor($r('app.color.gnx_error'))
          .onClick(() => {
            this.activeMenuKey = '';
            this.confirmDeleteItem(item);
          })
      }
    }
  }

  @Builder
  settingsPanel() {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.folder_fill'))
            .fontSize(18)
            .fontColor([ThemeStore.accent(this.themeId)])
          Column({ space: 2 }) {
            Text('文件库同步设置 · ' + this.syncConfig.folderLabel)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .width('100%')
            Text(this.syncConfig.rootDir === '' ? '未设置目录' : this.syncConfig.rootDir)
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.syncConfig.enabled })
            .selectedColor(ThemeStore.accent(this.themeId))
            .onChange((isOn: boolean) => this.toggleSyncEnabled(isOn))
        }
        .width('100%')

        Row({ space: 8 }) {
          this.chip('选择系统目录', ThemeStore.accent(this.themeId), () => this.pickFolder())
          this.chip(this.editingFolder ? '收起路径' : '自定义路径', ThemeStore.textSecondary(this.textLight), () => {
            this.editingFolder = !this.editingFolder;
            this.folderInput = this.syncConfig.rootDir;
          })
          this.chip('扫描目录', ThemeStore.textSecondary(this.textLight), () => this.scanSyncFolder())
          this.chip(this.syncBusy ? '同步中…' : '立即同步', ThemeStore.accent(this.themeId), () => this.runSyncNow())
        }
        .width('100%')

        if (this.editingFolder) {
          Column({ space: 8 }) {
            TextInput({ placeholder: '输入应用沙箱或授权目录路径（file://...）', text: this.folderInput })
              .height(34)
              .fontSize(11)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .borderRadius(8)
              .onChange((v: string) => {
                this.folderInput = v;
              })
            Row({ space: 8 }) {
              this.chip('保存路径', ThemeStore.accent(this.themeId),
                () => this.applyFolderPath(this.folderInput, '自定义同步目录'))
              this.chip('恢复默认目录', ThemeStore.textTertiary(this.textLight),
                () => this.applyFolderPath(FolderSyncEngine.defaultRootDir(this.ctx()), '默认同步目录'))
            }
            .width('100%')
          }
          .width('100%')
        }

        Text('已建基线 ' + this.baselines.length + ' 项 · 离线队列 ' + this.syncOutbox.length +
          ' 项 · 待裁决冲突 ' + this.syncConflicts.length + ' 项' +
          (this.syncConfig.lastSyncAt !== '' ? ' · 上次同步 ' + this.shortTime(this.syncConfig.lastSyncAt) : '') +
          (this.syncConfig.lastError !== '' ? ' · 异常：' + this.syncConfig.lastError : ''))
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')

        if (this.syncOutbox.length > 0) {
          Column({ space: 6 }) {
            Text('离线同步队列（断网保留，联网/同步自动排空）')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.accent(this.themeId))
              .width('100%')
            ForEach(this.syncOutbox, (op: FileOutboxOp) => {
              Row({ space: 8 }) {
                Text(op.kind === 'upload' ? '↑' : '✕')
                  .fontSize(11)
                  .fontColor(op.kind === 'upload' ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_error'))
                  .width(14)
                Text(op.relPath)
                  .fontSize(10)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(op.attempts > 0 ? '重试 ' + op.attempts : '待同步')
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              .width('100%')
            }, (op: FileOutboxOp) => op.opId + '-' + op.kind + '-' + op.attempts + '-' + op.localSha256)
          }
          .width('100%')
          .padding(8)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  conflictsPanel() {
    if (this.syncConflicts.length > 0 && this.showConflicts) {
      GlassCard() {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(16)
              .fontColor([$r('app.color.gnx_error')])
            Text('待裁决同步冲突 (' + this.syncConflicts.length + ')')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_error'))
              .layoutWeight(1)
            this.chip('收起', ThemeStore.textTertiary(this.textLight), () => {
              this.showConflicts = false;
            })
          }
          .width('100%')

          ForEach(this.syncConflicts, (c: FileConflictRecord) => {
            Column({ space: 6 }) {
              Text(c.relPath + ' · ' + this.conflictTypeLabel(c.kind))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 6 }) {
                if (c.kind === 'both_modified') {
                  this.chip('保留副本并拉取远端', ThemeStore.accent(this.themeId),
                    () => this.resolveSyncConflict(c, 'save_copy'))
                  this.chip('本地覆盖远端', ThemeStore.textSecondary(this.textLight),
                    () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('远端覆盖本地', ThemeStore.textTertiary(this.textLight),
                    () => this.resolveSyncConflict(c, 'use_remote'))
                } else if (c.kind === 'remote_deleted') {
                  this.chip('重新上传本地', ThemeStore.accent(this.themeId),
                    () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('删除本地副本', $r('app.color.gnx_error'),
                    () => this.resolveSyncConflict(c, 'drop_local'))
                } else {
                  this.chip('拉回远端新版', ThemeStore.accent(this.themeId),
                    () => this.resolveSyncConflict(c, 'use_remote'))
                  this.chip('保留本地删除并清远端', $r('app.color.gnx_error'),
                    () => this.resolveSyncConflict(c, 'delete_remote'))
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .alignItems(HorizontalAlign.Start)
          }, (c: FileConflictRecord) => c.id + '-' + c.kind + '-' + c.remoteRev)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }

  @Builder
  workspaceIconTile(item: WorkspaceItem) {
    Column() {
      FinderTileView({
        name: item.name,
        fileId: item.fileId,
        fileSize: item.size,
        isImage: !item.isFolder && item.kind === 'image',
        iconRes: this.kindIcon(item.kind),
        iconCol: this.kindColor(item.kind),
        showBadge: this.hasCornerBadge(item),
        badgeRes: this.badgeIcon(item),
        badgeCol: this.badgeColor(item),
        selected: this.selectedKey === item.key
      })
    }
    .margin({ right: 8, bottom: 10 })
    .onClick(() => this.handleItemTap(item))
    .onMouse((ev: MouseEvent) => {
      if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
        this.openItemMenu(item);
      }
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      this.openItemMenu(item);
    }))
    .bindContextMenu(this.activeMenuKey === item.key, this.workspaceItemMenu(item), {
      onDisappear: () => {
        if (this.activeMenuKey === item.key) {
          this.activeMenuKey = '';
        }
      }
    })
  }

  @Builder
  workspaceListRow(item: WorkspaceItem) {
    Column() {
      FinderRowView({
        name: item.name,
        fileId: item.fileId,
        fileSize: item.size,
        isImage: !item.isFolder && item.kind === 'image',
        iconRes: this.kindIcon(item.kind),
        iconCol: this.kindColor(item.kind),
        statusText: this.statusBadgeText(item),
        statusCol: this.statusBadgeColor(item),
        metaText: item.isFolder ? (item.childCount + ' 项') : this.sizeLabel(item.size),
        timeText: item.isFolder ? '—' : this.shortTime(item.updatedAt),
        selected: this.selectedKey === item.key
      })
    }
    .width('100%')
    .onClick(() => this.handleItemTap(item))
    .onMouse((ev: MouseEvent) => {
      if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
        this.openItemMenu(item);
      }
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      this.openItemMenu(item);
    }))
    .bindContextMenu(this.activeMenuKey === item.key, this.workspaceItemMenu(item), {
      onDisappear: () => {
        if (this.activeMenuKey === item.key) {
          this.activeMenuKey = '';
        }
      }
    })
  }

  build() {
    Column({ space: 10 }) {
      // 极简 macOS Finder 顶部工具栏：返回 + 面包屑 + 视图切换 + 新增 + 同步 + 右上角设置图标
      Row({ space: 8 }) {
        MacFloat({ radius: 8 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(16)
              .fontColor([this.currentDir !== '' ? ThemeStore.textPrimary(this.textLight) : ThemeStore.textTertiary(this.textLight)])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .opacity(this.currentDir !== '' ? 1 : 0.45)
          .onClick(() => {
            if (this.currentDir !== '') {
              this.navigateUp();
            }
          })
        }

        Row({ space: 4 }) {
          ForEach(breadcrumbsOf(this.currentDir), (seg: BreadcrumbSegment, index: number) => {
            Row({ space: 4 }) {
              if (index > 0) {
                Text('›')
                  .fontSize(14)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
              if (seg.relPath === this.currentDir) {
                Text(index === 0 ? '文件库' : seg.label)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              } else {
                MacFloat({ radius: 6 }) {
                  Text(index === 0 ? '文件库' : seg.label)
                    .fontSize(14)
                    .fontWeight(FontWeight.Normal)
                    .fontColor(ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                    .onClick(() => this.enterDir(seg.relPath))
                }
              }
            }
          }, (seg: BreadcrumbSegment) => seg.relPath + '-' + seg.label)
        }
        .layoutWeight(1)

        if (this.syncConflicts.length > 0 || this.syncOutbox.length > 0) {
          MacFloat({ radius: 10 }) {
            Text(this.headerSyncPillText())
              .fontSize(11)
              .fontColor(this.headerSyncPillColor())
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                if (this.syncConflicts.length > 0) {
                  this.showConflicts = !this.showConflicts;
                } else {
                  this.showSettings = !this.showSettings;
                }
              })
          }
        }

        // macOS 分段视图切换
        Row({ space: 2 }) {
          MacFloat({ radius: 6 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.square_grid_2x2'))
                .fontSize(15)
                .fontColor([this.viewMode === 'grid' ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight)])
            }
            .width(30)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(6)
            .backgroundColor(this.viewMode === 'grid' ? $r('app.color.gnx_surface') : Color.Transparent)
            .onClick(() => {
              this.viewMode = 'grid';
            })
          }

          MacFloat({ radius: 6 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.list_bullet'))
                .fontSize(15)
                .fontColor([this.viewMode === 'list' ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight)])
            }
            .width(30)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(6)
            .backgroundColor(this.viewMode === 'list' ? $r('app.color.gnx_surface') : Color.Transparent)
            .onClick(() => {
              this.viewMode = 'list';
            })
          }
        }
        .padding(2)
        .height(30)
        .borderRadius(8)
        .backgroundColor(ThemeStore.navBg(this.themeId))

        MacFloat({ radius: 8 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(16)
              .fontColor([ThemeStore.textPrimary(this.textLight)])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .bindMenu(this.addActionsMenu())
        }

        MacFloat({ radius: 8 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.arrow_2_circlepath'))
              .rotate({ angle: this.syncBusy ? 360 : 0 })
              .animation(this.syncBusy ? { duration: 900, iterations: -1, curve: Curve.Linear } : { duration: 0 })
              .fontSize(16)
              .fontColor([this.syncBusy ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight)])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => this.runSyncNow())
        }

        MacFloat({ radius: 8 }) {
          Row() {
            SymbolGlyph(this.showSettings ? $r('sys.symbol.gearshape_fill') : $r('sys.symbol.gearshape'))
              .fontSize(16)
              .fontColor([this.showSettings ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight)])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.showSettings = !this.showSettings;
          })
        }
      }
      .width('100%')
      .margin({ top: 20 })

      // 轻量筛选 / 排序 / 搜索条
      Row({ space: 10 }) {
        Row({ space: 8 }) {
          MacFloat({ radius: 6 }) {
            Text('全部')
              .fontSize(13)
              .fontWeight(this.statusFilter === 'all' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.statusFilter === 'all' ? ThemeStore.textPrimary(this.textLight) : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .borderRadius(6)
              .onClick(() => {
                this.statusFilter = 'all';
                this.recomputeWorkspaceView();
              })
          }
          MacFloat({ radius: 6 }) {
            Text('已同步')
              .fontSize(13)
              .fontWeight(this.statusFilter === 'synced' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.statusFilter === 'synced' ? $r('app.color.gnx_success') : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .borderRadius(6)
              .onClick(() => {
                this.statusFilter = 'synced';
                this.recomputeWorkspaceView();
              })
          }
          MacFloat({ radius: 6 }) {
            Text('未同步')
              .fontSize(13)
              .fontWeight(this.statusFilter === 'unsynced' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.statusFilter === 'unsynced' ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .borderRadius(6)
              .onClick(() => {
                this.statusFilter = 'unsynced';
                this.recomputeWorkspaceView();
              })
          }
          MacFloat({ radius: 6 }) {
            Text('冲突')
              .fontSize(13)
              .fontWeight(this.statusFilter === 'conflict' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.statusFilter === 'conflict' ? $r('app.color.gnx_error') : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .borderRadius(6)
              .onClick(() => {
                this.statusFilter = 'conflict';
                this.recomputeWorkspaceView();
              })
          }
        }

        Blank()

        MacFloat({ radius: 6 }) {
          Text(this.sortLabel() + ' ▾')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(6)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .bindMenu(this.sortMenu())
        }

        TextInput({ placeholder: '搜索', text: this.searchQuery })
          .width(152)
          .height(30)
          .fontSize(11)
          .placeholderFont({ size: 11 })
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(8)
          .onChange((v: string) => {
            this.searchQuery = v;
            this.recomputeWorkspaceView();
          })
      }
      .width('100%')

      if (this.message !== '') {
        Text(this.message)
          .fontSize(12)
          .fontColor(this.messageIsError ? $r('app.color.gnx_error') : ThemeStore.textTertiary(this.textLight))
          .width('100%')
      }

      if (this.clipboard !== null) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.text_clipboard'))
            .fontSize(14)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('已复制：' + this.clipboard.name)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.chip('粘贴到此处', ThemeStore.accent(this.themeId), () => this.pasteClipboardToDir(this.currentDir))
          this.chip('清空', ThemeStore.textTertiary(this.textLight), () => {
            FileClipboardStore.clear();
            this.clipboard = null;
          })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(10)
        .backgroundColor($r('app.color.gnx_glass_surface'))
        .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
      }

      if (this.creatingFolder) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.folder_badge_plus'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          TextInput({
            placeholder: '输入文件夹名（' + (this.createFolderParent === '' ? '根目录' : this.createFolderParent) + '）',
            text: this.newFolderInput
          })
            .layoutWeight(1)
            .height(30)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(6)
            .onChange((v: string) => {
              this.newFolderInput = v;
            })
          this.chip('创建', ThemeStore.accent(this.themeId), () => this.confirmCreateFolder())
          this.chip('取消', ThemeStore.textTertiary(this.textLight), () => {
            this.creatingFolder = false;
          })
        }
        .width('100%')
        .padding(8)
        .borderRadius(10)
        .backgroundColor($r('app.color.gnx_glass_surface'))
        .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
      }

      if (this.showSettings) {
        this.settingsPanel()
      }

      this.conflictsPanel()

      if (this.versionsForId !== '') {
        GlassCard() {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('历史版本 · ' + this.versionsForName)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .layoutWeight(1)
              this.chip('收起', ThemeStore.textTertiary(this.textLight), () => {
                this.versionsForId = '';
                this.versions = [];
              })
            }
            .width('100%')

            if (this.versions.length === 0) {
              Text('暂无历史版本（首次覆盖更新后才会产生）')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .width('100%')
            } else {
              ForEach(this.versions, (v: VersionMeta) => {
                Row({ space: 8 }) {
                  Text('v' + v.rev)
                    .fontSize(11)
                    .fontColor(ThemeStore.textPrimary(this.textLight))
                    .width(32)
                  Text(this.sizeLabel(v.size) + ' · ' + this.shortTime(v.updatedAt) + ' · SHA ' + this.shaShort(v.sha256))
                    .fontSize(11)
                    .fontColor(ThemeStore.textTertiary(this.textLight))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  this.chip('下载', ThemeStore.accent(this.themeId),
                    () => this.downloadVersion(this.versionsForId, this.versionsForName, v.rev))
                }
                .width('100%')
                .constraintSize({ minHeight: 28 })
                .padding({ left: 8, right: 6 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
              }, (v: VersionMeta) => this.versionsForId + '-' + v.rev + '-' + v.sha256)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }

      // 统一 Finder 窗口画布：自适应占满窗口剩余高度 + 底部固定单行详情栏
      Column({ space: 0 }) {
        Scroll() {
          Column() {
            if (this.loading) {
              Text('正在加载工作区…')
                .fontSize(13)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .margin({ top: 48, bottom: 48 })
            } else if (this.workspaceItems.length === 0) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(40)
                  .fontColor([ThemeStore.textTertiary(this.textLight)])
                Text(this.searchQuery !== '' || this.statusFilter !== 'all' ? '没有匹配的条目' : '空文件夹')
                  .fontSize(14)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
              }
              .width('100%')
              .padding({ top: 48, bottom: 48 })
              .alignItems(HorizontalAlign.Center)
              .onMouse((ev: MouseEvent) => {
                if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
                  this.openBlankContextMenu();
                }
              })
              .gesture(LongPressGesture({ repeat: false }).onAction(() => {
                this.openBlankContextMenu();
              }))
              .bindContextMenu(this.showBlankMenu, this.blankWorkspaceMenu(), {
                onDisappear: () => {
                  this.showBlankMenu = false;
                }
              })
            } else if (this.viewMode === 'grid') {
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Start }) {
                ForEach(this.workspaceItems, (item: WorkspaceItem) => {
                  this.workspaceIconTile(item)
                }, (item: WorkspaceItem) => item.key + '-' + item.syncStatus + '-' + item.rev + '-' +
                  item.size + '-' + item.childCount + '-' + item.unsyncedCount + '-' + item.conflictCount)
              }
              .width('100%')
            } else {
              Column({ space: 0 }) {
                ForEach(this.workspaceItems, (item: WorkspaceItem) => {
                  this.workspaceListRow(item)
                }, (item: WorkspaceItem) => item.key + '-' + item.syncStatus + '-' + item.rev + '-' +
                  item.size)
              }
              .width('100%')
            }
          }
          .width('100%')
          .constraintSize({ minHeight: '100%' })
          .padding(14)
          .onClick(() => {
            // 点击空白区域时同步取消选中、详情与已打开的上下文菜单（条目点击由自身消费）
            this.clearWorkspaceSelection();
          })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        Divider()
          .height(0.5)
          .color($r('app.color.gnx_separator'))

        // Finder 底部单行状态/详情栏（直连响应式 @State，绝不经由多参数 @Builder 缓存失效）
        Row({ space: 10 }) {
          if (this.detailItem !== null) {
            Row({ space: 10 }) {
              SymbolGlyph(this.kindIcon(this.detailItem.kind))
                .fontSize(16)
                .fontColor([this.kindColor(this.detailItem.kind)])
              Text(this.detailItem.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.detailItem.isFolder
                ? ('文件夹 · ' + this.detailItem.childCount + ' 项 · 已同步 ' + this.detailItem.syncedCount +
                  (this.detailItem.unsyncedCount > 0 ? ' · 未同步 ' + this.detailItem.unsyncedCount : '') +
                  (this.detailItem.conflictCount > 0 ? ' · 冲突 ' + this.detailItem.conflictCount : ''))
                : (this.kindLabel(this.detailItem.kind) + ' · ' + this.sizeLabel(this.detailItem.size) +
                  (this.detailItem.rev > 0 ? ' · v' + this.detailItem.rev : '') +
                  ' · ' + this.statusBadgeText(this.detailItem) +
                  ' · ' + this.shortTime(this.detailItem.updatedAt) +
                  (this.detailItem.sha256 !== '' ? ' · SHA ' + this.shaShort(this.detailItem.sha256) : '')))
                .fontSize(12)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)

              if (this.detailItem.isFolder) {
                MacFloat({ radius: 6 }) {
                  Text('打开 ›')
                    .fontSize(12)
                    .fontColor(ThemeStore.accent(this.themeId))
                    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                    .onClick(() => {
                      if (this.detailItem !== null) {
                        this.enterDir(this.detailItem.relPath);
                      }
                    })
                }
                MacFloat({ radius: 6 }) {
                  Text('删除')
                    .fontSize(12)
                    .fontColor($r('app.color.gnx_error'))
                    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                    .onClick(() => {
                      if (this.detailItem !== null) {
                        this.confirmDeleteItem(this.detailItem);
                      }
                    })
                }
              } else if (this.detailItem.fileId !== '') {
                MacFloat({ radius: 6 }) {
                  Text('下载')
                    .fontSize(12)
                    .fontColor(ThemeStore.accent(this.themeId))
                    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                    .onClick(() => {
                      if (this.detailItem !== null) {
                        this.downloadWorkspaceFile(this.detailItem);
                      }
                    })
                }
                MacFloat({ radius: 6 }) {
                  Text('版本')
                    .fontSize(12)
                    .fontColor(ThemeStore.textSecondary(this.textLight))
                    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                    .onClick(() => {
                      if (this.detailItem !== null) {
                        this.loadVersionsById(this.detailItem.fileId, this.detailItem.name);
                      }
                    })
                }
              }
              MacFloat({ radius: 6 }) {
                Text('操作')
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                  .onClick(() => {
                    if (this.detailItem !== null) {
                      this.openItemMenu(this.detailItem);
                    }
                  })
              }
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)
          } else {
            Row({ space: 10 }) {
              Text(this.bottomTotal + ' 项 · 已同步 ' + this.bottomSynced + ' · 未同步 ' + this.bottomUnsynced +
                (this.syncConfig.folderLabel !== '' ? ' · ' + this.syncConfig.folderLabel : ''))
                .fontSize(12)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              MacFloat({ radius: 6 }) {
                Text('刷新')
                  .fontSize(12)
                  .fontColor(ThemeStore.textSecondary(this.textLight))
                  .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                  .onClick(() => this.refreshWorkspace(true))
              }
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 34 })
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .onMouse((ev: MouseEvent) => {
          if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
            this.openBlankContextMenu();
          }
        })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          this.openBlankContextMenu();
        }))
        .bindContextMenu(this.showBlankMenu, this.blankWorkspaceMenu(), {
          onDisappear: () => {
            this.showBlankMenu = false;
          }
        })
      }
      .width('100%')
      .layoutWeight(1)
      .borderRadius(12)
      .backgroundEffect(ThemeStore.buildGlassEffect(
        this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
        this.wallpaperUri, this.wallpaperLumaDark))
      .linearGradient(ThemeStore.glassGradient(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .border(ThemeStore.glassBorder(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 20, right: 20, bottom: 20 })
    .onClick(() => this.dismissMenus())
  }
}
