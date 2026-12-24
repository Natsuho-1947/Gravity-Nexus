import { ReliableStore } from './ReliableStore';

let gnxChatMsgSeq: number = 0;

function nextChatMsgId(): string {
  gnxChatMsgSeq += 1;
  return 'm-' + String(Date.now()) + '-' + String(gnxChatMsgSeq);
}

export class ChatMsg {
  id: string = '';
  fromMe: boolean = false;
  text: string = '';
  fileName: string = '';
  fileSize: number = 0;
  fileKind: string = '';
  fileId: string = '';
  fileSha256: string = '';
  fileSynced: boolean = false;
  fileRelPath: string = '';
  savedPath: string = '';
  // 临时画板分享气泡字段（shareId 非空时渲染为画板分享卡片）
  shareId: string = '';
  shareTitle: string = '';
  shareHasPassword: boolean = false;
  shareExpiresAt: string = '';
  shareTtlHours: number = 0;
  shareDestroyed: boolean = false;
  shareNodeCount: number = 0;
  shareFileCount: number = 0;
  // 撤回与引用字段
  recalled: boolean = false;
  replyToId: string = '';
  replyToFromMe: boolean = false;
  replyToText: string = '';

  constructor(fromMe: boolean, text: string) {
    this.id = nextChatMsgId();
    this.fromMe = fromMe;
    this.text = text;
  }

  static file(fromMe: boolean, fileName: string, fileSize: number, fileKind: string,
    fileId: string, fileSha256: string, fileSynced: boolean, caption: string = '',
    fileRelPath: string = '', savedPath: string = ''): ChatMsg {
    const m: ChatMsg = new ChatMsg(fromMe, caption);
    m.fileName = fileName;
    m.fileSize = fileSize;
    m.fileKind = fileKind;
    m.fileId = fileId;
    m.fileSha256 = fileSha256;
    m.fileSynced = fileSynced;
    m.fileRelPath = fileRelPath;
    m.savedPath = savedPath;
    return m;
  }

  static boardShare(
    fromMe: boolean,
    shareId: string,
    shareTitle: string,
    hasPassword: boolean,
    expiresAt: string,
    ttlHours: number,
    nodeCount: number,
    fileCount: number
  ): ChatMsg {
    const m: ChatMsg = new ChatMsg(fromMe, '');
    m.fileKind = 'board';
    m.shareId = shareId;
    m.shareTitle = shareTitle;
    m.shareHasPassword = hasPassword;
    m.shareExpiresAt = expiresAt;
    m.shareTtlHours = ttlHours;
    m.shareDestroyed = false;
    m.shareNodeCount = nodeCount;
    m.shareFileCount = fileCount;
    return m;
  }
}

export function chatMsgQuoteSummary(m: ChatMsg): string {
  if (m.recalled) {
    return '已撤回的消息';
  }
  if (m.shareId !== '') {
    return '[画板] ' + (m.shareTitle !== '' ? m.shareTitle : '思维画板分享');
  }
  if (m.fileName !== '') {
    return '[文件] ' + m.fileName;
  }
  const clean: string = m.text.trim().replace(/\s+/g, ' ');
  return clean.length > 60 ? (clean.slice(0, 60) + '…') : clean;
}

export class ChatThread {
  contactId: string = '';
  messages: ChatMsg[] = [];

  constructor(contactId: string, messages: ChatMsg[]) {
    this.contactId = contactId;
    this.messages = messages;
  }
}

export function isShareMsgExpired(m: ChatMsg, nowMs: number = Date.now()): boolean {
  if (m.shareDestroyed) {
    return true;
  }
  if (m.shareExpiresAt === '') {
    return false;
  }
  const expMs: number = Date.parse(m.shareExpiresAt);
  if (isNaN(expMs)) {
    return false;
  }
  return nowMs >= expMs;
}

export function formatShareTtlLabel(expiresAt: string, ttlHours: number, nowMs: number = Date.now()): string {
  if (expiresAt === '') {
    return ttlHours > 0 ? (String(Math.round(ttlHours)) + 'h') : '';
  }
  const expMs: number = Date.parse(expiresAt);
  if (isNaN(expMs)) {
    return ttlHours > 0 ? (String(Math.round(ttlHours)) + 'h') : '';
  }
  const diffMs: number = expMs - nowMs;
  if (diffMs <= 0) {
    return '已过期';
  }
  const totalMins: number = Math.ceil(diffMs / 60000);
  if (totalMins < 60) {
    return String(totalMins) + 'm';
  }
  const totalHours: number = Math.ceil(diffMs / 3600000);
  if (totalHours <= 72) {
    return String(totalHours) + 'h';
  }
  const days: number = Math.ceil(diffMs / 86400000);
  return String(days) + 'd';
}

// 聊天记录本地持久化：写穿透到 gnx_store.json，进程被杀/重启后文件气泡不丢
export class ChatStore {
  static readonly KEY: string = 'gnx_chat_messages';
  static readonly TICK_KEY: string = 'gnx_chat_updated_tick';

  static load(): ChatThread[] {
    const text: string | undefined = AppStorage.get<string>(ChatStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: ChatThread[] = [];
    try {
      parsed = JSON.parse(text);
    } catch (err) {
      return [];
    }
    if (!parsed) {
      return [];
    }
    for (const t of parsed) {
      if (!t.contactId) {
        t.contactId = '';
      }
      if (!t.messages) {
        t.messages = [];
      }
      for (const m of t.messages) {
        if (!m.id) m.id = nextChatMsgId();
        if (!m.text) m.text = '';
        if (!m.fileName) m.fileName = '';
        if (!m.fileKind) m.fileKind = '';
        if (!m.fileId) m.fileId = '';
        if (!m.fileSha256) m.fileSha256 = '';
        if (!m.fileRelPath) m.fileRelPath = '';
        if (!m.savedPath) m.savedPath = '';
        if (m.fileSize === undefined) m.fileSize = 0;
        if (m.fileSynced === undefined) m.fileSynced = false;
        if (!m.shareId) m.shareId = '';
        if (!m.shareTitle) m.shareTitle = '';
        if (m.shareHasPassword === undefined) m.shareHasPassword = false;
        if (!m.shareExpiresAt) m.shareExpiresAt = '';
        if (m.shareTtlHours === undefined) m.shareTtlHours = 0;
        if (m.shareDestroyed === undefined) m.shareDestroyed = false;
        if (m.shareNodeCount === undefined) m.shareNodeCount = 0;
        if (m.shareFileCount === undefined) m.shareFileCount = 0;
        if (m.recalled === undefined) m.recalled = false;
        if (!m.replyToId) m.replyToId = '';
        if (m.replyToFromMe === undefined) m.replyToFromMe = false;
        if (!m.replyToText) m.replyToText = '';
      }
    }
    return parsed;
  }

  static save(threads: ChatThread[]): void {
    ReliableStore.setString(ChatStore.KEY, JSON.stringify(threads));
  }

  static notifyUpdated(): void {
    AppStorage.setOrCreate<number>(ChatStore.TICK_KEY, Date.now());
  }

  static appendToContact(contactId: string, msg: ChatMsg): void {
    if (contactId === '') {
      return;
    }
    const threads: ChatThread[] = ChatStore.load();
    let found: boolean = false;
    for (const t of threads) {
      if (t.contactId === contactId) {
        t.messages.push(msg);
        found = true;
        break;
      }
    }
    if (!found) {
      threads.push(new ChatThread(contactId, [msg]));
    }
    ChatStore.save(threads);
    ChatStore.notifyUpdated();
  }
}
