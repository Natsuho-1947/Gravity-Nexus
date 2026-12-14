/**
 * Phase 4 Slice 3：指定同步文件夹、离线队列与四向冲突状态机单测（Mock SyncFolderFs + Mock StorageTransport）。
 */
import { describe, it, expect } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FileStream } from '../../../main/ets/net/FilePickerBridge';
import { StorageResponse, StorageTransport, StorageTransportHook } from '../../../main/ets/net/StorageClient';
import { Sha256Hook, sha256Hex } from '../../../main/ets/util/Sha256';
import { ReliableStore } from '../../../main/ets/model/ReliableStore';
import { conflictCopyRelPath, folderDisplayNameFromUri, LocalFileEntry, normalizeRelPath,
  resolveSyncRootPath, SyncFolderFs, SyncFolderFsHook } from '../../../main/ets/model/SyncFolderFs';
import { FILE_CONFLICTS_KEY, FILE_OUTBOX_KEY, FILE_SYNC_STATE_KEY, FileBaselineStore, FileConflictRecord,
  FileConflictStore, FileOutboxOp, FileOutboxStore, FolderSyncConfig, FolderSyncConfigStore, FolderSyncEngine,
  FolderSyncSummary, SYNC_FOLDER_CONFIG_KEY } from '../../../main/ets/model/FolderSync';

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

  async ensureDir(_rootDir: string): Promise<void> {
    return;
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
    this.files.set(norm, bytes.slice(0));
  }

  async writeFromStreamAtomic(_rootDir: string, relPath: string, stream: FileStream): Promise<number> {
    const norm: string = normalizeRelPath(relPath);
    const all: Uint8Array = await stream.read(0, stream.size);
    this.files.set(norm, all.slice(0));
    return all.length;
  }

  async deleteFile(_rootDir: string, relPath: string): Promise<void> {
    this.files.delete(normalizeRelPath(relPath));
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
  });
}
