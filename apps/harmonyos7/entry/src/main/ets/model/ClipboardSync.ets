/**
 * 跨端剪贴板同步引擎（HarmonyOS ↔ Backend ↔ Mac）：
 *
 * - Mac → Fold S：`pasteboard.getSystemPasteboard().setData(...)` 无需受限权限；
 * - Fold S → Mac：支持双通道 ——
 *   1) 在 `PasteButton` 安全组件回调中读取系统剪贴板（零受限权限、无需 ACL）；
 *   2) 前台恢复时尝试静默 `getData()`（未授 ACL 时优雅捕获，不崩溃、不弹错）；
 * - 携带 SHA-256 防回环去重：写入本机的条目记录 lastAppliedSha256，不会回传；
 * - 通过 ClipboardBridgeHook 可在 ohosTest 中无弹窗/无真机系统服务测试全部状态机。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ReliableStore } from './ReliableStore';
import {
  DEFAULT_PROFILE_DEVICE_LABEL,
  KEY_CLIPBOARD_STATE,
  KEY_PROFILE_DEVICE_LABEL,
  ThemeStore
} from './ThemeStore';
import {
  ClipboardClient,
  ClipboardEntry,
  ClipboardPushResult,
  ClipboardSnapshot
} from '../net/ClipboardClient';
import { ClipboardSseManager } from '../net/ClipboardSseClient';
import { ClipboardNotifier } from './ClipboardNotifier';
import { StatusBarController } from './StatusBarController';
import { sha256Hex } from '../util/Sha256';

const MAX_CLIPBOARD_BYTES = 48 * 1024;

export interface ClipboardDeviceBridge {
  readText(): Promise<string>;
  writeText(text: string): Promise<void>;
  getChangeCount?(): number;
}

export class ClipboardBridgeHook {
  static impl: ClipboardDeviceBridge | null = null;
}

class RealClipboardDeviceBridge implements ClipboardDeviceBridge {
  async readText(): Promise<string> {
    const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    const data: pasteboard.PasteData = await board.getData();
    const primary: string = data.getPrimaryText();
    return typeof primary === 'string' ? primary : '';
  }

  async writeText(text: string): Promise<void> {
    const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await board.setData(data);
  }

  getChangeCount(): number {
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      return board.getChangeCount();
    } catch (e) {
      return -1;
    }
  }
}

export interface PersistedClipboardState {
  rev: number;
  lastPushedSha256: string;
  lastAppliedSha256: string;
  lastAppliedId: string;
  latest: ClipboardEntry | null;
  history: ClipboardEntry[];
  lastSyncAt: string;
  statusMsg: string;
  statusIsError: boolean;
}

function defaultState(): PersistedClipboardState {
  return {
    rev: 0,
    lastPushedSha256: '',
    lastAppliedSha256: '',
    lastAppliedId: '',
    latest: null,
    history: [],
    lastSyncAt: '',
    statusMsg: '',
    statusIsError: false
  };
}

function encodeUtf8(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

export class ClipboardSyncEngine {
  private static inFlight: boolean = false;
  private static lastSeenChangeCount: number = -1;
  private static localDirtyFromEvent: boolean = false;
  private static pasteWatcherBound: boolean = false;
  private static queuedStreamSnapshot: ClipboardSnapshot | null = null;
  private static readonly onPasteUpdate = (): void => {
    if (!ThemeStore.clipboardSyncEnabled()) {
      return;
    }
    ClipboardSyncEngine.localDirtyFromEvent = true;
    ClipboardSyncEngine.trySilentPushLocal().catch(() => {
      // 无 READ_PASTEBOARD ACL 时忽略，不弹窗报错
    });
  };

  private static bridge(): ClipboardDeviceBridge {
    return ClipboardBridgeHook.impl !== null
      ? ClipboardBridgeHook.impl
      : new RealClipboardDeviceBridge();
  }

  static deviceLabel(): string {
    const raw: string | undefined = AppStorage.get<string>(KEY_PROFILE_DEVICE_LABEL);
    if (raw === undefined || raw.trim() === '') {
      return DEFAULT_PROFILE_DEVICE_LABEL;
    }
    return raw.trim();
  }

  static loadState(): PersistedClipboardState {
    const raw: string | undefined = AppStorage.get<string>(KEY_CLIPBOARD_STATE);
    if (raw === undefined || raw.trim() === '') {
      return defaultState();
    }
    try {
      const parsed: PersistedClipboardState = JSON.parse(raw) as PersistedClipboardState;
      return {
        rev: typeof parsed.rev === 'number' ? parsed.rev : 0,
        lastPushedSha256: typeof parsed.lastPushedSha256 === 'string' ? parsed.lastPushedSha256 : '',
        lastAppliedSha256: typeof parsed.lastAppliedSha256 === 'string' ? parsed.lastAppliedSha256 : '',
        lastAppliedId: typeof parsed.lastAppliedId === 'string' ? parsed.lastAppliedId : '',
        latest: parsed.latest !== undefined && parsed.latest !== null ? parsed.latest : null,
        history: parsed.history instanceof Array ? parsed.history : [],
        lastSyncAt: typeof parsed.lastSyncAt === 'string' ? parsed.lastSyncAt : '',
        statusMsg: typeof parsed.statusMsg === 'string' ? parsed.statusMsg : '',
        statusIsError: parsed.statusIsError === true
      };
    } catch (e) {
      return defaultState();
    }
  }

  static saveState(state: PersistedClipboardState): void {
    ReliableStore.setString(KEY_CLIPBOARD_STATE, JSON.stringify(state));
    StatusBarController.updateHoverTipsFromEntry(state.latest);
  }

  static resetForTest(): void {
    ClipboardSyncEngine.inFlight = false;
    ClipboardSyncEngine.lastSeenChangeCount = -1;
    ClipboardSyncEngine.localDirtyFromEvent = false;
    ClipboardSyncEngine.queuedStreamSnapshot = null;
    ClipboardSseManager.stop();
    ClipboardNotifier.resetForTest();
    ReliableStore.setString(KEY_CLIPBOARD_STATE, '');
  }

  private static currentChangeCount(): number {
    const b: ClipboardDeviceBridge = ClipboardSyncEngine.bridge();
    if (b.getChangeCount === undefined) {
      return -1;
    }
    try {
      return b.getChangeCount();
    } catch (e) {
      return -1;
    }
  }

  private static markCurrentChangeCountSeen(): void {
    const c: number = ClipboardSyncEngine.currentChangeCount();
    if (c >= 0) {
      ClipboardSyncEngine.lastSeenChangeCount = c;
    }
    ClipboardSyncEngine.localDirtyFromEvent = false;
  }

  static startRealtimeSync(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      ClipboardSyncEngine.stopRealtimeSync();
      return;
    }
    if (!ClipboardSyncEngine.pasteWatcherBound) {
      try {
        const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
        board.on('update', ClipboardSyncEngine.onPasteUpdate);
        ClipboardSyncEngine.pasteWatcherBound = true;
      } catch (e) {
        // 测试或受限环境下忽略
      }
    }
    ClipboardSseManager.setListener((snap: ClipboardSnapshot) => {
      ClipboardSyncEngine.handleStreamSnapshot(snap);
    });
    ClipboardSseManager.start();
  }

  static stopRealtimeSync(): void {
    ClipboardSseManager.stop();
    if (ClipboardSyncEngine.pasteWatcherBound) {
      try {
        const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
        board.off('update', ClipboardSyncEngine.onPasteUpdate);
      } catch (e) {
        // ignore
      }
      ClipboardSyncEngine.pasteWatcherBound = false;
    }
  }

  static restartSseSync(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      ClipboardSyncEngine.stopRealtimeSync();
      return;
    }
    ClipboardSyncEngine.startRealtimeSync();
    ClipboardSseManager.restart();
  }

  static onAppForeground(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      return;
    }
    ClipboardSyncEngine.startRealtimeSync();
    ClipboardSseManager.reconnectIfDisconnected();
    // 息屏或网络切换期间可能错过 SSE，回前台兜底对账一次
    ClipboardSyncEngine.triggerBackground();
  }

  private static handleStreamSnapshot(snap: ClipboardSnapshot): void {
    if (ClipboardSyncEngine.inFlight) {
      ClipboardSyncEngine.queuedStreamSnapshot = snap;
      return;
    }
    ClipboardSyncEngine.inFlight = true;
    ClipboardSyncEngine.applyRemoteSnapshot(snap, true)
      .catch(() => {
        // SSE 写入异常保持静默，不阻断流
      })
      .finally(() => {
        ClipboardSyncEngine.inFlight = false;
        const queued: ClipboardSnapshot | null = ClipboardSyncEngine.queuedStreamSnapshot;
        if (queued !== null) {
          ClipboardSyncEngine.queuedStreamSnapshot = null;
          ClipboardSyncEngine.handleStreamSnapshot(queued);
        }
      });
  }

  static async pushText(text: string, force: boolean): Promise<PersistedClipboardState> {
    let state: PersistedClipboardState = ClipboardSyncEngine.loadState();
    if (text === '') {
      state.statusMsg = '当前系统剪贴板没有可同步的纯文本';
      state.statusIsError = true;
      ClipboardSyncEngine.saveState(state);
      return state;
    }
    const bytes: Uint8Array = encodeUtf8(text);
    if (bytes.length > MAX_CLIPBOARD_BYTES) {
      state.statusMsg = '文本超出 48KB 跨端剪贴板上限，已跳过';
      state.statusIsError = true;
      ClipboardSyncEngine.saveState(state);
      return state;
    }
    const sha: string = await sha256Hex(bytes);
    if (!force && (sha === state.lastPushedSha256 || sha === state.lastAppliedSha256)) {
      return state;
    }

    const res: ClipboardPushResult = await ClipboardClient.pushText(
      text,
      ClipboardSyncEngine.deviceLabel(),
      ThemeStore.clipboardRetentionMinutes()
    );
    state.rev = res.rev;
    state.lastPushedSha256 = sha;
    if (res.latest !== null) {
      state.lastAppliedId = res.latest.id;
    }
    state.latest = res.latest;
    state.history = res.history;
    state.lastSyncAt = new Date().toISOString();
    state.statusIsError = false;
    state.statusMsg = res.deduplicated
      ? '云端已是最新相同文本'
      : '已推送本机剪贴板到 Mac';
    ClipboardSyncEngine.saveState(state);
    return state;
  }

  static async pushFromPasteButton(): Promise<PersistedClipboardState> {
    let state: PersistedClipboardState = ClipboardSyncEngine.loadState();
    try {
      const text: string = await ClipboardSyncEngine.bridge().readText();
      return await ClipboardSyncEngine.pushText(text, true);
    } catch (err) {
      state = ClipboardSyncEngine.loadState();
      state.statusIsError = true;
      state.statusMsg = '读取本机剪贴板失败：' + (err as Error).message;
      ClipboardSyncEngine.saveState(state);
      return state;
    }
  }

  static async pullRemote(applyToPasteboard: boolean): Promise<PersistedClipboardState> {
    const snap: ClipboardSnapshot = await ClipboardClient.fetch();
    return await ClipboardSyncEngine.applyRemoteSnapshot(snap, applyToPasteboard);
  }

  static async applyRemoteSnapshot(
    snap: ClipboardSnapshot,
    applyToPasteboard: boolean
  ): Promise<PersistedClipboardState> {
    let state: PersistedClipboardState = ClipboardSyncEngine.loadState();
    const hadNewEntry: boolean = snap.latest !== null
      && (snap.rev !== state.rev || snap.latest.id !== state.lastAppliedId);
    state.rev = snap.rev;
    state.latest = snap.latest;
    state.history = snap.history;
    state.lastSyncAt = new Date().toISOString();
    state.statusIsError = false;

    if (snap.latest === null) {
      state.lastAppliedId = '';
    } else if (applyToPasteboard && hadNewEntry) {
      const remote: ClipboardEntry = snap.latest;
      const fromOtherDevice: boolean = remote.sourceDevice !== ClipboardSyncEngine.deviceLabel()
        || remote.sourcePlatform !== 'harmonyos';
      const unseenSha: boolean = remote.sha256 !== state.lastPushedSha256
        && remote.sha256 !== state.lastAppliedSha256;
      state.lastAppliedId = remote.id;
      if (fromOtherDevice && unseenSha) {
        if (ThemeStore.clipboardAutoWrite()) {
          await ClipboardSyncEngine.bridge().writeText(remote.text);
          ClipboardSyncEngine.markCurrentChangeCountSeen();
          state.lastAppliedSha256 = remote.sha256;
          state.statusMsg = '已将来自 ' + remote.sourceDevice + ' 的内容写入本机剪贴板';
          ClipboardSyncEngine.saveState(state);
          ClipboardNotifier.notifyRemoteSynced(remote, true);
          return state;
        }
        state.lastAppliedSha256 = remote.sha256;
        state.statusMsg = '收到来自 ' + remote.sourceDevice + ' 的剪贴板更新';
        ClipboardSyncEngine.saveState(state);
        ClipboardNotifier.notifyRemoteSynced(remote, false);
        return state;
      }
    }

    if (snap.latest === null) {
      state.statusMsg = '云端剪贴板当前为空';
    } else if (state.statusMsg === '' || state.statusIsError) {
      state.statusMsg = '已连接跨端剪贴板';
    }
    ClipboardSyncEngine.saveState(state);
    return state;
  }

  static async copyEntryToLocal(entry: ClipboardEntry): Promise<PersistedClipboardState> {
    let state: PersistedClipboardState = ClipboardSyncEngine.loadState();
    await ClipboardSyncEngine.bridge().writeText(entry.text);
    ClipboardSyncEngine.markCurrentChangeCountSeen();
    state.lastAppliedSha256 = entry.sha256;
    state.lastPushedSha256 = entry.sha256;
    state.lastAppliedId = entry.id;
    state.statusIsError = false;
    state.statusMsg = '已复制到 Fold S 系统剪贴板';
    ClipboardSyncEngine.saveState(state);
    return state;
  }

  static async clearRemote(): Promise<PersistedClipboardState> {
    const snap: ClipboardSnapshot = await ClipboardClient.clear();
    const state: PersistedClipboardState = {
      rev: snap.rev,
      lastPushedSha256: '',
      lastAppliedSha256: '',
      lastAppliedId: '',
      latest: null,
      history: [],
      lastSyncAt: new Date().toISOString(),
      statusMsg: '已清空云端剪贴板与历史',
      statusIsError: false
    };
    ClipboardSyncEngine.saveState(state);
    return state;
  }

  static async trySilentPushLocal(): Promise<void> {
    const curCount: number = ClipboardSyncEngine.currentChangeCount();
    const countChanged: boolean = curCount < 0
      ? true
      : curCount !== ClipboardSyncEngine.lastSeenChangeCount;
    if (!countChanged && !ClipboardSyncEngine.localDirtyFromEvent) {
      // 系统剪贴板计数未变化，直接跳过 readText()，省电且不触发无意义 IPC / 权限异常
      return;
    }
    if (curCount >= 0) {
      ClipboardSyncEngine.lastSeenChangeCount = curCount;
    }
    ClipboardSyncEngine.localDirtyFromEvent = false;
    try {
      const text: string = await ClipboardSyncEngine.bridge().readText();
      if (text !== '') {
        await ClipboardSyncEngine.pushText(text, false);
      }
    } catch (e) {
      // ACL 受限场景不报错阻断，保留下 Pull / SSE 通道正常运行
    }
  }

  static async syncForegroundRound(): Promise<PersistedClipboardState> {
    if (ClipboardSyncEngine.inFlight) {
      return ClipboardSyncEngine.loadState();
    }
    ClipboardSyncEngine.inFlight = true;
    try {
      await ClipboardSyncEngine.trySilentPushLocal();
      const st: PersistedClipboardState = await ClipboardSyncEngine.pullRemote(true);
      return st;
    } catch (err) {
      const state: PersistedClipboardState = ClipboardSyncEngine.loadState();
      state.statusIsError = true;
      state.statusMsg = '剪贴板同步暂不可用：' + (err as Error).message;
      ClipboardSyncEngine.saveState(state);
      return state;
    } finally {
      ClipboardSyncEngine.inFlight = false;
      const queued: ClipboardSnapshot | null = ClipboardSyncEngine.queuedStreamSnapshot;
      if (queued !== null) {
        ClipboardSyncEngine.queuedStreamSnapshot = null;
        ClipboardSyncEngine.handleStreamSnapshot(queued);
      }
    }
  }

  static triggerBackground(): void {
    if (!ThemeStore.clipboardSyncEnabled() || ClipboardSyncEngine.inFlight) {
      return;
    }
    ClipboardSyncEngine.syncForegroundRound().catch(() => {
      // 后台静默失败不影响主界面启动
    });
  }
}
