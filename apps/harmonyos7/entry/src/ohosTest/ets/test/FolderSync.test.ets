/**
 * Phase 4 Slice 3：指定同步文件夹、离线队列与四向冲突状态机单测（Mock SyncFolderFs + Mock StorageTransport）。
 */
import { describe, it, expect } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FilePickerBridge, FilePickerHook, FileStream } from '../../../main/ets/net/FilePickerBridge';
import { FileMeta, StorageClient, StorageResponse, StorageTransport,
  StorageTransportHook } from '../../../main/ets/net/StorageClient';
import { Sha256Hook, sha256Hex } from '../../../main/ets/util/Sha256';
import { ReliableStore } from '../../../main/ets/model/ReliableStore';
import { conflictCopyRelPath, folderDisplayNameFromUri, LocalFileEntry, normalizeRelPath,
  resolveSyncFileTarget, resolveSyncRootPath, SyncFolderFs, SyncFolderFsHook,
  uniqueCopyRelPath } from '../../../main/ets/model/SyncFolderFs';
import { FileOpener, FileOpenerHook, FileOpenResult, mimeTypeForFileName } from '../../../main/ets/model/FileOpener';
import { FILE_CONFLICTS_KEY, FILE_OUTBOX_KEY, FILE_SYNC_STATE_KEY, FileBaselineStore, FileConflictRecord,
  FileConflictStore, FileOutboxOp, FileOutboxStore, FolderSyncConfig, FolderSyncConfigStore, FolderSyncEngine,
  FolderSyncSummary, LocalWorkspaceSnapshot, SYNC_FOLDER_CONFIG_KEY } from '../../../main/ets/model/FolderSync';
import { BreadcrumbSegment, breadcrumbsOf, buildWorkspaceItems, detectFileKind, FILE_CLIPBOARD_KEY,
  FileClipboardItem, FileClipboardStore, formatFileSize, shortSha256,
  WorkspaceItem } from '../../../main/ets/model/FileWorkspace';

function textBytes(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

function bytesText(bytes: Uint8Array): string {
  const decoder = util.TextDecoder.create('utf-8');
  return decoder.decodeToString(bytes);
}

function fakeSha(bytes: Uint8Array): Promise<string> {
  let sum: number = 13;
  for (let i = 0; i < bytes.length; i++) {
    sum = (sum * 31 + bytes[i]) % 1000000007;
  }
  return Promise.resolve('sha-' + bytes.length + '-' + sum.toString(16));
}

class MemoryStream extends FileStream {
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

class MockSyncFolderFs implements SyncFolderFs {
  files: Map<string, Uint8Array> = new Map<string, Uint8Array>();
  dirs: Set<string> = new Set<string>();

  private recordParentDirs(normPath: string): void {
    const slash: number = normPath.lastIndexOf('/');
    if (slash <= 0) {
      return;
    }
    const parts: string[] = normPath.substring(0, slash).split('/');
    let cur: string = '';
    for (const p of parts) {
      if (p !== '') {
        cur = cur === '' ? p : cur + '/' + p;
        this.dirs.add(cur);
      }
    }
  }

  async ensureDir(_rootDir: string): Promise<void> {
    return;
  }

  async listDirs(_rootDir: string): Promise<string[]> {
    const out: string[] = [];
    this.dirs.forEach((d: string) => {
      out.push(d);
    });
    out.sort();
    return out;
  }

  async createDir(_rootDir: string, relDir: string): Promise<void> {
    const norm: string = normalizeRelPath(relDir);
    if (norm !== '') {
      this.recordParentDirs(norm + '/_');
      this.dirs.add(norm);
    }
  }

  async listFiles(_rootDir: string): Promise<LocalFileEntry[]> {
    const out: LocalFileEntry[] = [];
    for (const entry of this.files.entries()) {
      const rel: string = entry[0];
      const bytes: Uint8Array = entry[1];
      const sha: string = bytes.length > 0 ? await sha256Hex(bytes) : '';
      out.push(new LocalFileEntry(rel, bytes.length, sha));
    }
    out.sort((a: LocalFileEntry, b: LocalFileEntry) => a.relPath < b.relPath ? -1 : 1);
    return out;
  }

  async openStream(_rootDir: string, relPath: string): Promise<FileStream> {
    const norm: string = normalizeRelPath(relPath);
    const bytes: Uint8Array | undefined = this.files.get(norm);
    if (bytes === undefined) {
      throw new Error('文件不存在：' + norm);
    }
    return new MemoryStream(norm, bytes);
  }

  async readBytes(_rootDir: string, relPath: string): Promise<Uint8Array> {
    const norm: string = normalizeRelPath(relPath);
    const bytes: Uint8Array | undefined = this.files.get(norm);
    if (bytes === undefined) {
      throw new Error('文件不存在：' + norm);
    }
    return bytes.slice(0);
  }

  async writeBytesAtomic(_rootDir: string, relPath: string, bytes: Uint8Array): Promise<void> {
    const norm: string = normalizeRelPath(relPath);
    if (norm === '') {
      throw new Error('路径非法');
    }
    this.recordParentDirs(norm);
    this.files.set(norm, bytes.slice(0));
  }

  async writeFromStreamAtomic(_rootDir: string, relPath: string, stream: FileStream): Promise<number> {
    const norm: string = normalizeRelPath(relPath);
    this.recordParentDirs(norm);
    const all: Uint8Array = await stream.read(0, stream.size);
    this.files.set(norm, all.slice(0));
    return all.length;
  }

  async copyFile(_rootDir: string, srcRelPath: string, destRelPath: string): Promise<void> {
    const srcNorm: string = normalizeRelPath(srcRelPath);
    const destNorm: string = normalizeRelPath(destRelPath);
    const bytes: Uint8Array | undefined = this.files.get(srcNorm);
    if (bytes === undefined) {
      throw new Error('文件不存在：' + srcNorm);
    }
    this.recordParentDirs(destNorm);
    this.files.set(destNorm, bytes.slice(0));
  }

  async deleteFile(_rootDir: string, relPath: string): Promise<void> {
    this.files.delete(normalizeRelPath(relPath));
  }

  async deleteDir(_rootDir: string, relDir: string): Promise<void> {
    const norm: string = normalizeRelPath(relDir);
    if (norm === '') {
      throw new Error('文件夹名称非法');
    }
    const prefix: string = norm + '/';
    const fileKeys: string[] = [];
    for (const k of this.files.keys()) {
      if (k === norm || k.indexOf(prefix) === 0) {
        fileKeys.push(k);
      }
    }
    for (const k of fileKeys) {
      this.files.delete(k);
    }
    const dirKeys: string[] = [];
    this.dirs.forEach((d: string) => {
      if (d === norm || d.indexOf(prefix) === 0) {
        dirKeys.push(d);
      }
    });
    for (const d of dirKeys) {
      this.dirs.delete(d);
    }
  }
}

class RemoteFileItem {
  id: string = '';
  name: string = '';
  rev: number = 1;
  bytes: Uint8Array = new Uint8Array(0);
  updatedAt: string = '2026-12-14T10:00:00.000Z';
}

class UploadDraft {
  name: string = '';
  fileId: string = '';
  baseRev: number = -1;
  chunks: Map<number, Uint8Array> = new Map<number, Uint8Array>();
}

class MockStorageServer implements StorageTransport {
  offline: boolean = false;
  files: Map<string, RemoteFileItem> = new Map<string, RemoteFileItem>();
  uploads: Map<string, UploadDraft> = new Map<string, UploadDraft>();
  seq: number = 0;

  async seed(id: string, name: string, text: string, rev: number = 1): Promise<RemoteFileItem> {
    const item: RemoteFileItem = new RemoteFileItem();
    item.id = id;
    item.name = name;
    item.rev = rev;
    item.bytes = textBytes(text);
    this.files.set(id, item);
    return item;
  }

  async send(method: string, path: string, _headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    if (this.offline) {
      throw new Error('网络不可达');
    }
    const mk = (status: number, text: string, bytes: Uint8Array = new Uint8Array(0),
      hs: Record<string, string> = {}): StorageResponse => {
      const r: StorageResponse = { status: status, bodyText: text, bodyBytes: bytes, headers: hs };
      return r;
    };
    const decoder = util.TextDecoder.create('utf-8');

    if (method === 'GET' && path === '/files') {
      const arr: string[] = [];
      for (const f of this.files.values()) {
        const sha: string = await sha256Hex(f.bytes);
        arr.push('{"id":' + JSON.stringify(f.id) + ',"name":' + JSON.stringify(f.name) +
          ',"size":' + f.bytes.length + ',"mimeType":"application/octet-stream","sha256":' +
          JSON.stringify(sha) + ',"rev":' + f.rev + ',"createdAt":' + JSON.stringify(f.updatedAt) +
          ',"updatedAt":' + JSON.stringify(f.updatedAt) + '}');
      }
      return mk(200, '{"files":[' + arr.join(',') + ']}');
    }

    if (method === 'POST' && path === '/files/uploads') {
      this.seq++;
      const upId: string = 'up-' + this.seq;
      const parsed: Record<string, Object> = JSON.parse(decoder.decodeToString(body!)) as Record<string, Object>;
      const draft: UploadDraft = new UploadDraft();
      draft.name = typeof parsed['name'] === 'string' ? String(parsed['name']) : '';
      draft.fileId = typeof parsed['fileId'] === 'string' ? String(parsed['fileId']) : '';
      draft.baseRev = typeof parsed['baseRev'] === 'number' ? Number(parsed['baseRev']) : -1;
      const totalSize: number = typeof parsed['totalSize'] === 'number' ? Number(parsed['totalSize']) : 0;
      const chunkSize: number = typeof parsed['chunkSize'] === 'number' ? Number(parsed['chunkSize']) : 512 * 1024;
      const totalChunks: number = Math.max(1, Math.ceil(totalSize / chunkSize));
      this.uploads.set(upId, draft);
      return mk(201, '{"uploadId":"' + upId + '","chunkSize":' + chunkSize + ',"totalChunks":' +
        totalChunks + ',"uploadedIndices":[]}');
    }

    if (method === 'PUT' && path.indexOf('/chunks/') >= 0) {
      const rest: string = path.substring('/files/uploads/'.length);
      const upId: string = rest.substring(0, rest.indexOf('/chunks/'));
      const idx: number = Number(rest.substring(rest.lastIndexOf('/') + 1));
      const draft: UploadDraft | undefined = this.uploads.get(upId);
      if (draft === undefined) {
        return mk(404, '{"error":{"code":"NOT_FOUND","message":"upload gone"}}');
      }
      if (body !== undefined) {
        draft.chunks.set(idx, body.slice(0));
      }
      return mk(200, '{"uploadedIndices":[]}');
    }

    if (method === 'POST' && path.indexOf('/complete') >= 0) {
      const rest: string = path.substring('/files/uploads/'.length);
      const upId: string = rest.substring(0, rest.indexOf('/complete'));
      const draft: UploadDraft | undefined = this.uploads.get(upId);
      if (draft === undefined) {
        return mk(404, '{"error":{"code":"NOT_FOUND","message":"upload gone"}}');
      }
      let total: number = 0;
      for (const c of draft.chunks.values()) {
        total += c.length;
      }
      const all: Uint8Array = new Uint8Array(total);
      let off: number = 0;
      const keys: number[] = [];
      for (const k of draft.chunks.keys()) {
        keys.push(k);
      }
      keys.sort((a: number, b: number) => a - b);
      for (const k of keys) {
        const b: Uint8Array = draft.chunks.get(k)!;
        all.set(b, off);
        off += b.length;
      }
      let item: RemoteFileItem | undefined = draft.fileId !== '' ? this.files.get(draft.fileId) : undefined;
      if (draft.fileId !== '') {
        if (item === undefined) {
          return mk(404, '{"error":{"code":"NOT_FOUND","message":"file gone"}}');
        }
        if (draft.baseRev !== item.rev) {
          return mk(409, '{"error":{"code":"REV_CONFLICT","message":"conflict"}}');
        }
        item.rev += 1;
        item.bytes = all;
      } else {
        this.seq++;
        item = new RemoteFileItem();
        item.id = 'rf-' + this.seq;
        item.name = draft.name;
        item.rev = 1;
        item.bytes = all;
        this.files.set(item.id, item);
      }
      this.uploads.delete(upId);
      const sha: string = await sha256Hex(item.bytes);
      return mk(201, '{"id":' + JSON.stringify(item.id) + ',"name":' + JSON.stringify(item.name) +
        ',"size":' + item.bytes.length + ',"mimeType":"application/octet-stream","sha256":' +
        JSON.stringify(sha) + ',"rev":' + item.rev + ',"createdAt":' + JSON.stringify(item.updatedAt) +
        ',"updatedAt":' + JSON.stringify(item.updatedAt) + '}');
    }

    if (method === 'GET' && path.indexOf('/content') >= 0) {
      const rest: string = path.substring('/files/'.length);
      const id: string = decodeURIComponent(rest.substring(0, rest.indexOf('/content')));
      const item: RemoteFileItem | undefined = this.files.get(id);
      if (item === undefined) {
        return mk(404, '{"error":{"code":"NOT_FOUND","message":"not found"}}');
      }
      const sha: string = await sha256Hex(item.bytes);
      const hs: Record<string, string> = {};
      hs['x-file-sha256'] = sha;
      hs['x-file-rev'] = String(item.rev);
      return mk(200, '', item.bytes.slice(0), hs);
    }

    if (method === 'DELETE' && path.indexOf('/files/') === 0) {
      const id: string = decodeURIComponent(path.substring('/files/'.length));
      if (this.files.delete(id)) {
        return mk(200, '{"ok":true}');
      }
      return mk(404, '{"error":{"code":"NOT_FOUND","message":"not found"}}');
    }

    return mk(404, '{"error":{"code":"NOT_FOUND","message":"unknown"}}');
  }
}

function resetFolderSyncState(rootDir: string = '/mock/gnx-sync'): void {
  const cfg: FolderSyncConfig = new FolderSyncConfig();
  cfg.enabled = true;
  cfg.rootDir = rootDir;
  FolderSyncConfigStore.save(cfg);
  FileBaselineStore.save([]);
  FileOutboxStore.save([]);
  FileConflictStore.save([]);
}

export default function folderSyncTest(): void {
  describe('GnxFolderSyncTest', () => {
    it('normalizesRelativePathsAndFormatsConflictCopies', 0, () => {
      expect(normalizeRelPath('docs\\plan.md')).assertEqual('docs/plan.md');
      expect(normalizeRelPath('/notes//todo.txt/')).assertEqual('notes/todo.txt');
      expect(normalizeRelPath('../etc/passwd')).assertEqual('');
      expect(normalizeRelPath('docs/../secret.txt')).assertEqual('');
      expect(normalizeRelPath('a/./b')).assertEqual('');
      expect(normalizeRelPath('')).assertEqual('');
      expect(conflictCopyRelPath('docs/note.md', '20261214-2030'))
        .assertEqual('docs/note (conflict 20261214-2030).md');
      expect(conflictCopyRelPath('README', '20261214-2030'))
        .assertEqual('README (conflict 20261214-2030)');
      expect(resolveSyncRootPath('file://docs/storage/Users/currentUser/Documents/Downloads/'))
        .assertEqual('/storage/Users/currentUser/Documents/Downloads');
      expect(resolveSyncRootPath('file://docs/storage/Users/currentUser/Documents/%E4%B8%8B%E8%BD%BD'))
        .assertEqual('/storage/Users/currentUser/Documents/下载');
      expect(resolveSyncRootPath('file:///data/storage/el2/base/files/gnx-sync'))
        .assertEqual('/data/storage/el2/base/files/gnx-sync');
      expect(folderDisplayNameFromUri('file://docs/storage/Users/currentUser/Documents/Downloads'))
        .assertEqual('Downloads');
    });

    it('reliableStorePersistsAllSlice3KeysAcrossReload', 0, () => {
      const ctx: common.Context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const storePath: string = ctx.filesDir + '/gnx_folder_sync_test.json';
      try {
        fileIo.unlinkSync(storePath);
      } catch (e) {
        // 文件未创建
      }
      ReliableStore.initForTest(storePath);
      const cfg: FolderSyncConfig = new FolderSyncConfig();
      cfg.enabled = true;
      cfg.rootDir = '/data/mock/gnx-sync';
      FolderSyncConfigStore.save(cfg);
      const outboxOp: FileOutboxOp = new FileOutboxOp();
      outboxOp.opId = 'fop-1';
      outboxOp.relPath = 'notes/a.md';
      outboxOp.kind = 'upsert';
      outboxOp.localSha256 = 'sha-1';
      FileOutboxStore.save([outboxOp]);
      FileBaselineStore.save([]);
      const conf: FileConflictRecord = new FileConflictRecord();
      conf.id = 'fconf-1';
      conf.relPath = 'notes/c.md';
      conf.kind = 'dual_edit';
      FileConflictStore.save([conf]);

      // 清空内存 AppStorage 后按持久化文件重新初始化，验证四个 key 均已注册在 STRING_KEYS
      AppStorage.setOrCreate<string>(SYNC_FOLDER_CONFIG_KEY, '');
      AppStorage.setOrCreate<string>(FILE_SYNC_STATE_KEY, '');
      AppStorage.setOrCreate<string>(FILE_OUTBOX_KEY, '');
      AppStorage.setOrCreate<string>(FILE_CONFLICTS_KEY, '');
      ReliableStore.initForTest(storePath);
      expect(FolderSyncConfigStore.load().rootDir).assertEqual('/data/mock/gnx-sync');
      expect(FileOutboxStore.load().length).assertEqual(1);
      expect(FileOutboxStore.load()[0].relPath).assertEqual('notes/a.md');
      expect(FileConflictStore.load().length).assertEqual(1);
      expect(FileConflictStore.load()[0].relPath).assertEqual('notes/c.md');
      ReliableStore.initForTest('');
      try {
        fileIo.unlinkSync(storePath);
      } catch (e) {
        // 清理忽略
      }
    });

    it('offlineQueueCoalescesEditsAndDrainsOnReconnect', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      // 1) 离线编辑：连续写入 a.txt 两次，仅应合并为 1 条 upsert；temp.txt 先建后删应抵消
      srv.offline = true;
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'docs/a.txt', textBytes('v1'));
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'temp.txt', textBytes('tmp'));
      await FolderSyncEngine.scanAndEnqueue('/mock/gnx-sync');
      expect(FileOutboxStore.load().length).assertEqual(2);

      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'docs/a.txt', textBytes('v2-updated'));
      await fsMock.deleteFile('/mock/gnx-sync', 'temp.txt');
      const offlineRes: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(offlineRes.offline).assertTrue();
      expect(offlineRes.queued).assertEqual(1);
      expect(FileOutboxStore.load()[0].relPath).assertEqual('docs/a.txt');

      // 2) 恢复在线后排空队列并建基线
      srv.offline = false;
      const onlineRes: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(onlineRes.offline).assertFalse();
      expect(onlineRes.uploaded).assertEqual(1);
      expect(onlineRes.queued).assertEqual(0);
      expect(FileBaselineStore.load().length).assertEqual(1);
      expect(srv.files.size).assertEqual(1);

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('fourWayDiffHandlesRemoteCreateRemoteUpdateAndCleanRemoteDelete', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      const seeded = await srv.seed('rf-10', 'notes/remote.md', 'hello remote', 1);
      const r1: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(r1.downloaded).assertEqual(1);
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'notes/remote.md'))).assertEqual('hello remote');

      // 仅远端升级为 rev=2
      seeded.rev = 2;
      seeded.bytes = textBytes('updated from mac');
      const r2: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(r2.downloaded).assertEqual(1);
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'notes/remote.md'))).assertEqual('updated from mac');

      // 仅远端删除且本地未改动 → 安全清理本地
      srv.files.delete('rf-10');
      const r3: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(r3.deletedLocal).assertEqual(1);
      expect(fsMock.files.has('notes/remote.md')).assertFalse();
      expect(FileBaselineStore.load().length).assertEqual(0);

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('dualEditConflictSupportsKeepLocalTakeRemoteAndSaveCopy', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      // 基线同步 rev=1
      const item = await srv.seed('rf-20', 'docs/plan.md', 'base-content', 1);
      await FolderSyncEngine.syncNow(undefined);

      // 双端各自修改同一文件
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'docs/plan.md', textBytes('fold-s-edit'));
      item.rev = 2;
      item.bytes = textBytes('mac-edit');

      const syncRes: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(syncRes.conflictsAdded).assertEqual(1);
      expect(FileConflictStore.load().length).assertEqual(1);
      // 绝不静默覆盖
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'docs/plan.md'))).assertEqual('fold-s-edit');
      expect(bytesText(item.bytes)).assertEqual('mac-edit');

      // 分支 A：save_copy（保留副本 + 拉取远端原路径）
      const confCopy: FileConflictRecord = FileConflictStore.load()[0];
      await FolderSyncEngine.resolveConflict(undefined, confCopy.id, 'save_copy');
      expect(FileConflictStore.load().length).assertEqual(0);
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'docs/plan.md'))).assertEqual('mac-edit');
      let foundCopy: boolean = false;
      for (const k of fsMock.files.keys()) {
        if (k.indexOf('docs/plan (conflict ') === 0) {
          foundCopy = bytesText(fsMock.files.get(k)!) === 'fold-s-edit';
        }
      }
      expect(foundCopy).assertTrue();

      // 分支 B：再制造一次双端冲突，走 keep_local（强推更新到 rev=4）
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'docs/plan.md', textBytes('fold-s-win'));
      item.rev = 3;
      item.bytes = textBytes('mac-rev3');
      await FolderSyncEngine.syncNow(undefined);
      const confKeep: FileConflictRecord = FileConflictStore.load()[0];
      await FolderSyncEngine.resolveConflict(undefined, confKeep.id, 'keep_local');
      expect(FileConflictStore.load().length).assertEqual(0);
      expect(item.rev).assertEqual(4);
      expect(bytesText(item.bytes)).assertEqual('fold-s-win');

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('remoteDeletedConflictAllowsReuploadOrDropLocal', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      await srv.seed('rf-30', 'report.txt', 'v1', 1);
      await FolderSyncEngine.syncNow(undefined);

      // 本地修改，但远端已删除
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'report.txt', textBytes('local-important'));
      srv.files.delete('rf-30');
      const r: FolderSyncSummary = await FolderSyncEngine.syncNow(undefined);
      expect(r.conflictsAdded).assertEqual(1);
      const conf: FileConflictRecord = FileConflictStore.load()[0];
      expect(conf.kind).assertEqual('remote_deleted');

      // 重新上传保留本地
      await FolderSyncEngine.resolveConflict(undefined, conf.id, 'keep_local');
      expect(FileConflictStore.load().length).assertEqual(0);
      expect(srv.files.size).assertEqual(1);

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('fileWorkspaceStatusesKindsAndBreadcrumbs', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      expect(detectFileKind('photo.png')).assertEqual('image');
      expect(detectFileKind('clip.mp4')).assertEqual('video');
      expect(detectFileKind('voice.mp3')).assertEqual('audio');
      expect(detectFileKind('spec.pdf')).assertEqual('pdf');
      expect(detectFileKind('notes.md')).assertEqual('doc');
      expect(detectFileKind('budget.xlsx')).assertEqual('sheet');
      expect(detectFileKind('Main.ets')).assertEqual('code');
      expect(detectFileKind('backup.zip')).assertEqual('archive');
      expect(detectFileKind('blob.bin')).assertEqual('other');

      const crumbs: BreadcrumbSegment[] = breadcrumbsOf('docs/2026/specs');
      expect(crumbs.length).assertEqual(4);
      expect(crumbs[0].label).assertEqual('文件库');
      expect(crumbs[1].relPath).assertEqual('docs');
      expect(crumbs[3].relPath).assertEqual('docs/2026/specs');

      // 构造 4 种同步状态：synced（已同步）、pending（待同步）、remote_only（仅云端）、conflict（冲突）
      await srv.seed('rf-s1', 'docs/synced.md', 'same', 1);
      await srv.seed('rf-c1', 'docs/conflict.txt', 'v1', 1);
      await FolderSyncEngine.syncNow(undefined);

      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'local-new.png', textBytes('png-data'));
      // 制造双端冲突
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'docs/conflict.txt', textBytes('local-edit'));
      srv.files.get('rf-c1')!.rev = 2;
      srv.files.get('rf-c1')!.bytes = textBytes('remote-edit');
      await FolderSyncEngine.syncNow(undefined);
      // 同步后再构造：一个仅远端文件(remote_only) + 一个仅本地待上传文件(pending)
      await srv.seed('rf-r1', 'remote.pdf', 'pdf-bytes', 1);
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'draft.ets', textBytes('console.info(1)'));

      const snap: LocalWorkspaceSnapshot = await FolderSyncEngine.readLocalSnapshot(undefined);
      const remotes: FileMeta[] = await StorageClient.list();
      const rootItems: WorkspaceItem[] = buildWorkspaceItems(
        '',
        snap.files,
        snap.dirs,
        remotes,
        FileBaselineStore.load(),
        FileOutboxStore.load(),
        FileConflictStore.load(),
        '',
        'all',
        'name'
      );
      // 根目录应包含 docs 文件夹、draft.ets(pending)、local-new.png(synced)、remote.pdf(remote_only)
      expect(rootItems[0].isFolder).assertTrue();
      expect(rootItems[0].name).assertEqual('docs');
      expect(rootItems[0].syncedCount).assertEqual(1);
      expect(rootItems[0].conflictCount).assertEqual(1);

      let foundPending: boolean = false;
      let foundRemoteOnly: boolean = false;
      let foundSynced: boolean = false;
      for (const it of rootItems) {
        if (it.relPath === 'draft.ets') {
          foundPending = it.syncStatus === 'pending' && it.kind === 'code';
        }
        if (it.relPath === 'remote.pdf') {
          foundRemoteOnly = it.syncStatus === 'remote_only' && it.kind === 'pdf';
        }
        if (it.relPath === 'local-new.png') {
          foundSynced = it.syncStatus === 'synced' && it.kind === 'image';
        }
      }
      expect(foundPending).assertTrue();
      expect(foundRemoteOnly).assertTrue();
      expect(foundSynced).assertTrue();

      // 筛选「冲突」仅返回 docs 子目录内容或进入 docs 后见 conflict 状态
      const docItems: WorkspaceItem[] = buildWorkspaceItems(
        'docs',
        snap.files,
        snap.dirs,
        remotes,
        FileBaselineStore.load(),
        FileOutboxStore.load(),
        FileConflictStore.load(),
        '',
        'conflict',
        'name'
      );
      expect(docItems.length).assertEqual(1);
      expect(docItems[0].syncStatus).assertEqual('conflict');

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('createFolderCopyPasteToAnotherFolderAndDelete', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      // 命名去重辅助函数断言
      const existing: Set<string> = new Set<string>(['archive/notes.md', 'archive/notes (副本).md']);
      expect(uniqueCopyRelPath('archive/notes.md', existing)).assertEqual('archive/notes (副本 2).md');

      // 新建空目录
      const createdDir: string = await FolderSyncEngine.createFolder(undefined, 'projects/target');
      expect(createdDir).assertEqual('projects/target');
      const snap1: LocalWorkspaceSnapshot = await FolderSyncEngine.readLocalSnapshot(undefined);
      expect(snap1.dirs.indexOf('projects/target') >= 0).assertTrue();

      // 准备一个本地文件 + 一个仅云端文件，分别复制粘贴到 projects/target
      await fsMock.writeBytesAtomic('/mock/gnx-sync', 'inbox/memo.txt', textBytes('hello-local-copy'));
      await srv.seed('rf-remote-cp', 'cloud/spec.pdf', 'hello-remote-copy', 1);

      const known: Set<string> = new Set<string>(['inbox/memo.txt', 'cloud/spec.pdf']);
      const destLocal: string = await FolderSyncEngine.copyAndPasteFile(
        undefined, 'inbox/memo.txt', '', 'projects/target', 'memo.txt', false, known
      );
      expect(destLocal).assertEqual('projects/target/memo.txt');
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'projects/target/memo.txt'))).assertEqual('hello-local-copy');

      // 再粘贴一次同名文件应自动生成副本后缀
      known.add(destLocal);
      const destDup: string = await FolderSyncEngine.copyAndPasteFile(
        undefined, 'inbox/memo.txt', '', 'projects/target', 'memo.txt', false, known
      );
      expect(destDup).assertEqual('projects/target/memo (副本).txt');

      // 粘贴云端文件到本地目标目录
      const destRemote: string = await FolderSyncEngine.copyAndPasteFile(
        undefined, 'cloud/spec.pdf', 'rf-remote-cp', 'projects/target', 'spec.pdf', true, known
      );
      expect(destRemote).assertEqual('projects/target/spec.pdf');
      expect(bytesText(await fsMock.readBytes('/mock/gnx-sync', 'projects/target/spec.pdf'))).assertEqual('hello-remote-copy');

      // 删除工作区中的云端+本地文件
      await FolderSyncEngine.deleteWorkspaceFile(undefined, 'cloud/spec.pdf', 'rf-remote-cp');
      expect(srv.files.has('rf-remote-cp')).assertFalse();
      await FolderSyncEngine.deleteWorkspaceFile(undefined, 'projects/target/memo.txt', '');
      expect(fsMock.files.has('projects/target/memo.txt')).assertFalse();

      SyncFolderFsHook.impl = null;
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('globalFileClipboardRoundTripsAcrossModules', 0, () => {
      FileClipboardStore.clear();
      expect(FileClipboardStore.load()).assertEqual(null);

      const clip: FileClipboardItem = new FileClipboardItem(
        'docs/design.pdf',
        'design.pdf',
        'rf-clip-1',
        false,
        2048,
        'abcdef0123456789fedcba',
        'pdf'
      );
      FileClipboardStore.set(clip);
      const raw: string | undefined = AppStorage.get<string>(FILE_CLIPBOARD_KEY);
      expect(raw !== undefined && raw.length > 0).assertTrue();

      const loaded: FileClipboardItem | null = FileClipboardStore.load();
      expect(loaded !== null).assertTrue();
      expect(loaded!.name).assertEqual('design.pdf');
      expect(loaded!.fileId).assertEqual('rf-clip-1');
      expect(loaded!.kind).assertEqual('pdf');
      expect(loaded!.sha256).assertEqual('abcdef0123456789fedcba');
      expect(formatFileSize(loaded!.size)).assertEqual('2.0 KB');
      expect(shortSha256(loaded!.sha256)).assertEqual('abcdef0123…dcba');

      FileClipboardStore.clear();
      expect(FileClipboardStore.load()).assertEqual(null);
    });

    it('fileOpenerMimeResolutionAndSaveAsHook', 0, async () => {
      expect(mimeTypeForFileName('hello.txt')).assertEqual('text/plain');
      expect(mimeTypeForFileName('cover.PNG')).assertEqual('image/png');
      expect(mimeTypeForFileName('spec.pdf')).assertEqual('application/pdf');
      expect(mimeTypeForFileName('unknown.bin')).assertEqual('');

      expect(resolveSyncFileTarget('file://docs/storage/Users/current/Documents/GNX Files', 'sub dir/hello.txt'))
        .assertEqual('file://docs/storage/Users/current/Documents/GNX Files/sub%20dir/hello.txt');
      expect(resolveSyncFileTarget('/data/app/gnx-sync', 'docs/note.md'))
        .assertEqual('/data/app/gnx-sync/docs/note.md');

      let capturedMime: string = '';
      let capturedUri: string = '';
      FileOpenerHook.impl = async (uri: string, _name: string, mime: string): Promise<FileOpenResult> => {
        capturedUri = uri;
        capturedMime = mime;
        return new FileOpenResult(true, 'hook', uri, 'ok');
      };
      const openRes: FileOpenResult = await FileOpener.openPathOrUri(undefined,
        'file://docs/storage/Users/current/Documents/hello.txt', 'hello.txt');
      expect(openRes.ok).assertTrue();
      expect(capturedMime).assertEqual('text/plain');
      expect(capturedUri).assertEqual('file://docs/storage/Users/current/Documents/hello.txt');
      FileOpenerHook.impl = null;

      FilePickerHook.saveAsImpl = async (_ctx, name: string, bytes: Uint8Array): Promise<string | null> => {
        return 'file://docs/Downloads/' + name + '#' + bytes.length;
      };
      const savedUri: string | null = await FilePickerBridge.saveAs(undefined, 'hello.txt', textBytes('12345'));
      expect(savedUri).assertEqual('file://docs/Downloads/hello.txt#5');
      FilePickerHook.saveAsImpl = null;
    });

    it('deleteWorkspaceFolderCleansEmptyNestedRemoteAndOfflineQueued', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const fsMock: MockSyncFolderFs = new MockSyncFolderFs();
      const srv: MockStorageServer = new MockStorageServer();
      SyncFolderFsHook.impl = fsMock;
      StorageTransportHook.impl = srv;
      resetFolderSyncState();

      try {
        // 1. 离线状态删除新建空文件夹，应正常删除本地空目录且不因无网报错
        srv.offline = true;
        await FolderSyncEngine.createFolder(undefined, 'empty-dir');
        expect((await FolderSyncEngine.readLocalSnapshot(undefined)).dirs.indexOf('empty-dir') >= 0).assertTrue();
        await FolderSyncEngine.deleteWorkspaceFolder(undefined, 'empty-dir', []);
        expect((await FolderSyncEngine.readLocalSnapshot(undefined)).dirs.indexOf('empty-dir') < 0).assertTrue();

        // 2. 在线删除包含已同步子文件、仅本地文件、仅云端文件及冲突记录的目录，同时不影响同前缀兄弟目录
        srv.offline = false;
        await fsMock.writeBytesAtomic('/mock/gnx-sync', 'proj/sub/synced.txt', textBytes('sync-body'));
        await FolderSyncEngine.syncNow(undefined);
        await fsMock.writeBytesAtomic('/mock/gnx-sync', 'proj/local-only.txt', textBytes('local-body'));
        await srv.seed('rf-remote-only', 'proj/remote-only.pdf', 'remote-body', 1);
        await fsMock.writeBytesAtomic('/mock/gnx-sync', 'proj2/keep.txt', textBytes('keep-body'));
        await FolderSyncEngine.syncNow(undefined);

        const conf: FileConflictRecord = new FileConflictRecord();
        conf.id = 'fconf-dir-1';
        conf.relPath = 'proj/sub/synced.txt';
        conf.kind = 'dual_edit';
        FileConflictStore.upsert(conf);

        let syncedId: string = '';
        for (const f of srv.files.values()) {
          if (f.name === 'proj/sub/synced.txt') {
            syncedId = f.id;
          }
        }
        expect(syncedId !== '').assertTrue();

        await FolderSyncEngine.deleteWorkspaceFolder(undefined, 'proj');
        expect(fsMock.files.has('proj/sub/synced.txt')).assertFalse();
        expect(fsMock.files.has('proj/local-only.txt')).assertFalse();
        expect(fsMock.dirs.has('proj')).assertFalse();
        expect(fsMock.dirs.has('proj/sub')).assertFalse();
        expect(srv.files.has(syncedId)).assertFalse();
        expect(srv.files.has('rf-remote-only')).assertFalse();
        expect(FileConflictStore.load().length).assertEqual(0);
        // 同前缀兄弟目录与文件必须完好保留
        expect(fsMock.files.has('proj2/keep.txt')).assertTrue();
        expect(fsMock.dirs.has('proj2')).assertTrue();

        // 3. 离线删除已同步文件夹时，本地立即删除，远端删除入队并在重连同步后清理云端
        await FolderSyncEngine.deleteWorkspaceFolder(undefined, 'proj2');
        expect(fsMock.files.has('proj2/keep.txt')).assertFalse();

        await fsMock.writeBytesAtomic('/mock/gnx-sync', 'offline-dir/doc.md', textBytes('offline-sync'));
        await FolderSyncEngine.syncNow(undefined);
        expect(srv.files.size).assertEqual(1);

        srv.offline = true;
        await FolderSyncEngine.deleteWorkspaceFolder(undefined, 'offline-dir');
        expect(fsMock.files.has('offline-dir/doc.md')).assertFalse();
        expect(fsMock.dirs.has('offline-dir')).assertFalse();
        const outbox: FileOutboxOp[] = FileOutboxStore.load();
        expect(outbox.length).assertEqual(1);
        expect(outbox[0].kind).assertEqual('delete');
        expect(outbox[0].relPath).assertEqual('offline-dir/doc.md');

        srv.offline = false;
        await FolderSyncEngine.syncNow(undefined);
        expect(srv.files.size).assertEqual(0);
        expect(FileOutboxStore.load().length).assertEqual(0);
      } finally {
        SyncFolderFsHook.impl = null;
        StorageTransportHook.impl = null;
        Sha256Hook.impl = null;
      }
    });
  });
}
