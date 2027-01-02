/**
 * 项目数据模型：项目页 / 日历路线图 / 日历任务栏 共用同一份数据。
 * Project data model shared by ProjectsPage, calendar roadmap bars and quest panel.
 * 数据存 AppStorage（key: gnx_projects，JSON 字符串），写穿透 ReliableStore（fsync）落盘，跨页自动同步。
 * D-021 第①步：所有变更走 createOne/updateOne/deleteOne 统一写路径——
 * 实体版本号自增、写入持久化 Outbox、追加审计事件，离线可用、联网后补投递。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentClient, RemoteTaskRecord, OpsResponse } from '../net/AgentClient';
import { OutboxEntry, ActivityEvent, SyncStore, ConflictItem, entityResolved } from './Sync';
import { ReliableStore } from './ReliableStore';
import { SyncSchema } from './SyncSchema';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// D-021②：/agent/tasks/ops 请求体（task-sync v0.3）
// Issue #7 v8：操作携带 entityType（'project' | 'schedule'），服务端 ② 解析、
// ⑤ 类型守卫、⑥b 载荷一致性校验均依赖该字段；缺失按 'project'（旧客户端兼容）
class SyncOp {
  opId: string;
  entityId: string;
  opType: string; // 'upsert' | 'delete'
  entityType: string; // 'project' | 'schedule'
  baseRev: number;
  newRev: number;
  actor: string;
  payload: Project | null; // delete 时为 null

  constructor(opId: string, entityId: string, opType: string, entityType: string, baseRev: number,
    newRev: number, actor: string, payload: Project | null) {
    this.opId = opId;
    this.entityId = entityId;
    this.opType = opType;
    this.entityType = entityType;
    this.baseRev = baseRev;
    this.newRev = newRev;
    this.actor = actor;
    this.payload = payload;
  }
}

class OpsRequest {
  deviceId: string;
  ops: SyncOp[];

  constructor(deviceId: string, ops: SyncOp[]) {
    this.deviceId = deviceId;
    this.ops = ops;
  }
}

export const PRESET_COLORS: string[] =
  ['#B8860B', '#007AFF', '#34C759', '#FF9500', '#FF3B30', '#AF52DE', '#5856D6', '#8E8E93'];

// PR #11 三轮 P1-1：迁移前对账结果。Promise settle ≠ 投递成功——drainOutbox 在
// 网络失败（catch 兜底）与服务端 conflict（正常分类处理）时都会 settle，
// 迁移门必须凭显式结果判定，不得把 settle 等同于对账完成。
// PR #11 四轮 P1-1：对账成功只接受 applied/duplicate；服务端 invalid（协议拒绝）
// 不得算成功——新增 REJECTED 区分协议拒绝与网络失败（NETWORK_FAILURE）。
export enum ReconcileResult {
  RECONCILED = 'RECONCILED', // 所有相关旧 Project 操作已成功投递并完成对账
  NETWORK_FAILURE = 'NETWORK_FAILURE', // 网络或服务端请求失败（条目留队，迁移必须推迟）
  REJECTED = 'REJECTED', // 服务端按协议拒绝（invalid）：操作隔离保留、迁移必须推迟（与网络失败区分）
  CONFLICT = 'CONFLICT', // 存在服务端 conflict（未解决冲突，迁移必须推迟）
  PENDING_OPS = 'PENDING_OPS', // 仍存在未处理的旧 Project Outbox 操作（迁移必须推迟）
  SUSPENDED = 'SUSPENDED' // 同步暂停（Index 启动链已提前拦截，此为防御值）
}

// PR #11 四轮 P1-1：一次批量投递的显式结果（drainOutboxEx 承载，join 语义下在途
// 批次的所有等待方拿到同一结果）。requestSucceeded=false 仅指网络/服务端请求失败
// （条目留队重试）；invalidOpIds 非空 = 服务端按协议拒绝过操作（条目已隔离保留，
// 对账不得视为成功）。
export class DrainBatchResult {
  requestSucceeded: boolean = false;
  invalidOpIds: string[] = [];
}

// PR #11 三轮 P1-1 测试钩子：注入 /agent/tasks/ops 提交实现（仅 ohosTest 用；
// 生产恒 null，走 AgentClient 真实网络请求）。签名与 AgentClient.submitOps 一致，
// 使迁移对账门测试可在无网络环境覆盖：网络失败 / 服务端 conflict /
// 响应缺结果（残留待处理）/ 全部成功对账 四条路径——测试走真实投递管线
// （组包/出队/冲突登记），非模拟最终状态。
export class DrainSubmitHook {
  static impl: ((payloadJson: string) => Promise<OpsResponse>) | null = null;
}

export class Project {
  id: string = '';
  name: string = '';
  desc: string = ''; // 备注/任务内容
  location: string = ''; // PR #19：地点（伪 Project 视图透传自 Schedule；项目自身可留空）
  color: string = '#B8860B';
  startDate: string = ''; // YYYY-MM-DD
  endDate: string = ''; // YYYY-MM-DD
  byAgent: boolean = false; // 是否由 Agent 分配
  cc: string[] = []; // 抄送目标（联系人名，可多选，收纳卡片时发送）
  ccSent: string[] = []; // 已发送的抄送名单（锁定不可再选，可追加新人）
  hidden: boolean = false; // 在日历路线图与任务栏隐藏
  done: boolean = false; // Issue #4：已完成（收进项目栏(已完成)分组，任务栏/日历/首页不再显示）
  doneAt: string = ''; // 完成时间（ISO，仅供展示，不参与冲突判定）
  status: string = 'active'; // PR 1：项目多状态 'active' | 'paused' | 'archived' | 'done'（与 done 保持一致，兼容旧版）
  linkedNoteIds: string[] = []; // PR 2：关联笔记/画板 ID 列表（仅引用，不复制本体）
  linkedFilePaths: string[] = []; // PR 2：关联文件相对路径列表（仅引用，不复制本体）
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

// '2026-11-18' -> '11.18'；非完整日期原样返回（畸形数据防御，不抛错）
export function formatShort(s: string): string {
  const parts: string[] = s.split('-');
  if (parts.length < 3) {
    return s;
  }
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

// 日程 vs 项目：起止同日（且有起日）即为单日日程，其余（跨天/无日期）为项目
// 过渡态（Issue #7 阶段三前）：恢复 PR #8 已验证的 UI 分离体验；底层 v8 独立实体
// 上线后由 Schedule.entityType 判定取代本派生分类
export function isSchedule(p: Project): boolean {
  return p.startDate !== '' && p.startDate === p.endDate;
}

// PR 1：项目多状态归一化（向后兼容旧记录：缺 status 时按 done 推断）
export function normalizeProjectStatus(raw: string | undefined, done: boolean): string {
  if (raw === 'active' || raw === 'paused' || raw === 'archived' || raw === 'done') {
    return raw;
  }
  return done ? 'done' : 'active';
}

export function projectStatusOf(p: Project): string {
  return normalizeProjectStatus(p.status, p.done);
}

export function isProjectPaused(p: Project): boolean {
  return projectStatusOf(p) === 'paused';
}

export function isProjectArchived(p: Project): boolean {
  return projectStatusOf(p) === 'archived';
}

export function isProjectDone(p: Project): boolean {
  return p.done || projectStatusOf(p) === 'done';
}

export function projectStatusLabel(status: string): string {
  if (status === 'paused') {
    return '已暂停';
  }
  if (status === 'archived') {
    return '已归档';
  }
  if (status === 'done') {
    return '已完成';
  }
  return '进行中';
}

export function cleanStringList(raw: string[] | undefined): string[] {
  if (!(raw instanceof Array)) {
    return [];
  }
  const out: string[] = [];
  const seen: Set<string> = new Set<string>();
  for (const item of raw) {
    if (typeof item === 'string') {
      const clean: string = item.trim();
      if (clean !== '' && !seen.has(clean)) {
        seen.add(clean);
        out.push(clean);
      }
    }
  }
  return out;
}

export function projectLinkedCount(p: Project): number {
  const nLen: number = p.linkedNoteIds instanceof Array ? p.linkedNoteIds.length : 0;
  const fLen: number = p.linkedFilePaths instanceof Array ? p.linkedFilePaths.length : 0;
  return nLen + fLen;
}

// PR #14 P2-2：数据变更 tick——写路径（createOne/updateOne/deleteOne、下行合并、
// 迁移完成）落盘后写入 AppStorage 时间戳；已挂载页面（首页/日历/侧边栏搜索）经
// @StorageLink('gnx_data_tick') @Watch 监听并按最新数据刷新，解决冷启动异步同步
// 完成后页面仍显示旧数据、应用内增删改后侧边栏搜索不更新两个问题。
export const DATA_TICK_KEY: string = 'gnx_data_tick';

// PR #14 审查 P3：改为单调递增计数而非 Date.now()——同一毫秒内连续两次写操作
// 时间戳相同会导致 @Watch 不触发（页面漏刷新）；计数器只在内存（AppStorage 不
// 持久化），重启后重新挂载页面不依赖历史值。
let dataTickSeq: number = 0;

export function bumpDataTick(): void {
  dataTickSeq += 1;
  AppStorage.setOrCreate<number>(DATA_TICK_KEY, dataTickSeq);
}

export class ProjectStore {
  private static readonly KEY = 'gnx_projects';
  private static readonly FIELD_NAMES: string[] =
    ['name', 'desc', 'location', 'color', 'startDate', 'endDate', 'byAgent', 'cc', 'ccSent', 'hidden',
      'done', 'doneAt', 'status', 'linkedNoteIds', 'linkedFilePaths'];
  private static draining: boolean = false; // 投递去重：一次只发一轮
  // 在途投递批次的 promise（DrainBatchResult：requestSucceeded=批次请求成功完成
  // 响应处理，false=网络/服务端请求失败，条目留队；invalidOpIds=服务端按协议
  // 拒绝的 opId 列表，条目隔离保留）。drainOutbox 在"已在投递中"被再次调用时
  // 返回它（join）而非立即 resolve——调用方可凭返回值区分两种语义：
  // "投递已完成"（await 该 promise settle，如 Index 迁移链：先等迁移前旧操作
  // 完成有效对账再启动迁移）与"投递已发起"（内部触发点 createOne/updateOne/
  // deleteOne 拿到即继续，不等网络）。失败也 settle（catch 兜底），未完成操作
  // 留队，不错误出队。
  private static drainingResultPromise: Promise<DrainBatchResult> = Promise.resolve(ProjectStore.resolvedBatch());

  static initPersistence(): void {
    // legacy：读旧 persistent_storage（仅作 ReliableStore 一次迁移来源，此后不再依赖）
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
    let parsed: Project[] = [];
    try {
      const raw: Object = JSON.parse(text) as Object;
      if (!(raw instanceof Array)) {
        return [];
      }
      parsed = raw as Project[];
    } catch (_err) {
      return [];
    }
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
      if (typeof p.location !== 'string') {
        p.location = '';
      }
      // 核心字段兜底：畸形/部分记录（如缺 startDate 的旧式载荷）不带 undefined 进 UI（formatShort 会 split）
      if (!p.name) {
        p.name = '';
      }
      if (!p.color) {
        p.color = '#B8860B';
      }
      if (!p.startDate) {
        p.startDate = '';
      }
      if (!p.endDate) {
        p.endDate = '';
      }
      p.hidden = p.hidden === true;
      // Issue #4：旧记录补完成态默认值；PR 1：补项目多状态并保持 done 一致
      p.done = p.done === true;
      if (!p.doneAt) {
        p.doneAt = '';
      }
      p.status = normalizeProjectStatus(p.status, p.done);
      if (p.status === 'done' && !p.done) {
        p.done = true;
      } else if (p.done && p.status === 'active') {
        p.status = 'done';
      }
      p.linkedNoteIds = cleanStringList(p.linkedNoteIds);
      p.linkedFilePaths = cleanStringList(p.linkedFilePaths);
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

  // 原始整包写入（种子/兼容路径用，不入 Outbox、不记审计；上行同步统一走 drainOutbox）
  static save(list: Project[]): void {
    ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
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
    ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
    ProjectStore.enqueueOp(p, 'upsert', 0, 1, actor);
    ProjectStore.recordEvent(actor, 'create', p, []);
    bumpDataTick(); // PR #14 P2-2：数据变更落盘 → 通知已挂载页面（首页/日历/侧边栏搜索）刷新
    ProjectStore.drainOutbox();
    // 新建即已超期（截止日为过去）→ 立即巡检记事件，不等下次启动
    ProjectStore.checkOverdue();
  }

  // D-021：修改实体——自动 diff 变更字段、版本 +1、入 Outbox、记审计；无变化则不写。
  // 冲突感知：该实体存在未决冲突时，本地修改基于远端版本 rebase（保留本地=用户主动编辑即表态），
  // 旧冲突与隔离条目一并清除。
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
      const conflict: ConflictItem | null = SyncStore.conflictFor('project', id);
      let baseRev: number = p.revision;
      if (conflict !== null) {
        baseRev = ProjectStore.remoteRevOf(conflict);
      }
      p.revision = baseRev + 1;
      p.lastModifiedBy = actor;
      p.updatedAt = new Date().toISOString();
      ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
      ProjectStore.enqueueOp(p, 'upsert', baseRev, p.revision, actor);
      ProjectStore.recordEvent(actor, 'update', p, changed);
      if (conflict !== null) {
        SyncStore.removeConflictedEntriesFor('project', id);
        SyncStore.removeConflict('project', id);
      }
      bumpDataTick(); // PR #14 P2-2：数据变更落盘 → 通知已挂载页面刷新
      ProjectStore.drainOutbox();
      // 运行期改截止日期/完成态 → 立即巡检：改到过去当场记 overdue 事件，
      // 不依赖下次启动；恢复已完成项目若仍在超期周期内由 mark 去重
      ProjectStore.checkOverdue();
      return;
    }
  }

  // D-021：删除实体——墓碑操作入 Outbox、记审计（冲突感知：rebase 到远端版本，远端已删则顺带清冲突）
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
    const conflict: ConflictItem | null = SyncStore.conflictFor('project', id);
    let baseRev: number = target.revision;
    if (conflict !== null) {
      baseRev = ProjectStore.remoteRevOf(conflict);
    }
    ReliableStore.setString(ProjectStore.KEY, JSON.stringify(rest));
    ProjectStore.enqueueOp(target, 'delete', baseRev, baseRev + 1, actor);
    ProjectStore.recordEvent(actor, 'delete', target, []);
    if (conflict !== null) {
      SyncStore.removeConflictedEntriesFor('project', id);
      SyncStore.removeConflict('project', id);
    }
    bumpDataTick(); // PR #14 P2-2：数据变更落盘 → 通知已挂载页面刷新
    ProjectStore.drainOutbox();
  }

  static outboxCount(): number {
    return SyncStore.outbox().length;
  }

  // Issue #4：超时巡检——到期未完成的项目记一次系统事件（actor='system'，action='overdue'，
  // changedFields=['endDate']）。触发点：EntryAbility.onCreate/onForeground（前台转回补记）、
  // downSync 导入/采纳远端后（服务器导入的已超期项目无需二次重启）、createOne/updateOne 后
  // （运行期新建/改期/恢复完成态立即生效）、resolveTakeRemote 后（采纳远端新截止日）。
  // 同一项目同一截止周期只记一次（去重键 "id|endDate" 持久化，见 SyncStore.overdueMarks）；
  // 完成后不再产生；改截止日期 → 新键即新周期。超时与完成语义独立：超时事件不改变项目数据、
  // 不入 Outbox（客户端权威，超时是派生状态，非用户操作）。
  static checkOverdue(): void {
    const today: string = formatDate(new Date());
    for (const p of ProjectStore.load()) {
      const st: string = projectStatusOf(p);
      if (p.done || st === 'done' || st === 'paused' || st === 'archived' || p.endDate === '' || p.endDate >= today) {
        continue;
      }
      const mark: string = p.id + '|' + p.endDate;
      if (SyncStore.hasOverdueMark(mark)) {
        continue;
      }
      SyncStore.addOverdueMark(mark);
      ProjectStore.recordEvent('system', 'overdue', p, ['endDate']);
    }
  }

  // 投递：把未冲突的 Outbox 条目按 task-sync v0.3 批量提交（POST /agent/tasks/ops）。
  // applied/duplicate/invalid → 出队（invalid 属协议错误，重投无意义，丢弃防毒丸）；
  // conflict → 标记冲突态隔离在队列中，等第③步冲突 UI 解决；网络失败静默留队下次再试。
  // PR #11 审查修复：同步暂停（Schema 高于客户端）时统一在此外口拦截——
  // 不发上行、不推进 registryRev，条目留队待恢复后投递（本地读写不受影响）。
  // 对外语义（PR #11 二轮/三轮）：Promise settle ≠ 投递成功——settle 只代表
  // "批次已处理完"（成败、冲突由队列条目与冲突列表承载）；迁移链需要的
  // "投递成功"判定由 reconcileBeforeMigration 的显式结果给出。
  static drainOutbox(): Promise<void> {
    return ProjectStore.drainOutboxEx().then(() => {});
  }

  // 批量投递的实现与状态承载（PR #11 三轮 P1-1 由 drainOutbox 拆出；四轮 P1-1
  // 返回值升级为 DrainBatchResult）：
  // - requestSucceeded=true=批次请求成功完成响应处理（含 conflict 分类登记与
  //   invalid 隔离，不代表无冲突/无拒绝——由 invalidOpIds 与冲突列表承载）；
  // - requestSucceeded=false=网络/服务端请求失败（条目留队，下次再试）；
  // - invalidOpIds=服务端按协议拒绝（invalid 或未知状态）的 opId——条目隔离保留
  //   在队列（markRejected，drain 跳过、payload 不丢），对账不得视为成功；
  // 暂停/空队返回 requestSucceeded=true 且无拒绝。在途批次再次调用返回同一
  // promise（join）；测试经 DrainSubmitHook 注入实现。
  private static drainOutboxEx(): Promise<DrainBatchResult> {
    if (SyncSchema.syncSuspended()) {
      return Promise.resolve(ProjectStore.resolvedBatch());
    }
    if (ProjectStore.draining) {
      // 已有在途批次：等待它 settle（join），不另起一批、也不立即返回
      return ProjectStore.drainingResultPromise;
    }
    const pending: OutboxEntry[] = SyncStore.pendingOutbox();
    if (pending.length === 0) {
      return Promise.resolve(ProjectStore.resolvedBatch());
    }
    ProjectStore.draining = true;
    const ops: SyncOp[] = [];
    for (const e of pending) {
      const payload: Project | null = e.opType === 'upsert' ? JSON.parse(e.payload) as Project : null;
      ops.push(new SyncOp(e.opId, e.entityId, e.opType, entityResolved(e.entityType),
        e.baseRev, e.newRev, e.actor, payload));
    }
    const request: OpsRequest = new OpsRequest(SyncStore.deviceId(), ops);
    let responsePromise: Promise<OpsResponse>;
    if (DrainSubmitHook.impl !== null) {
      responsePromise = DrainSubmitHook.impl(JSON.stringify(request));
    } else {
      responsePromise = AgentClient.submitOps(JSON.stringify(request));
    }
    ProjectStore.drainingResultPromise = responsePromise.then((resp: OpsResponse) => {
      ProjectStore.draining = false;
      const results = resp.results instanceof Array ? resp.results : [];
      const done: string[] = [];
      const conflicts: string[] = [];
      const invalid: string[] = [];
      for (const r of results) {
        if (r.status === 'conflict') {
          conflicts.push(r.opId);
          // D-021③：捕获冲突双方快照供冲突 UI 呈现（本地=该操作的 payload；delete 冲突则本地为空）
          // Issue #7 v8 §7：冲突按 (entityType, entityId) 复合键登记，类型取自队列条目
          let localSnap: string = '';
          let entryType: string = 'project';
          for (const e of pending) {
            if (e.opId === r.opId) {
              localSnap = e.opType === 'upsert' ? e.payload : '';
              entryType = entityResolved(e.entityType);
              break;
            }
          }
          const remoteSnap: string = r.currentRecord !== null && r.currentRecord !== undefined
            ? JSON.stringify(r.currentRecord) : '';
          SyncStore.addOrReplaceConflict(new ConflictItem(r.entityId, 'edit', localSnap, remoteSnap,
            new Date().toISOString(), entryType));
        } else if (r.status === 'applied' || r.status === 'duplicate') {
          // PR #11 四轮 P1-1：对账成功只接受 applied / duplicate
          done.push(r.opId);
        } else {
          // PR #11 四轮 P1-1：invalid（协议拒绝）及一切未知状态——不得当成功出队：
          // 隔离保留（诊断与恢复信息不丢）+ hilog 诊断，迁移门经结果感知拒绝
          invalid.push(r.opId);
        }
      }
      SyncStore.removeDelivered(done);
      SyncStore.markConflicted(conflicts);
      SyncStore.markRejected(invalid);
      for (const opId of invalid) {
        for (const e of pending) {
          if (e.opId === opId) {
            hilog.warn(DOMAIN, TAG,
              'op rejected by server, quarantined in outbox: opId=%{public}s entityId=%{public}s opType=%{public}s entityType=%{public}s baseRev=%{public}d newRev=%{public}d',
              opId, e.entityId, e.opType, entityResolved(e.entityType), e.baseRev, e.newRev);
            break;
          }
        }
      }
      if (resp.registryRev > 0) {
        SyncStore.setLastSeenRegistryRev(resp.registryRev);
      }
      const batchResult: DrainBatchResult = new DrainBatchResult();
      batchResult.requestSucceeded = true;
      batchResult.invalidOpIds = invalid;
      return batchResult;
    }).catch(() => {
      ProjectStore.draining = false;
      return ProjectStore.failedBatch();
    });
    return ProjectStore.drainingResultPromise;
  }

  // 四轮 P1-1：批次结果的两种平凡值（暂停/空队=成功无拒绝；网络失败=请求未成功）
  private static resolvedBatch(): DrainBatchResult {
    const r: DrainBatchResult = new DrainBatchResult();
    r.requestSucceeded = true;
    return r;
  }

  private static failedBatch(): DrainBatchResult {
    return new DrainBatchResult();
  }

  // PR #11 三轮 P1-1：迁移前有效对账门。与 drainOutbox"settle 即返回"不同，
  // 显式区分对账未完成的情形（NETWORK_FAILURE / REJECTED / CONFLICT /
  // PENDING_OPS，及防御值 SUSPENDED），调用方（启动迁移链）必须凭 RECONCILED
  // 才能执行迁移，其余一律推迟本轮迁移——不丢弃 Outbox、不删除本地 Project、
  // 不改用户已有数据（迁移幂等，下次启动自然重试）；普通离线编辑与 Outbox
  // 重试行为不受影响（本门只在启动迁移链上判定，不拦截普通投递入口）。
  // 四轮 P1-1：服务端 invalid（协议拒绝）不得当成功——批次结果含拒绝 op 时
  // 返回 REJECTED（与网络失败区分：拒绝条目已隔离保留，重试无意义，但迁移
  // 必须推迟，防止"操作被拒绝后迁移删源导致用户修改丢失"）。
  static reconcileBeforeMigration(): Promise<ReconcileResult> {
    if (SyncSchema.syncSuspended()) {
      return Promise.resolve(ReconcileResult.SUSPENDED);
    }
    return ProjectStore.drainOutboxEx().then((result: DrainBatchResult) => {
      if (!result.requestSucceeded) {
        return ReconcileResult.NETWORK_FAILURE;
      }
      if (result.invalidOpIds.length > 0) {
        return ReconcileResult.REJECTED;
      }
      return ProjectStore.assessReconciliation();
    });
  }

  // 对账评估（批次请求成功后）：冲突列表非空或存在冲突态 Project 条目 → CONFLICT；
  // 存在被服务端拒绝（invalid）的隔离条目 → REJECTED（四轮 P1-1：任意实体类型——
  // 协议拒绝无用户解决路径，留下即代表客户端与服务端契约不一致，迁移必须推迟，
  // 下次启动经本扫描重新感知，防止"操作曾被拒绝而迁移门失忆"）；
  // 仍有待投递旧 Project 操作（如服务端响应缺结果残留）→ PENDING_OPS；否则 RECONCILED。
  // 日程类型操作不阻断迁移（迁移只涉及 Project 源记录与新建副本）；冲突列表含
  // 任意实体类型——未解决冲突一律等用户处理，迁移推迟。
  static assessReconciliation(): ReconcileResult {
    if (SyncStore.hasConflicts()) {
      return ReconcileResult.CONFLICT;
    }
    for (const e of SyncStore.outbox()) {
      if (e.conflicted && entityResolved(e.entityType) === 'project') {
        return ReconcileResult.CONFLICT;
      }
    }
    for (const e of SyncStore.outbox()) {
      if (e.rejected) {
        return ReconcileResult.REJECTED;
      }
    }
    for (const e of SyncStore.pendingOutbox()) {
      if (entityResolved(e.entityType) === 'project') {
        return ReconcileResult.PENDING_OPS;
      }
    }
    return ReconcileResult.RECONCILED;
  }

  // D-021②：下行同步——项目侧记录合并（PR #14 P1-2 由 ProjectStore.downSync 重构而来：
  // 拉取/rev 判重/lastSeenRegistryRev 推进上收到 SyncCoordinator.downSync 统一编排，
  // 本方法只负责 entityType='project' 的记录合并，供协调器单次遍历登记表时分发）。
  // 按契约第 7 节合并：未知且非墓碑 → 导入；远端 revision 更高且本地无待投递操作 → 采纳远端；
  // 墓碑与有 pending 操作的实体跳过（墓碑留待第③步冲突 UI 呈现）。
  // PR #11 修复④：只处理 entityResolved 解析为 'project' 的记录，
  // schedule 与未知类型（未来实体）一律跳过隔离——当前客户端不认识的数据不得被
  // fromRemote 误导入为无日期 Project，留在登记表等支持它的客户端版本处理。
  // 返回本次是否有数据变更（协调器据此推进 gnx_data_tick）。
  static mergeProjectRecords(remotes: RemoteTaskRecord[]): boolean {
    const list: Project[] = ProjectStore.load();
    const pendingEntities: string[] = [];
    for (const e of SyncStore.pendingOutbox()) {
      if (entityResolved(e.entityType) === 'project' && pendingEntities.indexOf(e.entityId) < 0) {
        pendingEntities.push(e.entityId);
      }
    }
    let changed: boolean = false;
    for (const r of remotes) {
      // Issue #7 v8：schedule 记录由 SyncCoordinator 分发至日程侧合并；
      // PR #11 修复④：未知非空类型同样隔离，只有解析为 'project' 的记录走
      // 导入/采纳/删除冲突路径
      if (entityResolved(r.entityType) !== 'project') {
        continue;
      }
      let local: Project | undefined = undefined;
      for (const p of list) {
        if (p.id === r.id) {
          local = p;
          break;
        }
      }
      if (r.deleted) {
        // D-021③：远端墓碑 + 本地记录仍在 + 无在途操作 → 删除冲突，交冲突 UI 裁决
        // （有自己的删除在途时不算冲突，投递路径会正常处理）
        if (local !== undefined && !SyncStore.hasOutboxFor('project', r.id)) {
          SyncStore.addOrReplaceConflict(new ConflictItem(r.id, 'delete', JSON.stringify(local),
            JSON.stringify(r), new Date().toISOString()));
        }
        continue;
      }
      if (local === undefined) {
        // 本地无记录但该实体存在待投递操作（典型：离线删除尚未送达）→ 跳过导入，
        // 等投递对账后自然收敛。否则会把刚删的实体"复活"（先导入、后墓碑的时序问题，
        // 2026-12-02 真机测试暴露：离线删除的两条种子项目在联网启动时被重新导入）。
        if (pendingEntities.indexOf(r.id) >= 0) {
          continue;
        }
        const imported: Project = ProjectStore.fromRemote(r);
        list.push(imported);
        changed = true;
        ProjectStore.recordEvent(r.origin !== '' ? r.origin : 'agent', 'create', imported, []);
      } else if (pendingEntities.indexOf(r.id) < 0 && r.revision > local.revision) {
        const before: string[] = ProjectStore.snapshotFields(local);
        ProjectStore.applyRemote(local, r);
        const diff: string[] = ProjectStore.diffFields(before, local);
        changed = true;
        ProjectStore.recordEvent(r.lastModifiedBy !== '' ? r.lastModifiedBy : r.origin, 'update', local, diff);
      }
    }
    if (changed) {
      ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
      // 导入/采纳远端后补跑超时巡检：服务器新导入的已超期项目无需二次重启，
      // 启动时的 checkOverdue 跑在 downSync 之前看不到它们；已完成项目照常跳过
      ProjectStore.checkOverdue();
    }
    return changed;
  }

  // D-021③：解决冲突——保留本地。本地版本基于远端 revision rebase 后重放：
  // 本地记录存在 → upsert 重放；本地已删除 → 删除意图保留，重放删除。
  static resolveKeepLocal(entityId: string): void {
    const conflict: ConflictItem | null = SyncStore.conflictFor('project', entityId);
    if (conflict === null) {
      return;
    }
    const remoteRev: number = ProjectStore.remoteRevOf(conflict);
    const list: Project[] = ProjectStore.load();
    let local: Project | undefined = undefined;
    for (const p of list) {
      if (p.id === entityId) {
        local = p;
        break;
      }
    }
    if (local !== undefined) {
      local.revision = remoteRev + 1;
      local.lastModifiedBy = 'user';
      local.updatedAt = new Date().toISOString();
      ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
      ProjectStore.enqueueOp(local, 'upsert', remoteRev, remoteRev + 1, 'user');
      ProjectStore.recordEvent('user', 'sync', local, []);
    } else {
      ProjectStore.enqueueDeleteOp(entityId, remoteRev, remoteRev + 1, 'user');
    }
    SyncStore.removeConflictedEntriesFor('project', entityId);
    SyncStore.removeConflict('project', entityId);
    ProjectStore.drainOutbox();
  }

  // D-021③：解决冲突——采用远端。远端删除 → 本地同步删除（远端即权威，无需再发操作）；
  // 远端有记录 → 覆盖本地（存在则替换字段，不存在则导入）。旧冲突与隔离条目清除。
  static resolveTakeRemote(entityId: string): void {
    const conflict: ConflictItem | null = SyncStore.conflictFor('project', entityId);
    if (conflict === null) {
      return;
    }
    const list: Project[] = ProjectStore.load();
    let local: Project | undefined = undefined;
    for (const p of list) {
      if (p.id === entityId) {
        local = p;
        break;
      }
    }
    const remote: RemoteTaskRecord | null = conflict.remoteJson !== ''
      ? JSON.parse(conflict.remoteJson) as RemoteTaskRecord : null;
    if (remote === null || remote.deleted) {
      if (local !== undefined) {
        const rest: Project[] = list.filter((p: Project) => p.id !== entityId);
        ReliableStore.setString(ProjectStore.KEY, JSON.stringify(rest));
        ProjectStore.recordEvent('user', 'delete', local, []);
      }
    } else if (local !== undefined) {
      ProjectStore.applyRemote(local, remote);
      ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
      ProjectStore.recordEvent(remote.lastModifiedBy !== '' ? remote.lastModifiedBy : remote.origin,
        'sync', local, []);
    } else {
      const imported: Project = ProjectStore.fromRemote(remote);
      list.push(imported);
      ReliableStore.setString(ProjectStore.KEY, JSON.stringify(list));
      ProjectStore.recordEvent(remote.origin !== '' ? remote.origin : 'agent', 'create', imported, []);
    }
    SyncStore.removeConflictedEntriesFor('project', entityId);
    SyncStore.removeConflict('project', entityId);
    // 采纳远端可能改截止日期/完成态 → 立即巡检
    ProjectStore.checkOverdue();
  }

  // 冲突记录里的远端 revision（快照缺失时返回 0，rebase 退化为普通新建路径）
  private static remoteRevOf(conflict: ConflictItem): number {
    if (conflict.remoteJson === '') {
      return 0;
    }
    const remote: RemoteTaskRecord = JSON.parse(conflict.remoteJson) as RemoteTaskRecord;
    return remote.revision > 0 ? remote.revision : 0;
  }

  // 无本地实体时入队删除操作（保留本地=重放删除意图）
  private static enqueueDeleteOp(entityId: string, baseRev: number, newRev: number, actor: string): void {
    SyncStore.enqueue(new OutboxEntry(SyncStore.newId(), entityId, 'delete', baseRev, newRev,
      '', actor, new Date().toISOString()));
  }

  // 远端记录 → 本地实体（显式字段拷贝，不引入 deleted 等远端专有字段）。
  // 核心字符串字段缺失/类型不符时按类默认值兜底：远端 JSON 不受本地类型约束，
  // 畸形记录不得把 undefined 带进本地状态（formatShort 会 split 导致 JSCrash）。
  private static fromRemote(r: RemoteTaskRecord): Project {
    const p: Project = new Project(r.id, ProjectStore.remoteStr(r.name, ''), ProjectStore.remoteStr(r.desc, ''),
      ProjectStore.remoteStr(r.color, '#B8860B'), ProjectStore.remoteStr(r.startDate, ''),
      ProjectStore.remoteStr(r.endDate, ''),
      r.byAgent === true, r.cc instanceof Array ? r.cc.slice() : [],
      r.ccSent instanceof Array ? r.ccSent.slice() : [], r.hidden === true);
    p.revision = r.revision;
    const originStr: string = ProjectStore.remoteStr(r.origin, '');
    p.origin = originStr !== '' ? originStr : 'agent';
    const modByStr: string = ProjectStore.remoteStr(r.lastModifiedBy, '');
    p.lastModifiedBy = modByStr !== '' ? modByStr : p.origin;
    p.updatedAt = ProjectStore.remoteStr(r.updatedAt, '');
    p.done = r.done === true;
    p.doneAt = typeof r.doneAt === 'string' ? r.doneAt : '';
    p.status = normalizeProjectStatus(r.status, p.done);
    if (p.status === 'done') {
      p.done = true;
    }
    p.linkedNoteIds = cleanStringList(r.linkedNoteIds);
    p.linkedFilePaths = cleanStringList(r.linkedFilePaths);
    return p;
  }

  // 远端字符串字段兜底：非 string（缺失/类型不符）返回 fallback
  private static remoteStr(v: string, fallback: string): string {
    return typeof v === 'string' ? v : fallback;
  }

  // 采纳远端记录到既有本地实体（内容九字段 + 来源四字段）。
  // 核心字符串字段缺失/类型不符时保留本地值（与 done/doneAt 同一"缺失=无表态"语义：
  // 畸形/部分记录不得清空本地内容，也不得把 undefined 带进本地状态）。
  // Issue #4 旧客户端兼容：远端记录不含 done 字段（旧客户端上传的 payload 没有
  // done/doneAt）时保留本地完成态，防止旧客户端的普通编辑把 done=true 冲掉；
  // 新客户端记录 done 为 boolean，按远端为准（显式 false 也是表态，正常采纳）。
  private static applyRemote(p: Project, r: RemoteTaskRecord): void {
    if (typeof r.name === 'string') {
      p.name = r.name;
    }
    if (typeof r.desc === 'string') {
      p.desc = r.desc;
    }
    if (typeof r.color === 'string') {
      p.color = r.color;
    }
    if (typeof r.startDate === 'string') {
      p.startDate = r.startDate;
    }
    if (typeof r.endDate === 'string') {
      p.endDate = r.endDate;
    }
    p.byAgent = r.byAgent === true;
    p.cc = r.cc instanceof Array ? r.cc.slice() : [];
    p.ccSent = r.ccSent instanceof Array ? r.ccSent.slice() : [];
    p.hidden = r.hidden === true;
    p.revision = r.revision;
    if (typeof r.origin === 'string' && r.origin !== '') {
      p.origin = r.origin;
    }
    if (typeof r.lastModifiedBy === 'string' && r.lastModifiedBy !== '') {
      p.lastModifiedBy = r.lastModifiedBy;
    }
    if (typeof r.updatedAt === 'string') {
      p.updatedAt = r.updatedAt;
    }
    if (typeof r.done === 'boolean') {
      p.done = r.done;
      p.doneAt = typeof r.doneAt === 'string' ? r.doneAt : '';
    }
    if (typeof r.status === 'string') {
      p.status = normalizeProjectStatus(r.status, p.done);
      p.done = p.status === 'done';
    } else if (typeof r.done === 'boolean') {
      p.status = r.done ? 'done' : (p.status === 'done' ? 'active' : normalizeProjectStatus(p.status, false));
    }
    if (r.linkedNoteIds instanceof Array) {
      p.linkedNoteIds = cleanStringList(r.linkedNoteIds);
    }
    if (r.linkedFilePaths instanceof Array) {
      p.linkedFilePaths = cleanStringList(r.linkedFilePaths);
    }
  }

  private static snapshotFields(p: Project): string[] {
    return [p.name, p.desc, p.location, p.color, p.startDate, p.endDate,
      p.byAgent ? '1' : '0', p.cc.join(','), p.ccSent.join(','), p.hidden ? '1' : '0',
      p.done ? '1' : '0', p.doneAt, projectStatusOf(p),
      cleanStringList(p.linkedNoteIds).join(','), cleanStringList(p.linkedFilePaths).join(',')];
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
