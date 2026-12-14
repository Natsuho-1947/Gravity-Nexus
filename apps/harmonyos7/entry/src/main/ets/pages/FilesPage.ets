import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { GlassCard } from '../components/GlassCard';
import { StorageClient, FileMeta, DownloadResult } from '../net/StorageClient';
import { StorageClientChunked, UploadConflictError, VersionMeta } from '../net/StorageClient';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';
import { FileBaselineStore, FileConflictRecord, FileConflictStore, FileOutboxOp, FileOutboxStore,
  FolderSyncConfig, FolderSyncEngine, FolderSyncSummary } from '../model/FolderSync';
import { folderDisplayNameFromUri, tryPersistFolderUri } from '../model/SyncFolderFs';

/**
 * PR #23/#24/Slice 3（Phase 4）：文件库——指定同步文件夹、离线队列、冲突裁决、分块续传与版本历史。
 * 大文件按 512KB 分片流式读取（不整文件进内存）；离线/哈希失败/取消选择均优雅降级。
 */
@Component
export struct FilesPage {
  @StorageLink('gnx_files_tick') @Watch('onFilesTick') filesTick: number = 0;
  @State files: FileMeta[] = [];
  @State loading: boolean = false;
  @State message: string = '';
  @State messageIsError: boolean = false;
  @State busy: boolean = false;
  @State busyLabel: string = '';
  @State versionsForId: string = '';
  @State versions: VersionMeta[] = [];
  @State conflictFileName: string = '';
  @State conflictBaseRev: number = 0;
  @State syncConfig: FolderSyncConfig = new FolderSyncConfig();
  @State syncBaselineCount: number = 0;
  @State syncOutbox: FileOutboxOp[] = [];
  @State syncConflicts: FileConflictRecord[] = [];
  @State syncBusy: boolean = false;
  @State editingFolder: boolean = false;
  @State folderInput: string = '';

  aboutToAppear(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.folderInput = this.syncConfig.rootDir;
    this.reloadSyncState();
    this.refresh();
  }

  private onFilesTick(): void {
    this.reloadSyncState();
    this.refresh();
  }

  private reloadSyncState(): void {
    this.syncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    this.syncBaselineCount = FileBaselineStore.load().length;
    this.syncOutbox = FileOutboxStore.load();
    this.syncConflicts = FileConflictStore.load();
  }

  private ctx(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private showMessage(text: string, isError: boolean): void {
    this.message = text;
    this.messageIsError = isError;
  }

  private refresh(): void {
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
      this.showMessage('无法连接存储服务：' + err.message, true);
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
        this.refresh();
      }).catch((err: Error) => {
        stream.close();
        this.busy = false;
        this.busyLabel = '';
        if (err instanceof UploadConflictError && fileId !== '') {
          // 版本冲突：禁止静默覆盖，等待用户裁决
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
          this.refresh();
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

  // 强制覆盖：必须先拉取服务端最新列表拿到真实最新 rev，不能使用本地旧 this.files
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

  private download(meta: FileMeta): void {
    StorageClient.download(meta.id).then((out: DownloadResult) => {
      FilePickerBridge.saveBytes(this.ctx(), meta.name, out.bytes).then((path: string) => {
        this.showMessage('已下载并校验通过：' + path, false);
      }).catch((err: Error) => {
        this.showMessage('保存失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.showMessage('下载失败：' + err.message, true);
    });
  }

  private downloadVersion(meta: FileMeta, rev: number): void {
    StorageClientChunked.downloadVersion(meta.id, rev).then((out: DownloadResult) => {
      const name: string = meta.name + '-v' + rev;
      FilePickerBridge.saveBytes(this.ctx(), name, out.bytes).then((path: string) => {
        this.showMessage('历史版本 v' + rev + ' 已下载并校验通过：' + path, false);
      }).catch((err: Error) => {
        this.showMessage('保存历史版本失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.showMessage('下载历史版本失败：' + err.message, true);
    });
  }

  private toggleVersions(meta: FileMeta): void {
    if (this.versionsForId === meta.id) {
      this.versionsForId = '';
      this.versions = [];
      return;
    }
    this.versionsForId = meta.id;
    this.versions = [];
    StorageClientChunked.listVersions(meta.id).then((list: VersionMeta[]) => {
      this.versions = list;
    }).catch((err: Error) => {
      this.showMessage('获取版本历史失败：' + err.message, true);
    });
  }

  private confirmDelete(meta: FileMeta): void {
    this.getUIContext().showAlertDialog({
      title: '删除文件',
      message: '确定删除「' + meta.name + '」吗？历史版本也会一并清除，该操作不可恢复。',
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
          StorageClient.remove(meta.id).then(() => {
            this.showMessage('已删除：' + meta.name, false);
            this.versionsForId = '';
            this.refresh();
          }).catch((err: Error) => {
            this.showMessage('删除失败：' + err.message, true);
          });
        }
      }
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
    if (iso.length < 16) {
      return iso;
    }
    return iso.substring(5, 16).replace('T', ' ');
  }

  @Builder
  chip(label: string, color: Resource, onTap: () => void) {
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
  fileRow(meta: FileMeta) {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 12 }) {
          SymbolGlyph($r('sys.symbol.doc_plaintext'))
            .fontSize(20)
            .fontColor([$r('app.color.gnx_accent')])
          Column({ space: 4 }) {
            Text(meta.name)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(this.sizeLabel(meta.size) + ' · v' + meta.rev + ' · ' + this.shortTime(meta.updatedAt) +
              ' · SHA ' + this.shaShort(meta.sha256))
              .fontSize(10)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        Row({ space: 8 }) {
          Blank()
          this.chip('更新', $r('app.color.gnx_accent'), () => this.uploadStreamFromPicker(meta.id, meta.rev))
          this.chip(this.versionsForId === meta.id ? '收起版本' : '版本', $r('app.color.gnx_text_secondary'),
            () => this.toggleVersions(meta))
          this.chip('下载', $r('app.color.gnx_accent'), () => this.download(meta))
          this.chip('删除', $r('app.color.gnx_text_tertiary'), () => this.confirmDelete(meta))
        }
        .width('100%')

        if (this.versionsForId === meta.id) {
          Column({ space: 6 }) {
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
                  this.chip('下载', $r('app.color.gnx_accent'), () => this.downloadVersion(meta, v.rev))
                }
                .width('100%')
                .constraintSize({ minHeight: 28 })
                .padding({ left: 8, right: 6 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
              }, (v: VersionMeta) => meta.id + '-' + v.rev + '-' + v.sha256)
            }
          }
          .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  private toggleSyncEnabled(enabled: boolean): void {
    if (this.syncBusy || enabled === this.syncConfig.enabled) {
      return;
    }
    this.syncBusy = true;
    FolderSyncEngine.setEnabled(this.ctx(), enabled).then((cfg: FolderSyncConfig) => {
      this.syncConfig = cfg;
      this.syncBusy = false;
      this.reloadSyncState();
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
      this.reloadSyncState();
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
      this.reloadSyncState();
      if (!res.enabled) {
        this.showMessage('请先开启「指定同步文件夹」开关', false);
        return;
      }
      if (res.offline) {
        this.showMessage('当前离线：已保留 ' + res.queued + ' 项在离线队列，恢复后自动排空', true);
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
      }
      if (res.queued > 0) {
        parts.push('队列剩余 ' + res.queued);
      }
      this.showMessage('目录同步完成：' + parts.join(' · '), res.conflicts > 0);
      this.refresh();
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.reloadSyncState();
      this.showMessage('目录同步失败：' + err.message, true);
    });
  }

  private importToSyncFolder(): void {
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
      FolderSyncEngine.importStreamToSyncFolder(this.ctx(), stream).then((relPath: string) => {
        stream.close();
        this.syncBusy = false;
        this.reloadSyncState();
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

  // 通过系统文件管理器选择同步目录：保留完整 file:// URI，并尝试 fileShare 持久化授权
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
      // 保留完整 URI，保持编辑面板打开由用户点击「保存路径」确认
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
      this.reloadSyncState();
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
      this.reloadSyncState();
      this.showMessage('冲突已处理：' + c.relPath, false);
      this.refresh();
    }).catch((err: Error) => {
      this.syncBusy = false;
      this.showMessage('处理冲突失败：' + err.message, true);
    });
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
  syncFolderSection() {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.folder_fill'))
            .fontSize(20)
            .fontColor([$r('app.color.gnx_accent')])
          Column({ space: 2 }) {
            Text('指定同步文件夹 · ' + this.syncConfig.folderLabel)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(this.syncConfig.rootDir === '' ? '默认沙盒路径（gnx-sync）' : this.syncConfig.rootDir)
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

        Row({ space: 10 }) {
          Text('基线 ' + this.syncBaselineCount + ' 个')
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_secondary'))
          Text('离线队列 ' + this.syncOutbox.length + ' 项')
            .fontSize(10)
            .fontColor(this.syncOutbox.length > 0 ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_tertiary'))
          Text('冲突 ' + this.syncConflicts.length + ' 项')
            .fontSize(10)
            .fontColor(this.syncConflicts.length > 0 ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
          Blank()
          Text(this.syncConfig.lastSyncAt === '' ? '尚未同步' : '上次 ' + this.shortTime(this.syncConfig.lastSyncAt))
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .width('100%')

        if (this.syncConfig.lastError !== '') {
          Text(this.syncConfig.lastError)
            .fontSize(10)
            .fontColor($r('app.color.gnx_error'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        if (this.editingFolder) {
          Column({ space: 8 }) {
            TextInput({ text: this.folderInput, placeholder: '输入可读写同步目录路径' })
              .fontSize(11)
              .height(34)
              .onChange((val: string) => {
                this.folderInput = val;
              })
            Row({ space: 8 }) {
              this.chip('选择目录', $r('app.color.gnx_accent'), () => this.pickFolder())
              this.chip('保存路径', $r('app.color.gnx_accent'),
                () => this.applyFolderPath(this.folderInput, '自定义同步目录'))
              this.chip('恢复默认', $r('app.color.gnx_text_secondary'),
                () => this.applyFolderPath(FolderSyncEngine.defaultRootDir(this.ctx()), '沙盒同步目录 (gnx-sync)'))
              this.chip('取消', $r('app.color.gnx_text_tertiary'), () => {
                this.editingFolder = false;
                this.folderInput = this.syncConfig.rootDir;
              })
            }
          }
          .width('100%')
        }

        Row({ space: 8 }) {
          this.chip(this.syncBusy ? '同步中…' : '立即同步', $r('app.color.gnx_accent'), () => this.runSyncNow())
          this.chip('扫描目录', $r('app.color.gnx_text_secondary'), () => this.scanSyncFolder())
          this.chip('导入文件', $r('app.color.gnx_accent'), () => this.importToSyncFolder())
          this.chip(this.editingFolder ? '收起路径' : '配置目录', $r('app.color.gnx_text_tertiary'), () => {
            this.folderInput = this.syncConfig.rootDir;
            this.editingFolder = !this.editingFolder;
          })
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  syncConflictsSection() {
    if (this.syncConflicts.length > 0) {
      GlassCard() {
        Column({ space: 8 }) {
          Text('目录同步冲突（' + this.syncConflicts.length + ' 项待裁决）')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_error'))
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
              Text('本地 ' + this.sizeLabel(c.localSize) + ' (' + this.shaShort(c.localSha256) +
                ') · 远端 v' + c.remoteRev + ' ' + this.sizeLabel(c.remoteSize) + ' (' + this.shaShort(c.remoteSha256) + ')')
                .fontSize(10)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 6 }) {
                if (c.kind === 'remote_deleted') {
                  this.chip('重新上传本地', $r('app.color.gnx_accent'), () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('放弃本地删除', $r('app.color.gnx_error'), () => this.resolveSyncConflict(c, 'take_remote'))
                } else if (c.kind === 'delete_conflict') {
                  this.chip('删除远端', $r('app.color.gnx_error'), () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('恢复远端到本地', $r('app.color.gnx_accent'), () => this.resolveSyncConflict(c, 'take_remote'))
                } else {
                  this.chip('保留本地覆推', $r('app.color.gnx_accent'), () => this.resolveSyncConflict(c, 'keep_local'))
                  this.chip('采用远端', $r('app.color.gnx_text_secondary'), () => this.resolveSyncConflict(c, 'take_remote'))
                  this.chip('保留副本+拉远端', $r('app.color.gnx_accent'), () => this.resolveSyncConflict(c, 'save_copy'))
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
          }, (c: FileConflictRecord) => c.id + '-' + c.kind + '-' + c.remoteRev + '-' + c.localSha256)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }

  @Builder
  syncOutboxSection() {
    if (this.syncOutbox.length > 0) {
      GlassCard() {
        Column({ space: 6 }) {
          Text('离线待同步队列（' + this.syncOutbox.length + ' 项）')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_accent'))
            .width('100%')
          ForEach(this.syncOutbox, (op: FileOutboxOp) => {
            Row({ space: 8 }) {
              Text(op.kind === 'delete' ? '删除' : '上传')
                .fontSize(10)
                .fontColor($r('app.color.gnx_accent'))
                .width(30)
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
        .alignItems(HorizontalAlign.Start)
      }
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Text('文件库')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.gnx_text_primary'))
          .layoutWeight(1)
        Row() {
          Text(this.busy ? this.busyLabel : '上传文件')
            .fontSize(12)
            .fontColor($r('app.color.gnx_accent'))
        }
        .padding({ left: 14, right: 14 })
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.uploadStreamFromPicker('', -1))
        Row() {
          Text('刷新')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .padding({ left: 14, right: 14 })
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.refresh())
      }
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      if (this.message !== '') {
        Text(this.message)
          .fontSize(11)
          .fontColor(this.messageIsError ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
          .width('100%')
      }

      this.syncFolderSection()
      this.syncConflictsSection()
      this.syncOutboxSection()

      if (this.loading) {
        Text('正在加载文件…')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 24 })
      } else if (this.files.length === 0) {
        Column() {
          GlassCard() {
            Column({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(32)
                .fontColor([$r('app.color.gnx_accent')])
              Text('文件库为空')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
              Text('点击右上角「上传文件」将文件分块同步到 Storage Node（原型）')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .textAlign(TextAlign.Center)
            }
            .alignItems(HorizontalAlign.Center)
            .width('100%')
            .padding({ top: 18, bottom: 18 })
          }
        }
        .width(320)
        .margin({ top: 24 })
      } else {
        ForEach(this.files, (meta: FileMeta) => {
          this.fileRow(meta)
        }, (meta: FileMeta) => meta.id + '-' + meta.rev + '-' + meta.sha256 + '-' + meta.updatedAt +
          '-' + (this.versionsForId === meta.id))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
