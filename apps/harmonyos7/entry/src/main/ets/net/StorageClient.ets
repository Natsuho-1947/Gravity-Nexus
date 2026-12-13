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
import { sha256Hex } from '../util/Sha256';
import { util } from '@kit.ArkTS';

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

  static async list(): Promise<FileMeta[]> {
    const resp: StorageResponse = await StorageClient.transport().send('GET', '/files', {});
    if (resp.status !== 200) {
      throw new Error(StorageClient.errorMessage(resp, '获取文件列表失败'));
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
      throw new Error(StorageClient.errorMessage(resp, '上传失败'));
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
      throw new Error(StorageClient.errorMessage(resp, '下载失败'));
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
      throw new Error(StorageClient.errorMessage(resp, '删除失败'));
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

  // 服务端统一错误信封 { error: { code, message } } → 可读文案（离线等异常由调用方兜底）
  static errorMessage(resp: StorageResponse, fallback: string): string {
    try {
      const body: Object = JSON.parse(resp.bodyText) as Object;
      const err: Object = (body as Record<string, Object>)['error'];
      if (err !== undefined) {
        const code: string = String((err as Record<string, string>)['code']);
        const message: string = String((err as Record<string, string>)['message']);
        return message !== '' ? message : code;
      }
    } catch (e) {
      // 非 JSON（例如网关错误页）
    }
    return fallback + '（HTTP ' + resp.status + '）';
  }
}

export class DownloadResult {
  bytes: Uint8Array = new Uint8Array(0);
  sha256: string = '';
  rev: number = 0;
}
