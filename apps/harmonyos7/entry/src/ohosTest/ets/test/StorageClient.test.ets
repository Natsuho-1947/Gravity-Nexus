/**
 * PR #23（Phase 4 Slice 1）：StorageClient 状态机测试（MockTransport + Sha256Hook，无网络/无系统弹窗）。
 */
import { describe, it, expect } from '@ohos/hypium';
import { StorageClient, StorageTransport, StorageTransportHook, StorageResponse, FileMeta } from '../../../main/ets/net/StorageClient';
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

  async send(method: string, path: string, headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    if (this.failWithNetworkError) {
      throw new Error('网络不可达');
    }
    this.lastMethod = method;
    this.lastPath = path;
    this.lastHeaders = headers;
    this.lastBody = body;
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
      resp.status = this.deleteStatus;
      resp.bodyText = '{"ok":true}';
      return resp;
    }
    resp.status = 404;
    resp.bodyText = '{"error":{"code":"NOT_FOUND","message":"not found"}}';
    return resp;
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

    it('sanitizesDownloadFileName', 0, () => {
      expect(FilePickerBridge.sanitizeName('../../etc/passwd')).assertEqual('passwd');
      expect(FilePickerBridge.sanitizeName('a\\b\\c.txt')).assertEqual('c.txt');
      expect(FilePickerBridge.sanitizeName('..')).assertEqual('download.bin');
    });
  });
}
