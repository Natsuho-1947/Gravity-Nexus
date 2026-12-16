/**
 * PR #23（Phase 4 Slice 1）：Storage Node 客户端（文件库上传/下载/删除 + SHA-256 校验）。
 *
 * - 与 AgentClient 共用 baseUrl / Bearer token 约定；
 * - 上传携带本地 SHA-256，服务端回执必须一致；
 * - 下载先算本地摘要并与服务端元数据/X-File-Sha256 比对，不一致拒绝保存；
 * - 传输层通过 StorageTransport 抽象，ohosTest 注入 mock 即可无网络跑通状态机。
 */
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { sha256Hex, Sha256Stream } from '../util/Sha256';
import { FileStream } from './FilePickerBridge';
import { util } from '@kit.ArkTS';
import { ReliableStore } from '../model/ReliableStore';

export interface FileMeta {
  id: string;
  name: string;
  size: number;
  mimeType: string;
  sha256: string;
  rev: number;
  createdAt: string;
  updatedAt: string;
}

export interface FileListPayload {
  files: FileMeta[];
}

export interface StorageResponse {
  status: number;
  bodyText: string;
  bodyBytes: Uint8Array;
  headers: Record<string, string>;
}

export interface StorageTransport {
  send(method: string, path: string, headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse>;
}

export class StorageTransportHook {
  static impl: StorageTransport | null = null;
}

// 默认实现：@kit.NetworkKit http.HttpRequest（ArrayBuffer 传输）
export class HttpStorageTransport implements StorageTransport {
  private static readonly baseUrl: string = 'http://127.0.0.1:8765';
  private static readonly token: string = 'gnx-dev-token';

  send(method: string, path: string, headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    return new Promise<StorageResponse>((resolve, reject) => {
      const client: http.HttpRequest = http.createHttp();
      const header: Record<string, string> = {};
      header['Authorization'] = 'Bearer ' + HttpStorageTransport.token;
      for (const key of Object.keys(headers)) {
        header[key] = headers[key];
      }
      let methodEnum: http.RequestMethod = http.RequestMethod.GET;
      if (method === 'POST') {
        methodEnum = http.RequestMethod.POST;
      } else if (method === 'PUT') {
        methodEnum = http.RequestMethod.PUT;
      } else if (method === 'DELETE') {
        methodEnum = http.RequestMethod.DELETE;
      }
      client.request(HttpStorageTransport.baseUrl + path, {
        method: methodEnum,
        header: header,
        extraData: body !== undefined ? body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength) : undefined,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 5000,
        readTimeout: 20000
      }).then((resp: http.HttpResponse) => {
        client.destroy();
        let bytes: Uint8Array = new Uint8Array(0);
        let text: string = '';
        if (resp.result instanceof ArrayBuffer) {
          bytes = new Uint8Array(resp.result);
          // 仅对疑似 JSON/文本响应做解码；二进制文件体不做无效 UTF-8 转码
          const ct: string = typeof resp.header['content-type'] === 'string'
            ? String(resp.header['content-type']).toLowerCase() : '';
          const textual: boolean = ct.indexOf('json') >= 0 || ct.indexOf('text') >= 0;
          if (textual) {
            try {
              text = decodeText(bytes);
            } catch (e) {
              text = '';
            }
          }
        } else if (typeof resp.result === 'string') {
          text = resp.result;
          bytes = encodeText(resp.result);
        }
        const respHeaders: Record<string, string> = {};
        for (const key of Object.keys(resp.header)) {
          const v: Object = resp.header[key];
          respHeaders[key.toLowerCase()] = typeof v === 'string' ? v : String(v);
        }
        resolve({ status: resp.responseCode, bodyText: text, bodyBytes: bytes, headers: respHeaders });
      }).catch((err: BusinessError) => {
        client.destroy();
        reject(new Error(err.message));
      });
    });
  }
}

function decodeText(bytes: Uint8Array): string {
  const decoder = util.TextDecoder.create('utf-8');
  return decoder.decodeToString(bytes);
}

function encodeText(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

export class StorageClient {
  private static transport(): StorageTransport {
    return StorageTransportHook.impl !== null ? StorageTransportHook.impl : new HttpStorageTransport();
  }

  // 供分块上传等扩展方法复用的传输入口
  static async transportSend(method: string, path: string, headers: Record<string, string>,
    body?: Uint8Array): Promise<StorageResponse> {
    return StorageClient.transport().send(method, path, headers, body);
  }

  static async list(): Promise<FileMeta[]> {
    const resp: StorageResponse = await StorageClient.transport().send('GET', '/files', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '获取文件列表失败');
    }
    const payload: FileListPayload = JSON.parse(resp.bodyText) as FileListPayload;
    const out: FileMeta[] = [];
    for (const f of payload.files) {
      out.push(StorageClient.normalize(f));
    }
    return out;
  }

  // 上传新文件：本地 SHA-256 上送，服务端回执必须一致
  static async upload(name: string, mimeType: string, bytes: Uint8Array): Promise<FileMeta> {
    if (name.trim() === '') {
      throw new Error('文件名不能为空');
    }
    if (bytes.length === 0) {
      throw new Error('文件内容为空');
    }
    const localSha: string = await sha256Hex(bytes);
    const headers: Record<string, string> = {
      'Content-Type': mimeType === '' ? 'application/octet-stream' : mimeType,
      // 非 ASCII 文件名：URI 分量编码发送 + 显式编码头（服务端据此解码）
      'X-File-Name': encodeURIComponent(name),
      'X-File-Name-Encoding': 'uri',
      'X-File-Sha256': localSha
    };
    const resp: StorageResponse = await StorageClient.transport().send('POST', '/files', headers, bytes);
    if (resp.status !== 201) {
      throw StorageClient.makeError(resp, '上传失败');
    }
    const meta: FileMeta = StorageClient.normalize(JSON.parse(resp.bodyText) as FileMeta);
    if (meta.sha256.toLowerCase() !== localSha) {
      throw new Error('服务端回执哈希与本地不一致，已中止');
    }
    return meta;
  }

  // 下载：本地摘要与服务端头/元数据比对，不一致拒绝返回内容
  static async download(id: string): Promise<DownloadResult> {
    const resp: StorageResponse = await StorageClient.transport().send('GET', '/files/' + encodeURIComponent(id) + '/content', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '下载失败');
    }
    const expected: string = (resp.headers['x-file-sha256'] !== undefined
      ? resp.headers['x-file-sha256'] : '').toLowerCase();
    const actual: string = await sha256Hex(resp.bodyBytes);
    if (expected === '' || expected !== actual) {
      throw new Error('文件校验失败（SHA-256 不一致），已拒绝保存');
    }
    const out: DownloadResult = new DownloadResult();
    out.bytes = resp.bodyBytes;
    out.sha256 = actual;
    out.rev = Number(resp.headers['x-file-rev'] !== undefined ? resp.headers['x-file-rev'] : '0');
    return out;
  }

  static async remove(id: string): Promise<void> {
    const resp: StorageResponse = await StorageClient.transport().send('DELETE', '/files/' + encodeURIComponent(id), {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '删除失败');
    }
  }

  private static normalize(f: FileMeta): FileMeta {
    const out: FileMeta = {
      id: typeof f.id === 'string' ? f.id : '',
      name: typeof f.name === 'string' ? f.name : '',
      size: typeof f.size === 'number' ? f.size : 0,
      mimeType: typeof f.mimeType === 'string' ? f.mimeType : '',
      sha256: typeof f.sha256 === 'string' ? f.sha256 : '',
      rev: typeof f.rev === 'number' ? f.rev : 0,
      createdAt: typeof f.createdAt === 'string' ? f.createdAt : '',
      updatedAt: typeof f.updatedAt === 'string' ? f.updatedAt : ''
    };
    return out;
  }

  // 服务端统一错误信封 { error: { code, message } } → 结构化错误（保留 HTTP status 与 error.code）
  static makeError(resp: StorageResponse, fallback: string): StorageApiError {
    try {
      const body: Object = JSON.parse(resp.bodyText) as Object;
      const err: Object = (body as Record<string, Object>)['error'];
      if (err !== undefined) {
        const rawCode: Object | undefined = (err as Record<string, Object>)['code'];
        const rawMsg: Object | undefined = (err as Record<string, Object>)['message'];
        const code: string = typeof rawCode === 'string' ? rawCode : '';
        const message: string = typeof rawMsg === 'string' ? rawMsg : '';
        const text: string = message !== '' ? message : (code !== '' ? code : fallback + '（HTTP ' + resp.status + '）');
        return new StorageApiError(resp.status, code, text);
      }
    } catch (e) {
      // 非 JSON（例如网关错误页）
    }
    return new StorageApiError(resp.status, '', fallback + '（HTTP ' + resp.status + '）');
  }

  static errorMessage(resp: StorageResponse, fallback: string): string {
    return StorageClient.makeError(resp, fallback).message;
  }
}

export class StorageApiError extends Error {
  status: number = 0;
  code: string = '';

  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export class DownloadResult {
  bytes: Uint8Array = new Uint8Array(0);
  sha256: string = '';
  rev: number = 0;
}

// ============================================================================
// PR #24（Phase 4 Slice 2）：分块上传 / 断点续传 / 更新冲突 / 版本历史
// ============================================================================

export interface UploadSessionInfo {
  uploadId: string;
  chunkSize: number;
  totalChunks: number;
  uploadedIndices: number[];
}

export interface VersionMeta {
  rev: number;
  size: number;
  sha256: string;
  updatedAt: string;
}

export interface VersionListPayload {
  versions: VersionMeta[];
}

export class UploadConflictError extends Error {
  constructor() {
    super('文件已被其他设备修改（版本冲突）');
  }
}

// 未完成上传会话轻量持久化（中断/重启后继续增量上传）
export const UPLOAD_SESSION_KEY: string = 'gnx_upload_sessions';

export class UploadSessionRecord {
  key: string = '';
  uploadId: string = '';

  constructor(key: string, uploadId: string) {
    this.key = key;
    this.uploadId = uploadId;
  }
}

export class UploadSessionStore {
  static load(): UploadSessionRecord[] {
    const text: string | undefined = AppStorage.get<string>(UPLOAD_SESSION_KEY);
    if (text === undefined || text === '') {
      return [];
    }
    try {
      return JSON.parse(text) as UploadSessionRecord[];
    } catch (e) {
      return [];
    }
  }

  static get(key: string): string {
    for (const r of UploadSessionStore.load()) {
      if (r.key === key) {
        return r.uploadId;
      }
    }
    return '';
  }

  static set(key: string, uploadId: string): void {
    const list: UploadSessionRecord[] = UploadSessionStore.load();
    let found: boolean = false;
    for (const r of list) {
      if (r.key === key) {
        r.uploadId = uploadId;
        found = true;
      }
    }
    if (!found) {
      list.push(new UploadSessionRecord(key, uploadId));
    }
    ReliableStore.setString(UPLOAD_SESSION_KEY, JSON.stringify(list));
  }

  static remove(key: string): void {
    const rest: UploadSessionRecord[] = [];
    for (const r of UploadSessionStore.load()) {
      if (r.key !== key) {
        rest.push(r);
      }
    }
    ReliableStore.setString(UPLOAD_SESSION_KEY, JSON.stringify(rest));
  }
}

class InitUploadBody {
  name: string = '';
  mimeType: string = '';
  totalSize: number = 0;
  chunkSize: number = 0;
  expectedSha256: string = '';
  fileId: string = '';
  baseRev: number = -1;
}

export class StorageClientChunked {
  // 初始化分块上传会话（fileId/baseRev 存在时表示更新已有文件）
  static async initUpload(name: string, mimeType: string, totalSize: number, chunkSize: number,
    expectedSha256: string, fileId: string = '', baseRev: number = -1): Promise<UploadSessionInfo> {
    const initBody: InitUploadBody = new InitUploadBody();
    initBody.name = name;
    initBody.mimeType = mimeType;
    initBody.totalSize = totalSize;
    initBody.chunkSize = chunkSize;
    initBody.expectedSha256 = expectedSha256;
    initBody.fileId = fileId;
    initBody.baseRev = baseRev;
    const body: string = JSON.stringify(initBody);
    const resp: StorageResponse = await StorageClient.transportSend('POST', '/files/uploads',
      { 'Content-Type': 'application/json' }, encodeUtf8(body));
    if (resp.status !== 201) {
      throw StorageClient.makeError(resp, '初始化上传失败');
    }
    return StorageClientChunked.parseSession(resp.bodyText);
  }

  static async getUpload(uploadId: string): Promise<UploadSessionInfo> {
    const resp: StorageResponse = await StorageClient.transportSend('GET',
      '/files/uploads/' + encodeURIComponent(uploadId), {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '查询上传进度失败');
    }
    return StorageClientChunked.parseSession(resp.bodyText);
  }

  static async putChunk(uploadId: string, index: number, bytes: Uint8Array): Promise<void> {
    const chunkSha: string = await sha256Hex(bytes);
    const resp: StorageResponse = await StorageClient.transportSend('PUT',
      '/files/uploads/' + encodeURIComponent(uploadId) + '/chunks/' + index,
      { 'Content-Type': 'application/octet-stream', 'X-Chunk-Sha256': chunkSha }, bytes);
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '分片上传失败');
    }
  }

  static async complete(uploadId: string): Promise<FileMeta> {
    const resp: StorageResponse = await StorageClient.transportSend('POST',
      '/files/uploads/' + encodeURIComponent(uploadId) + '/complete',
      { 'Content-Type': 'application/json' }, encodeUtf8('{}'));
    if (resp.status === 409) {
      throw new UploadConflictError();
    }
    if (resp.status !== 201) {
      throw StorageClient.makeError(resp, '完成上传失败');
    }
    const meta: FileMeta = JSON.parse(resp.bodyText) as FileMeta;
    return meta;
  }

  static async cancel(uploadId: string): Promise<void> {
    await StorageClient.transportSend('DELETE', '/files/uploads/' + encodeURIComponent(uploadId), {});
  }

  // 断点续传键：名称/大小/内容摘要/baseRev 共同定位同一次上传意图，
  // 避免等长内容修改或不同 baseRev 复用旧会话导致哈希/版本错乱
  static sessionKeyFor(name: string, size: number, sha: string, fileId: string, baseRev: number): string {
    return name + '|' + size + '|' + sha + '|' + fileId + '|' + baseRev;
  }

  // 流式分块上传：先流式算全量 SHA-256；断点续传只补缺失分片；完成时服务端复核哈希
  static async uploadStream(stream: FileStream, chunkSize: number = 512 * 1024,
    fileId: string = '', baseRev: number = -1): Promise<FileMeta> {
    if (stream.size <= 0) {
      throw new Error('暂不支持空文件上传');
    }
    // 1) 流式摘要（不把整文件拉进内存）
    const hash: Sha256Stream = new Sha256Stream();
    let offset: number = 0;
    while (offset < stream.size) {
      const chunk: Uint8Array = await stream.read(offset, chunkSize);
      if (chunk.length === 0) {
        break;
      }
      await hash.update(chunk);
      offset += chunk.length;
    }
    const sha: string = await hash.digest();
    const sessionKey: string = StorageClientChunked.sessionKeyFor(stream.name, stream.size, sha, fileId, baseRev);

    // 2) 复用未完成会话（断点续传）；会话失效或分片大小不一致则重新初始化
    let info: UploadSessionInfo | null = null;
    const savedId: string = UploadSessionStore.get(sessionKey);
    if (savedId !== '') {
      try {
        const existing: UploadSessionInfo = await StorageClientChunked.getUpload(savedId);
        info = existing.chunkSize === chunkSize ? existing : null;
      } catch (e) {
        info = null;
      }
    }
    if (info === null) {
      info = await StorageClientChunked.initUpload(stream.name, stream.mimeType, stream.size,
        chunkSize, sha, fileId, baseRev);
    }
    UploadSessionStore.set(sessionKey, info.uploadId);

    // 3) 只补传缺失分片
    const uploaded: number[] = info.uploadedIndices;
    for (let i = 0; i < info.totalChunks; i++) {
      if (uploaded.indexOf(i) >= 0) {
        continue;
      }
      const chunk: Uint8Array = await stream.read(i * info.chunkSize, info.chunkSize);
      await StorageClientChunked.putChunk(info.uploadId, i, chunk);
    }

    // 4) 完成并校验回执；终止性失败清理本地会话（HASH_MISMATCH 时尽力释放服务端分片）
    try {
      const meta: FileMeta = await StorageClientChunked.complete(info.uploadId);
      UploadSessionStore.remove(sessionKey);
      if (meta.sha256.toLowerCase() !== sha) {
        throw new Error('服务端回执哈希与本地不一致，已中止');
      }
      return meta;
    } catch (err) {
      const msg: string = (err as Error).message;
      const apiCode: string = err instanceof StorageApiError ? err.code : '';
      const isHashMismatch: boolean = apiCode === 'HASH_MISMATCH' || msg.indexOf('HASH_MISMATCH') >= 0
        || msg.indexOf('SHA-256 mismatch') >= 0;
      const terminal: boolean = err instanceof UploadConflictError || isHashMismatch
        || apiCode === 'NOT_FOUND' || msg.indexOf('NOT_FOUND') >= 0 || msg.indexOf('版本冲突') >= 0;
      if (terminal) {
        UploadSessionStore.remove(sessionKey);
        if (isHashMismatch) {
          try {
            await StorageClientChunked.cancel(info.uploadId);
          } catch (e) {
            // 释放失败不覆盖原始错误
          }
        }
      }
      throw err as Error;
    }
  }

  static async listVersions(id: string): Promise<VersionMeta[]> {
    const resp: StorageResponse = await StorageClient.transportSend('GET',
      '/files/' + encodeURIComponent(id) + '/versions', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '获取版本历史失败');
    }
    const payload: VersionListPayload = JSON.parse(resp.bodyText) as VersionListPayload;
    const out: VersionMeta[] = [];
    for (const v of payload.versions) {
      out.push({
        rev: typeof v.rev === 'number' ? v.rev : 0,
        size: typeof v.size === 'number' ? v.size : 0,
        sha256: typeof v.sha256 === 'string' ? v.sha256 : '',
        updatedAt: typeof v.updatedAt === 'string' ? v.updatedAt : ''
      } as VersionMeta);
    }
    return out;
  }

  static async downloadVersion(id: string, rev: number): Promise<DownloadResult> {
    const resp: StorageResponse = await StorageClient.transportSend('GET',
      '/files/' + encodeURIComponent(id) + '/versions/' + rev + '/content', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '下载历史版本失败');
    }
    const expected: string = (resp.headers['x-file-sha256'] !== undefined
      ? resp.headers['x-file-sha256'] : '').toLowerCase();
    const actual: string = await sha256Hex(resp.bodyBytes);
    if (expected === '' || expected !== actual) {
      throw new Error('版本文件校验失败（SHA-256 不一致），已拒绝保存');
    }
    const out: DownloadResult = new DownloadResult();
    out.bytes = resp.bodyBytes;
    out.sha256 = actual;
    out.rev = rev;
    return out;
  }

  private static parseSession(text: string): UploadSessionInfo {
    const raw: UploadSessionInfo = JSON.parse(text) as UploadSessionInfo;
    const out: UploadSessionInfo = {
      uploadId: typeof raw.uploadId === 'string' ? raw.uploadId : '',
      chunkSize: typeof raw.chunkSize === 'number' ? raw.chunkSize : 0,
      totalChunks: typeof raw.totalChunks === 'number' ? raw.totalChunks : 0,
      uploadedIndices: raw.uploadedIndices instanceof Array ? raw.uploadedIndices : []
    };
    return out;
  }
}

function encodeUtf8(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}
