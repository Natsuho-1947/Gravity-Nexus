/**
 * Issue #7（Schedule v8）阶段三配套：旧式单日"日程"（ProjectStore 内 isSchedule 派生）
 * 一次性迁移到独立 ScheduleStore + 旧视图（首页/日历/搜索）的统一合并读。
 *
 * 背景：PR #8 时代日程=ProjectStore 中起止同日的 Project（isSchedule 派生分类）；
 * v8 阶段三起日程独立为 ScheduleStore 实体（tab 14 → SchedulePage）。不迁移则
 * 旧数据（如"车展"）只在首页/日历可见、日程页不可见，形成数据源割裂。
 *
 * 迁移状态机 v2（PR #11 二轮审查修复②：覆盖 A–F 六种中断恢复）：
 * - 调用方契约：必须在 downSync 成功（远端状态已知）、迁移前 Outbox 完成"有效对账"
 *   （runMigrationIfReconciled：三轮 P1-1，Promise settle ≠ 投递成功，必须显式
 *   RECONCILED；四轮 P1-1，invalid 协议拒绝≠成功，对账只接受 applied/duplicate）
 *   且未暂停同步后调用；迁移产生的 op 由调用方统一投递（本模块不经
 *   createOne/deleteOne，不中途触发投递——迁移操作与旧操作不并行投递）。
 * - 旧版副本回填（三轮 P1-2 → 四轮 P1-2）：副本存在 ≠ upsert 已投递，本地证据
 *   （create 审计只证明旧版 createOne 完成本地入队后的审计步骤、revision>1 不代表
 *   服务端接受）不得单独作为远端成功证据。状态机上线前的旧版副本由迁移门先做
 *   远端登记表核对（核对 Schedule ID、entityType、revision）：远端确认存在 →
 *   不重放 upsert；远端缺失 → 回填必须补齐 upsert 后才能收敛源墓碑；类型/版本
 *   不匹配 → 登记冲突快照、不盲目覆盖远端、迁移推迟；登记表不可达 → 推迟迁移、
 *   不删源（下次启动重查）。
 * - 旧版 started 记录（五轮 P1）：状态机 v1 时代落盘的 started 记录（归一后
 *   upsertOpId=''）与旧版副本同样存在投递证据缺口——旧路径 UUID op 可能已投递
 *   也可能丢失，本地不可判定。ensureUpsertDelivered 不再以本地 Activity/
 *   revision>1 跳过 upsert（Activity 只防重复记账，revision 只用于版本比较）；
 *   旧版记录只认迁移门远端核验结论（remoteConfirmed）或在队会投递的 upsert，
 *   两者皆无（= 远端核验结论为缺失）→ 补齐确定性 upsert 后才允许收敛源墓碑。
 *   恢复扫描（源已不在）与主循环（源仍在）使用同一套安全判据；marker 缺失、
 *   opId 缺失等"未知"一律按未投递处理，不默认解释成远端成功。
 * - 持久化记录 gnx_schedule_migrations（ReliableStore STRING_KEYS 内，写穿透落盘）：
 *   MigrationRecord 以确定性 migrationId='mig-{sourceProjectId}' 定位；除 state
 *   （'started'→'completed'）外，还持久化 sourceRev（迁移时 Project 版本，墓碑 baseRev）、
 *   upsertOpId/deleteOpId（确定性操作幂等键）与 upsertEnqueued/deleteEnqueued
 *   （"op 已入队"marker——与"op 仍在队"（hasQueuedOp）三重判据共同支撑重放安全）。
 * - 单条迁移步骤排序（先持久化意图，再做破坏性/外部可见动作；每个持久化边界后跟
 *   checkpoint 测试注入点）：① 落盘 started（捕获 sourceRev）→ ② 写副本实体（确定性
 *   ID 's-migrated-{原id}'，直写）→ ③ upsert op 入队（确定性 opId 'migup-{scheduleId}'）
 *   → ④ create 审计 → ⑤ 落盘 upsert marker → ⑥ 墓碑 op 入队（'migdel-{原id}'，
 *   baseRev=sourceRev）→ ⑦ delete 审计 → ⑧ 落盘 delete marker → ⑨ 删原实体（直写）
 *   → ⑩ 落盘 completed。⑥先于⑨入队消除 D 态窗口（旧路径实体先删后入队，中断即丢墓碑）。
 * - 中断恢复判据：marker 布尔 + 确定性 opId 查队（含冲突态条目）+ Outbox/审计查重
 *   + 实体存在性 + 迁移记录，缺哪步补哪步；同 opId 重放被服务端 duplicate 幂等吸收，
 *   不重复建副本、不重复产生无意义 op、不重复记审计；"副本存在"不当作迁移成功
 *   （B 态：副本在而 upsert op 缺失 → 必须补齐 op）。
 * - 状态机上线前的存量迁移（无记录）与旧客户端重建：主循环凭副本存在识别，回填
 *   completed 记录并收敛源记录删除（upsert 侧已由旧路径投递过，不重放）。
 * - completed 记录且副本已失（迁移后日程被用户删除）时源 Project 重现（远端陈旧
 *   数据）：只补删源记录，不重建副本——尊重用户删除意图。
 * - 故障注入：MigrationCrashPoint.crashAfter（仅测试用，生产恒 ''）设为某 checkpoint
 *   名后，状态机在该持久化边界完成后抛出 MIGRATION_CRASH:{name}，模拟进程被杀。
 * - isAllDay=true（旧模型无时间信息）；ccSent → legacyCcSent 归档，未发送的 cc
 *   意图不迁移——避免迁移触发发送。
 *
 * 合并读（loadProjectsAndSchedules）：ProjectStore.load() + ScheduleStore 中
 * 非 cancelled、date 非空的日程经 scheduleAsProject 映射为"伪 Project"（起止同日，
 * isSchedule 派生=true）追加返回。首页/日历/搜索的既有渲染与分流逻辑零改动。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentClient, RemoteTaskRecord, TaskRegistryPayload } from '../net/AgentClient';
import { Project, ProjectStore, isSchedule, ReconcileResult, cleanStringList } from './Project';
import { Schedule, ScheduleStore, PersonRef } from './Schedule';
import { OutboxEntry, ActivityEvent, SyncStore, ConflictItem, entityResolved } from './Sync';
import { ReliableStore } from './ReliableStore';
import { CalendarSyncNotify } from './CalendarSyncNotify';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// PR #11 四轮 P1-2 测试钩子：注入远端登记表拉取实现（仅 ohosTest 用；生产恒
// null，走 AgentClient.fetchRegistry 真实网络请求）。签名与 fetchRegistry 一致，
// 使旧版副本远端核对测试可在无网络环境覆盖：远端缺失 / 匹配 / 类型或版本不
// 匹配 / 不可达 四条路径。
export class RemoteRegistryHook {
  static impl: (() => Promise<TaskRegistryPayload>) | null = null;
}

// 状态机上线前的旧版迁移副本对（源 Project 仍在 + 副本已在 + 无迁移状态记录）：
// 本地证据（Activity/revision）不构成远端成功证据，迁移门必须先做远端登记表核对
export interface BackfillPair {
  source: Project;
  copy: Schedule;
}

function pendingBackfillPairs(): BackfillPair[] {
  const records: MigrationRecord[] = migrationRecords();
  const out: BackfillPair[] = [];
  for (const p of ProjectStore.load().filter((x: Project) => isSchedule(x))) {
    let hasRecord: boolean = false;
    for (const r of records) {
      if (r.sourceProjectId === p.id) {
        hasRecord = true;
        break;
      }
    }
    if (hasRecord) {
      continue; // 状态机记录在（v2 恢复/已完成）：走既有状态机路径，无需远端核对
    }
    const copy: Schedule | null = findMigratedCopy(ScheduleStore.load(), p.id, 's-migrated-' + p.id);
    if (copy !== null) {
      const pair: BackfillPair = { source: p, copy: copy };
      out.push(pair);
    }
  }
  return out;
}

// PR #11 五轮 P1：旧版 started 记录（状态机 v1 时代落盘）中投递证据本地不可判定的
// 副本。判定"旧版记录"：migrationRecords() 归一后 upsertOpId === ''（v2+ 落盘的
// 记录恒有确定性 opId）。这类记录的 upsert 由旧路径 UUID op 承载——可能已投递、
// 也可能在出队/中断中丢失；Activity（只证明旧 createOne 记过审计）、copy.revision
// （不代表服务端接受创建）与副本存在本身均不构成远端成功证据——必须由迁移门做
// 远端登记表核验（同旧版副本判据：Schedule ID、entityType='schedule'、未删除、
// revision 不倒挂）。排除项：仍有会投递的在队 upsert op（hasQueuedUpsertFor——
// 迟早投递，无歧义）；副本已缺（无 upsert 可核验，走既有"从未建成/用户已删"分支）。
function pendingLegacyStartedCopies(): Schedule[] {
  const out: Schedule[] = [];
  const schedules: Schedule[] = ScheduleStore.load();
  for (const rec of migrationRecords()) {
    if (rec.state !== 'started' || rec.upsertOpId !== '') {
      continue;
    }
    const copy: Schedule | null = findMigratedCopy(schedules, rec.sourceProjectId, rec.scheduleId);
    if (copy === null) {
      continue;
    }
    if (hasQueuedUpsertFor(copy.id)) {
      continue;
    }
    out.push(copy);
  }
  return out;
}

// 单个旧版副本的远端核对结论
interface RemoteCheckOutcome {
  confirmed: boolean; // 远端已确认该 Schedule 存在（类型/版本匹配且未删除）
  mismatch: boolean; // 远端同 ID 记录类型不匹配/墓碑/版本倒挂——不得盲目覆盖
}

// 远端登记表核对结果（PR #11 四轮 P1-2）：
// - 远端无该 Schedule 记录 → 补齐 upsert（回填分支按此收敛）；
// - 有记录且 entityType='schedule'、未删除、revision >= 本地副本 → "服务端已确认
//   实体存在"（confirmed），不制造重复 upsert；
// - 有记录但类型不匹配 / 远端墓碑 / 版本低于本地 → 不得盲目覆盖：登记冲突快照
//   （本地副本 vs 远端记录）进入安全恢复路径，本轮迁移整体推迟（源 Project 保留）；
// - 登记表不可达 → 无法确认远端状态 → 推迟迁移、不删除源（下次启动重查）。
function remoteConfirmsSchedule(reg: TaskRegistryPayload, copy: Schedule): RemoteCheckOutcome {
  let remote: RemoteTaskRecord | null = null;
  const list = reg.tasks instanceof Array ? reg.tasks : [];
  for (const t of list) {
    if (t.id === copy.id) {
      remote = t;
      break;
    }
  }
  if (remote === null) {
    const absent: RemoteCheckOutcome = { confirmed: false, mismatch: false };
    return absent; // 远端无 → 回填/恢复分支补齐 upsert
  }
  const typeOk: boolean = entityResolved(remote.entityType) === 'schedule';
  const revOk: boolean = remote.revision >= copy.revision;
  if (typeOk && revOk && !remote.deleted) {
    const ok: RemoteCheckOutcome = { confirmed: true, mismatch: false };
    return ok;
  }
  const bad: RemoteCheckOutcome = { confirmed: false, mismatch: true };
  return bad;
}

// PR #11 三轮 P1-1 + 四轮 P1-2 + 五轮 P1：启动迁移门。downSync 成功后由 Index 调用：
// ① 先做迁移前有效对账（ProjectStore.reconcileBeforeMigration——Promise settle
// ≠ 投递成功，网络失败/服务端 conflict/协议拒绝 invalid/残留待处理都必须显式
// 拿到结果），对账通过才进入 ②；
// ② 存在投递证据本地不可判定的副本时（四轮 P1-2：状态机上线前的旧版迁移副本，
// 无记录；五轮 P1：旧版 started 记录，v1 时代落盘、归一后 upsertOpId=''——两类
// 的本地 Activity/revision/副本存在均不构成远端成功证据），必须拉取远端登记表
// 核对 Schedule ID、entityType、revision；核对不可达 → 推迟迁移并保留本地数据；
// ③ migrateLegacySchedules 执行（confirmedRemote 传入远端已确认的 scheduleId：
// 远端缺失的副本由回填/恢复分支补齐 upsert 后才收敛源墓碑）。
// 网络失败 / 协议拒绝 / 未解决冲突 / 残留待处理 / 远端核对不通过 / 同步暂停 →
// 本轮迁移推迟：不丢弃 Outbox、不删除本地 Project、不改用户已有数据（迁移幂等，
// 下次启动重试）；普通离线编辑与 Outbox 重试行为不受影响。
// 返回 true=门通过且本次有迁移动作（调用方随后统一投递并刷新合并读）。
export function runMigrationIfReconciled(actor: string): Promise<boolean> {
  return ProjectStore.reconcileBeforeMigration().then((result: ReconcileResult) => {
    if (result !== ReconcileResult.RECONCILED) {
      hilog.info(DOMAIN, TAG, 'legacy schedule migration deferred, reconcile result: %{public}s', result);
      return false;
    }
    const pairs: BackfillPair[] = pendingBackfillPairs();
    const legacyStartedCopies: Schedule[] = pendingLegacyStartedCopies();
    if (pairs.length === 0 && legacyStartedCopies.length === 0) {
      return migrateLegacySchedules(actor) > 0;
    }
    // 四轮 P1-2 + 五轮 P1：存在投递证据本地不可判定的副本（旧版副本对 + 旧版
    // started 记录）——远端登记表核对（本地证据不足）
    let fetch: Promise<TaskRegistryPayload>;
    if (RemoteRegistryHook.impl !== null) {
      fetch = RemoteRegistryHook.impl();
    } else {
      fetch = AgentClient.fetchRegistry();
    }
    return fetch.then((reg: TaskRegistryPayload) => {
      const verifyCopies: Schedule[] = [];
      for (const pair of pairs) {
        verifyCopies.push(pair.copy);
      }
      for (const copy of legacyStartedCopies) {
        verifyCopies.push(copy);
      }
      const confirmed: string[] = [];
      let mismatchCount: number = 0;
      for (const copy of verifyCopies) {
        const check: RemoteCheckOutcome = remoteConfirmsSchedule(reg, copy);
        if (check.confirmed) {
          confirmed.push(copy.id);
        } else if (check.mismatch) {
          // 同 ID 但类型不匹配/远端墓碑/版本倒挂：不盲目覆盖远端数据——登记冲突
          // 快照（冲突 UI 可呈现、用户可裁决），本轮迁移整体推迟，源 Project 保留
          SyncStore.addOrReplaceConflict(new ConflictItem(copy.id, 'edit',
            JSON.stringify(copy), JSON.stringify(findRemoteRecord(reg, copy.id)),
            new Date().toISOString(), 'schedule'));
          mismatchCount++;
        }
        // 远端无记录 → 无事：回填/恢复分支将补齐 upsert 后收敛墓碑
      }
      if (mismatchCount > 0) {
        hilog.warn(DOMAIN, TAG,
          'legacy backfill deferred: remote record mismatch on %{public}d of %{public}d unverified copies',
          mismatchCount, verifyCopies.length);
        return false;
      }
      return migrateLegacySchedules(actor, confirmed) > 0;
    }).catch(() => {
      // 四轮 P1-2 指令 8 / 五轮 P1 指令 2：无法确认远端状态 → 不删除源 Project、
      // 不标记迁移完成，推迟到下次可联网启动重查（本地数据原样保留）
      hilog.warn(DOMAIN, TAG, 'legacy backfill deferred: remote registry unreachable');
      return false;
    });
  });
}

// 从登记表按 ID 取原始记录（mismatch 冲突快照用；找不到返回 null 由调用方容错）
function findRemoteRecord(reg: TaskRegistryPayload, entityId: string): RemoteTaskRecord | null {
  const list = reg.tasks instanceof Array ? reg.tasks : [];
  for (const t of list) {
    if (t.id === entityId) {
      return t;
    }
  }
  return null;
}

// PR #11 二轮审查修复②：迁移故障注入钩子（仅测试用；生产恒 ''，checkpoint 恒直通）。
// 设为某 checkpoint 名（'started'/'scheduleWrite'/…/'completed'）后，迁移状态机在
// 该持久化边界完成后抛出 MIGRATION_CRASH:{name}——测试借此在真实生产写入路径上
// 模拟进程中断，再重跑 migrateLegacySchedules 验证恢复。
export class MigrationCrashPoint {
  static crashAfter: string = '';
}

function checkpoint(name: string): void {
  if (MigrationCrashPoint.crashAfter === name) {
    throw new Error('MIGRATION_CRASH:' + name);
  }
}

// Schedule → 旧视图"伪 Project"：起止同日（isSchedule 派生为 true），
// 完成/审计四件套映射齐全；cc 取 PersonRef.displayName 快照（旧模型 cc 为姓名数组）
export function scheduleAsProject(s: Schedule): Project {
  const ccNames: string[] = [];
  for (const r of s.cc) {
    if (r.displayName !== '') {
      ccNames.push(r.displayName);
    }
  }
  const p: Project = new Project(s.id, s.name, s.desc, s.color, s.date, s.date,
    s.byAgent, ccNames, [], s.hidden);
  p.location = s.location; // PR #19：地点透传到日历页/任务栏旧视图
  p.done = s.status === 'done';
  p.doneAt = s.completedAt;
  p.revision = s.revision;
  p.origin = s.origin;
  p.lastModifiedBy = s.lastModifiedBy;
  p.updatedAt = s.updatedAt;
  return p;
}

// 统一合并读：项目（ProjectStore）+ 日程（ScheduleStore，映射为伪 Project）。
// 已取消（cancelled）与无日期日程不进旧视图（旧模型无对应语义）；hidden/done
// 过滤交由调用方既有逻辑处理
export function loadProjectsAndSchedules(): Project[] {
  const out: Project[] = ProjectStore.load();
  for (const s of ScheduleStore.load()) {
    if (s.date === '' || s.status === 'cancelled') {
      continue;
    }
    out.push(scheduleAsProject(s));
  }
  return out;
}

// PR #11 审查修复②：迁移状态机持久化记录（key: gnx_schedule_migrations，JSON 数组）。
// migrationId 确定性（'mig-{sourceProjectId}'）——同一旧 Project 的迁移跨进程重启
// 凭 ID 定位同一记录；scheduleId（'s-migrated-{原id}'）与 upsertOpId/deleteOpId
// 同为确定性，保证重放安全。v2 扩展字段（PR #11 二轮审查修复②）：sourceRev 捕获
// 迁移时 Project 版本（推迟窗口内用户编辑过也能对上墓碑 baseRev）；upsertEnqueued/
// deleteEnqueued 为"op 已入队"marker（true=已入队且已持久化；与队列查重互补，
// 覆盖"已入队且已投递出队"的中断窗口）。旧记录 JSON 反序列化后新字段缺失，
// migrationRecords() 内统一归一为安全默认值。
export class MigrationRecord {
  migrationId: string = '';
  sourceProjectId: string = '';
  scheduleId: string = '';
  state: string = ''; // 'started' | 'completed'
  createdAt: string = '';
  completedAt: string = '';
  sourceRev: number = 0;
  upsertOpId: string = ''; // 确定性：'migup-{scheduleId}'
  deleteOpId: string = ''; // 确定性：'migdel-{sourceProjectId}'（completed 后源重现的再删除取新 UUID）
  upsertEnqueued: boolean = false; // upsert op 已入队 marker
  deleteEnqueued: boolean = false; // 墓碑 op 已入队 marker

  constructor(migrationId: string, sourceProjectId: string, scheduleId: string,
    state: string, createdAt: string, completedAt: string,
    sourceRev: number = 0, upsertOpId: string = '', deleteOpId: string = '',
    upsertEnqueued: boolean = false, deleteEnqueued: boolean = false) {
    this.migrationId = migrationId;
    this.sourceProjectId = sourceProjectId;
    this.scheduleId = scheduleId;
    this.state = state;
    this.createdAt = createdAt;
    this.completedAt = completedAt;
    this.sourceRev = sourceRev;
    this.upsertOpId = upsertOpId;
    this.deleteOpId = deleteOpId;
    this.upsertEnqueued = upsertEnqueued;
    this.deleteEnqueued = deleteEnqueued;
  }
}

const MIGRATIONS_KEY = 'gnx_schedule_migrations';

export function migrationRecords(): MigrationRecord[] {
  const text: string | undefined = AppStorage.get<string>(MIGRATIONS_KEY);
  if (text === undefined || text === '') {
    return [];
  }
  let parsed: MigrationRecord[] = [];
  try {
    const raw: Object = JSON.parse(text) as Object;
    if (!(raw instanceof Array)) {
      return [];
    }
    parsed = raw as MigrationRecord[];
  } catch (_err) {
    return [];
  }
  // 旧记录（状态机 v1/v2 之前落盘）缺新字段：归一为安全默认值（falsy 语义不变）
  for (const r of parsed) {
    if (!r.sourceRev) {
      r.sourceRev = 0;
    }
    if (!r.upsertOpId) {
      r.upsertOpId = '';
    }
    if (!r.deleteOpId) {
      r.deleteOpId = '';
    }
    if (!r.upsertEnqueued) {
      r.upsertEnqueued = false;
    }
    if (!r.deleteEnqueued) {
      r.deleteEnqueued = false;
    }
  }
  return parsed;
}

function saveMigrationRecords(list: MigrationRecord[]): void {
  ReliableStore.setString(MIGRATIONS_KEY, JSON.stringify(list));
}

function findMigrationRecord(list: MigrationRecord[], migrationId: string): MigrationRecord | null {
  for (const r of list) {
    if (r.migrationId === migrationId) {
      return r;
    }
  }
  return null;
}

// 副本定位：确定性 ID 命中，或 sourceProjectId 留痕命中（覆盖状态机上线前
// 已完成的存量迁移与旧客户端产生的副本）
function findMigratedCopy(schedules: Schedule[], sourceProjectId: string, scheduleId: string): Schedule | null {
  for (const s of schedules) {
    if (s.id === scheduleId || (s.sourceProjectId !== '' && s.sourceProjectId === sourceProjectId)) {
      return s;
    }
  }
  return null;
}

// 队列查重（含冲突态条目：冲突条目仍在 Outbox，不得重复入队）
function hasQueuedOp(opId: string): boolean {
  if (opId === '') {
    return false;
  }
  for (const e of SyncStore.outbox()) {
    if (e.opId === opId) {
      return true;
    }
  }
  return false;
}

// 该 Project 实体是否已有在队墓碑 op（任意 opId——覆盖旧路径 UUID opId 与
// completed 后再删除取新 UUID 的场景，防双墓碑）。六轮审查修复：被判 invalid
// 拒绝的隔离条目（rejected）不会被服务端再次接受、不会再次投递——不得视为
// "已有可投递墓碑"，否则 ensureSourceDeletion 跳过新墓碑入队后删除本地源，
// 远端旧记录残留；冲突态条目仍在等待用户裁决，照常计入（不得重复入队）。
function hasQueuedDeleteFor(entityId: string): boolean {
  for (const e of SyncStore.outbox()) {
    if (e.rejected) {
      continue;
    }
    if (e.entityId === entityId && e.opType === 'delete' && entityResolved(e.entityType) === 'project') {
      return true;
    }
  }
  return false;
}

// 该 Schedule 实体是否仍有"会投递"的在队 upsert op（含冲突态条目——冲突等用户
// 解决后重投；opId 任意——覆盖旧路径 createOne 的 UUID opId）。四轮 P1-1：被判
// invalid 拒绝的隔离条目（rejected）永不投递，不得算"在队迟早投递"——否则补齐
// 判据失灵，远端永远收不到该 upsert。
function hasQueuedUpsertFor(entityId: string): boolean {
  for (const e of SyncStore.outbox()) {
    if (e.rejected) {
      continue;
    }
    if (e.entityId === entityId && e.opType === 'upsert' && entityResolved(e.entityType) === 'schedule') {
      return true;
    }
  }
  return false;
}

function hasActivity(entityType: string, entityId: string, action: string): boolean {
  for (const ev of SyncStore.activity()) {
    if (ev.entityType === entityType && ev.entityId === entityId && ev.action === action) {
      return true;
    }
  }
  return false;
}

// 审计补记（查重防重复记账：崩溃在"审计写入"与"marker 落盘"之间重放不重复）
function recordActivityIfMissing(entityType: string, entityId: string, entityName: string,
  action: string, actor: string, revision: number): void {
  if (hasActivity(entityType, entityId, action)) {
    return;
  }
  SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
    SyncStore.deviceId(), actor, action, entityType, entityId, entityName, [], revision));
}

// 移除本地 Project 实体（直写整包，不入队不记审计——墓碑 op 由调用方保证已在队）
function removeProjectEntity(id: string): void {
  const rest: Project[] = ProjectStore.load().filter((p: Project) => p.id !== id);
  ProjectStore.save(rest);
}

// 写迁移副本（确定性 ID + sourceProjectId 留痕；直写：不入队不审计，op/审计由
// 调用方按状态机步骤补齐）。已存在同 ID 副本时原样保留（不覆盖——远端已采纳
// 演进过的副本 rev>1 不得被重放覆写）
function writeMigratedCopy(p: Project, scheduleId: string, actor: string, now: string): Schedule {
  const existing: Schedule | null = ScheduleStore.scheduleById(scheduleId);
  if (existing !== null) {
    return existing;
  }
  const s: Schedule = new Schedule(scheduleId, p.name, p.desc, p.color, p.startDate, true);
  s.status = p.done ? 'done' : 'planned';
  s.completedAt = p.doneAt;
  s.byAgent = p.byAgent;
  s.hidden = p.hidden;
  const archived: PersonRef[] = [];
  for (const name of p.ccSent) {
    archived.push(new PersonRef('', name));
  }
  s.legacyCcSent = archived;
  s.sourceProjectId = p.id;
  s.revision = 1;
  s.origin = actor;
  s.lastModifiedBy = actor;
  s.updatedAt = now;
  const list: Schedule[] = ScheduleStore.load();
  list.push(s);
  ScheduleStore.save(list);
  return s;
}

// upsert 侧投递保障收敛（PR #11 五轮 P1 重写）：只负责"确保 upsert 侧已可靠
// 安排投递"，不再以本地 Activity / revision>1 作为远端成功证据跳过 upsert
// （Activity 只用于防止重复记账，revision 只用于版本比较，副本存在本身也不行）：
// - 新状态机记录（upsertOpId 非空，v2+ 落盘）：marker + 确定性 opId 查队 + 在队
//   upsert 查重三重判据——marker 置位后 op 不在队即已投递（排水管线只在服务端
//   applied/duplicate 时出队，四轮语义），本地判据自洽，无需远端核验；
// - 旧版记录（v1 时代落盘，upsertOpId 归一为 ''）：旧路径 UUID op 可能已投递、
//   也可能在出队/中断中丢失，本地不可判定——只认迁移门远端核验结论
//   （remoteConfirmed）或在队会投递的 upsert；两者皆无（= 迁移门核验结论为
//   远端缺失）→ 补齐确定性 upsert，投递保障落定后调用方才可收敛源墓碑。
// 审计补记（recordActivityIfMissing）与投递保障彻底分开：无论是否补投，审计
// 缺失即补、已记不重复，不参与投递判定。
function ensureUpsertDelivered(copy: Schedule, rec: MigrationRecord, actor: string,
  remoteConfirmed: boolean): void {
  if (rec.upsertOpId === '') {
    // 旧版记录：远端已确认存在 → 无需补投；仍有在队会投递的 upsert → 迟早投递；
    // 否则（远端核验缺失）→ 补齐确定性 upsert（baseRev 0 → newRev 1）
    if (!remoteConfirmed && !hasQueuedUpsertFor(copy.id)) {
      rec.upsertOpId = 'migup-' + copy.id;
      SyncStore.enqueue(new OutboxEntry(rec.upsertOpId, copy.id, 'upsert', 0, 1,
        JSON.stringify(copy), actor, new Date().toISOString(), 'schedule'));
    }
  } else if (!rec.upsertEnqueued && !hasQueuedOp(rec.upsertOpId) && !hasQueuedUpsertFor(copy.id)) {
    // 新状态机记录：marker 缺 + 确定性 op 不在队 + 无在队 upsert → ③ 未执行，补齐
    SyncStore.enqueue(new OutboxEntry(rec.upsertOpId, copy.id, 'upsert', 0, 1,
      JSON.stringify(copy), actor, new Date().toISOString(), 'schedule'));
  }
  rec.upsertEnqueued = true;
  recordActivityIfMissing('schedule', copy.id, copy.name, 'create', actor, copy.revision);
}

// 源 Project 记录删除的幂等收敛（副本在/已完成迁移各恢复分支共用）。三态区分
// （PR #12 审查修复：completed 后源重现必须能重新收敛）：
// - ① 有效墓碑仍在队（含冲突态条目；rejected 隔离条目已被 hasQueuedDeleteFor
//   排除——服务端拒绝过的操作不会再投递，不算"已有可投递墓碑"）→ 不得重复
//   入队；
// - ② 从未入队（marker 缺）→ 入队墓碑：非 completed 用确定性 opId
//   'migdel-{原id}'（同 opId 重放被服务端 duplicate 幂等吸收）；completed
//   （backfill 合成记录）取新 UUID；
// - ③ marker 已置但队列已无此墓碑（已投递出队/中断丢失）+ 源 Project 仍存在
//   或重现（远端陈旧数据）→ 必须重新入队：completed 的旧 opId 已被服务端
//   去重，重放无效，取新 UUID；非 completed 重放确定性 opId 由 duplicate 吸收。
// deleteEnqueued marker 只证明"入队过"、不证明"仍可投递"——不作跳过依据。
// 新墓碑入队 + marker 落盘之后统一直写移除本地实体（不经 deleteOne：迁移操作
// 不走普通路径投递，避免中途 drain 与 UUID opId）——实体删除必须晚于墓碑入队。
function ensureSourceDeletion(p: Project, rec: MigrationRecord, actor: string, records: MigrationRecord[]): void {
  if (!hasQueuedDeleteFor(p.id)) {
    let opId: string = rec.deleteOpId !== '' ? rec.deleteOpId : 'migdel-' + p.id;
    if (rec.state === 'completed') {
      opId = SyncStore.newId();
    }
    SyncStore.enqueue(new OutboxEntry(opId, p.id, 'delete', p.revision, p.revision + 1, '',
      actor, new Date().toISOString(), 'project'));
    rec.deleteOpId = opId;
    rec.deleteEnqueued = true;
    saveMigrationRecords(records);
  }
  recordActivityIfMissing('project', p.id, p.name, 'delete', actor, p.revision);
  removeProjectEntity(p.id);
}

// 全新迁移 / 无副本 started 记录（A 态）的逐步执行：每个持久化边界后跟 checkpoint。
// 每步幂等：marker 布尔 + 确定性 opId 查队 + 实体/审计查重，重放安全（同 opId 重放
// 被服务端 duplicate 幂等吸收）。排序原则：墓碑 op 入队（⑥）先于源实体移除（⑨），
// 消除旧路径 D 态窗口；任何数据写入之前 started 已落盘（①，调用方完成）。
function runMigrationSteps(p: Project, rec: MigrationRecord, actor: string, records: MigrationRecord[]): void {
  const now: string = new Date().toISOString();
  // 五轮 P1 防御：旧版记录（v1 时代落盘，opId 字段缺失归一为 ''）走本路径时先
  // 补齐确定性 opId 再入队——空 opId 操作无法被服务端幂等去重，也不满足确定性
  // 迁移 ID 语义；补齐值与 v2+ 落盘记录的生成规则一致
  if (rec.upsertOpId === '') {
    rec.upsertOpId = 'migup-' + rec.scheduleId;
  }
  if (rec.deleteOpId === '') {
    rec.deleteOpId = 'migdel-' + p.id;
  }
  // ② 写副本实体（确定性 ID；直写）
  const copy: Schedule = writeMigratedCopy(p, rec.scheduleId, actor, now);
  checkpoint('scheduleWrite');
  // ③ upsert op 入队（确定性 opId；baseRev 0 → newRev 1）
  if (!rec.upsertEnqueued && !hasQueuedOp(rec.upsertOpId)) {
    SyncStore.enqueue(new OutboxEntry(rec.upsertOpId, rec.scheduleId, 'upsert', 0, 1,
      JSON.stringify(copy), actor, new Date().toISOString(), 'schedule'));
  }
  checkpoint('upsertEnqueue');
  // ④ create 审计（查重）
  recordActivityIfMissing('schedule', rec.scheduleId, copy.name, 'create', actor, copy.revision);
  checkpoint('upsertActivity');
  // ⑤ upsert marker 落盘
  if (!rec.upsertEnqueued) {
    rec.upsertEnqueued = true;
    saveMigrationRecords(records);
  }
  checkpoint('upsertMarker');
  // ⑥ 墓碑 op 入队（baseRev 取 started 捕获的 sourceRev；防御性兜底当前 revision）
  const sourceRev: number = rec.sourceRev > 0 ? rec.sourceRev : p.revision;
  if (!rec.deleteEnqueued && !hasQueuedOp(rec.deleteOpId) && !hasQueuedDeleteFor(p.id)) {
    SyncStore.enqueue(new OutboxEntry(rec.deleteOpId, p.id, 'delete', sourceRev, sourceRev + 1, '',
      actor, new Date().toISOString(), 'project'));
  }
  checkpoint('deleteEnqueue');
  // ⑦ delete 审计（查重）
  recordActivityIfMissing('project', p.id, p.name, 'delete', actor, sourceRev);
  checkpoint('deleteActivity');
  // ⑧ delete marker 落盘
  if (!rec.deleteEnqueued) {
    rec.deleteEnqueued = true;
    saveMigrationRecords(records);
  }
  checkpoint('deleteMarker');
  // ⑨ 移除源 Project 实体（直写；墓碑已在队）
  removeProjectEntity(p.id);
  checkpoint('projectDelete');
  // ⑩ completed 落盘
  rec.state = 'completed';
  rec.completedAt = new Date().toISOString();
  saveMigrationRecords(records);
  checkpoint('completed');
}

// 一次性迁移旧式单日日程 → ScheduleStore（PR #11 二轮审查修复②：状态机 v2）。
// 返回本次迁移/收敛条数（0=无需迁移）。actor：审计与 op 的操作者。
// confirmedRemote（四轮 P1-2，五轮 P1 扩展到旧版 started 记录恢复分支）：迁移门
// 经远端登记表核对后确认"服务端已确认存在"的 scheduleId 列表——对状态机上线前
// 的旧版副本回填分支与旧版 started 记录（v1 时代落盘）恢复/主循环分支生效（本地
// Activity/revision 不得单独作为远端成功证据）；默认空（直调 = 全部按远端未确认
// 处理——补齐 upsert 的安全方向）。
// 调用方契约：downSync 成功且迁移前投递完成后调用；迁移 op 由调用方统一投递。
// 进程在任意持久化边界被杀均安全：恢复凭 marker + 确定性 ID/opId + 队列/审计查重
// 从缺失步骤续跑，不重复建副本、不丢墓碑、不重复产生 op/审计、不复活用户已删数据。
export function migrateLegacySchedules(actor: string, confirmedRemote: string[] = []): number {
  const now: string = new Date().toISOString();
  const records: MigrationRecord[] = migrationRecords();
  let count: number = 0;

  // ---- 恢复扫描：started 记录且源 Project 已不在本地（E/F 态：op 已入队/已投递，
  // 实体已删而 completed 未落盘；及旧路径 D 态：实体已删而墓碑未入队）----
  const projects: Project[] = ProjectStore.load();
  const schedules: Schedule[] = ScheduleStore.load();
  for (const rec of records) {
    if (rec.state !== 'started') {
      continue;
    }
    let sourceStillThere: boolean = false;
    for (const p of projects) {
      if (p.id === rec.sourceProjectId) {
        sourceStillThere = true;
        break;
      }
    }
    if (sourceStillThere) {
      continue; // 主循环按条目恢复（源仍在：B/C 态等）
    }
    const copy: Schedule | null = findMigratedCopy(schedules, rec.sourceProjectId, rec.scheduleId);
    if (copy === null) {
      // started + 副本缺 + 源已失：源在迁移动手前已被用户/远端删除（v2 排序下
      // 副本先于源删除建成，副本缺即副本从未建成）——两侧都不复活，收敛记账即可
      rec.state = 'completed';
      rec.completedAt = now;
      count++;
      saveMigrationRecords(records);
      continue;
    }
    // 副本在 + 源已失：B 态收敛（upsert 侧缺则补齐）+ D 态防御（旧路径排序下
    // 源实体已删而墓碑未入队——按记录补墓碑，不丢墓碑；旧路径入队后才记审计，
    // 故"无墓碑且无 delete 审计"才判定墓碑缺失，避免对已投递墓碑重复入队）。
    // 五轮 P1：旧版记录（upsertOpId=''）只认迁移门远端核验结论（remoteConfirmed）
    // 或在队会投递的 upsert——本地 Activity/revision 不再作为跳过依据；新状态机
    // 记录走 marker + 确定性 opId 查队判据（与主循环同一套安全判据）。
    ensureUpsertDelivered(copy, rec, actor, confirmedRemote.indexOf(copy.id) >= 0);
    if (!rec.deleteEnqueued && !hasQueuedDeleteFor(rec.sourceProjectId)
      && !hasActivity('project', rec.sourceProjectId, 'delete')) {
      const baseRev: number = rec.sourceRev > 0 ? rec.sourceRev : 0;
      let opId: string = rec.deleteOpId !== '' ? rec.deleteOpId : 'migdel-' + rec.sourceProjectId;
      SyncStore.enqueue(new OutboxEntry(opId, rec.sourceProjectId, 'delete', baseRev, baseRev + 1, '',
        actor, new Date().toISOString(), 'project'));
      rec.deleteOpId = opId;
      rec.deleteEnqueued = true;
    }
    recordActivityIfMissing('project', rec.sourceProjectId, copy.name, 'delete', actor,
      rec.sourceRev > 0 ? rec.sourceRev : copy.revision);
    rec.state = 'completed';
    rec.completedAt = now;
    count++;
    saveMigrationRecords(records);
  }

  // ---- 主循环：本地仍存在的遗留单日 Project（全新迁移 + A/B/C 态中断恢复 + 存量回填）----
  const legacy: Project[] = ProjectStore.load().filter((p: Project) => isSchedule(p));
  for (const p of legacy) {
    const migId: string = 'mig-' + p.id;
    const scheduleId: string = 's-migrated-' + p.id;
    const upsertOpId: string = 'migup-' + scheduleId;
    const deleteOpId: string = 'migdel-' + p.id;
    const copy: Schedule | null = findMigratedCopy(ScheduleStore.load(), p.id, scheduleId);
    let rec: MigrationRecord | null = findMigrationRecord(records, migId);

    if (copy !== null) {
      // 副本已在（B/C 态中断、状态机上线前存量迁移、旧客户端重建）：
      // 不重建副本，收敛"源记录删除"并补齐 upsert 侧缺口（B 态：副本已建而 upsert
      // op 未入队——副本存在≠迁移成功，op 缺失必须补齐）
      if (rec === null) {
        // PR #11 四轮 P1-2：副本存在 ≠ upsert 已投递，本地证据也不足以证明远端
        // 成功——create 审计只证明旧版 createOne 完成了本地入队后的审计步骤
        // （不证明服务端接受），revision>1 也不代表创建操作成功。回填只认两类
        // 可靠依据：① 迁移门经远端登记表核对确认该 Schedule 已在服务端存在
        // （confirmedRemote 含 copy.id，类型/版本匹配且未删除）；② 仍有会投递的
        // 在队 upsert op（含旧 UUID opId，迟早投递）。两者皆无 → 必须补齐 upsert
        // 后才能收敛源墓碑（否则删源记录会造成远端 Schedule 丢失）。
        const delivered: boolean = confirmedRemote.indexOf(copy.id) >= 0
          || hasQueuedUpsertFor(copy.id);
        if (!delivered) {
          SyncStore.enqueue(new OutboxEntry('migup-' + copy.id, copy.id, 'upsert', 0, 1,
            JSON.stringify(copy), actor, new Date().toISOString(), 'schedule'));
        }
        rec = new MigrationRecord(migId, p.id, copy.id, 'started', now, '',
          p.revision, 'migup-' + copy.id, deleteOpId, true, false);
        records.push(rec);
        saveMigrationRecords(records);
      }
      if (rec.state === 'started') {
        // 五轮 P1：恢复判据与恢复扫描一致——旧版记录（upsertOpId=''）只认远端核验
        // 结论或在队 upsert，本地 Activity/revision 不作为跳过依据
        ensureUpsertDelivered(copy, rec, actor, confirmedRemote.indexOf(copy.id) >= 0);
        ensureSourceDeletion(p, rec, actor, records);
        rec.state = 'completed';
        rec.completedAt = new Date().toISOString();
        count++;
        saveMigrationRecords(records);
      } else {
        // completed 记录 + 源重现（远端陈旧数据）：只补删源记录，不重建副本
        ensureSourceDeletion(p, rec, actor, records);
      }
      continue;
    }

    // 副本缺 + 已有"副本曾建成"证据（completed 记录；或 started 且 upsert 已入队/
    // create 审计已记 → 迁移后副本被用户删除）：尊重删除意图，不重建副本，只收敛源记录
    if (rec !== null && (rec.state === 'completed'
      || rec.upsertEnqueued || hasActivity('schedule', rec.scheduleId, 'create'))) {
      ensureSourceDeletion(p, rec, actor, records);
      if (rec.state === 'started') {
        rec.state = 'completed';
        rec.completedAt = new Date().toISOString();
        count++;
      }
      saveMigrationRecords(records);
      continue;
    }

    // 无副本无证据：全新迁移，或 A 态（started 已落盘、任何数据写入前被杀）恢复——
    // 从缺失步骤续跑（确定性 ID/操作 ID → 重放安全）
    if (rec === null) {
      rec = new MigrationRecord(migId, p.id, scheduleId, 'started', now, '',
        p.revision, upsertOpId, deleteOpId, false, false);
      records.push(rec);
      saveMigrationRecords(records); // ① started 先于任何数据写入落盘
    }
    checkpoint('started');
    runMigrationSteps(p, rec, actor, records);
    count++;
  }
  return count;
}

// ============================================================================
// 日程冲突解决（entityType='schedule' 复合键 ConflictItem 的用户裁决路径，
// SchedulePage 冲突面板调用）。实现置于本模块而非 ScheduleStore：mismatch
// 场景需要迁移状态机内部设施（migrationRecords/ensureSourceDeletion），而
// UnifiedTasks.ets → Schedule.ets 的既有依赖方向不可反向引用。
// ============================================================================

// 背景：PR #11 起冲突列表可能登记 entityType='schedule' 的记录（迁移门 mismatch
// 与 drain 的日程 op 冲突），但 ProjectStore.resolveKeepLocal/resolveTakeRemote
// 只处理 'project'——日程冲突无 UI、无解决路径，迁移门（assessReconciliation
// 见未决冲突即 CONFLICT）永久卡死。本组函数补齐日程侧四选一中的"保留本地/
// 采用远端"（手动合并 = 展开本地卡片编辑，走 ScheduleStore.updateOne 冲突感知
// rebase；稍后 = 不处理）。
//
// 场景分类（remoteJson = 冲突快照的远端侧）：
// - A 正常冲突：远端为 schedule 记录（drain 版本冲突 / 迁移门版本倒挂）——
//   keep = 基于远端 revision rebase 重放 upsert；take = 采纳远端内容；
// - B 远端墓碑（迁移门 mismatch 之一）：keep = rebase upsert（服务端同类型
//   upsert 命中墓碑 rev 即复活）；take = 删除本地副本（远端即权威，不发操作）；
// - C 类型不匹配（迁移门 mismatch 之一：远端同 ID 记录非 schedule 类型）：
//   服务端类型守卫使该 ID 对日程永久不可写（任何后续 schedule op 一律 invalid），
//   keep = 副本重定居到新 ID 按新建重放（内容零丢失）；take = 删除本地副本
//   （远端记录由 project 侧 downSync 自然流入）。
// B/C 涉及迁移链路时必须收敛（convergeMigrationOnResolvedCopy）：'s-migrated-'
// 确定性副本 ID 被用户裁决后推进迁移记录到 completed 并收敛源 Project 删除——
// 否则下次启动迁移门/主循环重查同一远端记录会重新登记同一冲突（无限回环）。

// 远端 schedule 记录 → 本地 Schedule（take remote 的导入分支；PR #14 P1-2 起导出，
// SyncCoordinator 下行分发复用）。服务端为登记表：payload 原样落盘（attendees/cc
// 保持 PersonRef 结构，无字段映射）；畸形/部分记录按 ScheduleStore.load() 同一套
// 默认值兜底，不得把 undefined 带进本地状态。
export function scheduleFromRemoteJson(remoteJson: string): Schedule {
  const r: Schedule = JSON.parse(remoteJson) as Schedule;
  const s: Schedule = new Schedule(
    typeof r.id === 'string' && r.id !== '' ? r.id : SyncStore.newId(),
    typeof r.name === 'string' ? r.name : '',
    typeof r.desc === 'string' ? r.desc : '',
    typeof r.color === 'string' && r.color !== '' ? r.color : '#B8860B',
    typeof r.date === 'string' ? r.date : '',
    r.isAllDay !== false);
  s.location = typeof r.location === 'string' ? r.location : '';
  s.startTime = typeof r.startTime === 'string' ? r.startTime : '';
  s.endTime = typeof r.endTime === 'string' ? r.endTime : '';
  if (r.status === 'done' || r.status === 'cancelled') {
    s.status = r.status;
  }
  s.completedAt = typeof r.completedAt === 'string' ? r.completedAt : '';
  s.projectId = typeof r.projectId === 'string' ? r.projectId : '';
  s.attendees = r.attendees instanceof Array ? r.attendees.slice() : [];
  s.cc = r.cc instanceof Array ? r.cc.slice() : [];
  s.legacyCcSent = r.legacyCcSent instanceof Array ? r.legacyCcSent.slice() : [];
  s.byAgent = r.byAgent === true;
  s.hidden = r.hidden === true;
  s.linkedNoteIds = cleanStringList(r.linkedNoteIds);
  s.linkedFilePaths = cleanStringList(r.linkedFilePaths);
  s.sourceProjectId = typeof r.sourceProjectId === 'string' ? r.sourceProjectId : '';
  s.revision = r.revision > 0 ? r.revision : 1;
  const originStr: string = typeof r.origin === 'string' ? r.origin : '';
  s.origin = originStr !== '' ? originStr : 'user';
  const modByStr: string = typeof r.lastModifiedBy === 'string' ? r.lastModifiedBy : '';
  s.lastModifiedBy = modByStr !== '' ? modByStr : s.origin;
  s.updatedAt = typeof r.updatedAt === 'string' ? r.updatedAt : '';
  return s;
}

// 采纳远端记录到既有本地副本（take remote，副本仍在；PR #14 P1-2 起导出，
// SyncCoordinator 下行分发复用）：与 ProjectStore.applyRemote 同一"缺失=无表态"
// 语义——远端缺失/类型不符的字段保留本地值，不得清空本地内容；
// revision 以远端为准（采纳即对齐权威版本）。
export function applyRemoteSchedule(s: Schedule, r: Schedule): void {
  if (typeof r.name === 'string') {
    s.name = r.name;
  }
  if (typeof r.desc === 'string') {
    s.desc = r.desc;
  }
  if (typeof r.color === 'string' && r.color !== '') {
    s.color = r.color;
  }
  if (typeof r.date === 'string') {
    s.date = r.date;
  }
  if (typeof r.location === 'string') {
    s.location = r.location;
  }
  if (typeof r.isAllDay === 'boolean') {
    s.isAllDay = r.isAllDay;
  }
  if (typeof r.startTime === 'string') {
    s.startTime = r.startTime;
  }
  if (typeof r.endTime === 'string') {
    s.endTime = r.endTime;
  }
  if (r.status === 'planned' || r.status === 'done' || r.status === 'cancelled') {
    s.status = r.status;
  }
  if (typeof r.completedAt === 'string') {
    s.completedAt = r.completedAt;
  }
  if (typeof r.projectId === 'string') {
    s.projectId = r.projectId;
  }
  if (r.attendees instanceof Array) {
    s.attendees = r.attendees.slice();
  }
  if (r.cc instanceof Array) {
    s.cc = r.cc.slice();
  }
  if (r.legacyCcSent instanceof Array) {
    s.legacyCcSent = r.legacyCcSent.slice();
  }
  if (typeof r.byAgent === 'boolean') {
    s.byAgent = r.byAgent;
  }
  if (typeof r.hidden === 'boolean') {
    s.hidden = r.hidden;
  }
  if (r.linkedNoteIds instanceof Array) {
    s.linkedNoteIds = cleanStringList(r.linkedNoteIds);
  }
  if (r.linkedFilePaths instanceof Array) {
    s.linkedFilePaths = cleanStringList(r.linkedFilePaths);
  }
  if (typeof r.sourceProjectId === 'string') {
    s.sourceProjectId = r.sourceProjectId;
  }
  if (r.revision > 0) {
    s.revision = r.revision;
  }
  if (typeof r.origin === 'string' && r.origin !== '') {
    s.origin = r.origin;
  }
  if (typeof r.lastModifiedBy === 'string' && r.lastModifiedBy !== '') {
    s.lastModifiedBy = r.lastModifiedBy;
  }
  if (typeof r.updatedAt === 'string') {
    s.updatedAt = r.updatedAt;
  }
}

// keep local 的 C 场景（类型不匹配）：原 ID 被服务端类型守卫永久封闭（任何
// schedule op 一律 invalid），"保留本地"在原 ID 上协议不可达——副本就地重定居
// 到新 's-' ID 按全新建路径重放（revision 1 / baseRev 0），内容/参与者/来源
// 字段零丢失；审计按 create 记账（新建语义）。旧 ID 的队列残留由调用方清理。
function rehomeResolvedCopy(copy: Schedule, list: Schedule[]): void {
  const now: string = new Date().toISOString();
  const newId: string = 's-' + SyncStore.newId();
  copy.id = newId;
  copy.revision = 1;
  copy.lastModifiedBy = 'user';
  copy.updatedAt = now;
  ScheduleStore.save(list);
  SyncStore.enqueue(new OutboxEntry(SyncStore.newId(), newId, 'upsert', 0, 1,
    JSON.stringify(copy), 'user', now, 'schedule'));
  SyncStore.record(new ActivityEvent(SyncStore.newId(), now, SyncStore.deviceId(),
    'user', 'create', 'schedule', newId, copy.name, [], 1));
}

// 迁移链路收敛（take remote 的 B/C 分支 + keep local 的 C 分支共用）：
// 's-migrated-{sourceId}' 确定性副本 ID 被用户裁决（让位/重定居）后，推进该源
// 的迁移记录到 completed 并收敛源 Project 删除——不收敛则迁移门/主循环下次启动
// 重查同一远端记录会重新登记同一冲突（无限回环）。无记录的旧版副本对（状态机
// 上线前的 backfill pair）落一条 completed 记录阻断主循环"全新迁移"重建副本。
// 新合成/推进的 completed 记录无论源 Project 是否存在都必须落盘（PR #12 审查
// 修复：合成记录只存在于内存则重启后无法识别"已裁决"，主循环按"全新迁移"
// 重建已让位的副本）。幂等：记录已 completed / 源已不在 / 墓碑在队 各自兜底；
// 非迁移链路 ID 前缀不匹配则无操作（正常日程冲突的 B 语义不牵连迁移）。
function convergeMigrationOnResolvedCopy(entityId: string): void {
  const prefix: string = 's-migrated-';
  if (!entityId.startsWith(prefix)) {
    return;
  }
  const sourceId: string = entityId.substring(prefix.length);
  if (sourceId === '') {
    return;
  }
  const now: string = new Date().toISOString();
  const records: MigrationRecord[] = migrationRecords();
  const migrationId: string = 'mig-' + sourceId;
  let rec: MigrationRecord | null = findMigrationRecord(records, migrationId);
  const synthesized: boolean = rec === null;
  if (rec === null) {
    rec = new MigrationRecord(migrationId, sourceId, entityId, 'completed', now, now, 0,
      'migup-' + entityId, 'migdel-' + sourceId, true, false);
    records.push(rec);
  }
  let source: Project | undefined = undefined;
  for (const p of ProjectStore.load()) {
    if (p.id === sourceId) {
      source = p;
      break;
    }
  }
  if (source !== undefined) {
    const stateChanged: boolean = rec.state !== 'completed';
    if (stateChanged) {
      rec.state = 'completed';
      rec.completedAt = now;
    }
    // completed 记录（含新合成的）先落盘再收敛源删除：ensureSourceDeletion
    // "墓碑仍在队"跳过入队的路径不会自行落盘，合成记录必须在此持久化
    saveMigrationRecords(records);
    ensureSourceDeletion(source, rec, 'user', records);
  } else {
    // 源已不在：新合成或刚推进的 completed 记录仍须持久化——不能依赖后续分支
    // 偶然调用 saveMigrationRecords（PR #12 审查修复：合成记录只在内存则
    // 重启后丢失，源 Project 重现时按"全新迁移"重建已让位的副本）
    const stateChanged: boolean = rec.state !== 'completed';
    if (stateChanged) {
      rec.state = 'completed';
      rec.completedAt = now;
    }
    if (synthesized || stateChanged) {
      saveMigrationRecords(records);
    }
  }
}

// 四选一：保留本地。A/B 场景基于远端 revision rebase 重放（与
// ProjectStore.resolveKeepLocal 同构：本地副本在 → upsert（命中墓碑 rev 即复活）；
// 副本已删 → 重放删除意图）；C 场景（类型不匹配）原 ID 协议不可达 → 副本重定居
// 新 ID 按新建重放。旧冲突与该实体的冲突/拒绝隔离条目清除后统一投递。
export function resolveScheduleConflictKeepLocal(entityId: string): void {
  const conflict: ConflictItem | null = SyncStore.conflictFor('schedule', entityId);
  if (conflict === null) {
    return;
  }
  const remote: RemoteTaskRecord | null = conflict.remoteJson !== ''
    ? JSON.parse(conflict.remoteJson) as RemoteTaskRecord : null;
  const remoteRev: number = remote !== null && remote.revision > 0 ? remote.revision : 0;
  const typeMismatch: boolean = remote !== null && entityResolved(remote.entityType) !== 'schedule';
  const list: Schedule[] = ScheduleStore.load();
  let local: Schedule | undefined = undefined;
  for (const s of list) {
    if (s.id === entityId) {
      local = s;
      break;
    }
  }
  if (local !== undefined) {
    if (typeMismatch) {
      rehomeResolvedCopy(local, list);
      convergeMigrationOnResolvedCopy(entityId);
    } else {
      local.revision = remoteRev + 1;
      local.lastModifiedBy = 'user';
      local.updatedAt = new Date().toISOString();
      ScheduleStore.save(list);
      SyncStore.enqueue(new OutboxEntry(SyncStore.newId(), entityId, 'upsert', remoteRev,
        remoteRev + 1, JSON.stringify(local), 'user', new Date().toISOString(), 'schedule'));
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), 'user', 'sync', 'schedule', local.id, local.name, [], local.revision));
    }
  } else if (typeMismatch) {
    // 副本已删 + 远端异类型占位：该 ID 双向不可写（类型守卫），无操作可重放——
    // 仅收敛迁移链路，不留协议上不可能兑现的队列条目
    convergeMigrationOnResolvedCopy(entityId);
  } else {
    // 副本已删（删除意图在先）：重放墓碑（基于远端 revision）
    SyncStore.enqueue(new OutboxEntry(SyncStore.newId(), entityId, 'delete', remoteRev,
      remoteRev + 1, '', 'user', new Date().toISOString(), 'schedule'));
  }
  SyncStore.removeConflictedEntriesFor('schedule', entityId);
  SyncStore.removeRejectedEntriesFor('schedule', entityId);
  SyncStore.removeConflict('schedule', entityId);
  ProjectStore.drainOutbox();
  // PR #18 复审 P1：保留本地后版本抬升，同样刷新系统日历映射
  CalendarSyncNotify.scheduleChanged();
}

// 四选一：采用远端。远端 schedule 记录在世（A）→ 采纳内容（副本在则覆盖字段、
// 副本缺则导入；远端已是权威状态，不发操作）；远端墓碑/无记录/类型不匹配（B/C）
// → 本地副本让位（删除本地，远端即权威）并收敛迁移链路。旧冲突与隔离条目清除。
export function resolveScheduleConflictTakeRemote(entityId: string): void {
  const conflict: ConflictItem | null = SyncStore.conflictFor('schedule', entityId);
  if (conflict === null) {
    return;
  }
  const remote: RemoteTaskRecord | null = conflict.remoteJson !== ''
    ? JSON.parse(conflict.remoteJson) as RemoteTaskRecord : null;
  const list: Schedule[] = ScheduleStore.load();
  let local: Schedule | undefined = undefined;
  for (const s of list) {
    if (s.id === entityId) {
      local = s;
      break;
    }
  }
  if (remote !== null && !remote.deleted && entityResolved(remote.entityType) === 'schedule') {
    // A：采纳远端 schedule 记录
    if (local !== undefined) {
      applyRemoteSchedule(local, JSON.parse(conflict.remoteJson) as Schedule);
      ScheduleStore.save(list);
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), remote.lastModifiedBy !== '' ? remote.lastModifiedBy : remote.origin,
        'sync', 'schedule', local.id, local.name, [], local.revision));
    } else {
      const imported: Schedule = scheduleFromRemoteJson(conflict.remoteJson);
      imported.id = entityId;
      list.push(imported);
      ScheduleStore.save(list);
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), remote.origin !== '' ? remote.origin : 'agent',
        'create', 'schedule', imported.id, imported.name, [], imported.revision));
    }
  } else {
    // B/C：远端墓碑/无记录/异类型——本地副本让位
    if (local !== undefined) {
      const rest: Schedule[] = list.filter((s: Schedule) => s.id !== entityId);
      ScheduleStore.save(rest);
      SyncStore.record(new ActivityEvent(SyncStore.newId(), new Date().toISOString(),
        SyncStore.deviceId(), 'user', 'delete', 'schedule', local.id, local.name, [], local.revision));
    }
    convergeMigrationOnResolvedCopy(entityId);
  }
  SyncStore.removeConflictedEntriesFor('schedule', entityId);
  SyncStore.removeRejectedEntriesFor('schedule', entityId);
  SyncStore.removeConflict('schedule', entityId);
  // PR #14 P1-3：采纳远端后补跑日程超时巡检——远端带来的 planned+已过日期
  // 组合当场记 overdue 事件，不等下次启动/回前台
  ScheduleStore.checkOverdue();
  // PR #18 复审 P1：冲突裁决后的正式日程变化同步到系统日历（提案/墓碑不在此列）
  CalendarSyncNotify.scheduleChanged();
}

// ============================================================================
// PR #14 P1-1：日历页（旧视图）写分流。合并读把 Schedule 映射为"伪 Project"后，
// CalendarPage 的编辑/完成/删除不能直接调 ProjectStore——独立日程在
// ProjectStore 中并无记录，写进去是无害空转但界面不更新、审计缺日程事件；
// 反之单日 Project（isSchedule 派生为 true）必须仍走 ProjectStore。存储归属以
// scheduleById(id) 真实查询为准，不用 isSchedule(p) 派生分类或 ID 前缀猜测
//（'s-migrated-' 与 's-' 前缀只是惯例，不是归属判据）。
// ============================================================================

// 该 id 是否独立日程（真实存储归属 ScheduleStore）
export function isStandaloneSchedule(id: string): boolean {
  return ScheduleStore.scheduleById(id) !== null;
}

// 通用修改分流：独立日程 → scheduleAsProject 视图上 mutate 后按白名单回写
// ScheduleStore.updateOne（name/desc/color/date/hidden——date 取视图 startDate，
// 单日语义起止同源；不回写 cc/ccSent/done：日程的参与者与完成态走日程页
//（attendees/status），旧视图 CC 编辑入口对独立日程隐藏，勿在日历页改写
// Schedule.cc）；单日/跨天 Project → ProjectStore.updateOne 原路径。
export function questUpdate(id: string, actor: string, mutate: (p: Project) => void): void {
  const s: Schedule | null = ScheduleStore.scheduleById(id);
  if (s !== null) {
    const view: Project = scheduleAsProject(s);
    mutate(view);
    ScheduleStore.updateOne(id, actor, (t: Schedule) => {
      t.name = view.name;
      t.desc = view.desc;
      t.color = view.color;
      t.date = view.startDate;
      t.hidden = view.hidden;
    });
    return;
  }
  ProjectStore.updateOne(id, actor, mutate);
}

// 完成分流：独立日程 → status='done'+completedAt（已完成跳过，幂等）；
// Project → done/doneAt 原路径
export function questMarkDone(id: string, actor: string): void {
  const s: Schedule | null = ScheduleStore.scheduleById(id);
  if (s !== null) {
    if (s.status !== 'done') {
      ScheduleStore.updateOne(id, actor, (t: Schedule) => {
        t.status = 'done';
        t.completedAt = new Date().toISOString();
      });
    }
    return;
  }
  ProjectStore.updateOne(id, actor, (p: Project) => {
    if (!p.done) {
      p.done = true;
      p.doneAt = new Date().toISOString();
    }
  });
}

// 删除分流：独立日程 → ScheduleStore.deleteOne；Project → ProjectStore.deleteOne
export function questDelete(id: string, actor: string): void {
  if (ScheduleStore.scheduleById(id) !== null) {
    ScheduleStore.deleteOne(id, actor);
    return;
  }
  ProjectStore.deleteOne(id, actor);
}
