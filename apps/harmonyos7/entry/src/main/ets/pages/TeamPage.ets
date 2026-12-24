import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { GNX_ANIM_FAST_MS } from '../components/Motion';
import { BoardShareViewerOverlay } from '../components/BoardShareViewerOverlay';
import { Contact, ContactStore } from '../model/Contact';
import {
  ChatMsg,
  chatMsgQuoteSummary,
  ChatStore,
  ChatThread,
  formatShareTtlLabel,
  isShareMsgExpired
} from '../model/ChatStore';
import { FileClipboardItem, FileClipboardStore, formatFileSize, shortSha256 } from '../model/FileWorkspace';
import { FolderSyncConfig, FolderSyncEngine } from '../model/FolderSync';
import { getSyncFolderFs, resolveSyncFileTarget } from '../model/SyncFolderFs';
import { FileOpener, FileOpenResult } from '../model/FileOpener';
import { NoteBoardFileService } from '../model/NoteBoardFileService';
import { FilePickerBridge, FileStream } from '../net/FilePickerBridge';
import { BoardShareClient } from '../net/BoardShareClient';
import { DownloadResult, FileMeta, StorageClient, StorageClientChunked } from '../net/StorageClient';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_TEAM_SIDEBAR_WIDTH,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_TEAM_SIDEBAR_WIDTH,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';

@Component
struct ContactRowView {
  name: string = '';
  title: string = '';
  @Prop selected: boolean = false;
  onSelect: () => void = () => {
  };
  @State private hovered: boolean = false;
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Row({ space: 10 }) {
      Stack() {
        Circle({ width: 32, height: 32 })
          .fill(this.selected ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        Text(this.name.substring(0, 1))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
      }
      .width(32)
      .height(32)
      Column({ space: 2 }) {
        Text(this.name)
          .fontSize(13)
          .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.title !== '') {
          Text(this.title)
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .translate({ y: this.hovered ? -1 : 0 })
    .shadow(this.hovered
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(10)
    .backgroundColor(this.selected ? ThemeStore.navBg(this.themeId) : Color.Transparent)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .onClick(() => this.onSelect())
  }
}

@Component
struct TeamSplitHandle {
  @Prop accentColor: string = '#B8860B';
  onResizeStart: () => void = () => {
  };
  onResizeUpdate: (deltaX: number) => void = (_: number) => {
  };
  onResizeEnd: () => void = () => {
  };
  @State private hovered: boolean = false;
  @State private dragging: boolean = false;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Divider()
        .vertical(true)
        .height('100%')
        .color(this.dragging || this.hovered ? this.accentColor : $r('app.color.gnx_separator'))

      Column()
        .width(4)
        .height(36)
        .borderRadius(2)
        .backgroundColor(this.dragging || this.hovered ? this.accentColor : ThemeStore.textTertiary(this.textLight))
        .opacity(this.dragging ? 0.95 : (this.hovered ? 0.75 : 0.3))
    }
    .width(10)
    .height('100%')
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => {
          this.dragging = true;
          this.onResizeStart();
        })
        .onActionUpdate((ev: GestureEvent) => {
          this.onResizeUpdate(ev.offsetX);
        })
        .onActionEnd(() => {
          this.dragging = false;
          this.onResizeEnd();
        })
        .onActionCancel(() => {
          this.dragging = false;
          this.onResizeEnd();
        })
    )
  }
}

@Component
export struct TeamPage {
  @StorageLink('gnx_file_clipboard') @Watch('onGlobalClipboardChange') fileClipboardRaw: string = '';
  @StorageLink(ChatStore.TICK_KEY) @Watch('onExternalChatUpdate') chatTick: number = 0;
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_TEAM_SIDEBAR_WIDTH) private storedSidebarWidth: string = DEFAULT_TEAM_SIDEBAR_WIDTH;
  @State private contactPanelWidth: number = 240;
  private dragStartWidth: number = 240;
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
  @State activeBubbleMenuIdx: number = -1;
  @State quotingMsg: ChatMsg | null = null;
  @State viewingShareMsg: ChatMsg | null = null;
  private lastBubbleTapIdx: number = -1;
  private lastBubbleTapTime: number = 0;
  // 模块级静态历史：TeamPage 因条件渲染重建时聊天记录不丢（内存级保留）
  private static chatCache: Map<string, ChatMsg[]> = new Map();
  private static chatsRestored: boolean = false;

  aboutToAppear(): void {
    this.contactPanelWidth = ThemeStore.teamSidebarWidth();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    TeamPage.restoreChats();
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

  private onExternalChatUpdate(): void {
    const threads: ChatThread[] = ChatStore.load();
    for (const t of threads) {
      if (t.contactId !== '') {
        TeamPage.chatCache.set(t.contactId, t.messages);
      }
    }
    if (this.selectedId !== '') {
      const updated: ChatMsg[] | undefined = TeamPage.chatCache.get(this.selectedId);
      if (updated !== undefined) {
        this.messages = updated.slice();
      }
    }
  }

  private markShareDestroyedEverywhere(shareId: string): void {
    if (shareId === '') {
      return;
    }
    NoteBoardFileService.purgeShareCache(this.ctx(), shareId);
    let changed: boolean = false;
    TeamPage.chatCache.forEach((msgs: ChatMsg[], contactId: string) => {
      let threadChanged: boolean = false;
      const next: ChatMsg[] = [];
      for (const item of msgs) {
        if (item.shareId === shareId && !item.shareDestroyed) {
          const copy: ChatMsg = JSON.parse(JSON.stringify(item)) as ChatMsg;
          copy.shareDestroyed = true;
          next.push(copy);
          threadChanged = true;
          changed = true;
        } else {
          next.push(item);
        }
      }
      if (threadChanged) {
        TeamPage.chatCache.set(contactId, next);
        if (this.selectedId === contactId) {
          this.messages = next;
        }
      }
    });
    if (changed) {
      TeamPage.persistChats();
    }
  }

  private openBoardShare(m: ChatMsg): void {
    if (m.shareId === '') {
      return;
    }
    if (isShareMsgExpired(m)) {
      this.markShareDestroyedEverywhere(m.shareId);
      this.setNotice('该分享已到期并自动销毁', true);
      return;
    }
    this.viewingShareMsg = m;
  }

  private destroyBoardShareFromMenu(m: ChatMsg): void {
    if (m.shareId === '') {
      return;
    }
    BoardShareClient.destroy(m.shareId)
      .then(() => {
        this.markShareDestroyedEverywhere(m.shareId);
        this.setNotice('已销毁分享「' + m.shareTitle + '」', false);
      })
      .catch(() => {
        this.markShareDestroyedEverywhere(m.shareId);
        this.setNotice('已清理本地分享记录（请检查同步服务状态）', true);
      });
  }

  // 冷启动恢复：把持久化的聊天线程灌回内存缓存（只做一次，之后的写入以内存为准）
  private static restoreChats(): void {
    if (TeamPage.chatsRestored) {
      return;
    }
    TeamPage.chatsRestored = true;
    const threads: ChatThread[] = ChatStore.load();
    for (const t of threads) {
      if (t.contactId !== '' && t.messages.length > 0) {
        TeamPage.chatCache.set(t.contactId, t.messages);
      }
    }
  }

  private static persistChats(): void {
    const threads: ChatThread[] = [];
    TeamPage.chatCache.forEach((msgs: ChatMsg[], contactId: string) => {
      threads.push(new ChatThread(contactId, msgs));
    });
    ChatStore.save(threads);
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
    this.activeBubbleMenuIdx = -1;
    this.quotingMsg = null;
    this.chatNotice = '';
    this.chatNoticeError = false;
    let cached: ChatMsg[] | undefined = TeamPage.chatCache.get(id);
    if (cached === undefined) {
      cached = [new ChatMsg(false, '你好，我是 ' + found.name + '（演示消息，GNX 联邦通讯就绪后互通）')];
      TeamPage.chatCache.set(id, cached);
      TeamPage.persistChats();
    }
    this.messages = cached;
  }

  private appendMsg(msg: ChatMsg): void {
    const next: ChatMsg[] = this.messages.concat([msg]);
    TeamPage.chatCache.set(this.selectedId, next);
    this.messages = next;
    TeamPage.persistChats();
  }

  private sendMessage(): void {
    const text: string = this.inputText.trim();
    if (text === '' || this.selectedId === '') {
      return;
    }
    const msg: ChatMsg = new ChatMsg(true, text);
    if (this.quotingMsg !== null) {
      msg.replyToId = this.quotingMsg.id;
      msg.replyToFromMe = this.quotingMsg.fromMe;
      msg.replyToText = chatMsgQuoteSummary(this.quotingMsg);
    }
    this.appendMsg(msg);
    this.inputText = '';
    this.quotingMsg = null;
  }

  private quoteMessage(m: ChatMsg): void {
    if (m.recalled) {
      return;
    }
    this.quotingMsg = m;
  }

  private recallMessage(idx: number): void {
    const list: ChatMsg[] | undefined = TeamPage.chatCache.get(this.selectedId);
    if (list === undefined || idx < 0 || idx >= list.length) {
      return;
    }
    const target: ChatMsg = list[idx];
    if (!target.fromMe || target.recalled) {
      return;
    }
    if (target.shareId !== '' && !isShareMsgExpired(target)) {
      const sid: string = target.shareId;
      BoardShareClient.destroy(sid)
        .then(() => {
          NoteBoardFileService.purgeShareCache(this.ctx(), sid);
        })
        .catch(() => {
          NoteBoardFileService.purgeShareCache(this.ctx(), sid);
        });
    }
    if (this.quotingMsg !== null && this.quotingMsg.id === target.id) {
      this.quotingMsg = null;
    }
    const copy: ChatMsg = JSON.parse(JSON.stringify(target)) as ChatMsg;
    copy.recalled = true;
    copy.text = '';
    copy.fileName = '';
    copy.fileId = '';
    copy.shareDestroyed = true;
    copy.replyToId = '';
    copy.replyToText = '';
    const next: ChatMsg[] = [];
    for (let i = 0; i < list.length; i++) {
      next.push(i === idx ? copy : list[i]);
    }
    TeamPage.chatCache.set(this.selectedId, next);
    this.messages = next;
    TeamPage.persistChats();
    this.setNotice('已撤回消息', false);
  }

  private deleteMessage(idx: number): void {
    const list: ChatMsg[] | undefined = TeamPage.chatCache.get(this.selectedId);
    if (list === undefined || idx < 0 || idx >= list.length) {
      return;
    }
    const target: ChatMsg = list[idx];
    if (this.quotingMsg !== null && this.quotingMsg.id === target.id) {
      this.quotingMsg = null;
    }
    const next: ChatMsg[] = [];
    for (let i = 0; i < list.length; i++) {
      if (i !== idx) {
        next.push(list[i]);
      }
    }
    TeamPage.chatCache.set(this.selectedId, next);
    this.messages = next;
    TeamPage.persistChats();
    this.setNotice('已删除消息记录', false);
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
        caption,
        clip.relPath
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
      this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption, clip.relPath));
      this.inputText = '';
      FileClipboardStore.clear();
      this.pendingClip = null;
      this.setNotice('已发送本地文件摘要（尚未配置云端同步目录）：' + clip.name, false);
      return;
    }

    getSyncFolderFs().openStream(cfg.rootDir, clip.relPath).then((stream: FileStream) => {
      StorageClientChunked.uploadStream(stream, 512 * 1024, '', -1).then((meta: FileMeta) => {
        stream.close();
        this.sendingFile = false;
        this.appendMsg(ChatMsg.file(true, clip.name, meta.size, clip.kind, meta.id, meta.sha256, true, caption,
          clip.relPath));
        this.inputText = '';
        FileClipboardStore.clear();
        this.pendingClip = null;
        this.setNotice('已上传校验并发送：' + clip.name, false);
      }).catch((err: Error) => {
        stream.close();
        this.sendingFile = false;
        this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption,
          clip.relPath));
        this.inputText = '';
        this.setNotice('云端上传失败（已附带本地信息发送）：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.sendingFile = false;
      this.appendMsg(ChatMsg.file(true, clip.name, clip.size, clip.kind, '', clip.sha256, false, caption,
        clip.relPath));
      this.inputText = '';
      this.setNotice('读取本地文件失败（已附带摘要发送）：' + err.message, true);
    });
  }

  private updateBubbleSavedPath(contactId: string, idx: number, path: string): void {
    const list: ChatMsg[] | undefined = TeamPage.chatCache.get(contactId);
    if (list === undefined || idx < 0 || idx >= list.length) {
      return;
    }
    const old: ChatMsg = list[idx];
    const updated: ChatMsg = ChatMsg.file(
      old.fromMe,
      old.fileName,
      old.fileSize,
      old.fileKind,
      old.fileId,
      old.fileSha256,
      old.fileSynced,
      old.text,
      old.fileRelPath,
      path
    );
    updated.id = old.id;
    updated.recalled = old.recalled;
    updated.replyToId = old.replyToId;
    updated.replyToFromMe = old.replyToFromMe;
    updated.replyToText = old.replyToText;
    const next: ChatMsg[] = [];
    for (let i = 0; i < list.length; i++) {
      next.push(i === idx ? updated : list[i]);
    }
    TeamPage.chatCache.set(contactId, next);
    TeamPage.persistChats();
    if (this.selectedId === contactId) {
      this.messages = next;
    }
  }

  private async fetchAttachmentBytes(m: ChatMsg): Promise<Uint8Array> {
    if (m.fileId !== '') {
      const out: DownloadResult = await StorageClient.download(m.fileId);
      if (m.fileSha256 !== '' && out.sha256 !== '' && out.sha256 !== m.fileSha256) {
        throw new Error('服务端哈希与附件记录不一致');
      }
      return out.bytes;
    }
    if (m.fileRelPath !== '') {
      const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.ctx());
      if (cfg.rootDir !== '') {
        return await getSyncFolderFs().readBytes(cfg.rootDir, m.fileRelPath);
      }
    }
    throw new Error('该附件暂无云端 fileId 或可用本地副本');
  }

  private downloadAttachment(m: ChatMsg, idx: number, openAfterSave: boolean): void {
    const contactId: string = this.selectedId;
    if (m.fileId === '' && m.fileRelPath === '') {
      this.setNotice('该附件暂无云端 fileId，请先在文件库同步后重发', true);
      return;
    }
    this.setNotice('正在下载并校验「' + m.fileName + '」…', false);
    this.fetchAttachmentBytes(m).then((bytes: Uint8Array) => {
      FilePickerBridge.saveBytes(this.ctx(), m.fileName, bytes).then((path: string) => {
        this.updateBubbleSavedPath(contactId, idx, path);
        if (openAfterSave) {
          FileOpener.openPathOrUri(this.ctx(), path, m.fileName).then((res: FileOpenResult) => {
            if (!res.ok) {
              this.setNotice(res.message, false);
            } else {
              this.setNotice('已保存并打开：' + m.fileName, false);
            }
          });
        } else {
          this.setNotice('已保存并校验 SHA-256：' + path, false);
        }
      }).catch((err: Error) => {
        this.setNotice('保存文件失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.setNotice('下载附件失败：' + err.message, true);
    });
  }

  private openAttachment(m: ChatMsg, idx: number): void {
    if (m.savedPath !== '') {
      FileOpener.openPathOrUri(this.ctx(), m.savedPath, m.fileName).then((res: FileOpenResult) => {
        if (!res.ok) {
          this.setNotice(res.message, false);
        } else {
          this.setNotice('已打开：' + m.fileName, false);
        }
      });
      return;
    }
    if (m.fileId !== '') {
      this.downloadAttachment(m, idx, true);
      return;
    }
    if (m.fileRelPath !== '') {
      const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(this.ctx());
      const localTarget: string = resolveSyncFileTarget(cfg.rootDir, m.fileRelPath);
      if (localTarget !== '') {
        FileOpener.openPathOrUri(this.ctx(), localTarget, m.fileName).then((res: FileOpenResult) => {
          if (!res.ok) {
            this.setNotice(res.message, false);
          }
        });
        return;
      }
    }
    this.setNotice('暂无可用打开方式：请先同步后下载', true);
  }

  private saveAttachmentAs(m: ChatMsg): void {
    this.setNotice('正在准备另存为「' + m.fileName + '」…', false);
    this.fetchAttachmentBytes(m).then((bytes: Uint8Array) => {
      FilePickerBridge.saveAs(this.ctx(), m.fileName, bytes).then((savedUri: string | null) => {
        if (savedUri === null) {
          this.setNotice('已取消另存为', false);
        } else {
          this.setNotice('已另存为：' + savedUri, false);
        }
      }).catch((err: Error) => {
        this.setNotice('另存为失败：' + err.message, true);
      });
    }).catch((err: Error) => {
      this.setNotice('读取附件内容失败：' + err.message, true);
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
    ContactRowView({
      name: c.name,
      title: c.title,
      selected: this.selectedId === c.id,
      onSelect: (): void => {
        this.openChat(c.id);
      }
    })
  }

  @Builder
  addForm() {
    Column({ space: 8 }) {
      TextInput({ placeholder: '好友名称', text: this.newName })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newName = v;
        })
      TextInput({ placeholder: '职位/备注（可选）', text: this.newTitle })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newTitle = v;
        })
      Row({ space: 8 }) {
        Blank()
        MacFloat({ radius: 14 }) {
          Row() {
            Text('取消')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
          }
          .padding({ left: 12, right: 12 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.showAdd = false;
          })
        }
        MacFloat({ radius: 14 }) {
          Row() {
            Text('添加')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
          }
          .padding({ left: 12, right: 12 })
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor(ThemeStore.accent(this.themeId))
          .onClick(() => this.addContact())
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .backgroundColor(ThemeStore.navBg(this.themeId))
  }

  private pastePlainTextFromBoard(): void {
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      board.getData().then((data: pasteboard.PasteData) => {
        const txt: string = data.getPrimaryText();
        if (txt !== undefined && txt !== '') {
          this.inputText = this.inputText + txt;
        }
      }).catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  @Builder
  inputPasteMenu() {
    Menu() {
      MenuItem({ content: '粘贴' })
        .onClick(() => this.pastePlainTextFromBoard())
      if (this.inputText !== '') {
        MenuItem({ content: '清空输入' })
          .onClick(() => {
            this.inputText = '';
          })
      }
      if (this.pendingClip !== null) {
        MenuItem({ content: '粘贴并发送「' + this.pendingClip.name + '」' })
          .contentFontColor(ThemeStore.accent(this.themeId))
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
  quoteSnippetInBubble(m: ChatMsg) {
    if (m.replyToText !== '') {
      Row({ space: 6 }) {
        Column()
          .width(2)
          .height(14)
          .borderRadius(1)
          .backgroundColor(m.fromMe ? '#B8FFFFFF' : ThemeStore.accent(this.themeId))
        Text((m.replyToFromMe ? '我: ' : (this.findContactName(this.selectedId) + ': ')) + m.replyToText)
          .fontSize(10)
          .fontColor(m.fromMe ? '#DCEEFF' : ThemeStore.textTertiary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 6, right: 6, top: 3, bottom: 3 })
      .borderRadius(6)
      .backgroundColor(m.fromMe ? '#22FFFFFF' : $r('app.color.gnx_surface'))
      .margin({ bottom: 4 })
    }
  }

  @Builder
  commonBubbleMenuItems(m: ChatMsg, idx: number) {
    if (!m.recalled) {
      MenuItem({ content: '引用' })
        .onClick(() => {
          this.activeBubbleMenuIdx = -1;
          this.quoteMessage(m);
        })
    }
    if (m.fromMe && !m.recalled) {
      MenuItem({ content: '撤回' })
        .onClick(() => {
          this.activeBubbleMenuIdx = -1;
          this.recallMessage(idx);
        })
    }
    MenuItem({ content: '删除' })
      .contentFontColor($r('app.color.gnx_error'))
      .onClick(() => {
        this.activeBubbleMenuIdx = -1;
        this.deleteMessage(idx);
      })
  }

  @Builder
  textBubbleMenu(m: ChatMsg, idx: number) {
    Menu() {
      this.commonBubbleMenuItems(m, idx)
    }
  }

  @Builder
  attachmentBubbleMenu(m: ChatMsg, idx: number) {
    Menu() {
      MenuItem({ content: '打开' })
        .onClick(() => {
          this.activeBubbleMenuIdx = -1;
          this.openAttachment(m, idx);
        })
      MenuItem({ content: '另存为…' })
        .onClick(() => {
          this.activeBubbleMenuIdx = -1;
          this.saveAttachmentAs(m);
        })
      if (m.fileId !== '') {
        MenuItem({ content: '重新下载' })
          .onClick(() => {
            this.activeBubbleMenuIdx = -1;
            this.downloadAttachment(m, idx, false);
          })
      }
      this.commonBubbleMenuItems(m, idx)
    }
  }

  @Builder
  shareBubbleMenu(m: ChatMsg, idx: number) {
    Menu() {
      if (!isShareMsgExpired(m)) {
        MenuItem({ content: '打开画板' })
          .onClick(() => {
            this.activeBubbleMenuIdx = -1;
            this.openBoardShare(m);
          })
        MenuItem({ content: '立即销毁分享' })
          .contentFontColor($r('app.color.gnx_error'))
          .onClick(() => {
            this.activeBubbleMenuIdx = -1;
            this.destroyBoardShareFromMenu(m);
          })
      } else {
        MenuItem({ content: '已到期销毁' })
          .enabled(false)
      }
      this.commonBubbleMenuItems(m, idx)
    }
  }

  @Builder
  chatBubble(m: ChatMsg, idx: number) {
    if (m.recalled) {
      Row() {
        Text('你撤回了一条消息')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onMouse((ev: MouseEvent) => {
            if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
              this.activeBubbleMenuIdx = idx;
            }
          })
          .gesture(LongPressGesture({ repeat: false }).onAction(() => {
            this.activeBubbleMenuIdx = idx;
          }))
          .bindContextMenu(this.activeBubbleMenuIdx === idx, this.textBubbleMenu(m, idx), {
            onDisappear: () => {
              if (this.activeBubbleMenuIdx === idx) {
                this.activeBubbleMenuIdx = -1;
              }
            }
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    } else {
    Row() {
      if (m.shareId !== '') {
        Row() {
          Column({ space: 6 }) {
            Row({ space: 10 }) {
              Stack({ alignContent: Alignment.Center }) {
                SymbolGlyph(isShareMsgExpired(m) ? $r('sys.symbol.xmark_circle') : $r('sys.symbol.square_grid_2x2'))
                  .fontSize(17)
                  .fontColor([isShareMsgExpired(m)
                    ? ThemeStore.textTertiary(this.textLight)
                    : (m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.accent(this.themeId))])
              }
              .width(34)
              .height(34)
              .borderRadius(9)
              .backgroundColor(isShareMsgExpired(m)
                ? (m.fromMe ? '#22FFFFFF' : $r('app.color.gnx_surface'))
                : (m.fromMe ? '#28FFFFFF' : $r('app.color.gnx_surface')))
              .flexShrink(0)

              Column({ space: 4 }) {
                Text(m.shareTitle !== '' ? m.shareTitle : '思维画板分享')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(isShareMsgExpired(m)
                    ? ThemeStore.textTertiary(this.textLight)
                    : (m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight)))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')

                // 名称下方小图标：锁（密码）、钟+时长（时效），已销毁则置灰提示
                Row({ space: 8 }) {
                  if (isShareMsgExpired(m)) {
                    Text('已销毁')
                      .fontSize(10)
                      .fontColor(m.fromMe ? '#E0FFFFFF' : $r('app.color.gnx_error'))
                  } else {
                    if (m.shareHasPassword) {
                      SymbolGlyph($r('sys.symbol.lock_fill'))
                        .fontSize(11)
                        .fontColor([m.fromMe ? '#F0FFFFFF' : ThemeStore.textSecondary(this.textLight)])
                    }
                    if (m.shareExpiresAt !== '') {
                      Row({ space: 2 }) {
                        SymbolGlyph($r('sys.symbol.clock'))
                          .fontSize(11)
                          .fontColor([m.fromMe ? '#F0FFFFFF' : ThemeStore.textSecondary(this.textLight)])
                        Text(formatShareTtlLabel(m.shareExpiresAt, m.shareTtlHours))
                          .fontSize(10)
                          .fontColor(m.fromMe ? '#F0FFFFFF' : ThemeStore.textSecondary(this.textLight))
                      }
                    }
                    Text(String(m.shareNodeCount) + ' 节点'
                      + (m.shareFileCount > 0 ? (' · ' + String(m.shareFileCount) + ' 附件') : ''))
                      .fontSize(10)
                      .fontColor(m.fromMe ? '#D8FFFFFF' : ThemeStore.textTertiary(this.textLight))
                  }
                }
                .alignItems(VerticalAlign.Center)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .width('78%')
          .padding({ left: 12, right: 14, top: 10, bottom: 10 })
          .borderRadius(12)
          .clip(true)
          .opacity(isShareMsgExpired(m) ? 0.62 : 1.0)
          .backgroundColor(m.fromMe ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.openBoardShare(m);
          })
          .onMouse((ev: MouseEvent) => {
            if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
              this.activeBubbleMenuIdx = idx;
            }
          })
          .gesture(LongPressGesture({ repeat: false }).onAction(() => {
            this.activeBubbleMenuIdx = idx;
          }))
          .bindContextMenu(this.activeBubbleMenuIdx === idx, this.shareBubbleMenu(m, idx), {
            onDisappear: () => {
              if (this.activeBubbleMenuIdx === idx) {
                this.activeBubbleMenuIdx = -1;
              }
            }
          })
        }
      } else if (m.fileName !== '') {
        Row() {
          Column({ space: 6 }) {
          Row({ space: 8 }) {
            SymbolGlyph(this.kindIcon(m.fileKind))
              .fontSize(24)
              .fontColor([m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.accent(this.themeId)])
              .flexShrink(0)
            Column({ space: 2 }) {
              Text(m.fileName)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(formatFileSize(m.fileSize) +
                (m.fileSynced ? ' · 云端已校验' : ' · 本地副本') +
                (m.fileSha256 !== '' ? ' · SHA ' + shortSha256(m.fileSha256) : ''))
                .fontSize(11)
                .fontColor(m.fromMe ? '#E8FFFFFF' : ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (m.savedPath !== '') {
              Row() {
                MacFloat({ radius: 10 }) {
                  Row({ space: 3 }) {
                    SymbolGlyph($r('sys.symbol.checkmark'))
                      .fontSize(10)
                      .fontColor([m.fromMe ? ThemeStore.onAccent(this.themeId) : $r('app.color.gnx_success')])
                    Text('已保存')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(m.fromMe ? ThemeStore.onAccent(this.themeId) : $r('app.color.gnx_success'))
                  }
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .backgroundColor(m.fromMe ? '#28FFFFFF' : $r('app.color.gnx_surface'))
                  .onClick(() => this.openAttachment(m, idx))
                }
              }
              .flexShrink(0)
            } else if (m.fileId !== '') {
              Row() {
                MacFloat({ radius: 10 }) {
                  Text('下载')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.accent(this.themeId))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(10)
                    .backgroundColor(m.fromMe ? '#28FFFFFF' : $r('app.color.gnx_surface'))
                    .onClick(() => this.downloadAttachment(m, idx, false))
                }
              }
              .flexShrink(0)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (m.text !== '') {
            Text(m.text)
              .fontSize(13)
              .fontColor(m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight))
              .maxLines(6)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('86%')
        .padding({ left: 12, right: 12, top: 9, bottom: 9 })
        .borderRadius(12)
        .clip(true)
        .backgroundColor(m.fromMe ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        .onClick(() => {
          const now: number = Date.now();
          const isDoubleTap: boolean = this.lastBubbleTapIdx === idx && (now - this.lastBubbleTapTime) < 350;
          this.lastBubbleTapIdx = idx;
          this.lastBubbleTapTime = now;
          if (isDoubleTap) {
            this.lastBubbleTapIdx = -1;
            this.lastBubbleTapTime = 0;
            this.openAttachment(m, idx);
          }
        })
        .onMouse((ev: MouseEvent) => {
          if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
            this.activeBubbleMenuIdx = idx;
          }
        })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          this.activeBubbleMenuIdx = idx;
        }))
        .bindContextMenu(this.activeBubbleMenuIdx === idx, this.attachmentBubbleMenu(m, idx), {
          onDisappear: () => {
            if (this.activeBubbleMenuIdx === idx) {
              this.activeBubbleMenuIdx = -1;
            }
          }
        })
        }
      } else {
        Column({ space: 2 }) {
          this.quoteSnippetInBubble(m)
          Text(m.text)
            .fontSize(13)
            .fontColor(m.fromMe ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight))
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 10, right: 10, top: 7, bottom: 7 })
        .borderRadius(12)
        .constraintSize({ maxWidth: '72%' })
        .backgroundColor(m.fromMe ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        .onMouse((ev: MouseEvent) => {
          if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
            this.activeBubbleMenuIdx = idx;
          }
        })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          this.activeBubbleMenuIdx = idx;
        }))
        .bindContextMenu(this.activeBubbleMenuIdx === idx, this.textBubbleMenu(m, idx), {
          onDisappear: () => {
            if (this.activeBubbleMenuIdx === idx) {
              this.activeBubbleMenuIdx = -1;
            }
          }
        })
      }
    }
    .width('100%')
    .justifyContent(m.fromMe ? FlexAlign.End : FlexAlign.Start)
    }
  }

  @Builder
  chatCard() {
    if (this.selectedId === '') {
      Column() {
        GlassCard() {
          Column({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.person_2'))
              .fontSize(34)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('选择一位联系人')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('点击左侧联系人名字打开聊天卡片')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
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
              .fill(ThemeStore.accent(this.themeId))
            Text(this.findContactName(this.selectedId).substring(0, 1))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
          }
          .width(30)
          .height(30)
          Column({ space: 1 }) {
            Text(this.findContactName(this.selectedId))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text('GNX 演示聊天 · 联邦通讯就绪后互通')
              .fontSize(9)
              .fontColor(ThemeStore.textTertiary(this.textLight))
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
            ForEach(this.messages, (m: ChatMsg, idx: number) => {
              this.chatBubble(m, idx)
            }, (m: ChatMsg, idx: number) => m.id + '-' + idx + '-' + String(m.recalled) + '-' + m.replyToText
              + '-' + m.text + '-' + m.fileId + '-' + m.fileName + '-' + m.savedPath
              + '-' + m.shareId + '-' + String(m.shareDestroyed)
              + '-' + (this.activeBubbleMenuIdx === idx))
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
            .fontColor(this.chatNoticeError ? $r('app.color.gnx_error') : ThemeStore.textTertiary(this.textLight))
            .width('100%')
            .margin({ top: 6 })
        }

        if (this.pendingClip !== null) {
          Row({ space: 8 }) {
            SymbolGlyph(this.kindIcon(this.pendingClip.kind))
              .fontSize(15)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.pendingClip.name + ' · ' + formatFileSize(this.pendingClip.size))
              .fontSize(12)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            MacFloat({ radius: 10 }) {
              Text(this.sendingFile ? '上传中…' : '粘贴发送')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(10)
                .backgroundColor($r('app.color.gnx_surface'))
                .onClick(() => this.pasteAndSendFile())
            }
            MacFloat({ radius: 8 }) {
              Text('✕')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .padding({ left: 4, right: 4, top: 2, bottom: 2 })
                .onClick(() => {
                  FileClipboardStore.clear();
                  this.pendingClip = null;
                })
            }
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .margin({ top: 8 })
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
        }

        if (this.quotingMsg !== null) {
          Row({ space: 8 }) {
            Column()
              .width(3)
              .height(20)
              .borderRadius(1.5)
              .backgroundColor(ThemeStore.accent(this.themeId))
            Text((this.quotingMsg.fromMe ? '回复 我：' : ('回复 ' + this.findContactName(this.selectedId) + '：'))
              + chatMsgQuoteSummary(this.quotingMsg))
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
              .padding(4)
              .onClick(() => {
                this.quotingMsg = null;
              })
          }
          .width('100%')
          .padding({ left: 10, right: 8, top: 6, bottom: 6 })
          .margin({ top: 8 })
          .borderRadius(9)
          .backgroundColor(ThemeStore.navBg(this.themeId))
        }

        Row({ space: 8 }) {
          TextInput({ placeholder: '输入消息…', text: this.inputText })
            .fontSize(13)
            .height(36)
            .padding({ left: 12, right: 12 })
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(17)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.inputText = v;
            })
            .onSubmit(() => this.sendMessage())
            .bindContextMenu(this.inputPasteMenu(), ResponseType.RightClick)

          if (this.pendingClip !== null) {
            MacFloat({ radius: 17 }) {
              Row() {
                SymbolGlyph($r('sys.symbol.text_clipboard'))
                  .fontSize(15)
                  .fontColor([ThemeStore.accent(this.themeId)])
              }
              .width(34)
              .height(34)
              .justifyContent(FlexAlign.Center)
              .borderRadius(17)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => this.pasteAndSendFile())
            }
          }

          MacFloat({ radius: 17 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.paperplane'))
                .fontSize(14)
                .fontColor([ThemeStore.onAccent(this.themeId)])
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(17)
            .backgroundColor(ThemeStore.accent(this.themeId))
            .onClick(() => this.sendMessage())
          }
        }
        .width('100%')
        .margin({ top: 8 })
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundEffect(ThemeStore.buildGlassEffect(
        this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
        this.wallpaperUri, this.wallpaperLumaDark))
      .linearGradient(ThemeStore.glassGradient(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .border(ThemeStore.glassBorder(
        this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
    }
  }

  private findContactName(id: string): string {
    const found: Contact | undefined = this.contacts.find((c: Contact) => c.id === id);
    return found === undefined ? '' : found.name;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Row() {
      // 左：联系人面板
      Column() {
        Row({ space: 8 }) {
          Text('联系人')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          Blank()
          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.person_badge_plus'))
                .fontSize(14)
                .fontColor([ThemeStore.textSecondary(this.textLight)])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.showAdd = !this.showAdd;
            })
          }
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
                .fontColor(ThemeStore.textTertiary(this.textLight))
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
      .width(this.contactPanelWidth)
      .height('100%')
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(
        this.themeId, this.wallpaperUri, this.wallpaperLumaDark))

      TeamSplitHandle({
        accentColor: ThemeStore.accent(this.themeId),
        onResizeStart: (): void => {
          this.dragStartWidth = this.contactPanelWidth;
        },
        onResizeUpdate: (deltaX: number): void => {
          this.contactPanelWidth = Math.max(168, Math.min(420, Math.round(this.dragStartWidth + deltaX)));
        },
        onResizeEnd: (): void => {
          ThemeStore.setTeamSidebarWidth(this.contactPanelWidth);
        }
      })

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

      if (this.viewingShareMsg !== null) {
        BoardShareViewerOverlay({
          shareMsg: this.viewingShareMsg,
          onDestroyed: (shareId: string): void => {
            this.markShareDestroyedEverywhere(shareId);
          },
          onSavedToNotes: (title: string): void => {
            this.setNotice('已保存到笔记：「' + title + '」', false);
          },
          onClose: (): void => {
            this.viewingShareMsg = null;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
