import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { StorageClient, FileMeta, DownloadResult } from '../net/StorageClient';
import { StorageClientChunked, UploadConflictError, VersionMeta } from '../net/StorageClient';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';

/**
 * PR #23/#26（Phase 4）：文件库——分块上传、断点续传、更新冲突裁决、版本历史。
 * 大文件按 512KB 分片流式读取（不整文件进内存）；离线/哈希失败/取消选择均优雅降级。
 */
@Component
export struct FilesPage {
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

  aboutToAppear(): void {
    this.refresh();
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
