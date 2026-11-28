/**
 * 项目数据模型：项目页 / 日历路线图 / 日历任务栏 共用同一份数据。
 * Project data model shared by ProjectsPage, calendar roadmap bars and quest panel.
 * 数据存 AppStorage（key: gnx_projects，JSON 字符串），跨页自动同步。
 */

// 预设色板（项目页表单与任务栏颜色设置共用）
export const PRESET_COLORS: string[] = ['#B8860B', '#D4AF37', '#4A90D9', '#34A853', '#E8524F', '#8E5BD9'];

export class Project {
  id: string = '';
  name: string = '';
  desc: string = '';
  color: string = '#B8860B';
  startDate: string = ''; // YYYY-MM-DD
  endDate: string = ''; // YYYY-MM-DD
  byAgent: boolean = false; // 是否由 Agent 分配

  constructor(id: string, name: string, desc: string, color: string,
    startDate: string, endDate: string, byAgent: boolean) {
    this.id = id;
    this.name = name;
    this.desc = desc;
    this.color = color;
    this.startDate = startDate;
    this.endDate = endDate;
    this.byAgent = byAgent;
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

export class ProjectStore {
  private static readonly KEY = 'gnx_projects';

  static ensureSeeded(): void {
    if (AppStorage.get<string>(ProjectStore.KEY) === undefined) {
      const defaults: Project[] = [
        new Project('p-seed-1', 'GNX 客户端开发', '鸿蒙客户端：导航、日历、Agent 聊天',
          '#B8860B', '2026-11-18', '2026-11-30', true),
        new Project('p-seed-2', 'OpenClaw 接入', '后端迁移 Mac mini 并接入 OpenClaw',
          '#4A90D9', '2026-11-24', '2026-12-05', true),
        new Project('p-seed-3', '月度复盘会', '11 月工作复盘与 12 月规划',
          '#34A853', '2026-11-27', '2026-11-28', false)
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
    return parsed;
  }

  static save(list: Project[]): void {
    AppStorage.setOrCreate<string>(ProjectStore.KEY, JSON.stringify(list));
  }
}
