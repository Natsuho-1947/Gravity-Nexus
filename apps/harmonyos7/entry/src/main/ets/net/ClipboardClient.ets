/**
 * 跨端剪贴板同步 HTTP 客户端（复用 StorageClient.transportSend 与 StorageTransportHook）。
 *
 * - GET    /clipboard
 * - POST   /clipboard
 * - DELETE /clipboard
 */
import { util } from '@kit.ArkTS';
import { StorageClient, StorageResponse } from './StorageClient';

export interface ClipboardEntry {
  id: string;
  rev: number;
  kind: string;
  text: string;
  sha256: string;
  sourceDevice: string;
  sourcePlatform: string;
  createdAt: string;
  expiresAt: string;
}

export interface ClipboardSnapshot {
  rev: number;
  latest: ClipboardEntry | null;
  history: ClipboardEntry[];
}

export interface ClipboardPushResult {
  ok: boolean;
  deduplicated: boolean;
  rev: number;
  latest: ClipboardEntry | null;
  history: ClipboardEntry[];
}

interface ClipboardPushPayload {
  text: string;
  sourceDevice: string;
  sourcePlatform: string;
  retentionMinutes: number;
}

interface RawClipboardSnapshot {
  rev?: number;
  latest?: ClipboardEntry | null;
  history?: ClipboardEntry[];
}

interface RawClipboardPushResult {
  ok?: boolean;
  deduplicated?: boolean;
  rev?: number;
  latest?: ClipboardEntry | null;
  history?: ClipboardEntry[];
}

function encodeUtf8(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

export class ClipboardClient {
  static async fetch(): Promise<ClipboardSnapshot> {
    const resp: StorageResponse = await StorageClient.transportSend('GET', '/clipboard', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '读取云端剪贴板失败');
    }
    const raw: RawClipboardSnapshot = JSON.parse(resp.bodyText) as RawClipboardSnapshot;
    return ClipboardClient.normalizeSnapshot(raw);
  }

  static async pushText(
    text: string,
    sourceDevice: string,
    retentionMinutes: number
  ): Promise<ClipboardPushResult> {
    const bodyObj: ClipboardPushPayload = {
      text: text,
      sourceDevice: sourceDevice,
      sourcePlatform: 'harmonyos',
      retentionMinutes: retentionMinutes
    };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const bytes: Uint8Array = encodeUtf8(JSON.stringify(bodyObj));
    const resp: StorageResponse = await StorageClient.transportSend('POST', '/clipboard', headers, bytes);
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '上传剪贴板失败');
    }
    const raw: RawClipboardPushResult = JSON.parse(resp.bodyText) as RawClipboardPushResult;
    const snap: ClipboardSnapshot = ClipboardClient.normalizeSnapshot({
      rev: raw.rev,
      latest: raw.latest,
      history: raw.history
    });
    return {
      ok: raw.ok !== false,
      deduplicated: raw.deduplicated === true,
      rev: snap.rev,
      latest: snap.latest,
      history: snap.history
    };
  }

  static async clear(): Promise<ClipboardSnapshot> {
    const resp: StorageResponse = await StorageClient.transportSend('DELETE', '/clipboard', {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '清空云端剪贴板失败');
    }
    const raw: RawClipboardSnapshot = JSON.parse(resp.bodyText) as RawClipboardSnapshot;
    return ClipboardClient.normalizeSnapshot(raw);
  }

  static parseSnapshotJson(jsonText: string): ClipboardSnapshot {
    const raw: RawClipboardSnapshot = JSON.parse(jsonText) as RawClipboardSnapshot;
    return ClipboardClient.normalizeSnapshot(raw);
  }

  private static normalizeSnapshot(raw: RawClipboardSnapshot): ClipboardSnapshot {
    const hist: ClipboardEntry[] = [];
    if (raw.history instanceof Array) {
      for (const item of raw.history) {
        const clean: ClipboardEntry | null = ClipboardClient.normalizeEntry(item);
        if (clean !== null) {
          hist.push(clean);
        }
      }
    }
    const latestClean: ClipboardEntry | null = raw.latest !== undefined && raw.latest !== null
      ? ClipboardClient.normalizeEntry(raw.latest) : null;
    return {
      rev: typeof raw.rev === 'number' ? raw.rev : 0,
      latest: latestClean,
      history: hist
    };
  }

  private static normalizeEntry(raw: ClipboardEntry): ClipboardEntry | null {
    if (typeof raw.text !== 'string' || typeof raw.sha256 !== 'string') {
      return null;
    }
    return {
      id: typeof raw.id === 'string' ? raw.id : '',
      rev: typeof raw.rev === 'number' ? raw.rev : 0,
      kind: typeof raw.kind === 'string' ? raw.kind : 'text',
      text: raw.text,
      sha256: raw.sha256,
      sourceDevice: typeof raw.sourceDevice === 'string' ? raw.sourceDevice : 'Unknown',
      sourcePlatform: typeof raw.sourcePlatform === 'string' ? raw.sourcePlatform : 'unknown',
      createdAt: typeof raw.createdAt === 'string' ? raw.createdAt : '',
      expiresAt: typeof raw.expiresAt === 'string' ? raw.expiresAt : ''
    };
  }
}
