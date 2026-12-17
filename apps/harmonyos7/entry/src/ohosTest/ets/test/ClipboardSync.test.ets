/**
 * 跨端剪贴板同步状态机测试（MockTransport + MockClipboardBridge + Sha256Hook，无网络/无系统弹窗）。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import {
  StorageTransport,
  StorageTransportHook,
  StorageResponse
} from '../../../main/ets/net/StorageClient';
import {
  ClipboardSyncEngine,
  ClipboardDeviceBridge,
  ClipboardBridgeHook,
  PersistedClipboardState
} from '../../../main/ets/model/ClipboardSync';
import { ClipboardEntry, ClipboardPushResult, ClipboardSnapshot } from '../../../main/ets/net/ClipboardClient';
import { ClipboardSseEvent, ClipboardSseParser } from '../../../main/ets/net/ClipboardSseClient';
import { util } from '@kit.ArkTS';
import { Sha256Hook } from '../../../main/ets/util/Sha256';
import { ClipboardNotifier, KEY_CLIPBOARD_TOAST_JSON } from '../../../main/ets/model/ClipboardNotifier';
import { StatusBarController } from '../../../main/ets/model/StatusBarController';
import { ThemeStore } from '../../../main/ets/model/ThemeStore';

function mockSha(bytes: Uint8Array): Promise<string> {
  let acc: number = 17;
  for (let i = 0; i < bytes.length; i++) {
    acc = (acc * 131 + bytes[i]) % 1000000007;
  }
  return Promise.resolve('clipsha-' + acc.toString(16));
}

class MockClipboardBridge implements ClipboardDeviceBridge {
  text: string = '';
  denySilentRead: boolean = false;
  changeCount: number = 1;
  readCalls: number = 0;
  writes: string[] = [];

  async readText(): Promise<string> {
    this.readCalls += 1;
    if (this.denySilentRead) {
      throw new Error('READ_PASTEBOARD denied without PasteButton');
    }
    return this.text;
  }

  async writeText(next: string): Promise<void> {
    this.text = next;
    this.changeCount += 1;
    this.writes.push(next);
  }

  getChangeCount(): number {
    return this.changeCount;
  }
}

class MockClipboardServer implements StorageTransport {
  rev: number = 0;
  history: ClipboardEntry[] = [];

  async send(method: string, path: string, _headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    const okResp = (jsonText: string): StorageResponse => {
      return {
        status: 200,
        bodyText: jsonText,
        bodyBytes: new Uint8Array(0),
        headers: {}
      };
    };

    if (path === '/clipboard' && method === 'GET') {
      const latest: ClipboardEntry | null = this.history.length > 0 ? this.history[0] : null;
      const snap: ClipboardSnapshot = {
        rev: this.rev,
        latest: latest,
        history: this.history
      };
      return okResp(JSON.stringify(snap));
    }

    if (path === '/clipboard' && (method === 'POST' || method === 'PUT')) {
      const rawText: string = body !== undefined ? this.decode(body) : '{}';
      const parsed: Record<string, Object> = JSON.parse(rawText) as Record<string, Object>;
      const txt: string = typeof parsed['text'] === 'string' ? String(parsed['text']) : '';
      const sha: string = await mockSha(this.encode(txt));
      if (this.history.length > 0 && this.history[0].sha256 === sha) {
        const dupRes: ClipboardPushResult = {
          ok: true,
          deduplicated: true,
          rev: this.rev,
          latest: this.history[0],
          history: this.history
        };
        return okResp(JSON.stringify(dupRes));
      }
      this.rev += 1;
      const entry: ClipboardEntry = {
        id: 'clip-' + String(this.rev),
        rev: this.rev,
        kind: 'text',
        text: txt,
        sha256: sha,
        sourceDevice: typeof parsed['sourceDevice'] === 'string' ? String(parsed['sourceDevice']) : 'Fold S',
        sourcePlatform: typeof parsed['sourcePlatform'] === 'string' ? String(parsed['sourcePlatform']) : 'harmonyos',
        createdAt: '2026-12-17T08:00:00.000Z',
        expiresAt: '2026-12-17T09:00:00.000Z'
      };
      this.history = [entry].concat(this.history);
      const res: ClipboardPushResult = {
        ok: true,
        deduplicated: false,
        rev: this.rev,
        latest: entry,
        history: this.history
      };
      return okResp(JSON.stringify(res));
    }

    if (path === '/clipboard' && method === 'DELETE') {
      this.rev += 1;
      this.history = [];
      const cleared: ClipboardSnapshot = {
        rev: this.rev,
        latest: null,
        history: []
      };
      return okResp(JSON.stringify(cleared));
    }

    return { status: 404, bodyText: '{}', bodyBytes: new Uint8Array(0), headers: {} };
  }

  private decode(bytes: Uint8Array): string {
    let out: string = '';
    for (let i = 0; i < bytes.length; i++) {
      out += String.fromCharCode(bytes[i]);
    }
    return out;
  }

  private encode(s: string): Uint8Array {
    const out: Uint8Array = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) {
      out[i] = s.charCodeAt(i) & 0xff;
    }
    return out;
  }
}

export default function clipboardSyncTest() {
  describe('ClipboardSyncTest', () => {
    let server: MockClipboardServer = new MockClipboardServer();
    let bridge: MockClipboardBridge = new MockClipboardBridge();

    beforeEach(() => {
      ThemeStore.initDefaults();
      ClipboardSyncEngine.resetForTest();
      server = new MockClipboardServer();
      bridge = new MockClipboardBridge();
      StorageTransportHook.impl = server;
      ClipboardBridgeHook.impl = bridge;
      Sha256Hook.impl = mockSha;
    });

    afterEach(() => {
      StorageTransportHook.impl = null;
      ClipboardBridgeHook.impl = null;
      Sha256Hook.impl = null;
      ClipboardSyncEngine.resetForTest();
    });

    it('pushes via PasteButton and avoids echo back into local pasteboard', 0, async () => {
      bridge.text = 'Hello Mac from Fold S';
      const st: PersistedClipboardState = await ClipboardSyncEngine.pushFromPasteButton();
      expect(st.rev).assertEqual(1);
      expect(st.latest !== null).assertTrue();
      expect(st.latest!.text).assertEqual('Hello Mac from Fold S');

      // Pull after own push must NOT re-write local pasteboard
      const afterPull: PersistedClipboardState = await ClipboardSyncEngine.pullRemote(true);
      expect(afterPull.rev).assertEqual(1);
      expect(bridge.writes.length).assertEqual(0);
    });

    it('pulls remote Mac item into local pasteboard even when silent read is ACL-denied', 0, async () => {
      ThemeStore.setClipboardSyncEnabled(true);
      ThemeStore.setClipboardAutoWrite(true);
      bridge.denySilentRead = true;

      const remoteSha: string = await mockSha(new Uint8Array([77, 97, 99]));
      server.rev = 1;
      server.history = [{
        id: 'mac-1',
        rev: 1,
        kind: 'text',
        text: 'Mac',
        sha256: remoteSha,
        sourceDevice: 'Mac mini',
        sourcePlatform: 'macos',
        createdAt: '2026-12-17T08:00:00.000Z',
        expiresAt: '2026-12-17T09:00:00.000Z'
      }];

      const st: PersistedClipboardState = await ClipboardSyncEngine.syncForegroundRound();
      expect(st.statusIsError).assertFalse();
      expect(st.rev).assertEqual(1);
      expect(bridge.text).assertEqual('Mac');
      expect(bridge.writes.length).assertEqual(1);

      // Repeating foreground sync must not re-write or bounce back
      bridge.denySilentRead = false;
      const st2: PersistedClipboardState = await ClipboardSyncEngine.syncForegroundRound();
      expect(st2.rev).assertEqual(1);
      expect(bridge.writes.length).assertEqual(1);
    });

    it('clears remote clipboard and local history cleanly', 0, async () => {
      bridge.text = 'Temp item';
      await ClipboardSyncEngine.pushFromPasteButton();
      const cleared: PersistedClipboardState = await ClipboardSyncEngine.clearRemote();
      expect(cleared.rev).assertEqual(2);
      expect(cleared.latest === null).assertTrue();
      expect(cleared.history.length).assertEqual(0);
    });

    it('recovers and auto-pulls when backend rev resets after server restart or switch', 0, async () => {
      ThemeStore.setClipboardSyncEnabled(true);
      ThemeStore.setClipboardAutoWrite(true);
      bridge.denySilentRead = true;

      // Client sees rev=3 first
      const sha1: string = await mockSha(new Uint8Array([79, 108, 100]));
      server.rev = 3;
      server.history = [{
        id: 'old-3',
        rev: 3,
        kind: 'text',
        text: 'Old',
        sha256: sha1,
        sourceDevice: 'Mac mini',
        sourcePlatform: 'macos',
        createdAt: '2026-12-17T08:00:00.000Z',
        expiresAt: '2026-12-17T09:00:00.000Z'
      }];
      const st1: PersistedClipboardState = await ClipboardSyncEngine.pullRemote(true);
      expect(st1.rev).assertEqual(3);
      expect(bridge.text).assertEqual('Old');

      // Simulate backend switched/reset -> rev drops to 1 with new id
      const sha2: string = await mockSha(new Uint8Array([78, 101, 119]));
      server.rev = 1;
      server.history = [{
        id: 'fresh-1',
        rev: 1,
        kind: 'text',
        text: 'New',
        sha256: sha2,
        sourceDevice: 'Mac mini',
        sourcePlatform: 'macos',
        createdAt: '2026-12-17T08:10:00.000Z',
        expiresAt: '2026-12-17T09:10:00.000Z'
      }];
      const st2: PersistedClipboardState = await ClipboardSyncEngine.pullRemote(true);
      expect(st2.rev).assertEqual(1);
      expect(bridge.text).assertEqual('New');
    });

    it('parses chunked SSE clipboard events cleanly and skips redundant pasteboard IPC reads via changeCount', 0, async () => {
      const parser = new ClipboardSseParser();
      const encoder = new util.TextEncoder();
      const p1: Uint8Array = encoder.encodeInto(': ping\r\nevent: clipboard\ndata: {"rev":7,"latest":{"id":"c-7","rev":7,"kind":"text","text":"实时');
      const p2: Uint8Array = encoder.encodeInto('推送 🚀","sha256":"s7","sourceDevice":"Mac","sourcePlatform":"macos"},"history":[]}\r\n\r\n');

      expect(parser.feedBytes(p1).length).assertEqual(0);
      const events: ClipboardSseEvent[] = parser.feedBytes(p2);
      expect(events.length).assertEqual(1);
      expect(events[0].event).assertEqual('clipboard');
      expect(events[0].snapshot.rev).assertEqual(7);
      expect(events[0].snapshot.latest !== null).assertTrue();
      expect(events[0].snapshot.latest!.text).assertEqual('实时推送 🚀');

      // Apply SSE snapshot locally -> remote write bumps changeCount & records it so next tick won't re-read IPC
      ThemeStore.setClipboardSyncEnabled(true);
      ThemeStore.setClipboardAutoWrite(true);
      const applied: PersistedClipboardState = await ClipboardSyncEngine.applyRemoteSnapshot(events[0].snapshot, true);
      expect(applied.rev).assertEqual(7);
      expect(bridge.text).assertEqual('实时推送 🚀');

      const readsBeforeIdle: number = bridge.readCalls;
      await ClipboardSyncEngine.trySilentPushLocal();
      await ClipboardSyncEngine.trySilentPushLocal();
      expect(bridge.readCalls).assertEqual(readsBeforeIdle);

      // Only when local changeCount advances does trySilentPushLocal call readText()
      bridge.text = 'Fold S copied locally';
      bridge.changeCount += 1;
      await ClipboardSyncEngine.trySilentPushLocal();
      expect(bridge.readCalls).assertEqual(readsBeforeIdle + 1);
      const stAfterPush: PersistedClipboardState = ClipboardSyncEngine.loadState();
      expect(stAfterPush.latest !== null).assertTrue();
      expect(stAfterPush.latest!.text).assertEqual('Fold S copied locally');
    });

    it('emits toast notification payload when enabled and formats bounded status bar hover tips', 0, async () => {
      ThemeStore.setClipboardSyncEnabled(true);
      ThemeStore.setClipboardAutoWrite(true);
      ThemeStore.setClipboardNotifyEnabled(true);
      ClipboardNotifier.resetForTest();

      const snapOn: ClipboardSnapshot = {
        rev: 11,
        latest: {
          id: 'c-11',
          rev: 11,
          kind: 'text',
          text: '来自 Mac 的通知验证文本',
          sha256: 'sha-notify-11',
          sourceDevice: 'Mac mini',
          sourcePlatform: 'macos',
          createdAt: '2026-12-17T09:00:00.000Z',
          expiresAt: '2026-12-17T10:00:00.000Z'
        },
        history: []
      };
      await ClipboardSyncEngine.applyRemoteSnapshot(snapOn, true);
      const toastRaw: string | undefined = AppStorage.get<string>(KEY_CLIPBOARD_TOAST_JSON);
      expect(toastRaw !== undefined && toastRaw.indexOf('来自 Mac 的通知验证文本') >= 0).assertTrue();

      const longTip: string = StatusBarController.buildHoverTips({
        id: 'c-long',
        rev: 12,
        kind: 'text',
        text: '这是一段很长的测试剪贴板内容'.repeat(10),
        sha256: 'sha-long',
        sourceDevice: 'Mac',
        sourcePlatform: 'macos',
        createdAt: '',
        expiresAt: ''
      });
      expect(longTip.length > 0 && longTip.length <= 128).assertTrue();

      ThemeStore.setClipboardNotifyEnabled(false);
      ClipboardNotifier.resetForTest();
      const snapOff: ClipboardSnapshot = {
        rev: 13,
        latest: {
          id: 'c-13',
          rev: 13,
          kind: 'text',
          text: '关闭弹窗后静默接收',
          sha256: 'sha-notify-13',
          sourceDevice: 'Mac mini',
          sourcePlatform: 'macos',
          createdAt: '2026-12-17T09:05:00.000Z',
          expiresAt: '2026-12-17T10:05:00.000Z'
        },
        history: []
      };
      await ClipboardSyncEngine.applyRemoteSnapshot(snapOff, true);
      expect(AppStorage.get<string>(KEY_CLIPBOARD_TOAST_JSON)).assertEqual('');
    });

    it('preserves pending changeCount when background read fails and auto-pushes once window regains focus', 0, async () => {
      ThemeStore.setClipboardSyncEnabled(true);
      bridge.denySilentRead = true;
      bridge.text = 'Copied in browser on Fold S';
      bridge.changeCount = 9;

      // 首次后台/失焦触发尝试失败：不得吞掉 changeCount，也不应在同个被拒计数上空转刷接口
      await ClipboardSyncEngine.trySilentPushLocal(false);
      const readsAfterDeny: number = bridge.readCalls;
      expect(readsAfterDeny).assertEqual(1);

      await ClipboardSyncEngine.trySilentPushLocal(false);
      expect(bridge.readCalls).assertEqual(readsAfterDeny);

      // 切回 GNX 窗口获焦（bypassDenied = true），再次尝试读取并成功上传到服务端
      bridge.denySilentRead = false;
      await ClipboardSyncEngine.trySilentPushLocal(true);
      expect(bridge.readCalls).assertEqual(readsAfterDeny + 1);
      const pushedState: PersistedClipboardState = ClipboardSyncEngine.loadState();
      expect(pushedState.latest !== null).assertTrue();
      expect(pushedState.latest!.text).assertEqual('Copied in browser on Fold S');
      expect(pushedState.latest!.sourcePlatform).assertEqual('harmonyos');

      // 上传成功后同一 changeCount 不重复触发读取
      await ClipboardSyncEngine.trySilentPushLocal(true);
      expect(bridge.readCalls).assertEqual(readsAfterDeny + 1);
    });
  });
}
