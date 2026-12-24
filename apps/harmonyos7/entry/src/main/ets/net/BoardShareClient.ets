/**
 * 临时画板分享 HTTP 客户端（复用 StorageClient.transportSend，零额外 TLS/鉴权逻辑）。
 *
 * - POST   /shares                           创建临时分享包（快照引用文件/图片/音频 + 可选密码 + TTL）
 * - GET    /shares/:id/meta                  读取公开元数据（不含载荷/密码哈希）
 * - POST   /shares/:id/open                  校验密码并读取完整画板包与随包文件清单
 * - GET    /shares/:id/files/:fileId/content 下载随包文件快照字节
 * - POST   /shares/:id/restore-files         将随包快照补回文件库（供「保存到我的笔记」）
 * - DELETE /shares/:id                       立即销毁分享包及快照
 */
import { util } from '@kit.ArkTS';
import { MindBoardPack, parseBoardPack } from '../model/NoteBoardModel';
import { StorageClient, StorageResponse } from './StorageClient';

export interface ShareBundledFile {
  fileId: string;
  name: string;
  mimeType: string;
  size: number;
  sha256: string;
}

export interface BoardShareMeta {
  id: string;
  title: string;
  hasPassword: boolean;
  ttlHours: number;
  expiresAt: string;
  recipientIds: string[];
  nodeCount: number;
  edgeCount: number;
  fileCount: number;
  bundledFiles: ShareBundledFile[];
  missingFileIds: string[];
  createdAt: string;
}

export interface BoardShareOpenResult {
  ok: boolean;
  status: number;
  errorCode: string;
  errorMessage: string;
  meta: BoardShareMeta | null;
  pack: MindBoardPack | null;
  files: ShareBundledFile[];
}

export interface BoardShareRestoredRef {
  fileId: string;
  name: string;
  mime: string;
  size: number;
  sha256: string;
}

export interface BoardShareRestoreResult {
  ok: boolean;
  restoredCount: number;
  mapping: Map<string, BoardShareRestoredRef>;
  errorMessage: string;
}

interface RawShareFile {
  fileId?: string;
  name?: string;
  mimeType?: string;
  size?: number;
  sha256?: string;
}

interface RawShareMeta {
  id?: string;
  title?: string;
  hasPassword?: boolean;
  ttlHours?: number;
  expiresAt?: string | null;
  recipientIds?: string[];
  nodeCount?: number;
  edgeCount?: number;
  fileCount?: number;
  bundledFiles?: RawShareFile[];
  missingFileIds?: string[];
  createdAt?: string;
}

interface RawShareOpenResp {
  meta?: RawShareMeta;
  pack?: Object;
  files?: RawShareFile[];
}

interface RawRestoredRef {
  fileId?: string;
  name?: string;
  mime?: string;
  size?: number;
  sha256?: string;
}

interface RawRestoreResp {
  restoredCount?: number;
  mapping?: Record<string, RawRestoredRef>;
}

interface RawErrDetail {
  code?: string;
  message?: string;
}

interface RawErrBody {
  error?: RawErrDetail;
}

interface CreateShareWireBody {
  title: string;
  password: string;
  ttlHours: number;
  recipientIds: string[];
  pack: Object;
}

interface OpenShareWireBody {
  password: string;
}

function encodeUtf8(text: string): Uint8Array {
  const encoder: util.TextEncoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

function normalizeBundledFiles(raw: RawShareFile[] | undefined): ShareBundledFile[] {
  const out: ShareBundledFile[] = [];
  if (raw === undefined || !(raw instanceof Array)) {
    return out;
  }
  for (const f of raw) {
    if (f === undefined || f === null || typeof f.fileId !== 'string' || f.fileId === '') {
      continue;
    }
    out.push({
      fileId: f.fileId,
      name: typeof f.name === 'string' && f.name !== '' ? f.name : f.fileId,
      mimeType: typeof f.mimeType === 'string' && f.mimeType !== '' ? f.mimeType : 'application/octet-stream',
      size: typeof f.size === 'number' && f.size >= 0 ? f.size : 0,
      sha256: typeof f.sha256 === 'string' ? f.sha256 : ''
    });
  }
  return out;
}

function normalizeShareMeta(raw: RawShareMeta | undefined | null): BoardShareMeta {
  const src: RawShareMeta = raw !== undefined && raw !== null ? raw : {};
  const recipients: string[] = [];
  if (src.recipientIds instanceof Array) {
    for (const r of src.recipientIds) {
      if (typeof r === 'string' && r.trim() !== '') {
        recipients.push(r.trim());
      }
    }
  }
  const missing: string[] = [];
  if (src.missingFileIds instanceof Array) {
    for (const m of src.missingFileIds) {
      if (typeof m === 'string' && m.trim() !== '') {
        missing.push(m.trim());
      }
    }
  }
  const bundled: ShareBundledFile[] = normalizeBundledFiles(src.bundledFiles);
  return {
    id: typeof src.id === 'string' ? src.id : '',
    title: typeof src.title === 'string' ? src.title : '',
    hasPassword: src.hasPassword === true,
    ttlHours: typeof src.ttlHours === 'number' ? src.ttlHours : 0,
    expiresAt: typeof src.expiresAt === 'string' ? src.expiresAt : '',
    recipientIds: recipients,
    nodeCount: typeof src.nodeCount === 'number' ? src.nodeCount : 0,
    edgeCount: typeof src.edgeCount === 'number' ? src.edgeCount : 0,
    fileCount: typeof src.fileCount === 'number' ? src.fileCount : bundled.length,
    bundledFiles: bundled,
    missingFileIds: missing,
    createdAt: typeof src.createdAt === 'string' ? src.createdAt : ''
  };
}

function extractErrorCode(bodyText: string): string {
  try {
    const parsed: RawErrBody = JSON.parse(bodyText) as RawErrBody;
    if (parsed.error !== undefined && typeof parsed.error.code === 'string') {
      return parsed.error.code;
    }
  } catch (_e) {
    // ignore parse failure
  }
  return '';
}

function extractErrorMessage(bodyText: string, fallback: string): string {
  try {
    const parsed: RawErrBody = JSON.parse(bodyText) as RawErrBody;
    if (parsed.error !== undefined && typeof parsed.error.message === 'string' && parsed.error.message !== '') {
      return parsed.error.message;
    }
  } catch (_e) {
    // ignore parse failure
  }
  return fallback;
}

export class BoardShareClient {
  static async create(
    title: string,
    pack: MindBoardPack,
    password: string,
    ttlHours: number,
    recipientIds: string[]
  ): Promise<BoardShareMeta> {
    const bodyObj: CreateShareWireBody = {
      title: title.trim(),
      password: password,
      ttlHours: ttlHours > 0 ? ttlHours : 0,
      recipientIds: recipientIds,
      pack: pack as Object
    };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const bytes: Uint8Array = encodeUtf8(JSON.stringify(bodyObj));
    const resp: StorageResponse = await StorageClient.transportSend('POST', '/shares', headers, bytes);
    if (resp.status !== 201 && resp.status !== 200) {
      throw StorageClient.makeError(resp, '创建分享包失败');
    }
    let raw: RawShareMeta;
    try {
      raw = JSON.parse(resp.bodyText) as RawShareMeta;
    } catch (_e) {
      throw new Error('服务端返回了无效的分享响应');
    }
    return normalizeShareMeta(raw);
  }

  static async getMeta(shareId: string): Promise<BoardShareMeta | null> {
    const resp: StorageResponse = await StorageClient.transportSend(
      'GET',
      '/shares/' + encodeURIComponent(shareId) + '/meta',
      {}
    );
    if (resp.status === 410 || resp.status === 404) {
      return null;
    }
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '读取分享状态失败');
    }
    try {
      const raw: RawShareMeta = JSON.parse(resp.bodyText) as RawShareMeta;
      return normalizeShareMeta(raw);
    } catch (_e) {
      throw new Error('服务端返回了无效的分享元数据');
    }
  }

  static async open(shareId: string, password: string): Promise<BoardShareOpenResult> {
    const bodyObj: OpenShareWireBody = {
      password: password
    };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const bytes: Uint8Array = encodeUtf8(JSON.stringify(bodyObj));
    const resp: StorageResponse = await StorageClient.transportSend(
      'POST',
      '/shares/' + encodeURIComponent(shareId) + '/open',
      headers,
      bytes
    );
    if (resp.status !== 200) {
      const code: string = extractErrorCode(resp.bodyText);
      let msg: string = extractErrorMessage(resp.bodyText, '打开分享失败');
      if (resp.status === 403 || code === 'INVALID_PASSWORD') {
        msg = '密码不正确，请重试';
      } else if (resp.status === 410 || resp.status === 404 || code === 'SHARE_EXPIRED' || code === 'SHARE_NOT_FOUND') {
        msg = '该分享已到期并自动销毁';
      }
      return {
        ok: false,
        status: resp.status,
        errorCode: code,
        errorMessage: msg,
        meta: null,
        pack: null,
        files: []
      };
    }
    let raw: RawShareOpenResp;
    try {
      raw = JSON.parse(resp.bodyText) as RawShareOpenResp;
    } catch (_e) {
      return {
        ok: false,
        status: 502,
        errorCode: 'INVALID_RESPONSE',
        errorMessage: '服务端返回了无效的分享数据',
        meta: null,
        pack: null,
        files: []
      };
    }
    const meta: BoardShareMeta = normalizeShareMeta(raw.meta);
    let pack: MindBoardPack | null = null;
    if (raw.pack !== undefined && raw.pack !== null) {
      pack = parseBoardPack(JSON.stringify(raw.pack));
    }
    if (pack === null) {
      return {
        ok: false,
        status: 422,
        errorCode: 'INVALID_PACK',
        errorMessage: '分享包数据已损坏',
        meta: meta,
        pack: null,
        files: []
      };
    }
    const files: ShareBundledFile[] = normalizeBundledFiles(raw.files);
    return {
      ok: true,
      status: 200,
      errorCode: '',
      errorMessage: '',
      meta: meta,
      pack: pack,
      files: files
    };
  }

  static async downloadBundledFile(shareId: string, fileId: string, password: string): Promise<Uint8Array> {
    const headers: Record<string, string> = {};
    if (password !== '') {
      headers['X-Share-Password'] = encodeURIComponent(password);
      headers['X-Share-Password-Encoding'] = 'uri';
    }
    const resp: StorageResponse = await StorageClient.transportSend(
      'GET',
      '/shares/' + encodeURIComponent(shareId) + '/files/' + encodeURIComponent(fileId) + '/content',
      headers
    );
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '读取随包附件失败');
    }
    return resp.bodyBytes;
  }

  static async restoreFiles(shareId: string, password: string): Promise<BoardShareRestoreResult> {
    const bodyObj: OpenShareWireBody = {
      password: password
    };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const bytes: Uint8Array = encodeUtf8(JSON.stringify(bodyObj));
    const resp: StorageResponse = await StorageClient.transportSend(
      'POST',
      '/shares/' + encodeURIComponent(shareId) + '/restore-files',
      headers,
      bytes
    );
    const map: Map<string, BoardShareRestoredRef> = new Map<string, BoardShareRestoredRef>();
    if (resp.status !== 200) {
      return {
        ok: false,
        restoredCount: 0,
        mapping: map,
        errorMessage: extractErrorMessage(resp.bodyText, '恢复随包文件失败')
      };
    }
    let raw: RawRestoreResp;
    try {
      raw = JSON.parse(resp.bodyText) as RawRestoreResp;
    } catch (_e) {
      return {
        ok: false,
        restoredCount: 0,
        mapping: map,
        errorMessage: '服务端返回了无效的恢复结果'
      };
    }
    if (raw.mapping !== undefined && raw.mapping !== null) {
      const keys: string[] = Object.keys(raw.mapping);
      for (const k of keys) {
        const ref: RawRestoredRef | undefined = raw.mapping[k];
        if (ref !== undefined && ref !== null && typeof ref.fileId === 'string' && ref.fileId !== '') {
          map.set(k, {
            fileId: ref.fileId,
            name: typeof ref.name === 'string' ? ref.name : k,
            mime: typeof ref.mime === 'string' ? ref.mime : 'application/octet-stream',
            size: typeof ref.size === 'number' ? ref.size : 0,
            sha256: typeof ref.sha256 === 'string' ? ref.sha256 : ''
          });
        }
      }
    }
    return {
      ok: true,
      restoredCount: typeof raw.restoredCount === 'number' ? raw.restoredCount : 0,
      mapping: map,
      errorMessage: ''
    };
  }

  static async destroy(shareId: string): Promise<boolean> {
    const resp: StorageResponse = await StorageClient.transportSend(
      'DELETE',
      '/shares/' + encodeURIComponent(shareId),
      {}
    );
    return resp.status === 200 || resp.status === 404 || resp.status === 410;
  }
}
