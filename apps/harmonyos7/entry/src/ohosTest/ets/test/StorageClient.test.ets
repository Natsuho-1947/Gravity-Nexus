/**
 * PR #23（Phase 4 Slice 1）：StorageClient 状态机测试（MockTransport + Sha256Hook，无网络/无系统弹窗）。
 */
import { describe, it, expect } from '@ohos/hypium';
import { StorageClient, StorageTransport, StorageTransportHook, StorageResponse, FileMeta,
  StorageClientChunked, UploadSessionStore, UploadConflictError, VersionMeta } from '../../../main/ets/net/StorageClient';
import { FileStream } from '../../../main/ets/net/FilePickerBridge';
import { sha256Hex } from '../../../main/ets/util/Sha256';
import { Sha256Hook } from '../../../main/ets/util/Sha256';
import { FilePickerBridge } from '../../../main/ets/net/FilePickerBridge';

function fakeSha(bytes: Uint8Array): Promise<string> {
  let sum: number = 7;
  for (let i = 0; i < bytes.length; i++) {
    sum = (sum * 31 + bytes[i]) % 1000000007;
  }
  return Promise.resolve('sha-' + sum.toString(16));
}

class MockTransport implements StorageTransport {
  listStatus: number = 200;
  listBody: string = '{"files":[{"id":"f1","name":"a.txt","size":3,"mimeType":"text/plain","sha256":"sha-abc","rev":1,"createdAt":"2026-12-13T00:00:00.000Z","updatedAt":"2026-12-13T01:00:00.000Z"}]}';
  uploadStatus: number = 201;
  uploadEchoSha: string = '';
  downloadStatus: number = 200;
  downloadBytes: Uint8Array = new Uint8Array([104, 105]);
  downloadSha: string = '';
  deleteStatus: number = 200;
  failWithNetworkError: boolean = false;
  lastMethod: string = '';
  lastPath: string = '';
  lastHeaders: Record<string, string> = {};
  lastBody: Uint8Array | undefined = undefined;

  // ---- Slice 2：分块会话与版本 ----
  initialUploaded: number[] = [];
  totalChunks: number = 1;
  chunkSizeConf: number = 512 * 1024;
  initCalls: number = 0;
  chunks: Map<number, Uint8Array> = new Map<number, Uint8Array>();
  completeConflict: boolean = false;
  completeHashMismatch: boolean = false;
  cancelCalls: number = 0;
  versions: VersionMeta[] = [];
  versionBytes: Map<number, Uint8Array> = new Map<number, Uint8Array>();
  versionShaOverride: string = '';

  private sessionJson(): string {
    return '{"uploadId":"up-1","chunkSize":' + this.chunkSizeConf + ',"totalChunks":' +
      this.totalChunks + ',"uploadedIndices":[' + this.initialUploaded.join(',') + ']}';
  }

  async send(method: string, path: string, headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    if (this.failWithNetworkError) {
      throw new Error('网络不可达');
    }
    this.lastMethod = method;
    this.lastPath = path;
    this.lastHeaders = headers;
    this.lastBody = body;
    const mk = (status: number, text: string, bytes: Uint8Array = new Uint8Array(0),
      hs: Record<string, string> = {}): StorageResponse => {
      const r: StorageResponse = { status: status, bodyText: text, bodyBytes: bytes, headers: hs };
      return r;
    };
    if (path === '/files/uploads' && method === 'POST') {
      this.initCalls++;
      return mk(201, this.sessionJson());
    }
    if (path.indexOf('/files/uploads/') === 0 && path.indexOf('/complete') < 0 && method === 'GET') {
      return mk(200, this.sessionJson());
    }
    if (path.indexOf('/chunks/') >= 0 && method === 'PUT') {
      const idx: number = Number(path.substring(path.lastIndexOf('/') + 1));
      if (body !== undefined) {
        this.chunks.set(idx, body);
      }
      return mk(200, '{"uploadedIndices":[]}');
    }
    if (path.indexOf('/complete') >= 0 && method === 'POST') {
      if (this.completeConflict) {
        return mk(409, '{"error":{"code":"REV_CONFLICT","message":"conflict"}}');
      }
      if (this.completeHashMismatch) {
        return mk(400, '{"error":{"code":"HASH_MISMATCH","message":"SHA-256 mismatch; upload rejected."}}');
      }
      // 拼装已收分片并按内容计算真实（mock）哈希
      let total: number = 0;
      for (const b of this.chunks.values()) {
        total += b.length;
      }
      const all: Uint8Array = new Uint8Array(total);
      let off: number = 0;
      const keys: number[] = [];
      for (const k of this.chunks.keys()) {
        keys.push(k);
      }
      keys.sort((a, b) => a - b);
      for (const k of keys) {
        const b: Uint8Array = this.chunks.get(k)!;
        all.set(b, off);
        off += b.length;
      }
      const hash: string = await sha256Hex(all);
      return mk(201, '{"id":"f-chunk","name":"chunk.bin","size":' + total +
        ',"mimeType":"application/octet-stream","sha256":"' + hash + '","rev":1,' +
        '"createdAt":"2026-12-13T00:00:00.000Z","updatedAt":"2026-12-13T00:00:00.000Z"}');
    }
    if (path.indexOf('/versions/') >= 0 && path.indexOf('/content') >= 0 && method === 'GET') {
      const rev: number = Number(path.substring(path.indexOf('/versions/') + 10, path.indexOf('/content')));
      const bytes: Uint8Array = this.versionBytes.get(rev) !== undefined
        ? this.versionBytes.get(rev)! : new Uint8Array(0);
      const sha: string = this.versionShaOverride !== '' ? this.versionShaOverride : await sha256Hex(bytes);
      const hs: Record<string, string> = {};
      hs['x-file-sha256'] = sha;
      return mk(200, '', bytes, hs);
    }
    if (path.indexOf('/versions') >= 0 && method === 'GET') {
      const arr: string[] = [];
      for (const v of this.versions) {
        arr.push('{"rev":' + v.rev + ',"size":' + v.size + ',"sha256":"' + v.sha256 +
          '","updatedAt":"' + v.updatedAt + '"}');
      }
      return mk(200, '{"versions":[' + arr.join(',') + ']}');
    }
    const resp: StorageResponse = {
      status: 200,
      bodyText: '',
      bodyBytes: new Uint8Array(0),
      headers: {}
    };
    if (method === 'GET' && path === '/files') {
      resp.status = this.listStatus;
      resp.bodyText = this.listBody;
      return resp;
    }
    if (method === 'POST' && path === '/files') {
      resp.status = this.uploadStatus;
      let decodedName: string = headers['X-File-Name'];
      if (headers['X-File-Name-Encoding'] === 'uri') {
        decodedName = decodeURIComponent(decodedName);
      }
      const meta: FileMeta = {
        id: 'f-new',
        name: decodedName,
        size: body !== undefined ? body.length : 0,
        mimeType: headers['Content-Type'],
        sha256: this.uploadEchoSha !== '' ? this.uploadEchoSha : headers['X-File-Sha256'],
        rev: 1,
        createdAt: '2026-12-13T00:00:00.000Z',
        updatedAt: '2026-12-13T00:00:00.000Z'
      };
      resp.bodyText = JSON.stringify(meta);
      return resp;
    }
    if (method === 'GET' && path.indexOf('/content') >= 0) {
      resp.status = this.downloadStatus;
      resp.bodyBytes = this.downloadBytes;
      resp.headers['x-file-sha256'] = this.downloadSha;
      resp.headers['x-file-rev'] = '2';
      return resp;
    }
    if (method === 'DELETE') {
      if (path.indexOf('/files/uploads/') === 0) {
        this.cancelCalls++;
      }
      resp.status = this.deleteStatus;
      resp.bodyText = '{"ok":true}';
      return resp;
    }
    resp.status = 404;
    resp.bodyText = '{"error":{"code":"NOT_FOUND","message":"not found"}}';
    return resp;
  }
}

class MockStream extends FileStream {
  private data: Uint8Array;

  constructor(name: string, data: Uint8Array) {
    super(-1, name, data.length);
    this.data = data;
  }

  async read(offset: number, length: number): Promise<Uint8Array> {
    const end: number = Math.min(this.size, offset + length);
    if (offset >= end) {
      return new Uint8Array(0);
    }
    return this.data.slice(offset, end);
  }

  async close(): Promise<void> {
  }
}

function bytesOf(text: string): Uint8Array {
  const out: Uint8Array = new Uint8Array(text.length);
  for (let i = 0; i < text.length; i++) {
    out[i] = text.charCodeAt(i);
  }
  return out;
}

export default function storageClientTest() {
  describe('GnxStorageClientTest', () => {
    it('parsesFileListMetadata', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const t: MockTransport = new MockTransport();
      StorageTransportHook.impl = t;
      const list: FileMeta[] = await StorageClient.list();
      expect(list.length).assertEqual(1);
      expect(list[0].id).assertEqual('f1');
      expect(list[0].name).assertEqual('a.txt');
      expect(list[0].rev).assertEqual(1);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('uploadSendsLocalSha256AndVerifiesEcho', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const body: Uint8Array = bytesOf('abc');
      const expected: string = await fakeSha(body);
      const t: MockTransport = new MockTransport();
      StorageTransportHook.impl = t;
      const meta: FileMeta = await StorageClient.upload('a.txt', 'text/plain', body);
      expect(t.lastMethod).assertEqual('POST');
      expect(t.lastHeaders['X-File-Sha256']).assertEqual(expected);
      expect(meta.sha256).assertEqual(expected);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('uploadEncodesChineseFileNameAndRoundTrips', 0, async () => {
      // P1：中文文件名以 URI 编码发送（X-File-Name-Encoding: uri），回执为解码后的名字
      Sha256Hook.impl = fakeSha;
      const name: string = '会议纪要 2026.txt';
      const t: MockTransport = new MockTransport();
      StorageTransportHook.impl = t;
      const meta: FileMeta = await StorageClient.upload(name, 'text/plain', bytesOf('abc'));
      expect(t.lastHeaders['X-File-Name-Encoding']).assertEqual('uri');
      expect(t.lastHeaders['X-File-Name']).assertEqual(encodeURIComponent(name));
      expect(meta.name).assertEqual(name);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('listParsesChineseFileName', 0, async () => {
      // 列表中的中文文件名原样呈现
      const t: MockTransport = new MockTransport();
      t.listBody = '{"files":[{"id":"f-cn","name":"会议纪要 2026.txt","size":6,"mimeType":"text/plain","sha256":"sha-x","rev":2,"createdAt":"2026-12-13T00:00:00.000Z","updatedAt":"2026-12-13T00:00:00.000Z"}]}';
      StorageTransportHook.impl = t;
      const list: FileMeta[] = await StorageClient.list();
      expect(list.length).assertEqual(1);
      expect(list[0].name).assertEqual('会议纪要 2026.txt');
      StorageTransportHook.impl = null;
    });

    it('rejectsServerHashMismatchOnUpload', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const t: MockTransport = new MockTransport();
      t.uploadEchoSha = 'sha-wrong';
      StorageTransportHook.impl = t;
      let failed: boolean = false;
      try {
        await StorageClient.upload('a.txt', 'text/plain', bytesOf('abc'));
      } catch (e) {
        failed = true;
      }
      expect(failed).assertTrue();
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('downloadVerifiesHashAndRejectsMismatch', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const t: MockTransport = new MockTransport();
      t.downloadBytes = bytesOf('hello');
      t.downloadSha = 'sha-bad';
      StorageTransportHook.impl = t;
      let failed: boolean = false;
      try {
        await StorageClient.download('f1');
      } catch (e) {
        failed = true;
      }
      expect(failed).assertTrue();
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('downloadReturnsBytesWhenHashMatches', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const body: Uint8Array = bytesOf('hello');
      const t: MockTransport = new MockTransport();
      t.downloadBytes = body;
      t.downloadSha = await fakeSha(body);
      StorageTransportHook.impl = t;
      const out = await StorageClient.download('f1');
      expect(out.bytes.length).assertEqual(body.length);
      expect(out.rev).assertEqual(2);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('deleteUsesDeleteEndpoint', 0, async () => {
      const t: MockTransport = new MockTransport();
      StorageTransportHook.impl = t;
      await StorageClient.remove('f1');
      expect(t.lastMethod).assertEqual('DELETE');
      expect(t.lastPath).assertEqual('/files/f1');
      StorageTransportHook.impl = null;
    });

    it('offlineFailureSurfacesReadableError', 0, async () => {
      const t: MockTransport = new MockTransport();
      t.failWithNetworkError = true;
      StorageTransportHook.impl = t;
      let msg: string = '';
      try {
        await StorageClient.list();
      } catch (e) {
        msg = (e as Error).message;
      }
      expect(msg.length > 0).assertTrue();
      StorageTransportHook.impl = null;
    });

    it('chunkedUploadResumesOnlyMissingChunks', 0, async () => {
      // 断点续传：服务端已有 0/1 分片 → 只补传第 2 片
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 4;
      const data: Uint8Array = bytesOf('abcdefghijkl'); // 3 片（4/4/4）
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 3;
      t.initialUploaded = [0, 1];
      // 模拟服务端已落盘的 0/1 分片（完成时参与拼装与哈希）
      t.chunks.set(0, data.slice(0, 4));
      t.chunks.set(1, data.slice(4, 8));
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('chunk.bin', data);
      await StorageClientChunked.uploadStream(stream, chunkSize);
      expect(t.chunks.get(0)!.length).assertEqual(4);
      expect(t.chunks.get(1)!.length).assertEqual(4);
      expect(t.chunks.get(2)!.length).assertEqual(4);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
      UploadSessionStore.remove(stream.name + '|' + data.length + '|');
    });

    it('chunkedUploadSendsAllChunksAndVerifiesReceipt', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 4;
      const data: Uint8Array = bytesOf('abcdefghijkl');
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 3;
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('chunk.bin', data);
      const meta: FileMeta = await StorageClientChunked.uploadStream(stream, chunkSize);
      expect(meta.id).assertEqual('f-chunk');
      expect(t.chunks.size).assertEqual(3);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
      UploadSessionStore.remove(stream.name + '|' + data.length + '|');
    });

    it('chunkedUpdateRaisesUploadConflict', 0, async () => {
      // 409 REV_CONFLICT → UploadConflictError（UI 弹冲突裁决）
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 8;
      const data: Uint8Array = bytesOf('conflict-body');
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 2;
      t.completeConflict = true;
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('conflict.txt', data);
      let conflict: boolean = false;
      try {
        await StorageClientChunked.uploadStream(stream, chunkSize, 'f-existing', 3);
      } catch (e) {
        conflict = e instanceof UploadConflictError;
      }
      expect(conflict).assertTrue();
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
      UploadSessionStore.remove(stream.name + '|' + data.length + '|f-existing');
    });

    it('versionsListAndDownloadVerifyHash', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const v1: Uint8Array = bytesOf('old-version');
      const t: MockTransport = new MockTransport();
      t.versions = [{ rev: 1, size: v1.length, sha256: await fakeSha(v1), updatedAt: '2026-12-13T00:00:00.000Z' } as VersionMeta];
      t.versionBytes.set(1, v1);
      StorageTransportHook.impl = t;
      const list: VersionMeta[] = await StorageClientChunked.listVersions('f1');
      expect(list.length).assertEqual(1);
      expect(list[0].rev).assertEqual(1);
      const dl = await StorageClientChunked.downloadVersion('f1', 1);
      expect(dl.bytes.length).assertEqual(v1.length);
      expect(dl.sha256).assertEqual(await fakeSha(v1));
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('versionDownloadRejectsHashMismatch', 0, async () => {
      Sha256Hook.impl = fakeSha;
      const v1: Uint8Array = bytesOf('old-version');
      const t: MockTransport = new MockTransport();
      t.versionShaOverride = 'sha-bad';
      t.versionBytes.set(1, v1);
      StorageTransportHook.impl = t;
      let failed: boolean = false;
      try {
        await StorageClientChunked.downloadVersion('f1', 1);
      } catch (e) {
        failed = true;
      }
      expect(failed).assertTrue();
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('sameSizeDifferentContentDoesNotReuseSession', 0, async () => {
      // P2：等长但内容不同 → sessionKey 含 sha，必须重新初始化会话
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 4;
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 2;
      StorageTransportHook.impl = t;
      const a: MockStream = new MockStream('same.bin', bytesOf('abcdefgh'));
      await StorageClientChunked.uploadStream(a, chunkSize);
      const b: MockStream = new MockStream('same.bin', bytesOf('12345678'));
      await StorageClientChunked.uploadStream(b, chunkSize);
      expect(t.initCalls).assertEqual(2);
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
      UploadSessionStore.remove(StorageClientChunked.sessionKeyFor('same.bin', 8, await fakeSha(bytesOf('abcdefgh')), '', -1));
      UploadSessionStore.remove(StorageClientChunked.sessionKeyFor('same.bin', 8, await fakeSha(bytesOf('12345678')), '', -1));
    });

    it('conflictClearsStoredUploadSession', 0, async () => {
      // P2：409 冲突后清理本地续传会话，避免下次误复用
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 8;
      const data: Uint8Array = bytesOf('conflict-body');
      const sha: string = await fakeSha(data);
      const key: string = StorageClientChunked.sessionKeyFor('conflict.txt', data.length, sha, 'f-existing', 3);
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 2;
      t.completeConflict = true;
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('conflict.txt', data);
      let conflict: boolean = false;
      try {
        await StorageClientChunked.uploadStream(stream, chunkSize, 'f-existing', 3);
      } catch (e) {
        conflict = e instanceof UploadConflictError;
      }
      expect(conflict).assertTrue();
      expect(UploadSessionStore.get(key)).assertEqual('');
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });

    it('rejectsEmptyStream', 0, async () => {
      // P2：空文件直接拒绝（不发到后端）
      const t: MockTransport = new MockTransport();
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('empty.bin', new Uint8Array(0));
      let failed: boolean = false;
      try {
        await StorageClientChunked.uploadStream(stream, 4);
      } catch (e) {
        failed = (e as Error).message.indexOf('空文件') >= 0;
      }
      expect(failed).assertTrue();
      expect(t.initCalls).assertEqual(0);
      StorageTransportHook.impl = null;
    });

    it('sanitizesDownloadFileName', 0, () => {
      expect(FilePickerBridge.sanitizeName('../../etc/passwd')).assertEqual('passwd');
      expect(FilePickerBridge.sanitizeName('a\\b\\c.txt')).assertEqual('c.txt');
      expect(FilePickerBridge.sanitizeName('..')).assertEqual('download.bin');
    });

    it('hashMismatchAtCompleteCancelsRemoteUploadSession', 0, async () => {
      // PR #24 P3：即使服务端返回可读 message 而非 code 字串，仍准确识别 HASH_MISMATCH 并清理会话
      Sha256Hook.impl = fakeSha;
      const chunkSize: number = 8;
      const data: Uint8Array = bytesOf('hash-mismatch-body');
      const sha: string = await fakeSha(data);
      const key: string = StorageClientChunked.sessionKeyFor('mismatch.txt', data.length, sha, '', -1);
      const t: MockTransport = new MockTransport();
      t.chunkSizeConf = chunkSize;
      t.totalChunks = 3;
      t.completeHashMismatch = true;
      StorageTransportHook.impl = t;
      const stream: MockStream = new MockStream('mismatch.txt', data);
      let threw: boolean = false;
      try {
        await StorageClientChunked.uploadStream(stream, chunkSize);
      } catch (e) {
        threw = (e as Error).message.indexOf('SHA-256 mismatch') >= 0;
      }
      expect(threw).assertTrue();
      expect(t.cancelCalls).assertEqual(1);
      expect(UploadSessionStore.get(key)).assertEqual('');
      StorageTransportHook.impl = null;
      Sha256Hook.impl = null;
    });
  });
}
