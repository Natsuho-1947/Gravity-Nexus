/**
 * 跨端剪贴板同步引擎（HarmonyOS ↔ Backend ↔ Mac）：
 *
 * - Mac → Fold S：`pasteboard.getSystemPasteboard().setData(...)` 无需受限权限；
 * - Fold S → Mac：支持双通道 ——
 *   1) 在 `PasteButton` 安全组件回调中读取系统剪贴板（零受限权限、无需 ACL）；
 *   2) 声明并申请 `ohos.permission.READ_PASTEBOARD`，在应用前台/获得焦点时自动静默读取新内容并推送；
 * - 携带 SHA-256 防回环去重：写入本机的条目记录 lastAppliedSha256，不会回传；
 * - 通过 ClipboardBridgeHook 可在 ohosTest 中无弹窗/无真机系统服务测试全部状态机。
 */
import { abilityAccessCtrl, bundleManager, common, PermissionRequestResult } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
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
export const KEY_CLIPBOARD_READ_PERMISSION = 'gnx_clip_read_permission';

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
    const hasData: boolean = await board.hasData();
    if (!hasData) {
      return '';
    }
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
  private static silentPushInFlight: boolean = false;
  private static pendingSilentPush: boolean = false;
  private static pendingBypassDenied: boolean = false;
  private static lastSeenChangeCount: number = -1;
  private static lastDeniedChangeCount: number = -1;
  private static localDirtyFromEvent: boolean = false;
  private static pasteWatcherBound: boolean = false;
  private static suppressUpdateUntilMs: number = 0;
  private static suppressWriteInProgress: boolean = false;
  private static permissionRequestedThisSession: boolean = false;
  private static queuedStreamSnapshot: ClipboardSnapshot | null = null;
  private static readonly onPasteUpdate = (): void => {
    if (!ThemeStore.clipboardSyncEnabled()) {
      return;
    }
    if (ClipboardSyncEngine.suppressWriteInProgress) {
      return;
    }
    const curCount: number = ClipboardSyncEngine.currentChangeCount();
    if (Date.now() < ClipboardSyncEngine.suppressUpdateUntilMs &&
      curCount >= 0 && curCount === ClipboardSyncEngine.lastSeenChangeCount) {
      return;
    }
    ClipboardSyncEngine.localDirtyFromEvent = true;
    ClipboardSyncEngine.lastDeniedChangeCount = -1;
    ClipboardSyncEngine.trySilentPushLocal(false).catch(() => {
      // 未授权或后台失焦期间忽略，切回前景/窗口获焦时自动补传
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
    ClipboardSyncEngine.silentPushInFlight = false;
    ClipboardSyncEngine.pendingSilentPush = false;
    ClipboardSyncEngine.pendingBypassDenied = false;
    ClipboardSyncEngine.lastSeenChangeCount = -1;
    ClipboardSyncEngine.lastDeniedChangeCount = -1;
    ClipboardSyncEngine.localDirtyFromEvent = false;
    ClipboardSyncEngine.suppressUpdateUntilMs = 0;
    ClipboardSyncEngine.suppressWriteInProgress = false;
    ClipboardSyncEngine.permissionRequestedThisSession = false;
    ClipboardSyncEngine.queuedStreamSnapshot = null;
    ClipboardSseManager.stop();
    ClipboardNotifier.resetForTest();
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'unknown');
    ReliableStore.setString(KEY_CLIPBOARD_STATE, '');
  }

  static async refreshReadPermissionState(): Promise<boolean> {
    if (ClipboardBridgeHook.impl !== null) {
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'granted');
      return true;
    }
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const status: abilityAccessCtrl.GrantStatus = await atManager.checkAccessToken(
        info.appInfo.accessTokenId,
        'ohos.permission.READ_PASTEBOARD'
      );
      const granted: boolean = status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, granted ? 'granted' : 'denied');
      return granted;
    } catch (_err) {
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'unknown');
      return false;
    }
  }

  static async ensureReadPermission(ctx: common.Context | undefined, interactiveAsk: boolean = false): Promise<boolean> {
    if (ClipboardBridgeHook.impl !== null) {
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'granted');
      return true;
    }
    const alreadyGranted: boolean = await ClipboardSyncEngine.refreshReadPermissionState();
    if (alreadyGranted) {
      return true;
    }
    if (ctx === undefined) {
      return false;
    }
    if (!interactiveAsk && ClipboardSyncEngine.permissionRequestedThisSession) {
      return false;
    }
    ClipboardSyncEngine.permissionRequestedThisSession = true;
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const result: PermissionRequestResult = await atManager.requestPermissionsFromUser(
        ctx,
        ['ohos.permission.READ_PASTEBOARD']
      );
      const granted: boolean = result.authResults.length > 0 && result.authResults[0] === 0;
      if (granted) {
        AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'granted');
        ClipboardSyncEngine.lastDeniedChangeCount = -1;
        await ClipboardSyncEngine.trySilentPushLocal(true);
        return true;
      }
      if (interactiveAsk) {
        const settingStatuses: Array<abilityAccessCtrl.GrantStatus> = await atManager.requestPermissionOnSetting(
          ctx,
          ['ohos.permission.READ_PASTEBOARD']
        );
        const grantedOnSetting: boolean = settingStatuses.length > 0
          && settingStatuses[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
        AppStorage.setOrCreate<string>(
          KEY_CLIPBOARD_READ_PERMISSION,
          grantedOnSetting ? 'granted' : 'denied'
        );
        if (grantedOnSetting) {
          ClipboardSyncEngine.lastDeniedChangeCount = -1;
          await ClipboardSyncEngine.trySilentPushLocal(true);
          return true;
        }
      }
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'denied');
      return false;
    } catch (_err) {
      AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'denied');
      return false;
    }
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
    ClipboardSyncEngine.lastDeniedChangeCount = -1;
    // 息屏或网络切换期间可能错过 SSE，回前台兜底对账一次
    ClipboardSyncEngine.triggerBackground();
  }

  static onWindowFocusGained(): void {
    if (!ThemeStore.clipboardSyncEnabled()) {
      return;
    }
    ClipboardSyncEngine.startRealtimeSync();
    ClipboardSseManager.reconnectIfDisconnected();
    ClipboardSyncEngine.trySilentPushLocal(true).catch(() => {
      // ignore
    });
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
    state = ClipboardSyncEngine.loadState();
    state.rev = res.rev;
    state.latest = res.latest;
    state.history = res.history;
    if (res.latest !== null) {
      state.lastAppliedId = res.latest.id;
    }
    state.lastPushedSha256 = sha;
    state.lastAppliedSha256 = '';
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
      const curCount: number = ClipboardSyncEngine.currentChangeCount();
      const text: string = await ClipboardSyncEngine.bridge().readText();
      const pushed: PersistedClipboardState = await ClipboardSyncEngine.pushText(text, true);
      if (curCount >= 0) {
        ClipboardSyncEngine.lastSeenChangeCount = curCount;
      }
      ClipboardSyncEngine.lastDeniedChangeCount = -1;
      ClipboardSyncEngine.localDirtyFromEvent = false;
      return pushed;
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
      state.lastPushedSha256 = '';
      state.lastAppliedSha256 = '';
    } else if (applyToPasteboard && hadNewEntry) {
      const remote: ClipboardEntry = snap.latest;
      const fromOtherDevice: boolean = remote.sourceDevice !== ClipboardSyncEngine.deviceLabel()
        || remote.sourcePlatform !== 'harmonyos';
      if (fromOtherDevice && remote.sha256 !== state.lastPushedSha256) {
        // 远端已覆盖最新内容：清除旧推送指纹，确保本机重新复制同一旧文本仍会再次上传
        state.lastPushedSha256 = '';
      }
      const unseenSha: boolean = remote.sha256 !== state.lastPushedSha256
        && remote.sha256 !== state.lastAppliedSha256;
      state.lastAppliedId = remote.id;
      if (fromOtherDevice && unseenSha) {
        if (ThemeStore.clipboardAutoWrite()) {
          state.lastAppliedSha256 = remote.sha256;
          ClipboardSyncEngine.saveState(state);
          ClipboardSyncEngine.suppressWriteInProgress = true;
          ClipboardSyncEngine.suppressUpdateUntilMs = Date.now() + 800;
          try {
            await ClipboardSyncEngine.bridge().writeText(remote.text);
            ClipboardSyncEngine.markCurrentChangeCountSeen();
            ClipboardSyncEngine.lastDeniedChangeCount = -1;
          } finally {
            ClipboardSyncEngine.suppressWriteInProgress = false;
          }
          state = ClipboardSyncEngine.loadState();
          state.lastAppliedSha256 = remote.sha256;
          state.lastPushedSha256 = '';
          state.lastAppliedId = remote.id;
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
    state.lastAppliedSha256 = entry.sha256;
    state.lastPushedSha256 = entry.sha256;
    state.lastAppliedId = entry.id;
    ClipboardSyncEngine.saveState(state);
    ClipboardSyncEngine.suppressWriteInProgress = true;
    ClipboardSyncEngine.suppressUpdateUntilMs = Date.now() + 800;
    try {
      await ClipboardSyncEngine.bridge().writeText(entry.text);
      ClipboardSyncEngine.markCurrentChangeCountSeen();
      ClipboardSyncEngine.lastDeniedChangeCount = -1;
    } finally {
      ClipboardSyncEngine.suppressWriteInProgress = false;
    }
    state = ClipboardSyncEngine.loadState();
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

  static async trySilentPushLocal(bypassDenied: boolean = false): Promise<void> {
    if (!ThemeStore.clipboardSyncEnabled() && ClipboardBridgeHook.impl === null) {
      return;
    }
    if (ClipboardSyncEngine.silentPushInFlight) {
      ClipboardSyncEngine.pendingSilentPush = true;
      ClipboardSyncEngine.pendingBypassDenied = ClipboardSyncEngine.pendingBypassDenied || bypassDenied;
      return;
    }
    const curCount: number = ClipboardSyncEngine.currentChangeCount();
    const countChanged: boolean = curCount < 0
      ? true
      : curCount !== ClipboardSyncEngine.lastSeenChangeCount;
    if (!countChanged && !ClipboardSyncEngine.localDirtyFromEvent) {
      // 系统剪贴板计数未变化，直接跳过 readText()，省电且不触发无意义 IPC / 权限异常
      return;
    }
    if (!bypassDenied && ClipboardSyncEngine.lastDeniedChangeCount >= 0 &&
      curCount >= 0 && curCount === ClipboardSyncEngine.lastDeniedChangeCount) {
      // 失焦/权限拒绝期间同一 changeCount 不重复高频打扰，切回前景/获焦时会自动重试
      return;
    }

    ClipboardSyncEngine.silentPushInFlight = true;
    try {
      const text: string = await ClipboardSyncEngine.bridge().readText();
      if (ClipboardBridgeHook.impl === null) {
        AppStorage.setOrCreate<string>(KEY_CLIPBOARD_READ_PERMISSION, 'granted');
      }
      if (text !== '') {
        await ClipboardSyncEngine.pushText(text, false);
      }
      // 仅在读取与推送均未失败后才推进已处理游标，避免因失焦/授权失败丢失待同步内容
      if (curCount >= 0) {
        ClipboardSyncEngine.lastSeenChangeCount = curCount;
      }
      ClipboardSyncEngine.lastDeniedChangeCount = -1;
      ClipboardSyncEngine.localDirtyFromEvent = false;
    } catch (err) {
      if (curCount >= 0) {
        ClipboardSyncEngine.lastDeniedChangeCount = curCount;
      }
      const bizErr: BusinessError = err as BusinessError;
      const msg: string = typeof bizErr.message === 'string' ? bizErr.message : '';
      const code: number = typeof bizErr.code === 'number' ? bizErr.code : 0;
      if (ClipboardBridgeHook.impl === null && (code === 201 || msg.toLowerCase().indexOf('permission') >= 0)) {
        ClipboardSyncEngine.refreshReadPermissionState().catch(() => {});
      }
      // 保留 lastSeenChangeCount 不变：切回前台、窗口重新获焦或下次 PasteButton 即可补传
    } finally {
      ClipboardSyncEngine.silentPushInFlight = false;
      if (ClipboardSyncEngine.pendingSilentPush) {
        const nextBypass: boolean = ClipboardSyncEngine.pendingBypassDenied;
        ClipboardSyncEngine.pendingSilentPush = false;
        ClipboardSyncEngine.pendingBypassDenied = false;
        await ClipboardSyncEngine.trySilentPushLocal(nextBypass);
      }
    }
  }

  static async syncForegroundRound(): Promise<PersistedClipboardState> {
    if (ClipboardSyncEngine.inFlight) {
      return ClipboardSyncEngine.loadState();
    }
    ClipboardSyncEngine.inFlight = true;
    try {
      await ClipboardSyncEngine.trySilentPushLocal(true);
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
