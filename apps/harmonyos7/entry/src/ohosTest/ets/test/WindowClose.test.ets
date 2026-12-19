/**
 * 窗口关闭拦截与退出行为测试（无条件拦截关闭并支持应用退出放行）。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import { WindowCloseController } from '../../../main/ets/model/WindowCloseController';

export default function windowCloseTest() {
  describe('WindowCloseBehaviorTest', () => {
    beforeEach(() => {
      WindowCloseController.resetForTest();
    });

    afterEach(() => {
      WindowCloseController.resetForTest();
    });

    it('should intercept close by default without needing a toggle', 0, async () => {
      const intercept: boolean = await WindowCloseController.handleWindowWillClose();
      expect(intercept).assertTrue();
    });

    it('should continue intercepting close after foreground restore transitions', 0, async () => {
      const firstClose: boolean = await WindowCloseController.handleWindowWillClose();
      expect(firstClose).assertTrue();

      WindowCloseController.markForeground();
      const afterMark: boolean = await WindowCloseController.handleWindowWillClose();
      expect(afterMark).assertTrue();

      await WindowCloseController.restoreToForeground();
      const afterRestore: boolean = await WindowCloseController.handleWindowWillClose();
      expect(afterRestore).assertTrue();
    });

    it('should allow close once quitApplication authorizes termination', 0, async () => {
      const beforeQuit: boolean = await WindowCloseController.handleWindowWillClose();
      expect(beforeQuit).assertTrue();

      await WindowCloseController.quitApplication();
      const afterQuit: boolean = await WindowCloseController.handleWindowWillClose();
      expect(afterQuit).assertFalse();
    });
  });
}
