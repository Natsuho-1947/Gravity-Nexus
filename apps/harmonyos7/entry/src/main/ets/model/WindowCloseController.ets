/**
 * 主窗口关闭（×）拦截与后台驻留控制器（2in1 桌面托盘优先，自动降级退后台/最小化）：
 *
 * - 点击窗口关闭按钮（×）时拦截 `windowWillClose`（返回 true 阻止销毁进程），保持 SSE 与长连接不断开；
 * - 模式 A（优先）：若状态栏托盘已注册，调用 `UIAbilityContext.hideAbility()` 隐藏主窗口仅留状态栏图标；
 * - 模式 B（自动降级）：若设备/环境不支持状态栏或 `hideAbility()` 失败，依次尝试
 *   `UIAbilityContext.moveAbilityToBackground()` 与 `window.minimize()` 退入后台；
 * - 彻底退出：通过设置页侧栏底部、状态栏面板「退出」或托盘右键「彻底退出 GNX」触发 `quitApplication()`，
 *   停掉保活与扩展会话并调用 `terminateSelf()` + `getApplicationContext().killAllProcesses()` 终结全进程。
 */
import { common, UIExtensionContentSession } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { StatusBarController } from './StatusBarController';
import { BackgroundKeepAlive } from './BackgroundKeepAlive';
import { ClipboardSyncEngine } from './ClipboardSync';
import { NoteSyncEngine } from './NoteStore';

const DOMAIN = 0x0011;
const TAG = 'GNXWindow';

export class WindowCloseController {
  private static hostCtx: common.UIAbilityContext | undefined = undefined;
  private static extSession: UIExtensionContentSession | undefined = undefined;
  private static mainWindow: window.Window | undefined = undefined;
  private static boundWindow: window.Window | undefined = undefined;
  private static allowTerminate: boolean = false;
  private static hiddenToTray: boolean = false;
  private static hideScheduled: boolean = false;
  private static hideTimer: number = -1;
  private static quitTimer: number = -1;
  private static readonly closeListener: () => Promise<boolean> = (): Promise<boolean> => {
    return WindowCloseController.handleWindowWillClose();
  };

  static resetForTest(): void {
    if (WindowCloseController.hideTimer >= 0) {
      clearTimeout(WindowCloseController.hideTimer);
      WindowCloseController.hideTimer = -1;
    }
    if (WindowCloseController.quitTimer >= 0) {
      clearTimeout(WindowCloseController.quitTimer);
      WindowCloseController.quitTimer = -1;
    }
    WindowCloseController.hostCtx = undefined;
    WindowCloseController.extSession = undefined;
    WindowCloseController.mainWindow = undefined;
    WindowCloseController.boundWindow = undefined;
    WindowCloseController.allowTerminate = false;
    WindowCloseController.hiddenToTray = false;
    WindowCloseController.hideScheduled = false;
  }

  static setHostContext(ctx: common.UIAbilityContext | undefined): void {
    WindowCloseController.hostCtx = ctx;
  }

  static setExtensionSession(session: UIExtensionContentSession | undefined): void {
    WindowCloseController.extSession = session;
  }

  static attach(ctx: common.UIAbilityContext, windowStage: window.WindowStage): void {
    WindowCloseController.hostCtx = ctx;
    WindowCloseController.allowTerminate = false;
    WindowCloseController.hiddenToTray = false;
    WindowCloseController.detach();
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      WindowCloseController.mainWindow = win;
      win.on('windowWillClose', WindowCloseController.closeListener);
      WindowCloseController.boundWindow = win;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'windowWillClose listener unavailable: code=%{public}s msg=%{public}s',
        String(e.code), String(e.message));
    }
  }

  static detach(): void {
    if (WindowCloseController.hideTimer >= 0) {
      clearTimeout(WindowCloseController.hideTimer);
      WindowCloseController.hideTimer = -1;
    }
    WindowCloseController.hideScheduled = false;
    const win: window.Window | undefined = WindowCloseController.boundWindow;
    if (win !== undefined) {
      try {
        win.off('windowWillClose', WindowCloseController.closeListener);
      } catch (_err) {
        // 窗口已销毁时静默忽略
      }
    }
    WindowCloseController.boundWindow = undefined;
    WindowCloseController.mainWindow = undefined;
  }

  static markForeground(): void {
    WindowCloseController.allowTerminate = false;
    WindowCloseController.hiddenToTray = false;
  }

  static handleWindowWillClose(): Promise<boolean> {
    if (WindowCloseController.allowTerminate) {
      return Promise.resolve(false);
    }
    if (!WindowCloseController.hideScheduled) {
      WindowCloseController.hideScheduled = true;
      // 先立即返回 true 拦截销毁，下一调度帧再执行 hideAbility/moveAbilityToBackground，避免与关闭锁冲突
      WindowCloseController.hideTimer = setTimeout(() => {
        WindowCloseController.hideTimer = -1;
        WindowCloseController.hideScheduled = false;
        WindowCloseController.hideToBackground().catch(() => {});
      }, 16);
    }
    return Promise.resolve(true);
  }

  static async hideToBackground(): Promise<string> {
    const ctx: common.UIAbilityContext | undefined = WindowCloseController.hostCtx;
    if (ctx === undefined || WindowCloseController.allowTerminate) {
      return '';
    }

    // 确保状态栏托盘已尽量完成注册（Mode A 前提：应用必须先加入状态栏）
    if (!StatusBarController.isRegistered()) {
      await StatusBarController.register(ctx, ClipboardSyncEngine.loadState().latest).catch(() => {});
    }

    // 模式 A：隐藏主窗口仅保留状态栏托盘
    if (StatusBarController.isRegistered()) {
      try {
        await ctx.hideAbility();
        WindowCloseController.hiddenToTray = true;
        return 'mode_a_tray';
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'Mode A hideAbility failed, falling back to Mode B: code=%{public}s msg=%{public}s',
          String(e.code), String(e.message));
      }
    }

    // 模式 B（降级 1）：退入系统后台
    try {
      await ctx.moveAbilityToBackground();
      WindowCloseController.hiddenToTray = false;
      return 'mode_b_background';
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Mode B moveAbilityToBackground failed, trying minimize: code=%{public}s msg=%{public}s',
        String(e.code), String(e.message));
    }

    // 模式 B（降级 2）：最小化主窗口
    const win: window.Window | undefined = WindowCloseController.mainWindow;
    if (win !== undefined) {
      try {
        await win.minimize();
        WindowCloseController.hiddenToTray = false;
        return 'mode_b_minimize';
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'Mode B window.minimize failed: code=%{public}s msg=%{public}s',
          String(e.code), String(e.message));
      }
    }

    return '';
  }

  static async restoreToForeground(): Promise<void> {
    WindowCloseController.allowTerminate = false;
    const ctx: common.UIAbilityContext | undefined = WindowCloseController.hostCtx;
    if (ctx === undefined) {
      return;
    }
    if (WindowCloseController.hiddenToTray || StatusBarController.isRegistered()) {
      try {
        await ctx.showAbility();
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'showAbility failed during restore: code=%{public}s', String(e.code));
      }
      WindowCloseController.hiddenToTray = false;
    }
  }

  static async quitApplication(): Promise<void> {
    WindowCloseController.allowTerminate = true;
    WindowCloseController.hiddenToTray = false;
    WindowCloseController.detach();
    ClipboardSyncEngine.stopRealtimeSync();
    NoteSyncEngine.stopRealtimeSync();

    const sess: UIExtensionContentSession | undefined = WindowCloseController.extSession;
    WindowCloseController.extSession = undefined;

    const ctx: common.UIAbilityContext | undefined = WindowCloseController.hostCtx;
    if (ctx !== undefined) {
      let appCtx: common.ApplicationContext | undefined = undefined;
      try {
        appCtx = ctx.getApplicationContext();
      } catch (_err) {
        appCtx = undefined;
      }
      if (appCtx !== undefined) {
        const targetAppCtx: common.ApplicationContext = appCtx;
        if (WindowCloseController.quitTimer >= 0) {
          clearTimeout(WindowCloseController.quitTimer);
        }
        WindowCloseController.quitTimer = setTimeout(() => {
          WindowCloseController.quitTimer = -1;
          WindowCloseController.forceKillProcesses(targetAppCtx).catch(() => {});
        }, 250);
      }
      await BackgroundKeepAlive.stop(ctx).catch(() => {});
      StatusBarController.unregister(ctx);
      if (sess !== undefined) {
        WindowCloseController.closeExtensionSession(sess).catch(() => {});
      }
      try {
        await ctx.terminateSelf();
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'terminateSelf failed: code=%{public}s', String(e.code));
      }
      if (appCtx !== undefined) {
        await WindowCloseController.forceKillProcesses(appCtx);
      }
    } else if (sess !== undefined) {
      await WindowCloseController.closeExtensionSession(sess);
    }
  }

  private static async closeExtensionSession(sess: UIExtensionContentSession): Promise<void> {
    try {
      await sess.terminateSelf();
    } catch (_err) {
      // ignore extension session close error
    }
  }

  private static async forceKillProcesses(appCtx: common.ApplicationContext): Promise<void> {
    try {
      await appCtx.killAllProcesses();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'killAllProcesses failed: code=%{public}s', String(e.code));
    }
  }
}
