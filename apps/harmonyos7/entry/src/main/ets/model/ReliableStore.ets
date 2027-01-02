/**
 * D-021⑥（提前至 P0）：可靠本地持久化——写穿透 + fsync + 原子 rename。
 * Reliable local persistence: write-through with fsync and atomic rename.
 * 背景（2026-12-01 事故）：PersistentStorage 落盘是惰性 flush、时机不确定，
 * 设备重启（进程被硬杀）时未 flush 的写入全部丢失（计划卡片丢失、deviceId 重生成）。
 * D-019 客户端为权威数据源，本地存储必须做到"每次变更立即落盘"：
 * 进程被杀 / 断电最多丢最后一次写入，且文件永不撕裂（tmp + fsync + rename）。
 * 全部持久化键集中在 filesDir/gnx_store.json；legacy persistent_storage 仅作
 * 一次性迁移来源（persistProp 先读入 AppStorage，init 捕获进本文件后不再依赖）。
 */

import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// Issue #7 v8 §3：批量原子提交的键值对（一次落盘、一次生效，杜绝两键不一致窗口）
export interface NumberEntry {
  key: string;
  value: number;
}

// Issue #7 v8 §3.1：批量提交的文件 IO 抽象——生产实现直通 fs.*，测试替身可在
// tmp 写入/fsync/rename 三点注入故障；十步提交逻辑只有一份，注入的仅是最底层文件调用
export interface BatchFileIo {
  openWriteCloseRename(json: string, tmpPath: string, mainPath: string): void;
}

// 生产实现：tmp → write → fsync → close → rename，全程不捕获异常（上抛给批量调用方）
class RealBatchFileIo implements BatchFileIo {
  openWriteCloseRename(json: string, tmpPath: string, mainPath: string): void {
    const file: fs.File = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, json);
    fs.fsyncSync(file.fd);
    fs.closeSync(file);
    fs.renameSync(tmpPath, mainPath);
  }
}

export class ReliableStore {
  private static readonly FILE_NAME = 'gnx_store.json';
  // 全部持久化键（须与 ProjectStore.KEY / ScheduleStore.KEY / SyncStore.*_KEY /
  // ContactStore.KEY / SyncSchema.SCHEMA_KEY / ScheduleMigration.KEY 一致）
  private static readonly STRING_KEYS: string[] = ['gnx_projects', 'gnx_schedules', 'gnx_outbox',
    'gnx_activity', 'gnx_device_id', 'gnx_conflicts', 'gnx_contacts', 'gnx_overdue_marks',
    'gnx_schedule_migrations', 'gnx_schedule_proposals', 'gnx_schedule_proposal_decisions',
    'gnx_calendar_map', 'gnx_project_calendar_map', 'gnx_calendar_conflicts', 'gnx_upload_sessions',
    'gnx_sync_folder_config', 'gnx_file_sync_state', 'gnx_file_outbox', 'gnx_file_conflicts',
    'gnx_chat_messages',
    'gnx_theme_id', 'gnx_follow_system_theme', 'gnx_last_light_theme', 'gnx_last_dark_theme',
    'gnx_glass_style', 'gnx_glass_blur', 'gnx_glass_opacity',
    'gnx_wallpaper_uri', 'gnx_wallpaper_scrim', 'gnx_wallpaper_blur', 'gnx_wallpaper_luma_dark',
    'gnx_text_contrast_mode', 'gnx_reduce_motion',
    'gnx_profile_name', 'gnx_profile_avatar', 'gnx_profile_device_label', 'gnx_team_sidebar_width',
    'gnx_server_url', 'gnx_server_token', 'gnx_calendar_sync_enabled',
    'gnx_clipboard_sync_enabled', 'gnx_clipboard_auto_write', 'gnx_clipboard_retention_minutes',
    'gnx_clipboard_state',
    'gnx_notes_sync_enabled', 'gnx_notes_state',
    'gnx_custom_color_slots',
    'gnx_notify_enabled', 'gnx_notify_proposals', 'gnx_notify_lead_minutes',
    'gnx_privacy_accepted_version'];
  private static readonly NUMBER_KEYS: string[] = ['gnx_last_registry_rev', 'gnx_sync_schema'];
  private static filePath: string = '';
  private static data: Record<string, string> = {};
  private static batchIo: BatchFileIo = new RealBatchFileIo();

  // 必须在 legacy persistProp（ProjectStore.initPersistence / SyncStore.init）之后调用：
  // 文件存在 → 以文件为权威覆盖 AppStorage；文件缺失/损坏 → 捕获 AppStorage 现值（迁移/降级）。
  static init(context: common.Context): void {
    ReliableStore.filePath = context.filesDir + '/' + ReliableStore.FILE_NAME;
    ReliableStore.loadOrCapture();
  }

  // PR #16 审查 P1-1：测试专用——指向临时 store 文件后走与 init 完全相同的
  // 加载/捕获逻辑，用于验证提案与决策的冷启动恢复（生产路径不调用）
  static initForTest(filePath: string): void {
    ReliableStore.filePath = filePath;
    ReliableStore.loadOrCapture();
  }

  private static loadOrCapture(): void {
    let loaded: boolean = false;
    if (ReliableStore.fileExists(ReliableStore.filePath)) {
      try {
        const text: string = fs.readTextSync(ReliableStore.filePath);
        const parsed: Record<string, string> = JSON.parse(text);
        ReliableStore.data = parsed;
        loaded = true;
      } catch (err) {
        // 文件损坏（断电撕裂等）：丢弃文件内容，回退 AppStorage 现值重建
        hilog.error(DOMAIN, TAG, 'gnx_store.json unreadable, rebuilding from AppStorage');
        ReliableStore.data = {};
      }
    }
    if (loaded) {
      for (const k of ReliableStore.STRING_KEYS) {
        const v: string | undefined = ReliableStore.data[k];
        if (v !== undefined) {
          AppStorage.setOrCreate<string>(k, v);
        }
      }
      for (const k of ReliableStore.NUMBER_KEYS) {
        const v: string | undefined = ReliableStore.data[k];
        if (v !== undefined) {
          AppStorage.setOrCreate<number>(k, Number(v));
        }
      }
    } else {
      ReliableStore.captureAll();
    }
  }

  static setString(key: string, value: string): void {
    AppStorage.setOrCreate<string>(key, value);
    ReliableStore.data[key] = value;
    ReliableStore.flush();
  }

  static setNumber(key: string, value: number): void {
    AppStorage.setOrCreate<number>(key, value);
    ReliableStore.data[key] = String(value);
    ReliableStore.flush();
  }

  // Issue #7 v8 §3.2：多键批量原子提交（十步）。与现有单键写入的关键差异——
  // ① 顺序相反：先磁盘提交、后更新内存/AppStorage（磁盘提交点为权威）；
  // ② 不吞异常：tmp 写/fsync/rename 任意失败原样上抛调用方，杜绝
  //   "两键只提交其一"的持久化状态（部分提交不存在）；
  // ③ 单次序列化 + 单次 rename：全部键值进入同一份待提交数据，一次落盘。
  static setNumbersBatch(entries: NumberEntry[]): void {
    if (entries.length === 0) {
      return;
    }
    // 1. 校验全部 key 属于 NUMBER_KEYS：非法直接抛错，不静默
    for (const e of entries) {
      if (ReliableStore.NUMBER_KEYS.indexOf(e.key) < 0) {
        throw new Error('ReliableStore.setNumbersBatch: invalid key ' + e.key);
      }
    }
    if (ReliableStore.filePath === '') {
      throw new Error('ReliableStore.setNumbersBatch: init not called yet');
    }
    // 2-3. 独立待提交数据：浅拷贝当前 data，不提前修改 ReliableStore.data
    const pending: Record<string, string> = {};
    for (const k of Object.keys(ReliableStore.data)) {
      pending[k] = ReliableStore.data[k];
    }
    for (const e of entries) {
      pending[e.key] = String(e.value);
    }
    // 4. 一次 JSON 序列化
    const json: string = JSON.stringify(pending);
    // 5-8. tmp 写入 → fsync → close → 同文件系统原子 rename（不 catch，异常上抛）。
    // 任意失败时：data 未动、AppStorage 未动、主文件仍是完整旧版
    ReliableStore.batchIo.openWriteCloseRename(json, ReliableStore.filePath + '.tmp', ReliableStore.filePath);
    // 9. rename 成功后才更新内存与 AppStorage（纯内存赋值，不可能失败）
    ReliableStore.data = pending;
    for (const e of entries) {
      AppStorage.setOrCreate<number>(e.key, e.value);
    }
  }

  // Issue #7 v8 §3.1：测试专用注入钩子（仅测试文件调用；非运行时配置开关，
  // 生产代码路径不感知）。传 null 恢复真实实现
  static setBatchIoForTest(io: BatchFileIo | null): void {
    ReliableStore.batchIo = io !== null ? io : new RealBatchFileIo();
  }

  // 迁移/降级路径：把 AppStorage 现值（legacy persistProp 读入或内存态）快照进文件
  private static captureAll(): void {
    for (const k of ReliableStore.STRING_KEYS) {
      const v: string | undefined = AppStorage.get<string>(k);
      if (v !== undefined) {
        ReliableStore.data[k] = v;
      }
    }
    for (const k of ReliableStore.NUMBER_KEYS) {
      const v: number | undefined = AppStorage.get<number>(k);
      if (v !== undefined) {
        ReliableStore.data[k] = String(v);
      }
    }
    ReliableStore.flush();
  }

  // 写 tmp → fsync → 原子 rename。任意时刻进程被杀：主文件要么是旧完整版要么是新完整版。
  private static flush(): void {
    if (ReliableStore.filePath === '') {
      return; // init 之前（不会发生）：只进 AppStorage
    }
    try {
      const json: string = JSON.stringify(ReliableStore.data);
      const tmp: string = ReliableStore.filePath + '.tmp';
      const file: fs.File = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, json);
      fs.fsyncSync(file.fd);
      fs.closeSync(file);
      fs.renameSync(tmp, ReliableStore.filePath);
    } catch (err) {
      // IO 失败（磁盘满等）：AppStorage 已更新，下次任一写入会重试落盘
      hilog.error(DOMAIN, TAG, 'gnx_store.json flush failed: %{public}s', JSON.stringify(err));
    }
  }

  private static fileExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (err) {
      return false;
    }
  }
}
