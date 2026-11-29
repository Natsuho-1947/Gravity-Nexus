/**
 * 项目数据模型：项目页 / 日历路线图 / 日历任务栏 共用同一份数据。
 * Project data model shared by ProjectsPage, calendar roadmap bars and quest panel.
 * 数据存 AppStorage（key: gnx_projects，JSON 字符串，经 PersistentStorage 落盘），跨页自动同步。
 * D-021 第①步：所有变更走 createOne/updateOne/deleteOne 统一写路径——
 * 实体版本号自增、写入持久化 Outbox、追加审计事件，离线可用、联网后补投递。
 */

import { AgentClient } from '../net/AgentClient';
import { OutboxEntry, ActivityEvent, SyncStore } from './Sync';

export const PRESET_COLORS: string[] =
  ['#B8860B', '#007AFF', '#34C759', '#FF9500', '#FF3B30', '#AF52DE', '#5856D6', '#8E8E93'];

export class Project {
  id: string = '';
  name: string = '';
  desc: string = ''; // 备注/任务内容
  color: string = '#B8860B';
  startDate: string = ''; // YYYY-MM-DD
  endDate: string = ''; // YYYY-MM-DD
  byAgent: boolean = false; // 是否由 Agent 分配
  cc: string[] = []; // 抄送目标（联系人名，可多选，收纳卡片时发送）
  ccSent: string[] = []; // 已发送的抄送名单（锁定不可再选，可追加新人）
  hidden: boolean = false; // 在日历路线图与任务栏隐藏
  revision: number = 0; // D-021：实体版本号，本地变更 +1（冲突判定依据，禁止时间戳判胜）
  origin: string = 'user'; // 创建者：'user' | 'agent' | 'system'
  lastModifiedBy: string = 'user'; // 最后修改者
  updatedAt: string = ''; // ISO 时间，仅供展示，不参与冲突判定

  constructor(id: string, name: string, desc: string, color: string,
    startDate: string, endDate: string, byAgent: boolean, cc: string[], ccSent: string[], hidden: boolean) {
    this.id = id;
    this.name = name;
    this.desc = desc;
    this.color = color;
    this.startDate = startDate;
    this.endDate = endDate;
    this.byAgent = byAgent;
    this.cc = cc;
    this.ccSent = ccSent;
    this.hidden = hidden;
  }
}

export function parseDate(s: string): Date {
  const parts: string[] = s.split('-');
  return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]));
}

export function formatDate(d: Date): string {
  const m: number = d.getMonth() + 1;
  const day: number = d.getDate();
  return d.getFullYear() + '-' + (m < 10 ? '0' + m : '' + m) + '-' + (day < 10 ? '0' + day : '' + day);
}

// '2026-11-18' -> '11.18'
export function formatShort(s: string): string {
  const parts: string[] = s.split('-');
  return parts[1] + '.' + parts[2];
}

// 抄送名列表 -> '王总、李工'
export function ccLabel(p: Project): string {
  return p.cc.join('、');
}

// 已发送名单 -> '王总、李工'
export function ccSentLabel(p: Project): string {
  return p.ccSent.join('、');
}

export class ProjectStore {
  private static readonly KEY = 'gnx_projects';
  private static readonly FIELD_NAMES: string[] =
    ['name', 'desc', 'color', 'startDate', 'endDate', 'byAgent', 'cc', 'ccSent', 'hidden'];
  private static draining: boolean = false; // 投递去重：一次只发一轮

  static initPersistence(): void {
    PersistentStorage.persistProp<string>(ProjectStore.KEY, '');
  }

  static ensureSeeded(): void {
    const text: string | undefined = AppStorage.get<string>(ProjectStore.KEY);
    if (text !== undefined && text !== '') {
      return;
    }
    const defaults: Project[] = [
      new Project('p-seed-1', 'GNX 客户端开发', '鸿蒙客户端：导航、日历、Agent 聊天',
        '#B8860B', '2026-11-18', '2026-11-30', true, [], [], false),
      new Project('p-seed-2', 'OpenClaw 接入', '后端迁移 Mac mini 并接入 OpenClaw',
        '#007AFF', '2026-11-24', '2026-12-05', true, [], [], false),
      new Project('p-seed-3', '月度复盘会', '11 月工作复盘与 12 月规划',
        '#34C759', '2026-11-27', '2026-11-28', false, ['王总'], [], false)
    ];
    const now: string = new Date().toISOString();
    for (const p of defaults) {
      p.revision = 1;
      p.origin = 'system';
      p.lastModifiedBy = 'system';
      p.updatedAt = now;
    }
    ProjectStore.save(defaults);
  }

  static load(): Project[] {
    const text: string | undefined = AppStorage.get<string>(ProjectStore.KEY);
    if (text === undefined || text === '') {
      return [];
    }
    const parsed: Project[] = JSON.parse(text);
    // 兼容旧数据：补齐新字段 / 迁移旧格式（cc 曾为单字符串，ccSent 曾为 boolean）
    for (const p of parsed) {
      if (!(p.cc instanceof Array)) {
        const legacy: string = p.cc;
        p.cc = legacy !== undefined && legacy !== null && legacy !== '' ? [legacy] : [];
      }
      if (!(p.ccSent instanceof Array)) {
        // 旧 boolean 版：true 时当时勾选的 cc 即为已发送名单
        p.ccSent = p.ccSent === true ? p.cc.slice() : [];
      }
      if (!p.desc) {
        p.desc = '';
      }
      p.hidden = p.hidden === true;
      // D-021：旧记录补版本号与操作者
      if (!p.revision) {
        p.revision = 1;
      }
      if (!p.origin) {
        p.origin = 'user';
      }
      if (!p.lastModifiedBy) {
        p.lastModifiedBy = 'user';
      }
    }
    return parsed;
  }

  // 原始整包写入（种子/兼容路径用，不入 Outbox、不记审计）
  static save(list: Project[]): void {
    AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(list));
    // 任务同步给 Agent（失败静默，不影响本地）
    AgentClient.syncTasks(JSON.stringify({ tasks: list })).catch(() => {
    });
  }

  // D-021：新建实体——版本 1、入 Outbox、记审计
  static createOne(p: Project, actor: string): void {
    const now: string = new Date().toISOString();
    p.revision = 1;
    p.origin = actor;
    p.lastModifiedBy = actor;
    p.updatedAt = now;
    const list: Project[] = ProjectStore.load();
    list.push(p);
    AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(list));
    ProjectStore.enqueueOp(p, 'upsert', 0, 1, actor);
    ProjectStore.recordEvent(actor, 'create', p, []);
    ProjectStore.drainOutbox();
  }

  // D-021：修改实体——自动 diff 变更字段、版本 +1、入 Outbox、记审计；无变化则不写
  static updateOne(id: string, actor: string, mutate: (p: Project) => void): void {
    const list: Project[] = ProjectStore.load();
    for (const p of list) {
      if (p.id !== id) {
        continue;
      }
      const before: string[] = ProjectStore.snapshotFields(p);
      mutate(p);
      const changed: string[] = ProjectStore.diffFields(before, p);
      if (changed.length === 0) {
        return;
      }
      const baseRev: number = p.revision;
      p.revision = baseRev + 1;
      p.lastModifiedBy = actor;
      p.updatedAt = new Date().toISOString();
      AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(list));
      ProjectStore.enqueueOp(p, 'upsert', baseRev, p.revision, actor);
      ProjectStore.recordEvent(actor, 'update', p, changed);
      ProjectStore.drainOutbox();
      return;
    }
  }

  // D-021：删除实体——墓碑操作入 Outbox、记审计
  static deleteOne(id: string, actor: string): void {
    const list: Project[] = ProjectStore.load();
    let target: Project | undefined = undefined;
    const rest: Project[] = [];
    for (const p of list) {
      if (p.id === id) {
        target = p;
      } else {
        rest.push(p);
      }
    }
    if (target === undefined) {
      return;
    }
    const baseRev: number = target.revision;
    AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(rest));
    ProjectStore.enqueueOp(target, 'delete', baseRev, baseRev + 1, actor);
    ProjectStore.recordEvent(actor, 'delete', target, []);
    ProjectStore.drainOutbox();
  }

  static outboxCount(): number {
    return SyncStore.outbox().length;
  }

  // 投递：把当前 Outbox 快照对应的状态整包推给后端（第②步再改逐条版本感知），
  // 成功即出队对应条目，失败静默留队下次变更时再试
  static drainOutbox(): void {
    if (ProjectStore.draining) {
      return;
    }
    const pending: OutboxEntry[] = SyncStore.outbox();
    if (pending.length === 0) {
      return;
    }
    ProjectStore.draining = true;
    const opIds: string[] = [];
    for (const e of pending) {
      opIds.push(e.opId);
    }
    AgentClient.syncTasks(JSON.stringify({ tasks: ProjectStore.load() })).then((ok: boolean) => {
      ProjectStore.draining = false;
      if (ok) {
        SyncStore.removeDelivered(opIds);
      }
    }).catch(() => {
      ProjectStore.draining = false;
    });
  }

  private static snapshotFields(p: Project): string[] {
    return [p.name, p.desc, p.color, p.startDate, p.endDate,
      p.byAgent ? '1' : '0', p.cc.join(','), p.ccSent.join(','), p.hidden ? '1' : '0'];
  }

  private static diffFields(before: string[], p: Project): string[] {
    const after: string[] = ProjectStore.snapshotFields(p);
    const changed: string[] = [];
    for (let i = 0; i < ProjectStore.FIELD_NAMES.length; i++) {
      if (before[i] !== after[i]) {
        changed.push(ProjectStore.FIELD_NAMES[i]);
      }
    }
    return changed;
  }

  private static enqueueOp(p: Project, opType: string, baseRev: number, newRev: number, actor: string): void {
    const entry: OutboxEntry = new OutboxEntry(SyncStore.newId(), p.id, opType, baseRev, newRev,
      opType === 'delete' ? '' : JSON.stringify(p), actor, new Date().toISOString());
    SyncStore.enqueue(entry);
  }

  private static recordEvent(actor: string, action: string, p: Project, changedFields: string[]): void {
    const event: ActivityEvent = new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
      SyncStore.deviceId(), actor, action, 'project', p.id, p.name, changedFields, p.revision);
    SyncStore.record(event);
  }
}
