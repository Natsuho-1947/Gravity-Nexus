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
  entityType: string = 'project'; // Issue #7 v8：实体类型（'project' | 'schedule'）；升级前遗留队列条目 JSON 反序列化后可能缺失，消费点一律经 entityResolved() 归一
  opType: string = ''; // 'upsert' | 'delete'
  baseRev: number = 0;
  newRev: number = 0;
  payload: string = ''; // 完整实体 JSON（delete 时空）
  actor: string = ''; // 'user' | 'agent' | 'system'
  createdAt: string = '';
  conflicted: boolean = false; // D-021②：服务端判冲突后置位，drain 跳过，待③冲突 UI 解决
  rejected: boolean = false; // PR #11 四轮 P1-1：服务端判 invalid（协议拒绝）后置位，drain 跳过，条目保留供诊断/恢复，不得静默丢弃

  constructor(opId: string, entityId: string, opType: string, baseRev: number,
    newRev: number, payload: string, actor: string, createdAt: string, entityType: string = 'project') {
    this.opId = opId;
    this.entityId = entityId;
    this.entityType = entityType;
    this.opType = opType;
    this.baseRev = baseRev;
    this.newRev = newRev;
    this.payload = payload;
    this.actor = actor;
    this.createdAt = createdAt;
  }
}

// 实体类型归一（PR #11 审查修复）：JSON 反序列化的旧条目缺失 entityType
// （undefined/''）时按 'project' 解释（与登记表下行 resolveEntityType 规则镜像，
// 缺失≠未知）；已知类型原样返回；未知非空类型保留原值——由调用方隔离，
// 不得落入 Project/Schedule 的普通写入路径（未来实体类型不被当前客户端误写）
export function entityResolved(raw: string | undefined): string {
  if (!raw) {
    return 'project';
  }
  return raw;
}

export class ActivityEvent {
  id: string = '';
  ts: string = ''; // ISO 时间
  deviceId: string = '';
  actor: string = ''; // 'user' | 'agent' | 'system'
  action: string = ''; // 'create' | 'update' | 'delete' | 'restore' | 'sync' | 'overdue'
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
  redact: boolean; // 默认 true：默认脱敏策略（deviceId 截 8 位、entityName 与 meta.query 打码）
  actorFilter: string; // 'all' | 'user' | 'agent' | 'system'
  actionFilter: string; // 'all' | 'create' | 'update' | 'delete' | 'reject' | 'overdue' | 'sync'
  timeFilter: string; // 'all' | 'today' | 'week'
  query: string; // 名称/实体 ID 搜索
  entityTypeFilter: string; // PR #14 P1-3：'all' | 'project' | 'schedule'（旧调用方未传时按 'all' 全量）
}

// JSONL 首行元信息：格式版本、导出时间、条数、脱敏标记、生效筛选。
// 之后每行一个 ActivityEvent（无 type 字段），消费方按 type==='meta' 区分首行。
export class ExportMetaLine {
  type: string = 'meta';
  format: string = 'gnx.activity.export/1';
  exportedAt: string = '';
  count: number = 0;
  redacted: boolean = true;
  // 脱敏策略描述：redact=true 时 'deviceId:8char-prefix,entityName:placeholder,query:placeholder'，
  // false 时 'none'（用户显式选择导出完整内容）。
  redaction: string = '';
  actorFilter: string = 'all';
  actionFilter: string = 'all';
  timeFilter: string = 'all';
  query: string = '';
  entityTypeFilter: string = 'all'; // PR #14 P1-3：实体类型筛选（'all' | 'project' | 'schedule'）
}

// D-021③：冲突记录——服务端判冲突（edit）或远端墓碑到达（delete）时生成，
// localJson/remoteJson 为冲突双方快照，用户四选一后消除。
export class ConflictItem {
  entityId: string = '';
  entityType: string = 'project'; // Issue #7 v8 §7：复合键之一（'project' | 'schedule'），旧记录缺失按 'project' 解释
  kind: string = ''; // 'edit' | 'delete'
  localJson: string = ''; // 冲突时的本地快照
  remoteJson: string = ''; // 远端 currentRecord / 墓碑快照
  createdAt: string = '';

  constructor(entityId: string, kind: string, localJson: string, remoteJson: string, createdAt: string,
    entityType: string = 'project') {
    this.entityId = entityId;
    this.entityType = entityType;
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
  private static readonly OVERDUE_MARKS_KEY = 'gnx_overdue_marks';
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
    try {
      const raw: Object = JSON.parse(text) as Object;
      return raw instanceof Array ? (raw as ActivityEvent[]) : [];
    } catch (_err) {
      return [];
    }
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

  // D-021②：待投递 = 未标记冲突、未被判 invalid 拒绝（PR #11 四轮 P1-1：拒绝条目
  // 隔离在队列防重投卡死，但保留 payload 供诊断与恢复，迁移门可感知）
  static pendingOutbox(): OutboxEntry[] {
    return SyncStore.outbox().filter((e: OutboxEntry) => !e.conflicted && !e.rejected);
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

  // PR #11 四轮 P1-1：按 opId 把条目标记为协议拒绝态（invalid）——与冲突隔离镜像：
  // 保留在队列（payload/审计信息不丢，不做静默丢弃），drain 永久跳过（服务端已按
  // 协议拒绝，重投无意义），迁移门经 rejected 标记感知"曾被拒绝"（下次启动重新检查）
  static markRejected(opIds: string[]): void {
    if (opIds.length === 0) {
      return;
    }
    const list: OutboxEntry[] = SyncStore.outbox();
    for (const entry of list) {
      if (opIds.indexOf(entry.opId) >= 0) {
        entry.rejected = true;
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
    try {
      const raw: Object = JSON.parse(text) as Object;
      return raw instanceof Array ? (raw as ConflictItem[]) : [];
    } catch (_err) {
      return [];
    }
  }

  // 同实体去重（PR #11 审查修复：按 (entityType, entityId) 复合键）：
  // 新冲突只覆盖同类型同 ID 的旧记录，不同实体类型即使 entityId 相同也各自保留，
  // 避免项目/日程冲突互相挤掉；旧记录缺失 entityType 按 'project' 解释（兼容规则不变）
  static addOrReplaceConflict(item: ConflictItem): void {
    const itemType: string = entityResolved(item.entityType);
    const list: ConflictItem[] = SyncStore.conflicts()
      .filter((c: ConflictItem) => !(entityResolved(c.entityType) === itemType && c.entityId === item.entityId));
    list.push(item);
    ReliableStore.setString(SyncStore.CONFLICTS_KEY, JSON.stringify(list));
  }

  static removeConflict(entityType: string, entityId: string): void {
    const type: string = entityResolved(entityType);
    const list: ConflictItem[] = SyncStore.conflicts()
      .filter((c: ConflictItem) => !(entityResolved(c.entityType) === type && c.entityId === entityId));
    ReliableStore.setString(SyncStore.CONFLICTS_KEY, JSON.stringify(list));
  }

  // Issue #7 v8 §7：冲突查询改为 (entityType, entityId) 复合键——两类实体的
  // ID 命名空间按构造不相交，但冲突定位不依赖 ID 前缀
  static conflictFor(entityType: string, entityId: string): ConflictItem | null {
    for (const c of SyncStore.conflicts()) {
      if (entityResolved(c.entityType) === entityType && c.entityId === entityId) {
        return c;
      }
    }
    return null;
  }

  // 冲突列表是否非空（PR #11 三轮 P1-1：迁移前对账门用——存在未解决冲突
  // 一律推迟迁移，等用户经冲突 UI 解决后下次启动自然重试）
  static hasConflicts(): boolean {
    return SyncStore.conflicts().length > 0;
  }

  // 该实体是否存在任何 Outbox 条目（含冲突隔离态）——下行遇墓碑时判断是否需要生成冲突；
  // Issue #7 v8 §7：复合键版本，旧队列条目 entityType 缺失按 'project' 解释
  static hasOutboxFor(entityType: string, entityId: string): boolean {
    for (const e of SyncStore.outbox()) {
      if (entityResolved(e.entityType) === entityType && e.entityId === entityId) {
        return true;
      }
    }
    return false;
  }

  // 移除某实体全部冲突隔离条目（解决冲突时清理，被解决动作取代）；复合键版本
  static removeConflictedEntriesFor(entityType: string, entityId: string): void {
    const list: OutboxEntry[] = SyncStore.outbox()
      .filter((e: OutboxEntry) => !(e.conflicted && entityResolved(e.entityType) === entityType
        && e.entityId === entityId));
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  // 移除某实体全部协议拒绝隔离条目（冲突解决时清理——用户对冲突的显式裁决已
  // 取代该实体的历史拒绝操作；不清理则迁移门 assessReconciliation 会永远感知
  // rejected 而推迟）。四轮 P1-1 的"隔离不静默丢弃"针对自动路径：这里的清理
  // 由用户显式裁决触发，语义为"裁决动作取代旧操作"，与 removeConflictedEntriesFor
  // 镜像；复合键版本
  static removeRejectedEntriesFor(entityType: string, entityId: string): void {
    const list: OutboxEntry[] = SyncStore.outbox()
      .filter((e: OutboxEntry) => !(e.rejected && entityResolved(e.entityType) === entityType
        && e.entityId === entityId));
    ReliableStore.setString(SyncStore.OUTBOX_KEY, JSON.stringify(list));
  }

  // ---- Issue #4：超时事件去重标记 ----
  // 键格式 "entityId|endDate"：同一项目同一截止周期只记一次超时事件；
  // 活动日志是环形缓冲（可能被逐出），去重必须依赖独立持久化键。
  // 改截止日期 → 新键 → 新周期；标记持久化在 gnx_store.json，跨重启/补记安全。

  static overdueMarks(): string[] {
    const text: string | undefined = AppStorage.get<string>(SyncStore.OVERDUE_MARKS_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    try {
      const raw: Object = JSON.parse(text) as Object;
      return raw instanceof Array ? (raw as string[]) : [];
    } catch (_err) {
      return [];
    }
  }

  static hasOverdueMark(mark: string): boolean {
    return SyncStore.overdueMarks().indexOf(mark) >= 0;
  }

  static addOverdueMark(mark: string): void {
    const list: string[] = SyncStore.overdueMarks();
    if (list.indexOf(mark) >= 0) {
      return;
    }
    list.push(mark);
    // 上限防护：与活动日志同量级，防已删项目/多次改期的残留标记无限累积。
    // 已知边界（GPT 复审 2026-12-02 记录，非阻塞）：超过上限后最早的标记被逐出，
    // 仍处于超期状态的旧项目理论上可能再次产生一次 overdue 事件；当前规模可接受，
    // 后续留存策略需关注（如按实体清理已删项目的标记）
    while (list.length > SyncStore.ACTIVITY_CAP) {
      list.shift();
    }
    ReliableStore.setString(SyncStore.OVERDUE_MARKS_KEY, JSON.stringify(list));
  }

  // ---- D-021⑤：操作历史 JSONL 导出 ----

  private static sameDay(ts: string, ref: Date): boolean {
    const d: Date = new Date(ts);
    return d.getFullYear() === ref.getFullYear() && d.getMonth() === ref.getMonth() && d.getDate() === ref.getDate();
  }

  // 筛选谓词——ActivityPage 列表渲染与 exportJsonl 导出/预览共用的唯一筛选实现，
  // 消除"页面筛一套、导出筛另一套"的重复逻辑漂移风险（GPT 复审问题 3）。
  // PR #14 P1-3：新增实体类型筛选——entityTypeFilter 非 'all' 时只留该类型事件
  //（事件侧 entityType 与登记表同经 entityResolved 归一，旧事件缺失按 'project'）。
  static matchActivityFilter(e: ActivityEvent, opts: ActivityExportOptions, now: Date): boolean {
    const q: string = opts.query.trim().toLowerCase();
    if (opts.actorFilter !== 'all' && e.actor !== opts.actorFilter) {
      return false;
    }
    if (opts.actionFilter !== 'all' && e.action !== opts.actionFilter) {
      return false;
    }
    const typeFilter: string = opts.entityTypeFilter !== '' ? opts.entityTypeFilter : 'all';
    if (typeFilter !== 'all' && entityResolved(e.entityType) !== typeFilter) {
      return false;
    }
    if (opts.timeFilter === 'today' && !SyncStore.sameDay(e.ts, now)) {
      return false;
    }
    if (opts.timeFilter === 'week') {
      // 近 7 天窗口：0 <= now-ts <= 7 天。未来时间戳与无效时间戳（NaN，比较均 false）一并排除
      const diff: number = now.getTime() - new Date(e.ts).getTime();
      if (!(diff >= 0 && diff <= 7 * 86400000)) {
        return false;
      }
    }
    if (q !== '' && e.entityName.toLowerCase().indexOf(q) < 0 && e.entityId.toLowerCase().indexOf(q) < 0) {
      return false;
    }
    return true;
  }

  // 按页面同款筛选导出审计事件为 JSONL 文本（时间正序，旧→新）：
  // 第一行 ExportMetaLine，之后每行一个 ActivityEvent。
  //
  // 默认脱敏策略（redact=true，规格第 5 节"导出前必须提供预览与隐私控制"）：
  // - deviceId：截断为 8 位前缀（保留设备区分度，去全局唯一标识）
  // - entityName：替换为占位符（项目名为用户内容，可能含客户/个人信息）
  // - meta 行 query：非空时替换为占位符（搜索词可能含敏感内容）
  // - 保留：entityId（稳定关联键）、事件 id/时间戳/actor/action/changedFields/revision（枚举与元数据）
  // redact=false：不脱敏，导出完整内容（用户显式选择）。
  // 事件只含元数据（ID/字段名/版本号），不含内容与聊天（守 D-020）。
  // activity() 每次解析全新副本，原地脱敏不影响存储。
  static exportJsonl(opts: ActivityExportOptions): string {
    const now: Date = new Date();
    const events: ActivityEvent[] = SyncStore.activity().filter((e: ActivityEvent) =>
      SyncStore.matchActivityFilter(e, opts, now));
    if (opts.redact) {
      for (const e of events) {
        if (e.deviceId.length > 8) {
          e.deviceId = e.deviceId.substring(0, 8);
        }
        e.entityName = '[redacted]';
      }
    }
    const meta: ExportMetaLine = new ExportMetaLine();
    meta.exportedAt = now.toISOString();
    meta.count = events.length;
    meta.redacted = opts.redact;
    meta.redaction = opts.redact ? 'deviceId:8char-prefix,entityName:placeholder,query:placeholder' : 'none';
    meta.actorFilter = opts.actorFilter;
    meta.actionFilter = opts.actionFilter;
    meta.timeFilter = opts.timeFilter;
    meta.entityTypeFilter = opts.entityTypeFilter !== '' ? opts.entityTypeFilter : 'all';
    const trimmedQuery: string = opts.query.trim();
    meta.query = opts.redact && trimmedQuery !== '' ? '[redacted]' : trimmedQuery;
    const lines: string[] = [JSON.stringify(meta)];
    for (const e of events) {
      lines.push(JSON.stringify(e));
    }
    return lines.join('\n') + '\n';
  }
}
