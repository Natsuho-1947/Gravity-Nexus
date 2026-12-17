/**
 * 2in1 后台低功耗长连接保活管理：
 *
 * - 当开启跨端剪贴板同步时，向系统申请 `MODE_TASK_KEEPING` 长时任务，防止退后台后
 *   SSE 长连接线程被冻结挂起；
 * - 平时依赖 SSE 阻塞等包（不轮询），不申请系统唤醒锁（runningLock），合盖休眠照常省电；
 * - 在非 2in1（无 ACL）设备上通过 `isModeSupported()` 与异常捕获优雅降级为仅前台实时同步，绝不崩溃。
 */
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { ThemeStore } from './ThemeStore';

export const KEY_KEEPALIVE_STATUS = 'gnx_keepalive_status';

export class BackgroundKeepAlive {
  private static active: boolean = false;
  private static starting: boolean = false;
  private static cancelListenerBound: boolean = false;

  private static bindCancelListener(): void {
    if (BackgroundKeepAlive.cancelListenerBound) {
      return;
    }
    BackgroundKeepAlive.cancelListenerBound = true;
    try {
      backgroundTaskManager.on('continuousTaskCancel', () => {
        BackgroundKeepAlive.active = false;
        AppStorage.setOrCreate<string>(KEY_KEEPALIVE_STATUS, '后台保活已暂停（切回前台可恢复）');
      });
    } catch (e) {
      // 测试环境或不支持监听时忽略
    }
  }

  static async syncWithClipboardSetting(ctx: common.Context | undefined): Promise<void> {
    if (ThemeStore.clipboardSyncEnabled()) {
      await BackgroundKeepAlive.ensureStarted(ctx);
    } else {
      await BackgroundKeepAlive.stop(ctx);
    }
  }

  static async ensureStarted(ctx: common.Context | undefined): Promise<boolean> {
    if (ctx === undefined || !ThemeStore.clipboardSyncEnabled()) {
      return false;
    }
    if (BackgroundKeepAlive.active || BackgroundKeepAlive.starting) {
      return BackgroundKeepAlive.active;
    }

    const uiCtx: common.UIAbilityContext = ctx as common.UIAbilityContext;
    if (uiCtx.abilityInfo === undefined) {
      return false;
    }

    BackgroundKeepAlive.starting = true;
    BackgroundKeepAlive.bindCancelListener();
    try {
      const wantAgentInfo: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: uiCtx.abilityInfo.bundleName,
            abilityName: uiCtx.abilityInfo.name
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(wantAgentInfo);

      const request = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_TASK_KEEPING];
      request.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.wantAgent = agent;

      if (!request.isModeSupported()) {
        AppStorage.setOrCreate<string>(KEY_KEEPALIVE_STATUS, '当前设备形态不支持后台常驻，切回前台自动同步');
        return false;
      }

      await backgroundTaskManager.startBackgroundRunning(uiCtx, request);
      BackgroundKeepAlive.active = true;
      AppStorage.setOrCreate<string>(KEY_KEEPALIVE_STATUS, '后台低功耗推送已激活（2in1 TASK_KEEPING）');
      return true;
    } catch (_err) {
      // 非 2in1 设备或暂不允许长时任务时优雅降级，不阻断正常使用
      BackgroundKeepAlive.active = false;
      AppStorage.setOrCreate<string>(KEY_KEEPALIVE_STATUS, '仅前台实时同步（当前环境未启用后台常驻）');
      return false;
    } finally {
      BackgroundKeepAlive.starting = false;
    }
  }

  static async stop(ctx: common.Context | undefined): Promise<void> {
    if (ctx === undefined) {
      BackgroundKeepAlive.active = false;
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
    } catch (e) {
      // 未启动过后台任务时静默忽略
    }
    BackgroundKeepAlive.active = false;
    AppStorage.setOrCreate<string>(KEY_KEEPALIVE_STATUS, '');
  }
}
