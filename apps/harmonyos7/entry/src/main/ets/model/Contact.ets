/**
 * 联系人数据模型：团队页（联系人列表 + 聊天卡片）、侧边栏搜索、抄送目标下拉共用。
 * Contact data model shared by TeamPage (contact list + chat card), sidebar search,
 * and the cc-target picker. 数据存 AppStorage（key: gnx_contacts，JSON 字符串），
 * 写穿透 ReliableStore（fsync）落盘，重启不丢（2026-12-01 前未持久化，历史版本重启丢联系人）。
 */

import { ReliableStore } from './ReliableStore';

export class Contact {
  id: string = '';
  name: string = '';
  title: string = ''; // 职位/备注（如：王总 · 上级）

  constructor(id: string, name: string, title: string) {
    this.id = id;
    this.name = name;
    this.title = title;
  }
}

export class ContactStore {
  private static readonly KEY = 'gnx_contacts';

  static ensureSeeded(): void {
    if (AppStorage.get<string>(ContactStore.KEY) === undefined) {
      const defaults: Contact[] = [
        new Contact('c-seed-1', '王总', '上级'),
        new Contact('c-seed-2', '李工', '同事'),
        new Contact('c-seed-3', '小陈', '下属')
      ];
      ContactStore.save(defaults);
    }
  }

  static load(): Contact[] {
    const text: string | undefined = AppStorage.get<string>(ContactStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    let parsed: Contact[] = [];
    try {
      const raw: Object = JSON.parse(text) as Object;
      if (!(raw instanceof Array)) {
        return [];
      }
      parsed = raw as Contact[];
    } catch (_err) {
      return [];
    }
    for (const c of parsed) {
      if (!c.title) {
        c.title = '';
      }
    }
    return parsed;
  }

  static save(list: Contact[]): void {
    ReliableStore.setString(ContactStore.KEY, JSON.stringify(list));
  }
}
