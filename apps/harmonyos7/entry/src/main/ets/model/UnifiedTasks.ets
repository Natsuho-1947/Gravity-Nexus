/**
 * Issue #7（Schedule v8）阶段三配套：旧式单日"日程"（ProjectStore 内 isSchedule 派生）
 * 一次性迁移到独立 ScheduleStore + 旧视图（首页/日历/搜索）的统一合并读。
 *
 * 背景：PR #8 时代日程=ProjectStore 中起止同日的 Project（isSchedule 派生分类）；
 * v8 阶段三起日程独立为 ScheduleStore 实体（tab 14 → SchedulePage）。不迁移则
 * 旧数据（如"车展"）只在首页/日历可见、日程页不可见，形成数据源割裂。
 *
 * 迁移（migrateLegacySchedules）：
 * - 扫描 ProjectStore 中 isSchedule(p) 的条目 → 转为 Schedule（id='s-migrated-{原id}'，
 *   sourceProjectId 留痕；isAllDay=true——旧模型无时间信息；ccSent → legacyCcSent 归档，
 *   未发送的 cc 意图不迁移——避免迁移触发发送）→ ScheduleStore.createOne 入 Outbox；
 * - 原 Project 记录走 ProjectStore.deleteOne 正常删除路径（墓碑 op + 审计 + 投递）；
 * - 幂等：以 sourceProjectId 查重；迁移后 ProjectStore 无单日条目，重复调用为空操作。
 *
 * 合并读（loadProjectsAndSchedules）：ProjectStore.load() + ScheduleStore 中
 * 非 cancelled、date 非空的日程经 scheduleAsProject 映射为"伪 Project"（起止同日，
 * isSchedule 派生=true）追加返回。首页/日历/搜索的既有渲染与分流逻辑零改动。
 */

import { Project, ProjectStore, isSchedule } from './Project';
import { Schedule, ScheduleStore, PersonRef } from './Schedule';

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

// 一次性迁移旧式单日日程 → ScheduleStore。返回本次迁移条数（0=无需迁移）。
// actor：审计与 op 的操作者。需在 downSync 之后由调用方正常 drainOutbox 投递
// （ScheduleStore.createOne 不自行投递；ProjectStore.deleteOne 内部会顺带投递）
export function migrateLegacySchedules(actor: string): number {
  const legacy: Project[] = ProjectStore.load().filter((p: Project) => isSchedule(p));
  if (legacy.length === 0) {
    return 0;
  }
  const migratedSources: string[] = [];
  for (const s of ScheduleStore.load()) {
    if (s.sourceProjectId !== '') {
      migratedSources.push(s.sourceProjectId);
    }
  }
  let count: number = 0;
  for (const p of legacy) {
    if (migratedSources.indexOf(p.id) >= 0) {
      // 迁移副本已存在但原 Project 仍在（上一轮删除 op 投递前被 downSync 略过、
      // 或旧客户端重建）→ 只需补删原记录，不重复建副本
      ProjectStore.deleteOne(p.id, actor);
      continue;
    }
    const s: Schedule = new Schedule('s-migrated-' + p.id, p.name, p.desc, p.color, p.startDate, true);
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
    ProjectStore.deleteOne(p.id, actor);
    count++;
  }
  return count;
}
