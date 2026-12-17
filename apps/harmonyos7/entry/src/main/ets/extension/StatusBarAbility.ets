/**
 * Fold S 2in1 桌面状态栏图标点击弹出面板（与主进程共享 AppStorage）。
 */
import { StatusBarViewExtensionAbility } from '@kit.DeskTopExtensionKit';
import { UIExtensionContentSession, Want } from '@kit.AbilityKit';

export default class StatusBarAbility extends StatusBarViewExtensionAbility {
  onSessionCreate(_want: Want, session: UIExtensionContentSession): void {
    try {
      session.loadContent('pages/StatusBarPanel');
    } catch (e) {
      // session 已销毁时静默忽略
    }
  }
}
