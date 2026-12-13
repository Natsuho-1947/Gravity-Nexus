/**
 * PR #19：地点 → 地图跳转 helper 单测（MapLauncherHook 注入，无地图应用也能跑）。
 * 覆盖：URI 构造/编码、空地点降级、无可用地图、启动异常、缺少上下文。
 */

import { describe, it, expect } from '@ohos/hypium';
import { buildMapUri, MapLauncher, MapLauncherHook, MapLaunchResult } from '../../../main/ets/model/MapLauncher';

export default function mapLauncherTest() {
  describe('GnxMapLauncherTest', () => {
    it('buildsEncodedGeoUri', 0, () => {
      expect(buildMapUri('')).assertEqual('');
      expect(buildMapUri('   ')).assertEqual('');
      const uri: string = buildMapUri('望京 SOHO');
      expect(uri.indexOf('maps://textSearch?query=') === 0).assertTrue();
      expect(uri.indexOf('%E6%9C%9B%E4%BA%AC') >= 0).assertTrue(); // 中文已 URL 编码
    });

    it('degradesOnEmptyLocation', 0, async () => {
      MapLauncherHook.impl = null;
      const r: MapLaunchResult = await MapLauncher.open('', null);
      expect(r.ok).assertFalse();
      expect(r.reason).assertEqual('empty');
      expect(MapLauncher.messageOf(r)).assertEqual('未设置地点');
    });

    it('reportsNoMapAppWhenLauncherReturnsFalse', 0, async () => {
      MapLauncherHook.impl = () => Promise.resolve(false);
      const r: MapLaunchResult = await MapLauncher.open('人民广场', null);
      expect(r.ok).assertFalse();
      expect(r.reason).assertEqual('noApp');
      expect(MapLauncher.messageOf(r)).assertEqual('未找到可用的地图应用');
      MapLauncherHook.impl = null;
    });

    it('opensSuccessfullyViaHook', 0, async () => {
      MapLauncherHook.impl = () => Promise.resolve(true);
      const r: MapLaunchResult = await MapLauncher.open('人民广场', null);
      expect(r.ok).assertTrue();
      expect(r.uri.indexOf('maps://textSearch?query=') === 0).assertTrue();
      MapLauncherHook.impl = null;
    });

    it('degradesOnLauncherException', 0, async () => {
      MapLauncherHook.impl = () => Promise.reject(new Error('boom'));
      const r: MapLaunchResult = await MapLauncher.open('人民广场', null);
      expect(r.ok).assertFalse();
      expect(r.reason).assertEqual('error');
      expect(MapLauncher.messageOf(r)).assertEqual('打开地图失败，请稍后重试');
      MapLauncherHook.impl = null;
    });

    it('degradesWithoutContextOnRealPath', 0, async () => {
      MapLauncherHook.impl = null;
      const r: MapLaunchResult = await MapLauncher.open('人民广场', null);
      expect(r.ok).assertFalse();
      expect(r.reason).assertEqual('invalid');
    });
  });
}
