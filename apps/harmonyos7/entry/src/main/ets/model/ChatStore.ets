import { ReliableStore } from './ReliableStore';

export class ChatMsg {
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

  constructor(fromMe: boolean, text: string) {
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
}

export class ChatThread {
  contactId: string = '';
  messages: ChatMsg[] = [];

  constructor(contactId: string, messages: ChatMsg[]) {
    this.contactId = contactId;
    this.messages = messages;
  }
}

// 聊天记录本地持久化：写穿透到 gnx_store.json，进程被杀/重启后文件气泡不丢
export class ChatStore {
  static readonly KEY: string = 'gnx_chat_messages';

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
        if (!m.text) {
          m.text = '';
        }
        if (!m.fileName) {
          m.fileName = '';
        }
        if (!m.fileKind) {
          m.fileKind = '';
        }
        if (!m.fileId) {
          m.fileId = '';
        }
        if (!m.fileSha256) {
          m.fileSha256 = '';
        }
        if (!m.fileRelPath) {
          m.fileRelPath = '';
        }
        if (!m.savedPath) {
          m.savedPath = '';
        }
        if (m.fileSize === undefined) {
          m.fileSize = 0;
        }
        if (m.fileSynced === undefined) {
          m.fileSynced = false;
        }
      }
    }
    return parsed;
  }

  static save(threads: ChatThread[]): void {
    ReliableStore.setString(ChatStore.KEY, JSON.stringify(threads));
  }
}
