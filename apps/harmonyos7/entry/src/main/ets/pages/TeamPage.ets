import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { Contact, ContactStore } from '../model/Contact';
import { FileClipboardItem, FileClipboardStore, formatFileSize, shortSha256 } from '../model/FileWorkspace';
import { FolderSyncConfig, FolderSyncEngine } from '../model/FolderSync';
import { getSyncFolderFs } from '../model/SyncFolderFs';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';
import { DownloadResult, FileMeta, StorageClient, StorageClientChunked } from '../net/StorageClient';

class ChatMsg {
  fromMe: boolean = false;
  text: string = '';
  fileName: string = '';
  fileSize: number = 0;
  fileKind: string = '';
  fileId: string = '';
  fileSha256: string = '';
  fileSynced: boolean = false;

  constructor(fromMe: boolean, text: string) {
    this.fromMe = fromMe;
    this.text = text;
  }

  static file(fromMe: boolean, fileName: string, fileSize: number, fileKind: string,
    fileId: string, fileSha256: string, fileSynced: boolean, caption: string = ''): ChatMsg {
    const m: ChatMsg = new ChatMsg(fromMe, caption);
    m.fileName = fileName;
    m.fileSize = fileSize;
    m.fileKind = fileKind;
    m.fileId = fileId;
    m.fileSha256 = fileSha256;
    m.fileSynced = fileSynced;
    return m;
  }
}

@Component
export struct TeamPage {
  @StorageLink('gnx_file_clipboard') @Watch('onGlobalClipboardChange') fileClipboardRaw: string = '';
  @State contacts: Contact[] = [];
  @State selectedId: string = '';
  @State messages: ChatMsg[] = [];
  @State showAdd: boolean = false;
  @State newName: string = '';
  @State newTitle: string = '';
  @State inputText: string = '';
  @State pendingClip: FileClipboardItem | null = null;
  @State sendingFile: boolean = false;
  @State chatNotice: string = '';
  @State chatNoticeError: boolean = false;
  // 模块级静态历史：TeamPage 因条件渲染重建时聊天记录不丢（内存级保留）
  private static chatCache: Map<string, ChatMsg[]> = new Map();

  aboutToAppear(): void {
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    this.pendingClip = FileClipboardStore.load();
    // 侧边栏搜索跳转：打开指定联系人的聊天卡片
    const pending: string | undefined = AppStorage.get<string>('gnx_pending_contact');
    if (pending !== undefined && pending !== '') {
      AppStorage.setOrCreate<string>('gnx_pending_contact', '');
      this.openChat(pending);
    }
  }

  private onGlobalClipboardChange(): void {
    this.pendingClip = FileClipboardStore.load();
  }

  private ctx(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private setNotice(text: string, isError: boolean): void {
    this.chatNotice = text;
    this.chatNoticeError = isError;
  }

  private refresh(): void {
    this.contacts = ContactStore.load();
  }

  private openChat(id: string): void {
    const found: Contact | undefined = this.contacts.find((c: Contact) => c.id === id);
    if (found === undefined) {
      return;
    }
    this.selectedId = id;
    this.chatNotice = '';
    this.chatNoticeError = false;
    let cached: ChatMsg[] | undefined = TeamPage.chatCache.get(id);
    if (cached === undefined) {
      cached = [new ChatMsg(false, '你好，我是 ' + found.name + '（演示消息，GNX 联邦通讯就绪后互通）')];
      TeamPage.chatCache.set(id, cached);
    }
    this.messages = cached;
  }

  private appendMsg(msg: ChatMsg): void {
    const next: ChatMsg[] = this.messages.concat([msg]);
    TeamPage.chatCache.set(this.selectedId, next);
    this.messages = next;
  }

  private sendMessage(): void {
    const text: string = this.inputText.trim();
    if (text === '' || this.selectedId === '') {
      return;
    }
    this.appendMsg(new ChatMsg(true, text));
    this.inputText = '';
  }

  private pasteAndSendFile(): void {
    const clip: FileClipboardItem | null = this.pendingClip;
    if (clip === null || this.selectedId === '' || this.sendingFile) {
      return;
    }
    const caption: string = this.inputText.trim();
    if (clip.fileId !== '') {
      this.appendMsg(ChatMsg.file(
        true,
        clip.name,
        clip.size,
        clip.kind,
        clip.fileId,
        clip.sha256,
        true,
        caption
      ));
      this.inputText = '';
      FileClipboardStore.clear();
      this.pendingClip = null;
      this.setNotice('已发送文件：' + clip.name, false);
      return;
    }

    // 尚未分配云端 fileId 的本地文件：先按流式上传到 Storage Node 获取权威 fileId 与 SHA-256
    this.sendingFile = true;
    this.setNotice('正在上传「' + clip.name + '」…', false);
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.ctx());
    if (cfg.rootDir === '' || clip.relPath === '') {
      this.sendingFile = false;
      this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption));
      this.inputText = '';
      this.setNotice('已发送本地文件摘要（尚未配置云端同步目录）：' + clip.name, false);
      return;
    }

    getSyncFolderFs().openStream(cfg.rootDir, clip.relPath).then((stream: FileStream) => {
      StorageClientChunked.uploadStream(stream, 512 * 1024, '', -1).then((meta: FileMeta) => {
        stream.close();
        this.sendingFile = false;
        const upgraded: FileClipboardItem = new FileClipboardItem(
          clip.relPath,
          clip.name,
          meta.id,
          false,
          meta.size,
          meta.sha256,
          clip.kind
        );
        FileClipboardStore.set(upgraded);
        this.pendingClip = upgraded;
        this.appendMsg(ChatMsg.file(true, clip.name, meta.size, clip.kind, meta.id, meta.sha256, true, caption));
        this.inputText = '';
        FileClipboardStore.clear();
        this.pendingClip = null;
        this.setNotice('已上传校验并发送：' + clip.name, false);
      }).catch((err: Error) => {
        stream.close();
        this.sendingFile = false;
        this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption));
        this.inputText = '';
        this.setNotice('云端上传失败（已附带本地信息发送）：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.sendingFile = false;
      this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption));
      this.inputText = '';
      this.setNotice('读取本地文件失败（已附带摘要发送）：' + err.message, true);
    });
  }

  private downloadAttachment(m: ChatMsg): void {
    if (m.fileId === '') {
      this.setNotice('该附件暂无云端 fileId，请先在文件库同步后重发', true);
      return;
    }
    this.setNotice('正在下载并校验「' + m.fileName + '」…', false);
    StorageClient.download(m.fileId).then((out: DownloadResult) => {
      if (m.fileSha256 !== '' && out.sha256 !== '' && out.sha256 !== m.fileSha256) {
        this.setNotice('校验失败：服务端哈希与附件记录不一致', true);
        return;
      }
      FilePickerBridge.saveBytes(this.ctx(), m.fileName, out.bytes).then((path: string) => {
        this.setNotice('已下载并校验 SHA-256：' + path, false);
      }).catch((err: Error) => {
        this.setNotice('保存文件失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.setNotice('下载附件失败：' + err.message, true);
    });
  }

  private kindIcon(kind: string): Resource {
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

  private addContact(): void {
    if (this.newName.trim() === '') {
      return;
    }
    const list: Contact[] = ContactStore.load();
    list.push(new Contact('c-' + Date.now().toString(), this.newName.trim(), this.newTitle.trim()));
    ContactStore.save(list);
    this.newName = '';
    this.newTitle = '';
    this.showAdd = false;
    this.refresh();
  }

  @Builder
  contactRow(c: Contact) {
    Row({ space: 10 }) {
      Stack() {
        Circle({ width: 32, height: 32 })
          .fill(this.selectedId === c.id ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
        Text(c.name.substring(0, 1))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selectedId === c.id ? Color.White : $r('app.color.gnx_text_secondary'))
      }
      .width(32)
      .height(32)
      Column({ space: 2 }) {
        Text(c.name)
          .fontSize(13)
          .fontWeight(this.selectedId === c.id ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.gnx_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (c.title !== '') {
          Text(c.title)
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(10)
    .backgroundColor(this.selectedId === c.id ? $r('app.color.gnx_nav_active_bg') : Color.Transparent)
    .onClick(() => this.openChat(c.id))
  }

  @Builder
  addForm() {
    Column({ space: 8 }) {
      TextInput({ placeholder: '好友名称', text: this.newName })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newName = v;
        })
      TextInput({ placeholder: '职位/备注（可选）', text: this.newTitle })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newTitle = v;
        })
      Row({ space: 8 }) {
        Blank()
        Row() {
          Text('取消')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.showAdd = false;
        })
        Row() {
          Text('添加')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor($r('app.color.gnx_accent'))
        .onClick(() => this.addContact())
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
  }

  @Builder
  inputPasteMenu() {
    Menu() {
      if (this.pendingClip !== null) {
        MenuItem({ content: '粘贴并发送「' + this.pendingClip.name + '」' })
          .contentFontColor($r('app.color.gnx_accent'))
          .onClick(() => this.pasteAndSendFile())
        MenuItem({ content: '清空文件剪贴板' })
          .onClick(() => {
            FileClipboardStore.clear();
            this.pendingClip = null;
          })
      }
    }
  }

  @Builder
  chatBubble(m: ChatMsg) {
    Row() {
      if (m.fileName !== '') {
        Column({ space: 6 }) {
          Row({ space: 10 }) {
            SymbolGlyph(this.kindIcon(m.fileKind))
              .fontSize(24)
              .fontColor([m.fromMe ? Color.White : $r('app.color.gnx_accent')])
            Column({ space: 2 }) {
              Text(m.fileName)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(m.fromMe ? Color.White : $r('app.color.gnx_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(formatFileSize(m.fileSize) +
                (m.fileSynced ? ' · 云端已校验' : ' · 本地副本') +
                (m.fileSha256 !== '' ? ' · SHA ' + shortSha256(m.fileSha256) : ''))
                .fontSize(10)
                .fontColor(m.fromMe ? '#E8FFFFFF' : $r('app.color.gnx_text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (m.fileId !== '') {
              Text('下载')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(m.fromMe ? Color.White : $r('app.color.gnx_accent'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(10)
                .backgroundColor(m.fromMe ? '#28FFFFFF' : $r('app.color.gnx_surface'))
                .onClick(() => this.downloadAttachment(m))
            }
          }
          .width('100%')

          if (m.text !== '') {
            Text(m.text)
              .fontSize(12)
              .fontColor(m.fromMe ? Color.White : $r('app.color.gnx_text_primary'))
              .width('100%')
          }
        }
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius(12)
        .constraintSize({ maxWidth: '86%' })
        .backgroundColor(m.fromMe ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
      } else {
        Text(m.text)
          .fontSize(12)
          .fontColor(m.fromMe ? Color.White : $r('app.color.gnx_text_primary'))
          .padding({ left: 10, right: 10, top: 7, bottom: 7 })
          .borderRadius(12)
          .constraintSize({ maxWidth: '72%' })
          .backgroundColor(m.fromMe ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
      }
    }
    .width('100%')
    .justifyContent(m.fromMe ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  chatCard() {
    if (this.selectedId === '') {
      Column() {
        GlassCard() {
          Column({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.person_2'))
              .fontSize(34)
              .fontColor([$r('app.color.gnx_accent')])
            Text('选择一位联系人')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('点击左侧联系人名字打开聊天卡片')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .textAlign(TextAlign.Center)
          }
          .alignItems(HorizontalAlign.Center)
          .width('100%')
          .padding({ top: 20, bottom: 20 })
        }
      }
      .width(300)
      .margin({ top: 48 })
    } else {
      Column() {
        Row({ space: 10 }) {
          Stack() {
            Circle({ width: 30, height: 30 })
              .fill($r('app.color.gnx_accent'))
            Text(this.findContactName(this.selectedId).substring(0, 1))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
          .width(30)
          .height(30)
          Column({ space: 1 }) {
            Text(this.findContactName(this.selectedId))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('GNX 演示聊天 · 联邦通讯就绪后互通')
              .fontSize(9)
              .fontColor($r('app.color.gnx_text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Divider()
          .color($r('app.color.gnx_separator'))
          .margin({ top: 10, bottom: 10 })

        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.messages, (m: ChatMsg) => {
              this.chatBubble(m)
            }, (m: ChatMsg, idx: number) => idx + '-' + m.text + '-' + m.fileId + '-' + m.fileName)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        if (this.chatNotice !== '') {
          Text(this.chatNotice)
            .fontSize(10)
            .fontColor(this.chatNoticeError ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
            .width('100%')
            .margin({ top: 6 })
        }

        if (this.pendingClip !== null) {
          Row({ space: 8 }) {
            SymbolGlyph(this.kindIcon(this.pendingClip.kind))
              .fontSize(15)
              .fontColor([$r('app.color.gnx_accent')])
            Text(this.pendingClip.name + ' · ' + formatFileSize(this.pendingClip.size))
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(this.sendingFile ? '上传中…' : '粘贴发送')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_accent'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor($r('app.color.gnx_surface'))
              .onClick(() => this.pasteAndSendFile())
            Text('✕')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .onClick(() => {
                FileClipboardStore.clear();
                this.pendingClip = null;
              })
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .margin({ top: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
        }

        Row({ space: 8 }) {
          TextInput({ placeholder: '输入消息…', text: this.inputText })
            .fontSize(12)
            .height(34)
            .padding({ left: 12, right: 12 })
            .fontColor($r('app.color.gnx_text_primary'))
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .borderRadius(17)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.inputText = v;
            })
            .onSubmit(() => this.sendMessage())
            .bindContextMenu(this.inputPasteMenu(), ResponseType.RightClick)

          if (this.pendingClip !== null) {
            Row() {
              SymbolGlyph($r('sys.symbol.text_clipboard'))
                .fontSize(15)
                .fontColor([$r('app.color.gnx_accent')])
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(17)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .onClick(() => this.pasteAndSendFile())
          }

          Row() {
            SymbolGlyph($r('sys.symbol.paperplane'))
              .fontSize(14)
              .fontColor([Color.White])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor($r('app.color.gnx_accent'))
          .onClick(() => this.sendMessage())
        }
        .width('100%')
        .margin({ top: 8 })
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.gnx_glass_surface'))
      .backdropBlur(8)
      .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
    }
  }

  private findContactName(id: string): string {
    const found: Contact | undefined = this.contacts.find((c: Contact) => c.id === id);
    return found === undefined ? '' : found.name;
  }

  build() {
    Row() {
      // 左：联系人面板
      Column() {
        Row({ space: 8 }) {
          Text('联系人')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.person_badge_plus'))
              .fontSize(14)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.showAdd = !this.showAdd;
          })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 24, bottom: 10 })

        Scroll() {
          Column({ space: 4 }) {
            if (this.showAdd) {
              this.addForm()
            }
            ForEach(this.contacts, (c: Contact) => {
              this.contactRow(c)
            }, (c: Contact) => c.id + '-' + c.name + '-' + c.title + '-' + (this.selectedId === c.id))

            if (this.contacts.length === 0 && !this.showAdd) {
              Text('暂无联系人，点右上角添加')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .margin({ top: 16 })
            }
          }
          .width('100%')
          .padding({ left: 10, right: 10, bottom: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width(264)
      .height('100%')
      .backgroundColor($r('app.color.gnx_sidebar_bg'))
      .backdropBlur(30)

      Divider()
        .vertical(true)
        .height('100%')
        .color($r('app.color.gnx_separator'))

      // 右：聊天卡片（同页）
      Column() {
        this.chatCard()
      }
      .layoutWeight(1)
      .height('100%')
      .padding({ left: 24, right: 24, top: 28, bottom: 24 })
    }
    .width('100%')
    .height('100%')
  }
}
