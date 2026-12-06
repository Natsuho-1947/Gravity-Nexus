/**
 * Issue #7（Schedule v8 §1）：同步 Schema 三分支保护。
 * Sync schema guard (Issue #7, design v8 §1): three-branch launch check.
 *
 * ① localSchema < SYNC_SCHEMA_VERSION：升级——两键（gnx_sync_schema + gnx_last_registry_rev=-1）
 *    经 ReliableStore.setNumbersBatch 单次原子提交（一次落盘、一次生效，杜绝只提交其一）；
 *    registryRev 重置 -1 使该次 downSync 全量拉取并按当前版本重新分发导入。
 * ② localSchema === SYNC_SCHEMA_VERSION：正常同步。
 * ③ localSchema > SYNC_SCHEMA_VERSION：当前客户端版本不兼容（设备曾运行更高 Schema 客户端后降级）
 *    ——暂停同步（不下行、不投递、不推进 registryRev），禁止自动降级，诊断日志留痕；
 *    重新安装支持该 Schema 的客户端后自然恢复。
 *
 * 本地数据读写不受暂停影响（仅同步域冻结）。升级路径的批量写入失败时异常向启动流程传播，
 * 不吞错、不继续执行依赖新 Schema 的同步（v8 §3.3）。
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// Schedule 独立实体上线 = Schema 2（v1 = 纯 Project 时代）
export const SYNC_SCHEMA_VERSION: number = 2;
const SCHEMA_KEY = 'gnx_sync_schema';
const REGISTRY_REV_KEY = 'gnx_last_registry_rev';

export class SyncSchema {
  // 本地持久化的 Schema 版本（缺失视为 1：存量设备首次进入本版本走升级路径）
  static localSchema(): number {
    const v: number | undefined = AppStorage.get<number>(SCHEMA_KEY);
    return v ?? 1;
  }

  // 同步暂停统一查询（PR #11 审查修复）：EntryAbility 启动三分支检查后写入
  // 'gnx_sync_suspended'（true = Schema 高于客户端，同步域冻结）。
  // 上行（Outbox 投递）/下行（登记表拉取）/registryRev 推进的全部入口
  // （ProjectStore.drainOutbox / downSync、Index 旧式日程迁移链）在动手前必须
  // 先查这里——集中一处判断，杜绝各入口各自为政漏检。
  // 暂停只冻结同步域：本地数据读写不受影响，恢复正常 Schema 客户端后下次启动自然解冻。
  static syncSuspended(): boolean {
    return AppStorage.get<boolean>('gnx_sync_suspended') === true;
  }

  // 启动三分支检查（EntryAbility.onCreate，ReliableStore.init 之后）。
  // 返回是否允许同步；升级批量写入失败时异常上抛，由启动流程中止（下次启动重试，状态一致）
  static checkOnLaunch(): boolean {
    const local: number = SyncSchema.localSchema();
    if (local === SYNC_SCHEMA_VERSION) {
      return true;
    }
    if (local > SYNC_SCHEMA_VERSION) {
      hilog.error(DOMAIN, TAG,
        'schema newer than client, sync suspended: local=%{public}d, client=%{public}d (local data untouched, reinstall a matching client to resume)',
        local, SYNC_SCHEMA_VERSION);
      return false;
    }
    // local < SYNC_SCHEMA_VERSION：原子升级（两键一次提交）
    ReliableStore.setNumbersBatch([
      { key: SCHEMA_KEY, value: SYNC_SCHEMA_VERSION },
      { key: REGISTRY_REV_KEY, value: -1 },
    ]);
    hilog.info(DOMAIN, TAG, 'sync schema upgraded: %{public}d -> %{public}d, registryRev reset for full re-sync',
      local, SYNC_SCHEMA_VERSION);
    return true;
  }
}
