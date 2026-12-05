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

export class ReliableStore {
  private static readonly FILE_NAME = 'gnx_store.json';
  // 全部持久化键（须与 ProjectStore.KEY / SyncStore.*_KEY / ContactStore.KEY 一致）
  private static readonly STRING_KEYS: string[] = ['gnx_projects', 'gnx_outbox', 'gnx_activity',
    'gnx_device_id', 'gnx_conflicts', 'gnx_contacts', 'gnx_overdue_marks'];
  private static readonly NUMBER_KEYS: string[] = ['gnx_last_registry_rev'];
  private static filePath: string = '';
  private static data: Record<string, string> = {};

  // 必须在 legacy persistProp（ProjectStore.initPersistence / SyncStore.init）之后调用：
  // 文件存在 → 以文件为权威覆盖 AppStorage；文件缺失/损坏 → 捕获 AppStorage 现值（迁移/降级）。
  static init(context: common.Context): void {
    ReliableStore.filePath = context.filesDir + '/' + ReliableStore.FILE_NAME;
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
