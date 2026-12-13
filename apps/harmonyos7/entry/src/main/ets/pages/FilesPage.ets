import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { StorageClient, FileMeta, DownloadResult } from '../net/StorageClient';
import { FilePickerBridge, PickedFile } from '../net/FilePickerBridge';

/**
 * PR #23（Phase 4 Slice 1）：文件库——Storage Node 原型（上传/下载/删除 + SHA-256 校验）。
 * 后端离线、哈希不一致、用户取消选文件等场景均降级提示，不崩溃、不阻塞其他页面。
 */
@Component
export struct FilesPage {
  @State files: FileMeta[] = [];
  @State loading: boolean = false;
  @State message: string = '';
  @State messageIsError: boolean = false;
  @State uploading: boolean = false;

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
    this.loading = true;
    StorageClient.list().then((list: FileMeta[]) => {
      this.files = list;
      this.loading = false;
      // 恢复联网后清除旧错误横幅（不依赖任何占位文案）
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

  private pickAndUpload(): void {
    if (this.uploading) {
      return;
    }
    this.uploading = true;
    FilePickerBridge.pickFile(this.ctx()).then((picked: PickedFile | null) => {
      if (picked === null) {
        this.uploading = false;
        this.showMessage('已取消选择文件', false);
        return;
      }
      StorageClient.upload(picked.name, picked.mimeType, picked.bytes).then(() => {
        this.uploading = false;
        this.showMessage('已上传：' + picked.name, false);
        this.refresh();
      }).catch((err: Error) => {
        this.uploading = false;
        this.showMessage('上传失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.uploading = false;
      this.showMessage('选择文件失败：' + err.message, true);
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

  private confirmDelete(meta: FileMeta): void {
    this.getUIContext().showAlertDialog({
      title: '删除文件',
      message: '确定删除「' + meta.name + '」吗？该操作不可恢复。',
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
  fileRow(meta: FileMeta) {
    GlassCard() {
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
        Row() {
          Text('下载')
            .fontSize(11)
            .fontColor($r('app.color.gnx_accent'))
        }
        .padding({ left: 10, right: 10 })
        .height(26)
        .justifyContent(FlexAlign.Center)
        .borderRadius(13)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.download(meta))
        Row() {
          Text('删除')
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .padding({ left: 10, right: 10 })
        .height(26)
        .justifyContent(FlexAlign.Center)
        .borderRadius(13)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.confirmDelete(meta))
      }
      .width('100%')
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
          Text(this.uploading ? '上传中…' : '上传文件')
            .fontSize(12)
            .fontColor($r('app.color.gnx_accent'))
        }
        .padding({ left: 14, right: 14 })
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.pickAndUpload())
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
              Text('点击右上角「上传文件」将文件同步到 Storage Node（原型）')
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
        }, (meta: FileMeta) => meta.id + '-' + meta.rev + '-' + meta.sha256 + '-' + meta.updatedAt)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
