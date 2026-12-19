/**
 * Fold S 2in1 桌面状态栏图标点击弹出面板（与主进程共享 AppStorage）。
 */
import { StatusBarViewExtensionAbility } from '@kit.DeskTopExtensionKit';
import { UIExtensionContentSession, Want } from '@kit.AbilityKit';
import { WindowCloseController } from '../model/WindowCloseController';

export default class StatusBarAbility extends StatusBarViewExtensionAbility {
  onSessionCreate(_want: Want, session: UIExtensionContentSession): void {
    WindowCloseController.setExtensionSession(session);
    try {
      session.loadContent('pages/StatusBarPanel');
    } catch (_e) {
      // session 已销毁时静默忽略
    }
  }

  onSessionDestroy(): void {
    WindowCloseController.setExtensionSession(undefined);
  }
}
