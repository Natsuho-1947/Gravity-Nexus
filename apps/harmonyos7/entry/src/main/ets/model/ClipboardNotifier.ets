/**
 * 跨端剪贴板同步提醒分发器（前台应用内浮层通知 + 后台系统通知横幅）。
 * 受设置开关 `KEY_CLIPBOARD_NOTIFY_ENABLED` 统一控制，可随时关闭。
 */
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { ClipboardEntry } from '../net/ClipboardClient';
import { ThemeStore } from './ThemeStore';

export const KEY_CLIPBOARD_TOAST_JSON = 'gnx_clipboard_toast_json';
const CLIPBOARD_NOTIFY_ID = 41001;

export interface ClipboardToastPayload {
  id: string;
  sourceDevice: string;
  preview: string;
  ts: number;
}

export class ClipboardNotifier {
  private static hostCtx: common.Context | undefined = undefined;
  private static lastNotifiedId: string = '';

  static setContext(ctx: common.Context | undefined): void {
    ClipboardNotifier.hostCtx = ctx;
  }

  static resetForTest(): void {
    ClipboardNotifier.lastNotifiedId = '';
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_TOAST_JSON, '');
  }

  static dismissToast(): void {
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_TOAST_JSON, '');
  }

  static async requestPermissionIfNeeded(ctx?: common.Context): Promise<void> {
    const target: common.Context | undefined = ctx !== undefined ? ctx : ClipboardNotifier.hostCtx;
    if (target === undefined) {
      return;
    }
    try {
      const enabled: boolean = notificationManager.isNotificationEnabledSync();
      if (!enabled) {
        const uiCtx: common.UIAbilityContext = target as common.UIAbilityContext;
        if (uiCtx.abilityInfo !== undefined) {
          await notificationManager.requestEnableNotification(uiCtx);
        }
      }
    } catch (e) {
      // 用户拒绝或不支持通知弹窗时不阻断同步功能
    }
  }

  static notifyRemoteSynced(entry: ClipboardEntry, autoWritten: boolean): void {
    if (!ThemeStore.clipboardNotifyEnabled()) {
      return;
    }
    if (entry.id !== '' && entry.id === ClipboardNotifier.lastNotifiedId) {
      return;
    }
    ClipboardNotifier.lastNotifiedId = entry.id !== '' ? entry.id : entry.sha256;

    const compact: string = entry.text.replace(/\s+/g, ' ').trim();
    const preview: string = compact.length > 72 ? compact.substring(0, 72) + '…' : compact;
    const payload: ClipboardToastPayload = {
      id: ClipboardNotifier.lastNotifiedId,
      sourceDevice: entry.sourceDevice,
      preview: preview,
      ts: Date.now()
    };
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_TOAST_JSON, JSON.stringify(payload));

    const inFg: boolean | undefined = AppStorage.get<boolean>('gnx_app_in_foreground');
    if (inFg === false && ClipboardNotifier.hostCtx !== undefined) {
      const titlePrefix: string = autoWritten ? '已同步来自 ' : '收到来自 ';
      ClipboardNotifier.publishSystemBanner(
        titlePrefix + entry.sourceDevice + ' 的剪贴板',
        preview
      ).catch(() => {
        // 无通知权限时不报错
      });
    }
  }

  private static async publishSystemBanner(title: string, text: string): Promise<void> {
    const ctx: common.Context | undefined = ClipboardNotifier.hostCtx;
    if (ctx === undefined) {
      return;
    }
    try {
      if (!notificationManager.isNotificationEnabledSync()) {
        return;
      }
    } catch (e) {
      return;
    }

    let agent: WantAgent | undefined = undefined;
    const uiCtx: common.UIAbilityContext = ctx as common.UIAbilityContext;
    if (uiCtx.abilityInfo !== undefined) {
      try {
        const info: wantAgent.WantAgentInfo = {
          wants: [
            {
              bundleName: uiCtx.abilityInfo.bundleName,
              abilityName: uiCtx.abilityInfo.name
            }
          ],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 41001,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        };
        agent = await wantAgent.getWantAgent(info);
      } catch (e) {
        agent = undefined;
      }
    }

    const req: notificationManager.NotificationRequest = {
      id: CLIPBOARD_NOTIFY_ID,
      notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: title,
          text: text === '' ? '内容已更新' : text
        }
      },
      tapDismissed: true,
      wantAgent: agent
    };
    await notificationManager.publish(req);
  }
}
