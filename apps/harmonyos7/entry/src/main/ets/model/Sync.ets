/**
 * D-021 第①步：离线优先同步与操作审计的持久化地基。
 * Sync foundation for D-021 step 1: durable outbox queue + append-only activity log.
 * 数据经 ReliableStore（fsync 写穿透，key: gnx_outbox / gnx_activity / gnx_device_id /
 * gnx_last_registry_rev / gnx_conflicts → gnx_store.json）落盘，
 * 必须在 EntryAbility.onCreate 里先调 SyncStore.init() 再访问任何数据。
 * 审计事件只记元数据（哈希/ID/版本/字段名），不复制大内容（规格第 6 节）。
 */

import { util } from '@kit.ArkTS';
import { ReliableStore } from './ReliableStore';

export class OutboxEntry {
  opId: string = ''; // UUID，投递幂等键
  entityId: string = '';
  opType: string = ''; // 'upsert' | 'delete'
  baseRev: number = 0;
  newRev: number = 0;
  payload: string = ''; // 完整实体 JSON（delete 时空）
  actor: string = ''; // 'user' | 'agent' | 'system'
  createdAt: string = '';
  conflicted: boolean = false; // D-021②：服务端判冲突后置位，drain 跳过，待③冲突 UI 解决

  constructor(opId: string, entityId: string, opType: string, baseRev: number,
    newRev: number, payload: string, actor: string, createdAt: string) {
    this.opId = opId;
    this.entityId = entityId;
    this.opType = opType;
    this.baseRev = baseRev;
    this.newRev = newRev;
    this.payload = payload;
    this.actor = actor;
    this.createdAt = createdAt;
  }
}

export class ActivityEvent {
  id: string = '';
  ts: string = ''; // ISO 时间
  deviceId: string = '';
  actor: string = ''; // 'user' | 'agent' | 'system'
  action: string = ''; // 'create' | 'update' | 'delete' | 'restore' | 'sync'
  entityType: string = 'project';
  entityId: string = '';
  entityName: string = '';
  changedFields: string[] = []; // 变更字段名列表
  revision: number = 0;

  constructor(id: string, ts: string, deviceId: string, actor: string, action: string,
    entityType: string, entityId: string, entityName: string, changedFields: string[], revision: number) {
    this.id = id;
    this.ts = ts;
    this.deviceId = deviceId;
    this.actor = actor;
    this.action = action;
    this.entityType = entityType;
    this.entityId = entityId;
    this.entityName = entityName;
    this.changedFields = changedFields;
    this.revision = revision;
  }
}

// D-021⑤：操作历史 JSONL 导出的筛选选项（镜像 ActivityPage 页面筛选状态）
export interface ActivityExportOptions {
  redactDeviceId: boolean; // 默认 true：完整 deviceId 缩减为 8 位前缀
  actorFilter: string; // 'all' | 'user' | 'agent' | 'system'
  actionFilter: string; // 'all' | 'create' | 'update' | 'delete' | 'sync'
  timeFilter: string; // 'all' | 'today' | 'week'
  query: string; // 名称/实体 ID 搜索
}

// JSONL 首行元信息：格式版本、导出时间、条数、脱敏标记、生效筛选。
// 之后每行一个 ActivityEvent（无 type 字段），消费方按 type==='meta' 区分首行。
export class ExportMetaLine {
  type: string = 'meta';
  format: string = 'gnx.activity.export/1';
  exportedAt: string = '';
  count: number = 0;
  redacted: boolean = true;
  actorFilter: string = 'all';
  actionFilter: string = 'all';
  timeFilter: string = 'all';
  query: string = '';
}

// D-021③：冲突记录——服务端判冲突（edit）或远端墓碑到达（delete）时生成，
// localJson/remoteJson 为冲突双方快照，用户四选一后消除。
export class ConflictItem {
  entityId: string = '';
  kind: string = ''; // 'edit' | 'delete'
  localJson: string = ''; // 冲突时的本地快照
  remoteJson: string = ''; // 远端 currentRecord / 墓碑快照
  createdAt: string = '';

  constructor(entityId: string, kind: string, localJson: string, remoteJson: string, createdAt: string) {
    this.entityId = entityId;
    this.kind = kind;
    this.localJson = localJson;
    this.remoteJson = remoteJson;
    this.createdAt = createdAt;
  }
}

export class SyncStore {
  private static readonly OUTBOX_KEY = 'gnx_outbox';
  private static readonly ACTIVITY_KEY = 'gnx_activity';
  private static readonly DEVICE_KEY = 'gnx_device_id';
  private static readonly REGISTRY_REV_KEY = 'gnx_last_registry_rev';
  private static readonly CONFLICTS_KEY = 'gnx_conflicts';
  private static readonly ACTIVITY_CAP = 500; // 环形上限，防无限增长

  static init(): void {
    PersistentStorage.persistProp<string>(SyncStore.OUTBOX_KEY, '');
    PersistentStorage.persistProp<string>(SyncStore.ACTIVITY_KEY, '');
    PersistentStorage.persistProp<string>(SyncStore.DEVICE_KEY, '');
    PersistentStorage.persistProp<number>(SyncStore.REGISTRY_REV_KEY, -1);
    PersistentStorage.persistProp<string>(SyncStore.CONFLICTS_KEY, '');
    if (SyncStore.deviceId() === '') {
      ReliableStore.setString(SyncStore.DEVICE_KEY, util.generateRandomUUID(true));
    }
  }

  static deviceId(): string {
    const v: string | undefined = AppStorage.get<string>(SyncStore.DEVICE_KEY);
    return v ?? '';
  }

  static newId(): string {
    return util.generateRandomUUID(true);
  }

  static outbox(): OutboxEntry[] {
    const text: string | undefined = AppStorage.get<string>(SyncStore.OUTBOX_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    const parsed: OutboxEntry[] = JSON.parse(text);
    return parsed;
  }

  static enqueue(entry: OutboxEntry): void {
    const list: OutboxEntry[] = SyncStore.outbox();
    list.push(entry);
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  static activity(): ActivityEvent[] {
    const text: string | undefined = AppStorage.get<string>(SyncStore.ACTIVITY_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    const parsed: ActivityEvent[] = JSON.parse(text);
    return parsed;
  }

  static record(event: ActivityEvent): void {
    const list: ActivityEvent[] = SyncStore.activity();
    list.push(event);
    while (list.length > SyncStore.ACTIVITY_CAP) {
      list.shift();
    }
    ReliableStore.setString(SyncStore.ACTIVITY_KEY, JSON.stringify(list));
  }

  static removeDelivered(opIds: string[]): void {
    if (opIds.length === 0) {
      return;
    }
    const list: OutboxEntry[] = SyncStore.outbox().filter((e: OutboxEntry) => opIds.indexOf(e.opId) < 0);
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  // D-021②：待投递 = 未标记冲突的条目
  static pendingOutbox(): OutboxEntry[] {
    return SyncStore.outbox().filter((e: OutboxEntry) => !e.conflicted);
  }

  // D-021②：按 opId 把条目标记为冲突态（保留在队列中，drain 跳过，等冲突解决流程）
  static markConflicted(opIds: string[]): void {
    if (opIds.length === 0) {
      return;
    }
    const list: OutboxEntry[] = SyncStore.outbox();
    for (const entry of list) {
      if (opIds.indexOf(entry.opId) >= 0) {
        entry.conflicted = true;
      }
    }
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  static lastSeenRegistryRev(): number {
    const v: number | undefined = AppStorage.get<number>(SyncStore.REGISTRY_REV_KEY);
    return v ?? -1;
  }

  static setLastSeenRegistryRev(rev: number): void {
    ReliableStore.setNumber(SyncStore.REGISTRY_REV_KEY, rev);
  }

  // ---- D-021③：冲突列表 ----

  static conflicts(): ConflictItem[] {
    const text: string | undefined = AppStorage.get<string>(SyncStore.CONFLICTS_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    return JSON.parse(text) as ConflictItem[];
  }

  // 同实体去重：新冲突覆盖旧记录，避免重复投递/重复下行时列表膨胀
  static addOrReplaceConflict(item: ConflictItem): void {
    const list: ConflictItem[] = SyncStore.conflicts().filter((c: ConflictItem) => c.entityId !== item.entityId);
    list.push(item);
    ReliableStore.setString(SyncStore.CONFLICTS_KEY, JSON.stringify(list));
  }

  static removeConflict(entityId: string): void {
    const list: ConflictItem[] = SyncStore.conflicts().filter((c: ConflictItem) => c.entityId !== entityId);
    ReliableStore.setString(SyncStore.CONFLICTS_KEY, JSON.stringify(list));
  }

  static conflictFor(entityId: string): ConflictItem | null {
    for (const c of SyncStore.conflicts()) {
      if (c.entityId === entityId) {
        return c;
      }
    }
    return null;
  }

  // 该实体是否存在任何 Outbox 条目（含冲突隔离态）——下行遇墓碑时判断是否需要生成冲突
  static hasOutboxFor(entityId: string): boolean {
    for (const e of SyncStore.outbox()) {
      if (e.entityId === entityId) {
        return true;
      }
    }
    return false;
  }

  // 移除某实体全部冲突隔离条目（解决冲突时清理，被解决动作取代）
  static removeConflictedEntriesFor(entityId: string): void {
    const list: OutboxEntry[] = SyncStore.outbox()
      .filter((e: OutboxEntry) => !(e.conflicted && e.entityId === entityId));
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  // ---- D-021⑤：操作历史 JSONL 导出 ----

  private static sameDay(ts: string, ref: Date): boolean {
    const d: Date = new Date(ts);
    return d.getFullYear() === ref.getFullYear() && d.getMonth() === ref.getMonth() && d.getDate() === ref.getDate();
  }

  // 按页面同款筛选导出审计事件为 JSONL 文本（时间正序，旧→新）：
  // 第一行 ExportMetaLine，之后每行一个 ActivityEvent。
  // 脱敏开启时 deviceId 截断为 8 位前缀；事件只含元数据（ID/字段名/版本号），
  // 不含内容与聊天（守 D-020）。activity() 每次解析全新副本，原地截断不影响存储。
  static exportJsonl(opts: ActivityExportOptions): string {
    const q: string = opts.query.trim().toLowerCase();
    const now: Date = new Date();
    const events: ActivityEvent[] = SyncStore.activity().filter((e: ActivityEvent) => {
      if (opts.actorFilter !== 'all' && e.actor !== opts.actorFilter) {
        return false;
      }
      if (opts.actionFilter !== 'all' && e.action !== opts.actionFilter) {
        return false;
      }
      if (opts.timeFilter === 'today' && !SyncStore.sameDay(e.ts, now)) {
        return false;
      }
      if (opts.timeFilter === 'week' && now.getTime() - new Date(e.ts).getTime() > 7 * 86400000) {
        return false;
      }
      if (q !== '' && e.entityName.toLowerCase().indexOf(q) < 0 && e.entityId.toLowerCase().indexOf(q) < 0) {
        return false;
      }
      return true;
    });
    if (opts.redactDeviceId) {
      for (const e of events) {
        if (e.deviceId.length > 8) {
          e.deviceId = e.deviceId.substring(0, 8);
        }
      }
    }
    const meta: ExportMetaLine = new ExportMetaLine();
    meta.exportedAt = now.toISOString();
    meta.count = events.length;
    meta.redacted = opts.redactDeviceId;
    meta.actorFilter = opts.actorFilter;
    meta.actionFilter = opts.actionFilter;
    meta.timeFilter = opts.timeFilter;
    meta.query = opts.query.trim();
    const lines: string[] = [JSON.stringify(meta)];
    for (const e of events) {
      lines.push(JSON.stringify(e));
    }
    return lines.join('\n') + '\n';
  }
}
