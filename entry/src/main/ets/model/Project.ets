/**
 * 项目数据模型：项目页 / 日历路线图 / 日历任务栏 共用同一份数据。
 * Project data model shared by ProjectsPage, calendar roadmap bars and quest panel.
 * 数据存 AppStorage（key: gnx_projects，JSON 字符串），跨页自动同步；
 * 每次保存后把任务清单 fire-and-forget 同步给 Agent（POST /agent/tasks）。
 */

import { AgentClient } from '../net/AgentClient';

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

  static ensureSeeded(): void {
    if (AppStorage.get<string>(ProjectStore.KEY) === undefined) {
      const defaults: Project[] = [
        new Project('p-seed-1', 'GNX 客户端开发', '鸿蒙客户端：导航、日历、Agent 聊天',
          '#B8860B', '2026-11-18', '2026-11-30', true, [], [], false),
        new Project('p-seed-2', 'OpenClaw 接入', '后端迁移 Mac mini 并接入 OpenClaw',
          '#007AFF', '2026-11-24', '2026-12-05', true, [], [], false),
        new Project('p-seed-3', '月度复盘会', '11 月工作复盘与 12 月规划',
          '#34C759', '2026-11-27', '2026-11-28', false, ['王总'], [], false)
      ];
      ProjectStore.save(defaults);
    }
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
    }
    return parsed;
  }

  static save(list: Project[]): void {
    AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(list));
    // 任务同步给 Agent（失败静默，不影响本地）
    AgentClient.syncTasks(JSON.stringify({ tasks: list })).catch(() => {
    });
  }
}
