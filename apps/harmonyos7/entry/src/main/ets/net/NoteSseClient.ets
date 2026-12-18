/**
 * 多端笔记 SSE (`GET /notes/events`) 实时事件流客户端：
 *
 * - 平时挂起单条流式 HTTP 长连接（40s 服务端 `: ping` 保活），零高频轮询；
 * - Mac 端 / OpenClaw 新增、修改或删除笔记时即时下发到 Fold S 瀑布流。
 */
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ThemeStore } from '../model/ThemeStore';
import { NoteClient, NoteListPayload, NoteRecord } from './NoteClient';

export const KEY_NOTES_SSE_CONNECTED = 'gnx_notes_sse_connected';

export interface NoteSseEvent {
  event: string; // 'snapshot' | 'note.upsert' | 'note.delete'
  registryRev: number;
  snapshot: NoteListPayload | null;
  note: NoteRecord | null;
}

interface RawNoteEventEnvelope {
  registryRev?: number;
  note?: Object;
}

export class NoteSseParser {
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

  feedBuffer(chunk: ArrayBuffer): NoteSseEvent[] {
    return this.feedBytes(new Uint8Array(chunk));
  }

  feedBytes(chunk: Uint8Array): NoteSseEvent[] {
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

  private drainLines(): NoteSseEvent[] {
    const out: NoteSseEvent[] = [];
    let nlIdx: number = this.buffer.indexOf('\n');
    while (nlIdx >= 0) {
      let line: string = this.buffer.substring(0, nlIdx);
      this.buffer = this.buffer.substring(nlIdx + 1);
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      const ev: NoteSseEvent | null = this.processLine(line);
      if (ev !== null) {
        out.push(ev);
      }
      nlIdx = this.buffer.indexOf('\n');
    }
    return out;
  }

  private processLine(line: string): NoteSseEvent | null {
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
        if (evtName === 'snapshot') {
          const snap: NoteListPayload = NoteClient.parseListJson(jsonText);
          return {
            event: 'snapshot',
            registryRev: snap.registryRev,
            snapshot: snap,
            note: null
          };
        }
        const env: RawNoteEventEnvelope = JSON.parse(jsonText) as RawNoteEventEnvelope;
        const noteObjJson: string = env.note !== undefined ? JSON.stringify(env.note) : '{}';
        const noteRec: NoteRecord = NoteClient.parseNoteObjectJson(noteObjJson);
        return {
          event: evtName,
          registryRev: typeof env.registryRev === 'number' ? env.registryRev : noteRec.rev,
          snapshot: null,
          note: noteRec.id !== '' ? noteRec : null
        };
      } catch (_e) {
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

export type NoteSseListener = (event: NoteSseEvent) => void;

export class NoteSseManager {
  private static activeReq: http.HttpRequest | null = null;
  private static reconnectTimer: number = -1;
  private static generation: number = 0;
  private static running: boolean = false;
  private static backoffMs: number = 2000;
  private static listener: NoteSseListener | null = null;

  static start(onEvent: NoteSseListener): void {
    NoteSseManager.listener = onEvent;
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    if (NoteSseManager.running) {
      return;
    }
    NoteSseManager.running = true;
    NoteSseManager.generation += 1;
    NoteSseManager.backoffMs = 2000;
    NoteSseManager.connectLoop(NoteSseManager.generation);
  }

  static stop(): void {
    NoteSseManager.running = false;
    NoteSseManager.generation += 1;
    if (NoteSseManager.reconnectTimer >= 0) {
      clearTimeout(NoteSseManager.reconnectTimer);
      NoteSseManager.reconnectTimer = -1;
    }
    if (NoteSseManager.activeReq !== null) {
      try {
        NoteSseManager.activeReq.destroy();
      } catch (_e) {
        // ignore
      }
      NoteSseManager.activeReq = null;
    }
    AppStorage.setOrCreate<boolean>(KEY_NOTES_SSE_CONNECTED, false);
  }

  static restart(): void {
    if (NoteSseManager.listener === null) {
      return;
    }
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    NoteSseManager.stop();
    NoteSseManager.start(NoteSseManager.listener);
  }

  private static connectLoop(gen: number): void {
    if (!NoteSseManager.running || gen !== NoteSseManager.generation) {
      return;
    }
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    const baseUrl: string = ThemeStore.serverUrl();
    const token: string = ThemeStore.serverToken();
    if (baseUrl.trim() === '') {
      NoteSseManager.scheduleReconnect(gen);
      return;
    }

    const req: http.HttpRequest = http.createHttp();
    NoteSseManager.activeReq = req;
    const parser = new NoteSseParser();

    req.on('dataReceive', (chunk: ArrayBuffer) => {
      if (!NoteSseManager.running || gen !== NoteSseManager.generation) {
        return;
      }
      const events: NoteSseEvent[] = parser.feedBuffer(chunk);
      if (events.length > 0) {
        NoteSseManager.backoffMs = 2000;
        AppStorage.setOrCreate<boolean>(KEY_NOTES_SSE_CONNECTED, true);
        for (const ev of events) {
          if (NoteSseManager.listener !== null) {
            NoteSseManager.listener(ev);
          }
        }
      }
    });

    const headers: Record<string, string> = {
      'Accept': 'text/event-stream',
      'Cache-Control': 'no-cache',
      'Authorization': 'Bearer ' + token
    };

    req.requestInStream(baseUrl + '/notes/events', {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false,
      connectTimeout: 8000,
      readTimeout: 0
    }).then((_code: number) => {
      if (NoteSseManager.activeReq === req) {
        NoteSseManager.activeReq = null;
      }
      try {
        req.destroy();
      } catch (_e) {
        // ignore
      }
      if (gen !== NoteSseManager.generation) {
        return;
      }
      AppStorage.setOrCreate<boolean>(KEY_NOTES_SSE_CONNECTED, false);
      NoteSseManager.scheduleReconnect(gen);
    }).catch((_err: BusinessError) => {
      if (NoteSseManager.activeReq === req) {
        NoteSseManager.activeReq = null;
      }
      try {
        req.destroy();
      } catch (_e) {
        // ignore
      }
      if (gen !== NoteSseManager.generation) {
        return;
      }
      AppStorage.setOrCreate<boolean>(KEY_NOTES_SSE_CONNECTED, false);
      NoteSseManager.scheduleReconnect(gen);
    });
  }

  private static scheduleReconnect(gen: number): void {
    if (!NoteSseManager.running || gen !== NoteSseManager.generation) {
      return;
    }
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    const waitMs: number = NoteSseManager.backoffMs;
    NoteSseManager.backoffMs = Math.min(30000, waitMs * 2);
    if (NoteSseManager.reconnectTimer >= 0) {
      clearTimeout(NoteSseManager.reconnectTimer);
    }
    NoteSseManager.reconnectTimer = setTimeout(() => {
      NoteSseManager.reconnectTimer = -1;
      NoteSseManager.connectLoop(gen);
    }, waitMs);
  }
}
