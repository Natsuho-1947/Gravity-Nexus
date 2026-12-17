/**
 * 跨端剪贴板 SSE (`GET /clipboard/events`) 实时事件流客户端：
 *
 * - 平时挂起单条流式 HTTP 长连接（40s 服务端 `: ping` 保活），零高频 GET 轮询；
 * - Mac 推送新条目时通过 `dataReceive` 实时回调百毫秒内下发到 Fold S；
 * - 支持断线指数退避重连（2s → 4s → 8s → 15s → 30s）及切配置即时重连。
 */
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ThemeStore } from '../model/ThemeStore';
import { ClipboardClient, ClipboardSnapshot } from './ClipboardClient';

export const KEY_CLIPBOARD_SSE_CONNECTED = 'gnx_clipboard_sse_connected';

export interface ClipboardSseEvent {
  event: string;
  snapshot: ClipboardSnapshot;
}

export class ClipboardSseParser {
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private buffer: string = '';
  private currentEvent: string = 'message';
  private dataLines: string[] = [];

  reset(): void {
    this.decoder = util.TextDecoder.create('utf-8');
    this.buffer = '';
    this.currentEvent = 'message';
    this.dataLines = [];
  }

  feedBuffer(chunk: ArrayBuffer): ClipboardSseEvent[] {
    return this.feedBytes(new Uint8Array(chunk));
  }

  feedBytes(chunk: Uint8Array): ClipboardSseEvent[] {
    if (chunk.length === 0) {
      return [];
    }
    const text: string = this.decoder.decodeToString(chunk, { stream: true });
    if (text === '') {
      return [];
    }
    this.buffer += text;
    return this.drainLines();
  }

  private drainLines(): ClipboardSseEvent[] {
    const out: ClipboardSseEvent[] = [];
    let nlIdx: number = this.buffer.indexOf('\n');
    while (nlIdx >= 0) {
      let line: string = this.buffer.substring(0, nlIdx);
      this.buffer = this.buffer.substring(nlIdx + 1);
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      const ev: ClipboardSseEvent | null = this.processLine(line);
      if (ev !== null) {
        out.push(ev);
      }
      nlIdx = this.buffer.indexOf('\n');
    }
    return out;
  }

  private processLine(line: string): ClipboardSseEvent | null {
    if (line === '') {
      if (this.dataLines.length === 0) {
        this.currentEvent = 'message';
        return null;
      }
      const evtName: string = this.currentEvent;
      const jsonText: string = this.dataLines.join('\n');
      this.currentEvent = 'message';
      this.dataLines = [];
      try {
        const snap: ClipboardSnapshot = ClipboardClient.parseSnapshotJson(jsonText);
        return { event: evtName, snapshot: snap };
      } catch (e) {
        return null;
      }
    }

    if (line.startsWith(':')) {
      return null;
    }
    if (line.startsWith('event:')) {
      const name: string = line.substring(6).trim();
      this.currentEvent = name === '' ? 'message' : name;
      return null;
    }
    if (line.startsWith('data:')) {
      let payload: string = line.substring(5);
      if (payload.startsWith(' ')) {
        payload = payload.substring(1);
      }
      this.dataLines.push(payload);
      return null;
    }
    return null;
  }
}

export type ClipboardSnapshotListener = (snapshot: ClipboardSnapshot) => void;

export class ClipboardSseManager {
  private static activeReq: http.HttpRequest | null = null;
  private static reconnectTimer: number = -1;
  private static generation: number = 0;
  private static running: boolean = false;
  private static backoffMs: number = 2000;
  private static listener: ClipboardSnapshotListener | null = null;

  static isConnected(): boolean {
    return AppStorage.get<boolean>(KEY_CLIPBOARD_SSE_CONNECTED) === true;
  }

  static setListener(cb: ClipboardSnapshotListener | null): void {
    ClipboardSseManager.listener = cb;
  }

  static start(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      ClipboardSseManager.stop();
      return;
    }
    if (ClipboardSseManager.running) {
      return;
    }
    ClipboardSseManager.running = true;
    ClipboardSseManager.backoffMs = 2000;
    ClipboardSseManager.generation += 1;
    ClipboardSseManager.connectLoop(ClipboardSseManager.generation);
  }

  static stop(): void {
    ClipboardSseManager.running = false;
    ClipboardSseManager.generation += 1;
    AppStorage.setOrCreate<boolean>(KEY_CLIPBOARD_SSE_CONNECTED, false);
    if (ClipboardSseManager.reconnectTimer >= 0) {
      clearTimeout(ClipboardSseManager.reconnectTimer);
      ClipboardSseManager.reconnectTimer = -1;
    }
    if (ClipboardSseManager.activeReq !== null) {
      try {
        ClipboardSseManager.activeReq.destroy();
      } catch (e) {
        // 忽略已销毁句柄
      }
      ClipboardSseManager.activeReq = null;
    }
  }

  static restart(): void {
    ClipboardSseManager.stop();
    ClipboardSseManager.start();
  }

  static reconnectIfDisconnected(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      return;
    }
    if (!ClipboardSseManager.running) {
      ClipboardSseManager.start();
      return;
    }
    if (!ClipboardSseManager.isConnected() && ClipboardSseManager.activeReq === null) {
      ClipboardSseManager.backoffMs = 2000;
      if (ClipboardSseManager.reconnectTimer >= 0) {
        clearTimeout(ClipboardSseManager.reconnectTimer);
        ClipboardSseManager.reconnectTimer = -1;
      }
      ClipboardSseManager.connectLoop(ClipboardSseManager.generation);
    }
  }

  private static connectLoop(gen: number): void {
    if (!ClipboardSseManager.running || gen !== ClipboardSseManager.generation) {
      return;
    }
    if (!ThemeStore.clipboardSyncEnabled()) {
      ClipboardSseManager.stop();
      return;
    }

    const baseUrl: string = ThemeStore.serverUrl();
    const token: string = ThemeStore.serverToken();
    if (baseUrl.trim() === '') {
      ClipboardSseManager.scheduleReconnect(gen);
      return;
    }

    const req: http.HttpRequest = http.createHttp();
    ClipboardSseManager.activeReq = req;
    const parser = new ClipboardSseParser();
    let httpOk: boolean = true;

    req.on('headersReceive', (headersObj: Object) => {
      if (gen !== ClipboardSseManager.generation) {
        return;
      }
      // headersReceive 不一定带状态码，具体结果由 requestInStream 返回码兜底
      if (headersObj === null) {
        httpOk = false;
      }
    });

    req.on('dataReceive', (chunk: ArrayBuffer) => {
      if (!ClipboardSseManager.running || gen !== ClipboardSseManager.generation || !httpOk) {
        return;
      }
      const events: ClipboardSseEvent[] = parser.feedBuffer(chunk);
      if (events.length > 0) {
        ClipboardSseManager.backoffMs = 2000;
        AppStorage.setOrCreate<boolean>(KEY_CLIPBOARD_SSE_CONNECTED, true);
        for (const ev of events) {
          if (ClipboardSseManager.listener !== null) {
            ClipboardSseManager.listener(ev.snapshot);
          }
        }
      }
    });

    const headers: Record<string, string> = {
      'Accept': 'text/event-stream',
      'Cache-Control': 'no-cache',
      'Authorization': 'Bearer ' + token
    };

    req.requestInStream(baseUrl + '/clipboard/events', {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false,
      connectTimeout: 8000,
      readTimeout: 0
    }).then((code: number) => {
      if (ClipboardSseManager.activeReq === req) {
        ClipboardSseManager.activeReq = null;
      }
      try {
        req.destroy();
      } catch (e) {
        // ignore
      }
      if (gen !== ClipboardSseManager.generation) {
        return;
      }
      if (code !== 200) {
        httpOk = false;
      }
      AppStorage.setOrCreate<boolean>(KEY_CLIPBOARD_SSE_CONNECTED, false);
      ClipboardSseManager.scheduleReconnect(gen);
    }).catch((_err: BusinessError) => {
      if (ClipboardSseManager.activeReq === req) {
        ClipboardSseManager.activeReq = null;
      }
      try {
        req.destroy();
      } catch (e) {
        // ignore
      }
      if (gen !== ClipboardSseManager.generation) {
        return;
      }
      AppStorage.setOrCreate<boolean>(KEY_CLIPBOARD_SSE_CONNECTED, false);
      ClipboardSseManager.scheduleReconnect(gen);
    });
  }

  private static scheduleReconnect(gen: number): void {
    if (!ClipboardSseManager.running || gen !== ClipboardSseManager.generation) {
      return;
    }
    if (!ThemeStore.clipboardSyncEnabled()) {
      ClipboardSseManager.stop();
      return;
    }
    const waitMs: number = ClipboardSseManager.backoffMs;
    ClipboardSseManager.backoffMs = Math.min(30000, waitMs * 2);
    if (ClipboardSseManager.reconnectTimer >= 0) {
      clearTimeout(ClipboardSseManager.reconnectTimer);
    }
    ClipboardSseManager.reconnectTimer = setTimeout(() => {
      ClipboardSseManager.reconnectTimer = -1;
      ClipboardSseManager.connectLoop(gen);
    }, waitMs);
  }
}
