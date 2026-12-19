/**
 * 窗口关闭拦截与后台驻留配置测试（不依赖真实桌面窗口即可验证拦截策略与持久化）。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import { DEFAULT_CLOSE_TO_BACKGROUND, KEY_CLOSE_TO_BACKGROUND, ThemeStore } from '../../../main/ets/model/ThemeStore';
import { WindowCloseController } from '../../../main/ets/model/WindowCloseController';

export default function windowCloseTest() {
  describe('WindowCloseTest', () => {
    beforeEach(() => {
      ThemeStore.initDefaults();
      WindowCloseController.resetForTest();
    });

    afterEach(() => {
      WindowCloseController.resetForTest();
      ThemeStore.initDefaults();
    });

    it('defaults close-to-background enabled and toggles cleanly', 0, () => {
      expect(DEFAULT_CLOSE_TO_BACKGROUND).assertEqual('1');
      expect(ThemeStore.closeToBackgroundEnabled()).assertTrue();

      ThemeStore.setCloseToBackgroundEnabled(false);
      expect(ThemeStore.closeToBackgroundEnabled()).assertFalse();
      expect(AppStorage.get<string>(KEY_CLOSE_TO_BACKGROUND)).assertEqual('0');

      ThemeStore.setCloseToBackgroundEnabled(true);
      expect(ThemeStore.closeToBackgroundEnabled()).assertTrue();
      expect(AppStorage.get<string>(KEY_CLOSE_TO_BACKGROUND)).assertEqual('1');
    });

    it('intercepts windowWillClose when enabled and allows exit when disabled or quitting', 0, async () => {
      ThemeStore.setCloseToBackgroundEnabled(true);
      const intercept: boolean = await WindowCloseController.handleWindowWillClose();
      expect(intercept).assertTrue();

      ThemeStore.setCloseToBackgroundEnabled(false);
      const allowNormalClose: boolean = await WindowCloseController.handleWindowWillClose();
      expect(allowNormalClose).assertFalse();

      ThemeStore.setCloseToBackgroundEnabled(true);
      await WindowCloseController.quitApplication();
      const allowAfterQuit: boolean = await WindowCloseController.handleWindowWillClose();
      expect(allowAfterQuit).assertFalse();
    });
  });
}
