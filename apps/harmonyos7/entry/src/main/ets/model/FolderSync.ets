/**
 * Phase 4 Slice 3：指定同步文件夹配置、离线队列、目录四向对比与冲突解决状态机。
 *
 * - 所有新增持久化键均已注册到 ReliableStore.STRING_KEYS：
 *   gnx_sync_folder_config / gnx_file_sync_state / gnx_file_outbox / gnx_file_conflicts
 * - 四向同步严格区分：仅本地变更 / 仅远端变更 / 双端同改(409或基线分叉) / 远端删与本地改冲突；
 *   任何冲突绝不静默覆盖，必须落盘到 gnx_file_conflicts 等待用户裁决。
 */
import { common } from '@kit.AbilityKit';
import { FileStream } from '../net/FilePickerBridge';
import { FileMeta, DownloadResult, StorageApiError, StorageClient, StorageClientChunked,
  UploadConflictError } from '../net/StorageClient';
import { ReliableStore } from './ReliableStore';
import { conflictCopyRelPath, getSyncFolderFs, LocalFileEntry, normalizeRelPath,
  SyncFolderFs, uniqueCopyRelPath } from './SyncFolderFs';

export const SYNC_FOLDER_CONFIG_KEY: string = 'gnx_sync_folder_config';
export const FILE_SYNC_STATE_KEY: string = 'gnx_file_sync_state';
export const FILE_OUTBOX_KEY: string = 'gnx_file_outbox';
export const FILE_CONFLICTS_KEY: string = 'gnx_file_conflicts';
export const FILES_TICK_KEY: string = 'gnx_files_tick';

const CHUNK_SIZE_BYTES: number = 512 * 1024;

export class FolderSyncConfig {
  enabled: boolean = false;
  rootDir: string = '';
  folderLabel: string = '沙盒同步目录 (gnx-sync)';
  lastSyncAt: string = '';
  lastError: string = '';
}

export class FileSyncBaseline {
  relPath: string = '';
  fileId: string = '';
  rev: number = 0;
  sha256: string = '';
  size: number = 0;
  syncedAt: string = '';
}

export class FileOutboxOp {
  opId: string = '';
  relPath: string = '';
  kind: string = 'upsert'; // 'upsert' | 'delete'
  fileId: string = '';
  baseRev: number = -1;
  localSha256: string = '';
  size: number = 0;
  createdAt: string = '';
  attempts: number = 0;
  lastError: string = '';
}

export class FileConflictRecord {
  id: string = '';
  relPath: string = '';
  kind: string = 'dual_edit'; // 'dual_edit' | 'remote_deleted' | 'delete_conflict'
  fileId: string = '';
  localSha256: string = '';
  localSize: number = 0;
  remoteRev: number = 0;
  remoteSha256: string = '';
  remoteSize: number = 0;
  remoteUpdatedAt: string = '';
  detectedAt: string = '';
}

export class LocalWorkspaceSnapshot {
  files: LocalFileEntry[] = [];
  dirs: string[] = [];
}

class MemoryBytesStream extends FileStream {
  private buf: Uint8Array;

  constructor(name: string, buf: Uint8Array) {
    super(1, name, buf.length);
    this.buf = buf;
  }

  async read(offset: number, length: number): Promise<Uint8Array> {
    const end: number = Math.min(this.buf.length, offset + length);
    if (offset >= end) {
      return new Uint8Array(0);
    }
    return this.buf.slice(offset, end);
  }

  async close(): Promise<void> {
    return;
  }
}

export class FolderSyncSummary {
  enabled: boolean = false;
  offline: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  deletedRemote: number = 0;
  deletedLocal: number = 0;
  conflictsAdded: number = 0;
  queued: number = 0;
  conflicts: number = 0;
  skippedEmpty: number = 0;
  error: string = '';
}

function nowIso(): string {
  return new Date().toISOString();
}

function makeOpId(prefix: string): string {
  return prefix + '-' + Date.now() + '-' + Math.floor(Math.random() * 1000000);
}

function isNetworkFailure(err: Error): boolean {
  if (err instanceof StorageApiError || err instanceof UploadConflictError) {
    return false;
  }
  return true;
}

function conflictTagFromIso(iso: string): string {
  if (iso.length >= 16) {
    return iso.substring(0, 16).replace(/[-:]/g, '').replace('T', '-');
  }
  return String(Date.now());
}

export class FolderSyncConfigStore {
  static load(): FolderSyncConfig {
    const out: FolderSyncConfig = new FolderSyncConfig();
    const raw: string | undefined = AppStorage.get<string>(SYNC_FOLDER_CONFIG_KEY);
    if (raw === undefined || raw === '') {
      return out;
    }
    try {
      const parsed: FolderSyncConfig = JSON.parse(raw) as FolderSyncConfig;
      out.enabled = parsed.enabled === true;
      out.rootDir = typeof parsed.rootDir === 'string' ? parsed.rootDir : '';
      out.folderLabel = typeof parsed.folderLabel === 'string' && parsed.folderLabel !== ''
        ? parsed.folderLabel : out.folderLabel;
      out.lastSyncAt = typeof parsed.lastSyncAt === 'string' ? parsed.lastSyncAt : '';
      out.lastError = typeof parsed.lastError === 'string' ? parsed.lastError : '';
    } catch (e) {
      // 损坏配置回落默认值
    }
    return out;
  }

  static save(cfg: FolderSyncConfig): void {
    ReliableStore.setString(SYNC_FOLDER_CONFIG_KEY, JSON.stringify(cfg));
  }
}

export class FileBaselineStore {
  static load(): FileSyncBaseline[] {
    const raw: string | undefined = AppStorage.get<string>(FILE_SYNC_STATE_KEY);
    if (raw === undefined || raw === '') {
      return [];
    }
    try {
      const arr: FileSyncBaseline[] = JSON.parse(raw) as FileSyncBaseline[];
      if (!(arr instanceof Array)) {
        return [];
      }
      const out: FileSyncBaseline[] = [];
      for (const b of arr) {
        const norm: string = typeof b.relPath === 'string' ? normalizeRelPath(b.relPath) : '';
        if (norm === '') {
          continue;
        }
        const item: FileSyncBaseline = new FileSyncBaseline();
        item.relPath = norm;
        item.fileId = typeof b.fileId === 'string' ? b.fileId : '';
        item.rev = typeof b.rev === 'number' ? b.rev : 0;
        item.sha256 = typeof b.sha256 === 'string' ? b.sha256 : '';
        item.size = typeof b.size === 'number' ? b.size : 0;
        item.syncedAt = typeof b.syncedAt === 'string' ? b.syncedAt : '';
        out.push(item);
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static save(list: FileSyncBaseline[]): void {
    ReliableStore.setString(FILE_SYNC_STATE_KEY, JSON.stringify(list));
  }

  static toMap(list: FileSyncBaseline[]): Map<string, FileSyncBaseline> {
    const map: Map<string, FileSyncBaseline> = new Map<string, FileSyncBaseline>();
    for (const b of list) {
      map.set(b.relPath, b);
    }
    return map;
  }

  static upsertMap(map: Map<string, FileSyncBaseline>, meta: FileMeta, relPath: string): void {
    const item: FileSyncBaseline = new FileSyncBaseline();
    item.relPath = relPath;
    item.fileId = meta.id;
    item.rev = meta.rev;
    item.sha256 = meta.sha256.toLowerCase();
    item.size = meta.size;
    item.syncedAt = nowIso();
    map.set(relPath, item);
  }

  static saveMap(map: Map<string, FileSyncBaseline>): void {
    const list: FileSyncBaseline[] = [];
    for (const v of map.values()) {
      list.push(v);
    }
    list.sort((a: FileSyncBaseline, b: FileSyncBaseline) => a.relPath < b.relPath ? -1 : 1);
    FileBaselineStore.save(list);
  }
}

export class FileOutboxStore {
  static load(): FileOutboxOp[] {
    const raw: string | undefined = AppStorage.get<string>(FILE_OUTBOX_KEY);
    if (raw === undefined || raw === '') {
      return [];
    }
    try {
      const arr: FileOutboxOp[] = JSON.parse(raw) as FileOutboxOp[];
      if (!(arr instanceof Array)) {
        return [];
      }
      const out: FileOutboxOp[] = [];
      for (const o of arr) {
        const norm: string = typeof o.relPath === 'string' ? normalizeRelPath(o.relPath) : '';
        if (norm === '') {
          continue;
        }
        const item: FileOutboxOp = new FileOutboxOp();
        item.opId = typeof o.opId === 'string' ? o.opId : makeOpId('fop');
        item.relPath = norm;
        item.kind = o.kind === 'delete' ? 'delete' : 'upsert';
        item.fileId = typeof o.fileId === 'string' ? o.fileId : '';
        item.baseRev = typeof o.baseRev === 'number' ? o.baseRev : -1;
        item.localSha256 = typeof o.localSha256 === 'string' ? o.localSha256 : '';
        item.size = typeof o.size === 'number' ? o.size : 0;
        item.createdAt = typeof o.createdAt === 'string' ? o.createdAt : '';
        item.attempts = typeof o.attempts === 'number' ? o.attempts : 0;
        item.lastError = typeof o.lastError === 'string' ? o.lastError : '';
        out.push(item);
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static save(list: FileOutboxOp[]): void {
    ReliableStore.setString(FILE_OUTBOX_KEY, JSON.stringify(list));
  }

  // 同一 relPath 的连续变更合并去重（保留基线 fileId/baseRev；未曾入库即在离线删除则直接抵消）
  static coalesce(list: FileOutboxOp[], incoming: FileOutboxOp, hasBaseline: boolean): FileOutboxOp[] {
    const next: FileOutboxOp[] = [];
    let replaced: boolean = false;
    for (const cur of list) {
      if (cur.relPath !== incoming.relPath) {
        next.push(cur);
        continue;
      }
      if (!hasBaseline && cur.kind === 'upsert' && incoming.kind === 'delete') {
        replaced = true;
        continue;
      }
      const merged: FileOutboxOp = new FileOutboxOp();
      merged.opId = incoming.opId;
      merged.relPath = incoming.relPath;
      merged.kind = incoming.kind;
      merged.fileId = cur.fileId !== '' ? cur.fileId : incoming.fileId;
      merged.baseRev = cur.baseRev > 0 ? cur.baseRev : incoming.baseRev;
      merged.localSha256 = incoming.localSha256;
      merged.size = incoming.size;
      merged.createdAt = cur.createdAt !== '' ? cur.createdAt : incoming.createdAt;
      merged.attempts = 0;
      merged.lastError = '';
      next.push(merged);
      replaced = true;
    }
    if (!replaced && (hasBaseline || incoming.kind === 'upsert')) {
      next.push(incoming);
    }
    return next;
  }
}

export class FileConflictStore {
  static load(): FileConflictRecord[] {
    const raw: string | undefined = AppStorage.get<string>(FILE_CONFLICTS_KEY);
    if (raw === undefined || raw === '') {
      return [];
    }
    try {
      const arr: FileConflictRecord[] = JSON.parse(raw) as FileConflictRecord[];
      if (!(arr instanceof Array)) {
        return [];
      }
      const out: FileConflictRecord[] = [];
      for (const c of arr) {
        const norm: string = typeof c.relPath === 'string' ? normalizeRelPath(c.relPath) : '';
        if (norm === '') {
          continue;
        }
        const item: FileConflictRecord = new FileConflictRecord();
        item.id = typeof c.id === 'string' ? c.id : makeOpId('fconf');
        item.relPath = norm;
        if (c.kind === 'remote_deleted' || c.kind === 'delete_conflict') {
          item.kind = c.kind;
        } else {
          item.kind = 'dual_edit';
        }
        item.fileId = typeof c.fileId === 'string' ? c.fileId : '';
        item.localSha256 = typeof c.localSha256 === 'string' ? c.localSha256 : '';
        item.localSize = typeof c.localSize === 'number' ? c.localSize : 0;
        item.remoteRev = typeof c.remoteRev === 'number' ? c.remoteRev : 0;
        item.remoteSha256 = typeof c.remoteSha256 === 'string' ? c.remoteSha256 : '';
        item.remoteSize = typeof c.remoteSize === 'number' ? c.remoteSize : 0;
        item.remoteUpdatedAt = typeof c.remoteUpdatedAt === 'string' ? c.remoteUpdatedAt : '';
        item.detectedAt = typeof c.detectedAt === 'string' ? c.detectedAt : '';
        out.push(item);
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static save(list: FileConflictRecord[]): void {
    ReliableStore.setString(FILE_CONFLICTS_KEY, JSON.stringify(list));
  }

  static upsert(record: FileConflictRecord): void {
    const list: FileConflictRecord[] = FileConflictStore.load();
    const out: FileConflictRecord[] = [];
    for (const cur of list) {
      if (cur.relPath !== record.relPath) {
        out.push(cur);
      }
    }
    out.push(record);
    FileConflictStore.save(out);
  }

  static removeById(id: string): void {
    const out: FileConflictRecord[] = [];
    for (const cur of FileConflictStore.load()) {
      if (cur.id !== id) {
        out.push(cur);
      }
    }
    FileConflictStore.save(out);
  }

  static hasPath(list: FileConflictRecord[], relPath: string): boolean {
    for (const cur of list) {
      if (cur.relPath === relPath) {
        return true;
      }
    }
    return false;
  }
}

export class FolderSyncEngine {
  private static tickSeq: number = 0;
  private static inFlight: Promise<FolderSyncSummary> | null = null;

  static bumpTick(): void {
    FolderSyncEngine.tickSeq += 1;
    AppStorage.setOrCreate<number>(FILES_TICK_KEY, FolderSyncEngine.tickSeq);
  }

  static defaultRootDir(context: common.Context | undefined): string {
    if (context === undefined || context.filesDir === undefined || context.filesDir === '') {
      return '';
    }
    return context.filesDir + '/gnx-sync';
  }

  static ensureConfig(context: common.Context | undefined): FolderSyncConfig {
    const cfg: FolderSyncConfig = FolderSyncConfigStore.load();
    if (cfg.rootDir === '') {
      const def: string = FolderSyncEngine.defaultRootDir(context);
      if (def !== '') {
        cfg.rootDir = def;
        FolderSyncConfigStore.save(cfg);
      }
    }
    return cfg;
  }

  static async setEnabled(context: common.Context | undefined, enabled: boolean): Promise<FolderSyncConfig> {
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    cfg.enabled = enabled;
    if (enabled && cfg.rootDir !== '') {
      await getSyncFolderFs().ensureDir(cfg.rootDir);
    }
    cfg.lastError = '';
    FolderSyncConfigStore.save(cfg);
    FolderSyncEngine.bumpTick();
    return cfg;
  }

  static async setRootDir(context: common.Context | undefined, rootDir: string,
    label: string): Promise<FolderSyncConfig> {
    const clean: string = rootDir.trim();
    if (clean === '') {
      throw new Error('同步目录路径不能为空');
    }
    await getSyncFolderFs().ensureDir(clean);
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    cfg.rootDir = clean;
    if (label.trim() !== '') {
      cfg.folderLabel = label.trim();
    }
    cfg.lastError = '';
    FolderSyncConfigStore.save(cfg);
    FolderSyncEngine.bumpTick();
    return cfg;
  }

  /**
   * 扫描本地同步目录并更新离线队列（无网络要求，随时可落盘排队）。
   * 返回当前待处理队列长度，以及跳过的 0 字节文件数。
   */
  static async scanAndEnqueue(rootDir: string): Promise<number[]> {
    const fsBridge: SyncFolderFs = getSyncFolderFs();
    const entries: LocalFileEntry[] = await fsBridge.listFiles(rootDir);
    const baselineMap: Map<string, FileSyncBaseline> = FileBaselineStore.toMap(FileBaselineStore.load());
    const conflicts: FileConflictRecord[] = FileConflictStore.load();
    let outbox: FileOutboxOp[] = FileOutboxStore.load();

    const localMap: Map<string, LocalFileEntry> = new Map<string, LocalFileEntry>();
    let skippedEmpty: number = 0;
    for (const e of entries) {
      if (e.size <= 0) {
        skippedEmpty++;
        continue;
      }
      localMap.set(e.relPath, e);
    }

    // 1. 本地存在的文件：对比基线检测新建/修改（或回退撤销排队）
    for (const e of localMap.values()) {
      if (FileConflictStore.hasPath(conflicts, e.relPath)) {
        continue;
      }
      const base: FileSyncBaseline | undefined = baselineMap.get(e.relPath);
      if (base === undefined) {
        const op: FileOutboxOp = new FileOutboxOp();
        op.opId = makeOpId('fop');
        op.relPath = e.relPath;
        op.kind = 'upsert';
        op.fileId = '';
        op.baseRev = -1;
        op.localSha256 = e.sha256.toLowerCase();
        op.size = e.size;
        op.createdAt = nowIso();
        outbox = FileOutboxStore.coalesce(outbox, op, false);
      } else if (base.sha256.toLowerCase() !== e.sha256.toLowerCase()) {
        const op: FileOutboxOp = new FileOutboxOp();
        op.opId = makeOpId('fop');
        op.relPath = e.relPath;
        op.kind = 'upsert';
        op.fileId = base.fileId;
        op.baseRev = base.rev;
        op.localSha256 = e.sha256.toLowerCase();
        op.size = e.size;
        op.createdAt = nowIso();
        outbox = FileOutboxStore.coalesce(outbox, op, true);
      } else {
        // 本地恢复回与基线完全一致：清理不再需要的旧排期
        const cleaned: FileOutboxOp[] = [];
        for (const cur of outbox) {
          if (cur.relPath !== e.relPath) {
            cleaned.push(cur);
          }
        }
        outbox = cleaned;
      }
    }

    // 2. 本地缺失但基线或队列里有记录：入队本地删除（若本就是离线新建，coalesce 会直接抵消）
    for (const b of baselineMap.values()) {
      if (localMap.has(b.relPath) || FileConflictStore.hasPath(conflicts, b.relPath)) {
        continue;
      }
      const op: FileOutboxOp = new FileOutboxOp();
      op.opId = makeOpId('fop');
      op.relPath = b.relPath;
      op.kind = 'delete';
      op.fileId = b.fileId;
      op.baseRev = b.rev;
      op.createdAt = nowIso();
      outbox = FileOutboxStore.coalesce(outbox, op, true);
    }
    const extraClean: FileOutboxOp[] = [];
    for (const cur of outbox) {
      if (cur.kind === 'upsert' && !localMap.has(cur.relPath) && !baselineMap.has(cur.relPath)) {
        // 离线新建后又被本地删除：直接移除队列
        continue;
      }
      extraClean.push(cur);
    }
    outbox = extraClean;
    FileOutboxStore.save(outbox);
    return [outbox.length, skippedEmpty];
  }

  private static indexRemoteByPath(list: FileMeta[]): Map<string, FileMeta> {
    const byPath: Map<string, FileMeta> = new Map<string, FileMeta>();
    for (const m of list) {
      const norm: string = normalizeRelPath(m.name);
      if (norm === '') {
        continue;
      }
      const prev: FileMeta | undefined = byPath.get(norm);
      if (prev === undefined || m.rev > prev.rev ||
        (m.rev === prev.rev && m.updatedAt > prev.updatedAt)) {
        byPath.set(norm, m);
      }
    }
    return byPath;
  }

  private static indexRemoteById(list: FileMeta[]): Map<string, FileMeta> {
    const byId: Map<string, FileMeta> = new Map<string, FileMeta>();
    for (const m of list) {
      byId.set(m.id, m);
    }
    return byId;
  }

  private static makeConflict(kind: string, relPath: string, fileId: string,
    localSha256: string, localSize: number, remote: FileMeta | undefined): FileConflictRecord {
    const rec: FileConflictRecord = new FileConflictRecord();
    rec.id = makeOpId('fconf');
    rec.relPath = relPath;
    rec.kind = kind;
    rec.fileId = fileId;
    rec.localSha256 = localSha256;
    rec.localSize = localSize;
    rec.remoteRev = remote !== undefined ? remote.rev : 0;
    rec.remoteSha256 = remote !== undefined ? remote.sha256.toLowerCase() : '';
    rec.remoteSize = remote !== undefined ? remote.size : 0;
    rec.remoteUpdatedAt = remote !== undefined ? remote.updatedAt : '';
    rec.detectedAt = nowIso();
    return rec;
  }

  static syncNow(context: common.Context | undefined): Promise<FolderSyncSummary> {
    if (FolderSyncEngine.inFlight !== null) {
      return FolderSyncEngine.inFlight;
    }
    const task: Promise<FolderSyncSummary> = FolderSyncEngine.runSync(context).finally(() => {
      FolderSyncEngine.inFlight = null;
    });
    FolderSyncEngine.inFlight = task;
    return task;
  }

  private static async runSync(context: common.Context | undefined): Promise<FolderSyncSummary> {
    const summary: FolderSyncSummary = new FolderSyncSummary();
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    if (!cfg.enabled || cfg.rootDir === '') {
      summary.enabled = false;
      summary.queued = FileOutboxStore.load().length;
      summary.conflicts = FileConflictStore.load().length;
      return summary;
    }
    summary.enabled = true;

    const scanRes: number[] = await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
    summary.skippedEmpty = scanRes[1];

    const fsBridge: SyncFolderFs = getSyncFolderFs();
    const baselineMap: Map<string, FileSyncBaseline> = FileBaselineStore.toMap(FileBaselineStore.load());
    let remoteList: FileMeta[] = [];
    try {
      remoteList = await StorageClient.list();
    } catch (err) {
      const e: Error = err as Error;
      const qLen: number = FileOutboxStore.load().length;
      summary.offline = true;
      summary.queued = qLen;
      summary.conflicts = FileConflictStore.load().length;
      summary.error = e.message;
      cfg.lastError = '离线（队列保留 ' + qLen + ' 项）：' + e.message;
      FolderSyncConfigStore.save(cfg);
      FolderSyncEngine.bumpTick();
      return summary;
    }

    let remoteById: Map<string, FileMeta> = FolderSyncEngine.indexRemoteById(remoteList);
    let remoteByPath: Map<string, FileMeta> = FolderSyncEngine.indexRemoteByPath(remoteList);

    // 1. 排空离线队列（上行推送与冲突识别）
    const outbox: FileOutboxOp[] = FileOutboxStore.load();
    const remaining: FileOutboxOp[] = [];
    let abortedOffline: boolean = false;
    let remoteMutated: boolean = false;

    for (let idx = 0; idx < outbox.length; idx++) {
      const op: FileOutboxOp = outbox[idx];
      if (abortedOffline) {
        remaining.push(op);
        continue;
      }
      const remote: FileMeta | undefined = op.fileId !== ''
        ? remoteById.get(op.fileId) : remoteByPath.get(op.relPath);
      const base: FileSyncBaseline | undefined = baselineMap.get(op.relPath);

      if (op.kind === 'upsert') {
        if (remote !== undefined && remote.sha256.toLowerCase() === op.localSha256.toLowerCase()) {
          FileBaselineStore.upsertMap(baselineMap, remote, op.relPath);
          continue;
        }
        if (base !== undefined && remote === undefined) {
          FileConflictStore.upsert(FolderSyncEngine.makeConflict(
            'remote_deleted', op.relPath, op.fileId, op.localSha256, op.size, undefined));
          summary.conflictsAdded++;
          continue;
        }
        if (base === undefined && remote !== undefined) {
          FileConflictStore.upsert(FolderSyncEngine.makeConflict(
            'dual_edit', op.relPath, remote.id, op.localSha256, op.size, remote));
          summary.conflictsAdded++;
          continue;
        }
        if (remote !== undefined && op.baseRev > 0 && remote.rev !== op.baseRev) {
          FileConflictStore.upsert(FolderSyncEngine.makeConflict(
            'dual_edit', op.relPath, remote.id, op.localSha256, op.size, remote));
          summary.conflictsAdded++;
          continue;
        }

        let stream: FileStream | null = null;
        try {
          stream = await fsBridge.openStream(cfg.rootDir, op.relPath);
          const meta: FileMeta = await StorageClientChunked.uploadStream(
            stream, CHUNK_SIZE_BYTES, op.fileId, op.baseRev);
          FileBaselineStore.upsertMap(baselineMap, meta, op.relPath);
          remoteById.set(meta.id, meta);
          remoteByPath.set(op.relPath, meta);
          remoteMutated = true;
          summary.uploaded++;
        } catch (err) {
          const e: Error = err as Error;
          if (e instanceof UploadConflictError) {
            let latest: FileMeta | undefined = remote;
            try {
              const fresh: FileMeta[] = await StorageClient.list();
              remoteById = FolderSyncEngine.indexRemoteById(fresh);
              remoteByPath = FolderSyncEngine.indexRemoteByPath(fresh);
              latest = op.fileId !== '' ? remoteById.get(op.fileId) : remoteByPath.get(op.relPath);
            } catch (ignored) {
              // 保留已有远端快照
            }
            const conflictId: string = latest !== undefined ? latest.id : op.fileId;
            FileConflictStore.upsert(FolderSyncEngine.makeConflict(
              'dual_edit', op.relPath, conflictId, op.localSha256, op.size, latest));
            summary.conflictsAdded++;
          } else if (isNetworkFailure(e)) {
            op.attempts += 1;
            op.lastError = e.message;
            remaining.push(op);
            abortedOffline = true;
            summary.offline = true;
            summary.error = e.message;
          } else {
            op.attempts += 1;
            op.lastError = e.message;
            remaining.push(op);
            summary.error = e.message;
          }
        } finally {
          if (stream !== null) {
            await stream.close();
          }
        }
      } else {
        // delete op
        if (remote === undefined) {
          baselineMap.delete(op.relPath);
          continue;
        }
        if (op.baseRev > 0 && remote.rev !== op.baseRev) {
          FileConflictStore.upsert(FolderSyncEngine.makeConflict(
            'delete_conflict', op.relPath, remote.id, '', 0, remote));
          summary.conflictsAdded++;
          continue;
        }
        try {
          await StorageClient.remove(remote.id);
          baselineMap.delete(op.relPath);
          remoteById.delete(remote.id);
          remoteByPath.delete(op.relPath);
          remoteMutated = true;
          summary.deletedRemote++;
        } catch (err) {
          const e: Error = err as Error;
          if (e instanceof StorageApiError && e.status === 404) {
            baselineMap.delete(op.relPath);
            continue;
          }
          op.attempts += 1;
          op.lastError = e.message;
          remaining.push(op);
          if (isNetworkFailure(e)) {
            abortedOffline = true;
            summary.offline = true;
          }
          summary.error = e.message;
        }
      }
    }

    FileOutboxStore.save(remaining);
    FileBaselineStore.saveMap(baselineMap);

    if (abortedOffline) {
      summary.queued = remaining.length;
      summary.conflicts = FileConflictStore.load().length;
      cfg.lastError = '同步中断（离线，待同步 ' + remaining.length + ' 项）：' + summary.error;
      FolderSyncConfigStore.save(cfg);
      FolderSyncEngine.bumpTick();
      return summary;
    }

    // 2. 下行同步：拉取仅远端变更 / 清理远端已删且本地未改的副本
    if (remoteMutated) {
      try {
        remoteList = await StorageClient.list();
        remoteById = FolderSyncEngine.indexRemoteById(remoteList);
        remoteByPath = FolderSyncEngine.indexRemoteByPath(remoteList);
      } catch (e) {
        // 使用刚才更新后的内存视图
      }
    }

    const latestLocal: LocalFileEntry[] = await fsBridge.listFiles(cfg.rootDir);
    const localMap: Map<string, LocalFileEntry> = new Map<string, LocalFileEntry>();
    for (const le of latestLocal) {
      if (le.size > 0) {
        localMap.set(le.relPath, le);
      }
    }
    const conflictsNow: FileConflictRecord[] = FileConflictStore.load();
    const outboxNow: FileOutboxOp[] = FileOutboxStore.load();
    const blockedPaths: Set<string> = new Set<string>();
    for (const c of conflictsNow) {
      blockedPaths.add(c.relPath);
    }
    for (const o of outboxNow) {
      blockedPaths.add(o.relPath);
    }

    for (const entry of remoteByPath.entries()) {
      const relPath: string = entry[0];
      const remote: FileMeta = entry[1];
      if (blockedPaths.has(relPath)) {
        continue;
      }
      const base: FileSyncBaseline | undefined = baselineMap.get(relPath);
      const local: LocalFileEntry | undefined = localMap.get(relPath);

      const needDownload: boolean =
        (local === undefined && base === undefined) ||
        (local !== undefined && base !== undefined &&
          local.sha256.toLowerCase() === base.sha256.toLowerCase() &&
          (remote.rev !== base.rev || remote.sha256.toLowerCase() !== base.sha256.toLowerCase()));

      if (local !== undefined && base === undefined) {
        if (local.sha256.toLowerCase() === remote.sha256.toLowerCase()) {
          FileBaselineStore.upsertMap(baselineMap, remote, relPath);
        } else {
          FileConflictStore.upsert(FolderSyncEngine.makeConflict(
            'dual_edit', relPath, remote.id, local.sha256, local.size, remote));
          summary.conflictsAdded++;
        }
        continue;
      }

      if (needDownload) {
        try {
          const dl: DownloadResult = await StorageClient.download(remote.id);
          await fsBridge.writeBytesAtomic(cfg.rootDir, relPath, dl.bytes);
          FileBaselineStore.upsertMap(baselineMap, remote, relPath);
          summary.downloaded++;
        } catch (err) {
          const e: Error = err as Error;
          if (isNetworkFailure(e)) {
            summary.offline = true;
          }
          summary.error = e.message;
        }
      }
    }

    // 远端已删 & 本地未改 → 安全清理本地副本与基线
    const baseSnapshot: FileSyncBaseline[] = [];
    for (const b of baselineMap.values()) {
      baseSnapshot.push(b);
    }
    for (const b of baseSnapshot) {
      if (blockedPaths.has(b.relPath)) {
        continue;
      }
      const stillRemote: FileMeta | undefined = b.fileId !== ''
        ? remoteById.get(b.fileId) : remoteByPath.get(b.relPath);
      if (stillRemote !== undefined) {
        continue;
      }
      const local: LocalFileEntry | undefined = localMap.get(b.relPath);
      if (local === undefined) {
        baselineMap.delete(b.relPath);
      } else if (local.sha256.toLowerCase() === b.sha256.toLowerCase()) {
        await fsBridge.deleteFile(cfg.rootDir, b.relPath);
        baselineMap.delete(b.relPath);
        summary.deletedLocal++;
      }
    }

    FileBaselineStore.saveMap(baselineMap);
    summary.queued = FileOutboxStore.load().length;
    summary.conflicts = FileConflictStore.load().length;
    cfg.lastSyncAt = nowIso();
    cfg.lastError = summary.error;
    FolderSyncConfigStore.save(cfg);
    FolderSyncEngine.bumpTick();
    return summary;
  }

  /**
   * 显式解决一条冲突：
   * - keep_local：保留本地强推新版（dual_edit/remote_deleted）或确认删除远端（delete_conflict）
   * - take_remote：采用远端覆盖本地（dual_edit/delete_conflict）或放弃本地并删除（remote_deleted）
   * - save_copy：先另存本地冲突副本，再拉取远端版本覆盖原路径（dual_edit）
   */
  static async resolveConflict(context: common.Context | undefined, conflictId: string,
    action: string): Promise<FolderSyncSummary> {
    const conflicts: FileConflictRecord[] = FileConflictStore.load();
    let target: FileConflictRecord | null = null;
    for (const c of conflicts) {
      if (c.id === conflictId) {
        target = c;
        break;
      }
    }
    if (target === null) {
      throw new Error('冲突记录不存在或已处理');
    }
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    if (cfg.rootDir === '') {
      throw new Error('同步目录未配置');
    }
    const fsBridge: SyncFolderFs = getSyncFolderFs();
    const baselineMap: Map<string, FileSyncBaseline> = FileBaselineStore.toMap(FileBaselineStore.load());
    const summary: FolderSyncSummary = new FolderSyncSummary();
    summary.enabled = cfg.enabled;

    if (target.kind === 'delete_conflict') {
      if (action === 'keep_local') {
        const remoteList: FileMeta[] = await StorageClient.list();
        const byPath: Map<string, FileMeta> = FolderSyncEngine.indexRemoteByPath(remoteList);
        const byId: Map<string, FileMeta> = FolderSyncEngine.indexRemoteById(remoteList);
        const latest: FileMeta | undefined = target.fileId !== ''
          ? byId.get(target.fileId) : byPath.get(target.relPath);
        if (latest !== undefined) {
          await StorageClient.remove(latest.id);
          summary.deletedRemote++;
        }
        baselineMap.delete(target.relPath);
      } else {
        const dl: DownloadResult = await StorageClient.download(target.fileId);
        await fsBridge.writeBytesAtomic(cfg.rootDir, target.relPath, dl.bytes);
        const meta: FileMeta = await FolderSyncEngine.findRemoteMeta(target.fileId, target.relPath, dl);
        FileBaselineStore.upsertMap(baselineMap, meta, target.relPath);
        summary.downloaded++;
      }
      FileBaselineStore.saveMap(baselineMap);
      FileConflictStore.removeById(target.id);
      FolderSyncEngine.bumpTick();
      return summary;
    }

    if (action === 'save_copy' && target.kind === 'dual_edit') {
      const copyBytes: Uint8Array = await fsBridge.readBytes(cfg.rootDir, target.relPath);
      const copyPath: string = conflictCopyRelPath(target.relPath, conflictTagFromIso(nowIso()));
      await fsBridge.writeBytesAtomic(cfg.rootDir, copyPath, copyBytes);
      // 保留本地副本后按 take_remote 拉回远端原文件
      const dl: DownloadResult = await StorageClient.download(target.fileId);
      await fsBridge.writeBytesAtomic(cfg.rootDir, target.relPath, dl.bytes);
      const meta: FileMeta = await FolderSyncEngine.findRemoteMeta(target.fileId, target.relPath, dl);
      FileBaselineStore.upsertMap(baselineMap, meta, target.relPath);
      summary.downloaded++;
      FileBaselineStore.saveMap(baselineMap);
      FileConflictStore.removeById(target.id);
      FolderSyncEngine.bumpTick();
      return summary;
    }

    if (action === 'keep_local') {
      const remoteList: FileMeta[] = await StorageClient.list();
      const byPath: Map<string, FileMeta> = FolderSyncEngine.indexRemoteByPath(remoteList);
      const byId: Map<string, FileMeta> = FolderSyncEngine.indexRemoteById(remoteList);
      const latest: FileMeta | undefined = target.fileId !== ''
        ? byId.get(target.fileId) : byPath.get(target.relPath);
      const stream: FileStream = await fsBridge.openStream(cfg.rootDir, target.relPath);
      try {
        const pushId: string = latest !== undefined ? latest.id : '';
        const pushRev: number = latest !== undefined ? latest.rev : -1;
        const meta: FileMeta = await StorageClientChunked.uploadStream(
          stream, CHUNK_SIZE_BYTES, pushId, pushRev);
        FileBaselineStore.upsertMap(baselineMap, meta, target.relPath);
        summary.uploaded++;
      } finally {
        await stream.close();
      }
    } else {
      // take_remote
      if (target.kind === 'remote_deleted') {
        await fsBridge.deleteFile(cfg.rootDir, target.relPath);
        baselineMap.delete(target.relPath);
        summary.deletedLocal++;
      } else {
        const dl: DownloadResult = await StorageClient.download(target.fileId);
        await fsBridge.writeBytesAtomic(cfg.rootDir, target.relPath, dl.bytes);
        const meta: FileMeta = await FolderSyncEngine.findRemoteMeta(target.fileId, target.relPath, dl);
        FileBaselineStore.upsertMap(baselineMap, meta, target.relPath);
        summary.downloaded++;
      }
    }

    FileBaselineStore.saveMap(baselineMap);
    FileConflictStore.removeById(target.id);
    FolderSyncEngine.bumpTick();
    return summary;
  }

  private static async findRemoteMeta(fileId: string, relPath: string, dl: DownloadResult): Promise<FileMeta> {
    try {
      const list: FileMeta[] = await StorageClient.list();
      for (const m of list) {
        if (m.id === fileId) {
          return m;
        }
      }
    } catch (e) {
      // 下方使用回执信息构造基线
    }
    const fallback: FileMeta = {
      id: fileId,
      name: relPath,
      size: dl.bytes.length,
      mimeType: 'application/octet-stream',
      sha256: dl.sha256,
      rev: dl.rev,
      createdAt: nowIso(),
      updatedAt: nowIso()
    };
    return fallback;
  }

  /**
   * 从系统文件选择器选取的流式句柄导入到同步目录（支持放入当前子目录）并触发入队。
   */
  static async importStreamToSyncFolder(context: common.Context | undefined, stream: FileStream,
    targetDir: string = ''): Promise<string> {
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    if (cfg.rootDir === '') {
      throw new Error('同步目录未配置');
    }
    const baseName: string = normalizeRelPath(stream.name);
    if (baseName === '') {
      throw new Error('文件名非法，无法导入同步目录');
    }
    const cleanDir: string = normalizeRelPath(targetDir);
    const relTarget: string = cleanDir !== '' ? cleanDir + '/' + baseName : baseName;
    await getSyncFolderFs().writeFromStreamAtomic(cfg.rootDir, relTarget, stream);
    await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
    FolderSyncEngine.bumpTick();
    return relTarget;
  }

  /**
   * 供文件管理器界面合并本地文件与目录列表（读取失败时降级为空快照，不崩溃）。
   */
  static async readLocalSnapshot(context: common.Context | undefined): Promise<LocalWorkspaceSnapshot> {
    const out: LocalWorkspaceSnapshot = new LocalWorkspaceSnapshot();
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    if (cfg.rootDir === '') {
      return out;
    }
    try {
      const fsBridge: SyncFolderFs = getSyncFolderFs();
      out.files = await fsBridge.listFiles(cfg.rootDir);
      out.dirs = await fsBridge.listDirs(cfg.rootDir);
    } catch (e) {
      // 未配置可访问外部目录或授权过期时保留空本地快照
    }
    return out;
  }

  static async createFolder(context: common.Context | undefined, relDir: string): Promise<string> {
    const norm: string = normalizeRelPath(relDir);
    if (norm === '') {
      throw new Error('文件夹名称非法');
    }
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    if (cfg.rootDir === '') {
      throw new Error('同步目录未配置');
    }
    await getSyncFolderFs().createDir(cfg.rootDir, norm);
    FolderSyncEngine.bumpTick();
    return norm;
  }

  /**
   * 复制文件并粘贴到目标文件夹（自动去重命名避免覆盖；支持本地文件与仅云端文件）。
   */
  static async copyAndPasteFile(
    context: common.Context | undefined,
    srcRelPath: string,
    srcFileId: string,
    destDir: string,
    sourceName: string,
    isRemoteOnly: boolean,
    knownPaths: Set<string>
  ): Promise<string> {
    const cleanDestDir: string = normalizeRelPath(destDir);
    const cleanName: string = normalizeRelPath(sourceName);
    if (cleanName === '') {
      throw new Error('源文件名为空');
    }
    const rawDest: string = cleanDestDir !== '' ? cleanDestDir + '/' + cleanName : cleanName;
    const finalDest: string = uniqueCopyRelPath(rawDest, knownPaths);
    if (finalDest === '') {
      throw new Error('目标路径非法');
    }

    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    const fsBridge: SyncFolderFs = getSyncFolderFs();
    if (cfg.rootDir !== '') {
      if (!isRemoteOnly) {
        await fsBridge.copyFile(cfg.rootDir, srcRelPath, finalDest);
      } else {
        if (srcFileId === '') {
          throw new Error('缺少源文件标识，无法下载复制');
        }
        const dl: DownloadResult = await StorageClient.download(srcFileId);
        await fsBridge.writeBytesAtomic(cfg.rootDir, finalDest, dl.bytes);
      }
      await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
      FolderSyncEngine.bumpTick();
      if (cfg.enabled) {
        await FolderSyncEngine.syncNow(context);
      }
      return finalDest;
    }

    // 未配置本地目录时的纯云端复制兜底
    if (srcFileId === '') {
      throw new Error('请先开启本地同步目录或选择云端文件');
    }
    const dl: DownloadResult = await StorageClient.download(srcFileId);
    const memStream: MemoryBytesStream = new MemoryBytesStream(finalDest, dl.bytes);
    await StorageClientChunked.uploadStream(memStream, CHUNK_SIZE_BYTES);
    FolderSyncEngine.bumpTick();
    return finalDest;
  }

  /**
   * 从工作区删除文件：若启用同步目录则同时删本地文件并入队/清理远端；仅云端时直接删远端。
   */
  static async deleteWorkspaceFile(context: common.Context | undefined, relPath: string,
    fileId: string): Promise<void> {
    const norm: string = normalizeRelPath(relPath);
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    let localDeleted: boolean = false;
    if (cfg.rootDir !== '' && norm !== '') {
      try {
        await getSyncFolderFs().deleteFile(cfg.rootDir, norm);
        localDeleted = true;
      } catch (e) {
        // 本地不存在或目录不可写时忽略
      }
    }
    if (fileId !== '') {
      try {
        await StorageClient.remove(fileId);
        const baselineMap: Map<string, FileSyncBaseline> = FileBaselineStore.toMap(FileBaselineStore.load());
        if (norm !== '') {
          baselineMap.delete(norm);
          FileBaselineStore.saveMap(baselineMap);
        }
      } catch (e) {
        const err: Error = e as Error;
        if (localDeleted && cfg.enabled && isNetworkFailure(err)) {
          await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
          FolderSyncEngine.bumpTick();
          return;
        }
        throw err;
      }
    } else if (cfg.rootDir !== '') {
      await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
    }
    FolderSyncEngine.bumpTick();
  }

  static isWithinFolder(relPath: string, folderRel: string): boolean {
    const normFile: string = normalizeRelPath(relPath);
    const normFolder: string = normalizeRelPath(folderRel);
    return normFile !== '' && normFolder !== '' &&
      (normFile === normFolder || normFile.indexOf(normFolder + '/') === 0);
  }

  /**
   * 递归删除工作区文件夹：清理本地目录、子项冲突与云端已同步/待同步文件。
   */
  static async deleteWorkspaceFolder(context: common.Context | undefined, relDir: string,
    remoteFiles?: FileMeta[]): Promise<void> {
    const norm: string = normalizeRelPath(relDir);
    if (norm === '') {
      throw new Error('文件夹名称非法');
    }
    const cfg: FolderSyncConfig = FolderSyncEngine.ensureConfig(context);
    let localDeleted: boolean = false;
    if (cfg.rootDir !== '') {
      await getSyncFolderFs().deleteDir(cfg.rootDir, norm);
      localDeleted = true;
    }

    const baselineMap: Map<string, FileSyncBaseline> = FileBaselineStore.toMap(FileBaselineStore.load());
    const outboxList: FileOutboxOp[] = FileOutboxStore.load();
    const targetIds: Map<string, string> = new Map<string, string>();

    for (const entry of baselineMap.entries()) {
      const path: string = entry[0];
      const base: FileSyncBaseline = entry[1];
      if (FolderSyncEngine.isWithinFolder(path, norm) && base.fileId !== '') {
        targetIds.set(base.fileId, path);
      }
    }
    for (const op of outboxList) {
      if (FolderSyncEngine.isWithinFolder(op.relPath, norm) && op.fileId !== '' && !targetIds.has(op.fileId)) {
        targetIds.set(op.fileId, op.relPath);
      }
    }

    let remoteSource: FileMeta[] = [];
    if (remoteFiles !== undefined) {
      remoteSource = remoteFiles;
    } else {
      try {
        remoteSource = await StorageClient.list();
      } catch (e) {
        const err: Error = e as Error;
        if (!isNetworkFailure(err)) {
          throw err;
        }
        // 离线删除空目录或仅已知基线目录时不因拉取远端列表失败而阻断
        remoteSource = [];
      }
    }
    for (const m of remoteSource) {
      const mPath: string = normalizeRelPath(m.name);
      if (FolderSyncEngine.isWithinFolder(mPath, norm) && m.id !== '') {
        targetIds.set(m.id, mPath);
      }
    }

    const remainingConflicts: FileConflictRecord[] = [];
    for (const c of FileConflictStore.load()) {
      if (!FolderSyncEngine.isWithinFolder(c.relPath, norm)) {
        remainingConflicts.push(c);
      }
    }
    FileConflictStore.save(remainingConflicts);

    for (const entry of targetIds.entries()) {
      const fid: string = entry[0];
      const fpath: string = entry[1];
      try {
        await StorageClient.remove(fid);
        baselineMap.delete(fpath);
      } catch (e) {
        if (e instanceof StorageApiError && e.status === 404) {
          baselineMap.delete(fpath);
          continue;
        }
        FileBaselineStore.saveMap(baselineMap);
        const err: Error = e as Error;
        if (localDeleted && cfg.enabled && isNetworkFailure(err)) {
          await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
          FolderSyncEngine.bumpTick();
          return;
        }
        throw err;
      }
    }

    const toRemovePaths: string[] = [];
    for (const path of baselineMap.keys()) {
      if (FolderSyncEngine.isWithinFolder(path, norm)) {
        toRemovePaths.push(path);
      }
    }
    for (const p of toRemovePaths) {
      baselineMap.delete(p);
    }
    FileBaselineStore.saveMap(baselineMap);

    const remainingOutbox: FileOutboxOp[] = [];
    for (const op of FileOutboxStore.load()) {
      if (!FolderSyncEngine.isWithinFolder(op.relPath, norm)) {
        remainingOutbox.push(op);
      }
    }
    FileOutboxStore.save(remainingOutbox);

    if (cfg.rootDir !== '') {
      await FolderSyncEngine.scanAndEnqueue(cfg.rootDir);
    }
    FolderSyncEngine.bumpTick();
  }

  static triggerBackground(context: common.Context | undefined): void {
    const cfg: FolderSyncConfig = FolderSyncConfigStore.load();
    if (!cfg.enabled || cfg.rootDir === '') {
      return;
    }
    FolderSyncEngine.syncNow(context).catch(() => {
      // 后台/启动同步离线或失败不崩溃，待同步项留在 gnx_file_outbox 等待重试
    });
  }
}
