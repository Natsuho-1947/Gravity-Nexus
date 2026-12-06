/**
 * Issue #7（Schedule v8）阶段三配套：旧式单日"日程"（ProjectStore 内 isSchedule 派生）
 * 一次性迁移到独立 ScheduleStore + 旧视图（首页/日历/搜索）的统一合并读。
 *
 * 背景：PR #8 时代日程=ProjectStore 中起止同日的 Project（isSchedule 派生分类）；
 * v8 阶段三起日程独立为 ScheduleStore 实体（tab 14 → SchedulePage）。不迁移则
 * 旧数据（如"车展"）只在首页/日历可见、日程页不可见，形成数据源割裂。
 *
 * 迁移（migrateLegacySchedules，PR #11 审查修复②：持久化状态机版本）：
 * - 调用方契约：必须在 downSync 成功（远端状态已知）且未暂停同步后调用
 *   （Index 启动链：downSync → drainOutbox → migrate → drainOutbox）。
 * - 迁移状态机记录持久化在 gnx_schedule_migrations（ReliableStore STRING_KEYS 内，
 *   写穿透落盘）：每条 MigrationRecord 以确定性 migrationId='mig-{sourceProjectId}'
 *   定位，state 'started'（写入副本前落盘）→ 'completed'（删原记录后落盘）。
 * - 副本 ID 确定性：'s-migrated-{原id}'——进程在任意一步被杀，重启后凭同一 ID
 *   判定"副本已建/原记录已删"的中间态，重放安全，不重复创建、不丢数据。
 * - 单条迁移步骤：落盘 started → 建副本（createOne 入 Outbox）→ 删原 Project
 *   （deleteOne 墓碑 op）→ 落盘 completed。
 * - 恢复扫描：启动时先收敛遗留 'started' 记录——副本在 + 原记录已失 → 补记
 *   completed；副本在 + 原记录仍在 → 主循环补删补记；副本缺 → 按确定性 ID 重放创建。
 * - 状态机上线前的存量迁移（无记录）与旧客户端重建：主循环凭副本存在
 *   （id 命中或 sourceProjectId 命中）识别已完成迁移，补删原记录并回填 completed 记录。
 * - isAllDay=true（旧模型无时间信息）；ccSent → legacyCcSent 归档，未发送的 cc
 *   意图不迁移——避免迁移触发发送。
 *
 * 合并读（loadProjectsAndSchedules）：ProjectStore.load() + ScheduleStore 中
 * 非 cancelled、date 非空的日程经 scheduleAsProject 映射为"伪 Project"（起止同日，
 * isSchedule 派生=true）追加返回。首页/日历/搜索的既有渲染与分流逻辑零改动。
 */

import { Project, ProjectStore, isSchedule } from './Project';
import { Schedule, ScheduleStore, PersonRef } from './Schedule';
import { ReliableStore } from './ReliableStore';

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
// 凭 ID 定位同一记录；scheduleId 同为确定性（'s-migrated-{原id}'），保证重放安全
export class MigrationRecord {
  migrationId: string = '';
  sourceProjectId: string = '';
  scheduleId: string = '';
  state: string = ''; // 'started' | 'completed'
  createdAt: string = '';
  completedAt: string = '';

  constructor(migrationId: string, sourceProjectId: string, scheduleId: string,
    state: string, createdAt: string, completedAt: string) {
    this.migrationId = migrationId;
    this.sourceProjectId = sourceProjectId;
    this.scheduleId = scheduleId;
    this.state = state;
    this.createdAt = createdAt;
    this.completedAt = completedAt;
  }
}

const MIGRATIONS_KEY = 'gnx_schedule_migrations';

export function migrationRecords(): MigrationRecord[] {
  const text: string | undefined = AppStorage.get<string>(MIGRATIONS_KEY);
  if (text === undefined || text === '') {
    return [];
  }
  return JSON.parse(text) as MigrationRecord[];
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

// 一次性迁移旧式单日日程 → ScheduleStore（PR #11 审查修复②：持久化状态机版本）。
// 返回本次迁移条数（0=无需迁移）。actor：审计与 op 的操作者。
// 调用方契约：downSync 成功后调用（远端状态已知），迁移后由调用方 drainOutbox 投递
// （ScheduleStore.createOne 不自行投递；ProjectStore.deleteOne 内部会顺带投递）。
// 进程在任意中间态被杀均安全：started 已落盘，重启后恢复扫描/主循环按确定性 ID 收敛。
export function migrateLegacySchedules(actor: string): number {
  const now: string = new Date().toISOString();
  const records: MigrationRecord[] = migrationRecords();
  const projects: Project[] = ProjectStore.load();
  const schedules: Schedule[] = ScheduleStore.load();
  let count: number = 0;
  let dirty: boolean = false;

  // ---- 恢复扫描：收敛上次进程中断遗留的 'started' 记录 ----
  // 副本已建 + 原 Project 已不在（删除 op 已生效）→ 迁移事实上完成，补记 completed。
  // 其余 started 组合（副本在+原记录在 / 副本缺）由下方主循环按条目恢复。
  for (const rec of records) {
    if (rec.state !== 'started') {
      continue;
    }
    const copy: Schedule | null = findMigratedCopy(schedules, rec.sourceProjectId, rec.scheduleId);
    let sourceStillThere: boolean = false;
    for (const p of projects) {
      if (p.id === rec.sourceProjectId) {
        sourceStillThere = true;
        break;
      }
    }
    if (copy !== null && !sourceStillThere) {
      rec.state = 'completed';
      rec.completedAt = now;
      count++;
      dirty = true;
    }
  }
  if (dirty) {
    saveMigrationRecords(records);
    dirty = false;
  }

  // ---- 主循环：扫描遗留单日 Project ----
  const legacy: Project[] = projects.filter((p: Project) => isSchedule(p));
  for (const p of legacy) {
    const migId: string = 'mig-' + p.id;
    const scheduleId: string = 's-migrated-' + p.id;
    const copy: Schedule | null = findMigratedCopy(schedules, p.id, scheduleId);
    let rec: MigrationRecord | null = findMigrationRecord(records, migId);

    if (copy !== null) {
      // 副本已存在（状态机上线前的存量迁移、旧客户端重建、或上一轮 started 中断）：
      // 不重复建副本，只补删原记录；无记录则回填 completed（scheduleId 以实际副本为准）
      ProjectStore.deleteOne(p.id, actor);
      if (rec === null) {
        rec = new MigrationRecord(migId, p.id, copy.id, 'completed', now, now);
        records.push(rec);
      } else if (rec.state === 'started') {
        rec.state = 'completed';
        rec.completedAt = now;
        count++;
      }
      saveMigrationRecords(records);
      continue;
    }

    // completed 记录但副本已失（迁移后日程被用户删除）且原 Project 重现
    // （远端陈旧数据/备份恢复）：视为已迁移，只补删原记录，不重建副本——
    // 尊重用户删除意图，且不重复创建。非单日重现（他端改期为区间）不进本循环，
    // 不受迁移状态机影响
    if (rec !== null && rec.state === 'completed') {
      ProjectStore.deleteOne(p.id, actor);
      continue;
    }

    // 无副本：正常迁移，或按 started 记录恢复（确定性 ID → 重放创建安全）
    if (rec === null) {
      rec = new MigrationRecord(migId, p.id, scheduleId, 'started', now, '');
      records.push(rec);
    }
    // ① 任何数据写入之前先落盘 started（进程此后被杀可凭记录恢复）
    saveMigrationRecords(records);
    // ② 建副本（id 确定性：s-migrated-{原id}；sourceProjectId 留痕）
    const s: Schedule = new Schedule(rec.scheduleId, p.name, p.desc, p.color, p.startDate, true);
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
    ScheduleStore.createOne(s, actor);
    schedules.push(s);
    // ③ 删原记录（正常删除路径：墓碑 op + 审计）
    ProjectStore.deleteOne(p.id, actor);
    // ④ 落盘 completed
    rec.state = 'completed';
    rec.completedAt = new Date().toISOString();
    saveMigrationRecords(records);
    count++;
  }
  return count;
}
