import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { GlassCard } from '../components/GlassCard';
import { StorageClient, FileMeta, DownloadResult } from '../net/StorageClient';
import { StorageClientChunked, UploadConflictError, VersionMeta } from '../net/StorageClient';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';
import { FileBaselineStore, FileConflictRecord, FileConflictStore, FileOutboxOp, FileOutboxStore,
  FileSyncBaseline, FolderSyncConfig, FolderSyncEngine, FolderSyncSummary } from '../model/FolderSync';
import { folderDisplayNameFromUri, LocalFileEntry, normalizeRelPath,
  tryPersistFolderUri } from '../model/SyncFolderFs';
import { BreadcrumbSegment, breadcrumbsOf, buildWorkspaceItems, FileClipboardItem,
  WorkspaceItem } from '../model/FileWorkspace';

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

  @State files: FileMeta[] = [];
  @State localFiles: LocalFileEntry[] = [];
  @State localDirs: string[] = [];
  @State baselines: FileSyncBaseline[] = [];
  @State syncOutbox: FileOutboxOp[] = [];
  @State syncConflicts: FileConflictRecord[] = [];
  @State syncConfig: FolderSyncConfig = new FolderSyncConfig();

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

  aboutToAppear(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.folderInput = this.syncConfig.rootDir;
    this.refreshWorkspace(true);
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

  private reloadSyncStores(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.baselines = FileBaselineStore.load();
    this.syncOutbox = FileOutboxStore.load();
    this.syncConflicts = FileConflictStore.load();
    if (this.syncConflicts.length === 0) {
      this.showConflicts = false;
    }
  }

  private refreshLocalSnapshot(): void {
    this.reloadSyncStores();
    FolderSyncEngine.readLocalSnapshot(this.ctx()).then((snap) => {
      this.localFiles = snap.files;
      this.localDirs = snap.dirs;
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
      if (this.messageIsError) {
        this.message = '';
        this.messageIsError = false;
      }
    }).catch((err: Error) => {
      this.loading = false;
      this.files = [];
      this.showMessage('未连接云端存储（仅展示本地目录）：' + err.message, true);
    });
  }

  private currentItems(): WorkspaceItem[] {
    return buildWorkspaceItems(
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
  }

  private enterDir(relDir: string): void {
    this.currentDir = normalizeRelPath(relDir);
    this.selectedKey = '';
    this.activeMenuKey = '';
    this.detailItem = null;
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
    this.clipboard = new FileClipboardItem(item.relPath, item.name, item.fileId, isRemoteOnly, item.size);
    this.showMessage('已复制「' + item.name + '」—— 进入目标文件夹或右键文件夹选择「粘贴」', false);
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

  private confirmDeleteItem(item: WorkspaceItem): void {
    const scopeHint: string = item.fileId !== ''
      ? '将同步删除本地副本、云端文件及历史版本，该操作不可恢复。'
      : '将从本地同步目录删除该待同步文件，该操作不可恢复。';
    this.getUIContext().showAlertDialog({
      title: '删除文件',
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
          FolderSyncEngine.deleteWorkspaceFile(this.ctx(), item.relPath, item.fileId).then(() => {
            if (this.versionsForId === item.fileId) {
              this.versionsForId = '';
              this.versions = [];
            }
            if (this.detailItem !== null && this.detailItem.key === item.key) {
              this.detailItem = null;
            }
            if (this.clipboard !== null && this.clipboard.relPath === item.relPath) {
              this.clipboard = null;
            }
            this.showMessage('已删除：' + item.name, false);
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
      return $r('app.color.gnx_accent');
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
    return $r('app.color.gnx_text_secondary');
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
        return $r('app.color.gnx_accent');
      }
      return item.childCount > 0 ? $r('app.color.gnx_success') : $r('app.color.gnx_text_tertiary');
    }
    if (item.syncStatus === 'synced') {
      return $r('app.color.gnx_success');
    }
    if (item.syncStatus === 'pending') {
      return $r('app.color.gnx_accent');
    }
    if (item.syncStatus === 'remote_only') {
      return $r('app.color.gnx_text_secondary');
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
      return $r('app.color.gnx_accent');
    }
    if (!this.syncConfig.enabled) {
      return $r('app.color.gnx_text_tertiary');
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

  @Builder
  chip(label: string, color: ResourceColor, onTap: () => void) {
    Row() {
      Text(label)
        .fontSize(11)
        .fontColor(color)
    }
    .padding({ left: 10, right: 10 })
    .height(26)
    .justifyContent(FlexAlign.Center)
    .borderRadius(13)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
    .onClick(onTap)
  }

  @Builder
  addActionsMenu() {
    Menu() {
      MenuItem({ content: '新建文件夹' })
        .onClick(() => {
          this.openCreateFolder(this.currentDir);
        })
      MenuItem({ content: '导入文件到当前目录（自动同步）' })
        .onClick(() => {
          this.importToSyncFolder(this.currentDir);
        })
      MenuItem({ content: '单文件分块上传到云端' })
        .onClick(() => {
          this.uploadStreamFromPicker('', -1);
        })
      if (this.clipboard !== null) {
        MenuItem({ content: '粘贴「' + this.clipboard.name + '」到当前目录' })
          .contentFontColor($r('app.color.gnx_accent'))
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
        MenuItem({ content: '粘贴「' + this.clipboard.name + '」到当前目录' })
          .contentFontColor($r('app.color.gnx_accent'))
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
      MenuItem({ content: '导入文件到当前目录' })
        .onClick(() => {
          this.showBlankMenu = false;
          this.importToSyncFolder(this.currentDir);
        })
      MenuItem({ content: '刷新工作区' })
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
        MenuItem({ content: '打开文件夹' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.enterDir(item.relPath);
          })
        if (this.clipboard !== null) {
          MenuItem({ content: '粘贴「' + this.clipboard.name + '」到此文件夹' })
            .contentFontColor($r('app.color.gnx_accent'))
            .onClick(() => {
              this.activeMenuKey = '';
              this.pasteClipboardToDir(item.relPath);
            })
        }
        MenuItem({ content: '导入文件到此文件夹' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.importToSyncFolder(item.relPath);
          })
        MenuItem({ content: '在此处新建子文件夹' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.openCreateFolder(item.relPath);
          })
      } else {
        if (item.fileId !== '') {
          MenuItem({ content: '下载到本地' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.downloadWorkspaceFile(item);
            })
        }
        MenuItem({ content: '复制（粘贴到另一文件夹）' })
          .onClick(() => {
            this.activeMenuKey = '';
            this.copyWorkspaceFile(item);
          })
        if (this.clipboard !== null) {
          MenuItem({ content: '粘贴「' + this.clipboard.name + '」到当前目录' })
            .contentFontColor($r('app.color.gnx_accent'))
            .onClick(() => {
              this.activeMenuKey = '';
              this.pasteClipboardToDir(this.currentDir);
            })
        }
        if (item.fileId !== '') {
          MenuItem({ content: '更新版本（分块上传）' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.uploadStreamFromPicker(item.fileId, item.rev);
            })
          MenuItem({ content: this.versionsForId === item.fileId ? '收起历史版本' : '历史版本' })
            .onClick(() => {
              this.activeMenuKey = '';
              this.loadVersionsById(item.fileId, item.name);
            })
        }
        if (item.syncStatus === 'pending') {
          MenuItem({ content: '立即同步上传' })
            .contentFontColor($r('app.color.gnx_accent'))
            .onClick(() => {
              this.activeMenuKey = '';
              this.runSyncNow();
            })
        }
        if (item.conflict !== null) {
          MenuItem({ content: '解决同步冲突' })
            .contentFontColor($r('app.color.gnx_error'))
            .onClick(() => {
              this.activeMenuKey = '';
              this.showConflicts = true;
            })
        }
        MenuItem({ content: '属性详情' })
          .onClick(() => {
            this.activeMenuKey = '';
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
            .fontColor([$r('app.color.gnx_accent')])
          Column({ space: 2 }) {
            Text('文件库同步设置 · ' + this.syncConfig.folderLabel)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .width('100%')
            Text(this.syncConfig.rootDir === '' ? '未设置目录' : this.syncConfig.rootDir)
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.syncConfig.enabled })
            .selectedColor($r('app.color.gnx_accent'))
            .onChange((isOn: boolean) => this.toggleSyncEnabled(isOn))
        }
        .width('100%')

        Row({ space: 8 }) {
          this.chip('选择系统目录', $r('app.color.gnx_accent'), () => this.pickFolder())
          this.chip(this.editingFolder ? '收起路径' : '自定义路径', $r('app.color.gnx_text_secondary'), () => {
            this.editingFolder = !this.editingFolder;
            this.folderInput = this.syncConfig.rootDir;
          })
          this.chip('扫描目录', $r('app.color.gnx_text_secondary'), () => this.scanSyncFolder())
          this.chip(this.syncBusy ? '同步中…' : '立即同步', $r('app.color.gnx_accent'), () => this.runSyncNow())
        }
        .width('100%')

        if (this.editingFolder) {
          Column({ space: 8 }) {
            TextInput({ placeholder: '输入应用沙箱或授权目录路径（file://...）', text: this.folderInput })
              .height(34)
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_primary'))
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .borderRadius(8)
              .onChange((v: string) => {
                this.folderInput = v;
              })
            Row({ space: 8 }) {
              this.chip('保存路径', $r('app.color.gnx_accent'),
                () => this.applyFolderPath(this.folderInput, '自定义同步目录'))
              this.chip('恢复默认目录', $r('app.color.gnx_text_tertiary'),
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
          .fontColor($r('app.color.gnx_text_tertiary'))
          .width('100%')

        if (this.syncOutbox.length > 0) {
          Column({ space: 6 }) {
            Text('离线同步队列（断网保留，联网/同步自动排空）')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_accent'))
              .width('100%')
            ForEach(this.syncOutbox, (op: FileOutboxOp) => {
              Row({ space: 8 }) {
                Text(op.kind === 'upload' ? '↑' : '✕')
                  .fontSize(11)
                  .fontColor(op.kind === 'upload' ? $r('app.color.gnx_accent') : $r('app.color.gnx_error'))
                  .width(14)
                Text(op.relPath)
                  .fontSize(10)
                  .fontColor($r('app.color.gnx_text_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(op.attempts > 0 ? '重试 ' + op.attempts : '待同步')
                  .fontSize(10)
                  .fontColor($r('app.color.gnx_text_tertiary'))
              }
              .width('100%')
            }, (op: FileOutboxOp) => op.opId + '-' + op.kind + '-' + op.attempts + '-' + op.localSha256)
          }
          .width('100%')
          .padding(8)
          .borderRadius(8)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_error'))
              .layoutWeight(1)
            this.chip('收起', $r('app.color.gnx_text_tertiary'), () => {
              this.showConflicts = false;
            })
          }
          .width('100%')

          ForEach(this.syncConflicts, (c: FileConflictRecord) => {
            Column({ space: 6 }) {
              Text(c.relPath + ' · ' + this.conflictTypeLabel(c.kind))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 6 }) {
                if (c.kind === 'both_modified') {
                  this.chip('保留副本并拉取远端', $r('app.color.gnx_accent'),
                    () => this.resolveSyncConflict(c, 'save_copy'))
                  this.chip('本地覆盖远端', $r('app.color.gnx_text_secondary'),
                    () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('远端覆盖本地', $r('app.color.gnx_text_tertiary'),
                    () => this.resolveSyncConflict(c, 'use_remote'))
                } else if (c.kind === 'remote_deleted') {
                  this.chip('重新上传本地', $r('app.color.gnx_accent'),
                    () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('删除本地副本', $r('app.color.gnx_error'),
                    () => this.resolveSyncConflict(c, 'drop_local'))
                } else {
                  this.chip('拉回远端新版', $r('app.color.gnx_accent'),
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
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .alignItems(HorizontalAlign.Start)
          }, (c: FileConflictRecord) => c.id + '-' + c.kind + '-' + c.remoteRev)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }

  @Builder
  workspaceGridCard(item: WorkspaceItem) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        SymbolGlyph(this.kindIcon(item.kind))
          .fontSize(28)
          .fontColor([this.kindColor(item.kind)])
        Blank()
        Text(this.statusBadgeText(item))
          .fontSize(9)
          .fontColor(this.statusBadgeColor(item))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
        Row() {
          SymbolGlyph($r('sys.symbol.more'))
            .fontSize(14)
            .fontColor([$r('app.color.gnx_text_tertiary')])
        }
        .width(24)
        .height(24)
        .justifyContent(FlexAlign.Center)
        .borderRadius(12)
        .onClick(() => {
          this.selectedKey = item.key;
          this.activeMenuKey = item.key;
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(item.name)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.gnx_text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .constraintSize({ minHeight: 32 })

      Text(item.isFolder
        ? (item.childCount + ' 项' + (item.syncedCount > 0 ? ' · ✓' + item.syncedCount : '') +
          (item.unsyncedCount > 0 ? ' · ↑' + item.unsyncedCount : ''))
        : (this.sizeLabel(item.size) + (item.rev > 0 ? ' · v' + item.rev : ' · 待分配版本')))
        .fontSize(10)
        .fontColor($r('app.color.gnx_text_tertiary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width(164)
    .padding(12)
    .margin({ right: 10, bottom: 10 })
    .borderRadius(14)
    .backgroundColor($r('app.color.gnx_glass_surface'))
    .border({
      width: this.selectedKey === item.key ? 1.5 : 1,
      color: this.selectedKey === item.key ? $r('app.color.gnx_accent') : $r('app.color.gnx_glass_border')
    })
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      if (item.isFolder) {
        this.enterDir(item.relPath);
      } else {
        this.selectedKey = item.key;
      }
    })
    .onMouse((ev: MouseEvent) => {
      if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
        this.selectedKey = item.key;
        this.activeMenuKey = item.key;
      }
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      this.selectedKey = item.key;
      this.activeMenuKey = item.key;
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
    Row({ space: 10 }) {
      SymbolGlyph(this.kindIcon(item.kind))
        .fontSize(22)
        .fontColor([this.kindColor(item.kind)])
      Column({ space: 2 }) {
        Text(item.name)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.gnx_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(item.isFolder
          ? ('文件夹 · ' + item.childCount + ' 项')
          : (this.kindLabel(item.kind) + ' · ' + this.sizeLabel(item.size) +
            (item.rev > 0 ? ' · v' + item.rev : '') + ' · ' + this.shortTime(item.updatedAt)))
          .fontSize(10)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text(this.statusBadgeText(item))
        .fontSize(10)
        .fontColor(this.statusBadgeColor(item))
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .borderRadius(10)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))

      Row() {
        SymbolGlyph($r('sys.symbol.more'))
          .fontSize(16)
          .fontColor([$r('app.color.gnx_text_tertiary')])
      }
      .width(28)
      .height(28)
      .justifyContent(FlexAlign.Center)
      .borderRadius(14)
      .onClick(() => {
        this.selectedKey = item.key;
        this.activeMenuKey = item.key;
      })
    }
    .width('100%')
    .padding({ left: 12, right: 10, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor($r('app.color.gnx_glass_surface'))
    .border({
      width: this.selectedKey === item.key ? 1.5 : 1,
      color: this.selectedKey === item.key ? $r('app.color.gnx_accent') : $r('app.color.gnx_glass_border')
    })
    .onClick(() => {
      if (item.isFolder) {
        this.enterDir(item.relPath);
      } else {
        this.selectedKey = item.key;
      }
    })
    .onMouse((ev: MouseEvent) => {
      if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
        this.selectedKey = item.key;
        this.activeMenuKey = item.key;
      }
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      this.selectedKey = item.key;
      this.activeMenuKey = item.key;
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
    Column({ space: 12 }) {
      // 顶部标题栏 + 视图切换 / 新增 / 立即同步 / 右上角设置菜单
      Row({ space: 8 }) {
        Text('文件库')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.gnx_text_primary'))

        Row() {
          Text(this.headerSyncPillText())
            .fontSize(10)
            .fontColor(this.headerSyncPillColor())
        }
        .padding({ left: 8, right: 8 })
        .height(24)
        .justifyContent(FlexAlign.Center)
        .borderRadius(12)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          if (this.syncConflicts.length > 0) {
            this.showConflicts = !this.showConflicts;
          } else {
            this.showSettings = !this.showSettings;
          }
        })

        Blank()

        Row({ space: 4 }) {
          SymbolGlyph(this.viewMode === 'grid' ? $r('sys.symbol.list_bullet') : $r('sys.symbol.square_grid_2x2'))
            .fontSize(14)
            .fontColor([$r('app.color.gnx_text_secondary')])
          Text(this.viewMode === 'grid' ? '列表' : '网格')
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .padding({ left: 10, right: 10 })
        .height(30)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.viewMode = this.viewMode === 'grid' ? 'list' : 'grid';
        })

        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(13)
            .fontColor([$r('app.color.gnx_accent')])
          Text(this.busy ? this.busyLabel : '新增')
            .fontSize(11)
            .fontColor($r('app.color.gnx_accent'))
        }
        .padding({ left: 10, right: 10 })
        .height(30)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .bindMenu(this.addActionsMenu())

        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_2_circlepath'))
            .fontSize(13)
            .fontColor([$r('app.color.gnx_accent')])
          Text(this.syncBusy ? '同步中' : '同步')
            .fontSize(11)
            .fontColor($r('app.color.gnx_accent'))
        }
        .padding({ left: 10, right: 10 })
        .height(30)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.runSyncNow())

        Row() {
          SymbolGlyph(this.showSettings ? $r('sys.symbol.gearshape_fill') : $r('sys.symbol.gearshape'))
            .fontSize(15)
            .fontColor([this.showSettings ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary')])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.showSettings = !this.showSettings;
        })
      }
      .width('100%')
      .margin({ top: 24 })

      // 面包屑导航与返回上级
      Row({ space: 6 }) {
        if (this.currentDir !== '') {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(13)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.navigateUp())
        }

        ForEach(breadcrumbsOf(this.currentDir), (seg: BreadcrumbSegment, index: number) => {
          Row({ space: 4 }) {
            if (index > 0) {
              Text('›')
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_tertiary'))
            }
            Text(seg.label)
              .fontSize(12)
              .fontWeight(seg.relPath === this.currentDir ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(seg.relPath === this.currentDir
                ? $r('app.color.gnx_text_primary') : $r('app.color.gnx_accent'))
              .onClick(() => this.enterDir(seg.relPath))
          }
        }, (seg: BreadcrumbSegment) => seg.relPath + '-' + seg.label)

        Blank()
        Text(this.currentItems().length + ' 项 · 长按或右键条目打开菜单')
          .fontSize(10)
          .fontColor($r('app.color.gnx_text_tertiary'))
      }
      .width('100%')

      // 筛选、排序与名称搜索条
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Row({ space: 6 }) {
          this.chip('全部', this.statusFilter === 'all' ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary'),
            () => { this.statusFilter = 'all'; })
          this.chip('已同步', this.statusFilter === 'synced' ? $r('app.color.gnx_success') : $r('app.color.gnx_text_secondary'),
            () => { this.statusFilter = 'synced'; })
          this.chip('未同步', this.statusFilter === 'unsynced' ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary'),
            () => { this.statusFilter = 'unsynced'; })
          this.chip('冲突', this.statusFilter === 'conflict' ? $r('app.color.gnx_error') : $r('app.color.gnx_text_secondary'),
            () => { this.statusFilter = 'conflict'; })
        }
        .margin({ right: 12, bottom: 6 })

        Row({ space: 6 }) {
          this.chip('名称', this.sortBy === 'name' ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_tertiary'),
            () => { this.sortBy = 'name'; })
          this.chip('时间', this.sortBy === 'time' ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_tertiary'),
            () => { this.sortBy = 'time'; })
          this.chip('大小', this.sortBy === 'size' ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_tertiary'),
            () => { this.sortBy = 'size'; })
        }
        .margin({ right: 12, bottom: 6 })

        TextInput({ placeholder: '筛选当前目录…', text: this.searchQuery })
          .width(180)
          .height(28)
          .fontSize(11)
          .fontColor($r('app.color.gnx_text_primary'))
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .borderRadius(14)
          .margin({ bottom: 6 })
          .onChange((v: string) => {
            this.searchQuery = v;
          })
      }
      .width('100%')

      if (this.message !== '') {
        Text(this.message)
          .fontSize(11)
          .fontColor(this.messageIsError ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
          .width('100%')
      }

      // 剪贴板跨目录粘贴提示条
      if (this.clipboard !== null) {
        GlassCard() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.text_clipboard'))
              .fontSize(16)
              .fontColor([$r('app.color.gnx_accent')])
            Text('已复制：' + this.clipboard.name + '（可进入任意文件夹粘贴，或右键目标文件夹）')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_primary'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            this.chip('粘贴到当前目录', $r('app.color.gnx_accent'), () => this.pasteClipboardToDir(this.currentDir))
            this.chip('清空', $r('app.color.gnx_text_tertiary'), () => {
              this.clipboard = null;
            })
          }
          .width('100%')
        }
      }

      // 新建文件夹内联输入框
      if (this.creatingFolder) {
        GlassCard() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.folder_badge_plus'))
              .fontSize(18)
              .fontColor([$r('app.color.gnx_accent')])
            TextInput({
              placeholder: '输入新建文件夹名（位于 ' +
                (this.createFolderParent === '' ? '根目录' : this.createFolderParent) + '）',
              text: this.newFolderInput
            })
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_primary'))
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .borderRadius(8)
              .onChange((v: string) => {
                this.newFolderInput = v;
              })
            this.chip('创建', $r('app.color.gnx_accent'), () => this.confirmCreateFolder())
            this.chip('取消', $r('app.color.gnx_text_tertiary'), () => {
              this.creatingFolder = false;
            })
          }
          .width('100%')
        }
      }

      // 右上角「设置」菜单展开面板（默认折叠）
      if (this.showSettings) {
        this.settingsPanel()
      }

      // 同步冲突处理面板
      this.conflictsPanel()

      // 属性详情浮层卡片（上下文菜单点击「属性详情」展示）
      if (this.detailItem !== null) {
        GlassCard() {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              SymbolGlyph(this.kindIcon(this.detailItem.kind))
                .fontSize(18)
                .fontColor([this.kindColor(this.detailItem.kind)])
              Text(this.detailItem.name + ' · 属性')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
                .layoutWeight(1)
              this.chip('关闭', $r('app.color.gnx_text_tertiary'), () => {
                this.detailItem = null;
              })
            }
            .width('100%')
            Text('相对路径：' + this.detailItem.relPath + ' · 种类：' + this.kindLabel(this.detailItem.kind) +
              ' · 状态：' + this.statusBadgeText(this.detailItem))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_secondary'))
              .width('100%')
            Text('大小：' + this.sizeLabel(this.detailItem.size) +
              (this.detailItem.rev > 0 ? ' · 版本：v' + this.detailItem.rev : '') +
              ' · 更新时间：' + this.shortTime(this.detailItem.updatedAt) +
              ' · SHA ' + this.shaShort(this.detailItem.sha256))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }

      // 历史版本展开卡片（上下文菜单点击「历史版本」展示）
      if (this.versionsForId !== '') {
        GlassCard() {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('历史版本 · ' + this.versionsForName)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
                .layoutWeight(1)
              this.chip('收起', $r('app.color.gnx_text_tertiary'), () => {
                this.versionsForId = '';
                this.versions = [];
              })
            }
            .width('100%')

            if (this.versions.length === 0) {
              Text('暂无历史版本（首次覆盖更新后才会产生）')
                .fontSize(10)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .width('100%')
            } else {
              ForEach(this.versions, (v: VersionMeta) => {
                Row({ space: 8 }) {
                  Text('v' + v.rev)
                    .fontSize(10)
                    .fontColor($r('app.color.gnx_text_primary'))
                    .width(32)
                  Text(this.sizeLabel(v.size) + ' · ' + this.shortTime(v.updatedAt) + ' · SHA ' + this.shaShort(v.sha256))
                    .fontSize(10)
                    .fontColor($r('app.color.gnx_text_tertiary'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  this.chip('下载', $r('app.color.gnx_accent'),
                    () => this.downloadVersion(this.versionsForId, this.versionsForName, v.rev))
                }
                .width('100%')
                .constraintSize({ minHeight: 28 })
                .padding({ left: 8, right: 6 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
              }, (v: VersionMeta) => this.versionsForId + '-' + v.rev + '-' + v.sha256)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }

      // 主工作区内容（网格 / 列表 / 空目录）
      if (this.loading) {
        Text('正在加载工作区…')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 24 })
      } else if (this.currentItems().length === 0) {
        Column() {
          GlassCard() {
            Column({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(32)
                .fontColor([$r('app.color.gnx_accent')])
              Text(this.searchQuery !== '' || this.statusFilter !== 'all' ? '没有匹配的条目' : '当前目录为空')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
              Text('右键或长按此处可新建文件夹、导入文件或粘贴已复制的文件')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .textAlign(TextAlign.Center)
            }
            .alignItems(HorizontalAlign.Center)
            .width('100%')
            .padding({ top: 18, bottom: 18 })
          }
        }
        .width(340)
        .margin({ top: 18 })
        .onMouse((ev: MouseEvent) => {
          if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
            this.showBlankMenu = true;
          }
        })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          this.showBlankMenu = true;
        }))
        .bindContextMenu(this.showBlankMenu, this.blankWorkspaceMenu(), {
          onDisappear: () => {
            this.showBlankMenu = false;
          }
        })
      } else if (this.viewMode === 'grid') {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Start }) {
          ForEach(this.currentItems(), (item: WorkspaceItem) => {
            this.workspaceGridCard(item)
          }, (item: WorkspaceItem) => item.key + '-' + item.syncStatus + '-' + item.rev + '-' +
            item.size + '-' + (this.selectedKey === item.key) + '-' + (this.activeMenuKey === item.key) +
            '-' + item.childCount + '-' + item.unsyncedCount + '-' + item.conflictCount)
        }
        .width('100%')
      } else {
        Column({ space: 8 }) {
          ForEach(this.currentItems(), (item: WorkspaceItem) => {
            this.workspaceListRow(item)
          }, (item: WorkspaceItem) => item.key + '-' + item.syncStatus + '-' + item.rev + '-' +
            item.size + '-' + (this.selectedKey === item.key) + '-' + (this.activeMenuKey === item.key))
        }
        .width('100%')
      }

      // 空白区右键 / 长按快捷操作条
      Row({ space: 8 }) {
        Text('提示：鼠标右键或触屏长按文件/文件夹打开菜单；点击右上角 ⚙ 管理同步目录')
          .fontSize(10)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .layoutWeight(1)
        this.chip('刷新', $r('app.color.gnx_text_secondary'), () => this.refreshWorkspace(true))
      }
      .width('100%')
      .padding({ top: 6, bottom: 6, left: 10, right: 10 })
      .borderRadius(10)
      .onMouse((ev: MouseEvent) => {
        if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
          this.showBlankMenu = true;
        }
      })
      .gesture(LongPressGesture({ repeat: false }).onAction(() => {
        this.showBlankMenu = true;
      }))
      .bindContextMenu(this.showBlankMenu, this.blankWorkspaceMenu(), {
        onDisappear: () => {
          this.showBlankMenu = false;
        }
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
