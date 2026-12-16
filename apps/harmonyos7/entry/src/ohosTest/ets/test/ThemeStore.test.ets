import { describe, it, expect } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ReliableStore } from '../../../main/ets/model/ReliableStore';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_SERVER_TOKEN,
  DEFAULT_SERVER_URL,
  DEFAULT_THEME_ID,
  KEY_CALENDAR_SYNC_ENABLED,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_SERVER_TOKEN,
  KEY_SERVER_URL,
  KEY_THEME_ID,
  KEY_WALLPAPER_URI,
  THEME_PALETTES,
  ThemePalette,
  ThemeStore,
  rgbaHex
} from '../../../main/ets/model/ThemeStore';

export default function themeStoreTest() {
  describe('GnxThemeStoreTest', () => {
    it('definesSixRestrainedPalettesWithLightAndDarkSplit', 0, () => {
      expect(THEME_PALETTES.length).assertEqual(6);
      const ids: string[] = THEME_PALETTES.map((p: ThemePalette) => p.id);
      expect(ids.indexOf('minimal_aluminum') >= 0).assertTrue();
      expect(ids.indexOf('obsidian_violet') >= 0).assertTrue();
      expect(ThemeStore.paletteById('nonexistent').id).assertEqual(DEFAULT_THEME_ID);
    });

    it('buildsDistinctFrostedAndLiquidGlassEffectsWithClamping', 0, () => {
      const frosted: BackgroundEffectOptions = ThemeStore.buildGlassEffect('minimal_aluminum', 'frosted', '20', '30');
      const liquid: BackgroundEffectOptions = ThemeStore.buildGlassEffect('obsidian_violet', 'liquid', '20', '30');
      expect(frosted.radius).assertEqual(20);
      expect(frosted.saturation).assertEqual(1.05);
      expect(liquid.radius).assertEqual(13);
      expect(liquid.saturation).assertEqual(1.58);
      expect(liquid.brightness).assertEqual(1.12);

      // Out-of-range clamp verification
      const clamped: BackgroundEffectOptions = ThemeStore.buildGlassEffect('warm_gold', 'frosted', '999', '1');
      expect(clamped.radius).assertEqual(32);
      expect(clamped.color).assertEqual(rgbaHex('FFFFFF', 10));
    });

    it('normalizesServerConfigAndRoundTripsThroughReliableStore', 0, () => {
      const ctx: common.Context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const storePath: string = ctx.filesDir + '/gnx_store_theme_test.json';
      try {
        if (fs.accessSync(storePath)) {
          fs.unlinkSync(storePath);
        }
      } catch (e) {}

      ThemeStore.initDefaults();
      ReliableStore.initForTest(storePath);

      ThemeStore.setThemeId('obsidian_violet');
      ThemeStore.setGlassStyle('liquid');
      ThemeStore.setGlassBlur(18);
      ThemeStore.setGlassOpacity(32);
      ThemeStore.setWallpaperUri('preset:aurora');
      ThemeStore.setReduceMotion(true);
      ThemeStore.setProfileName('  哈基米开发机  ');
      ThemeStore.setServerConfig('http://192.168.1.25:8765///', 'secret-xyz');
      ThemeStore.setCalendarSyncEnabled(false);

      expect(ThemeStore.serverUrl()).assertEqual('http://192.168.1.25:8765');
      expect(ThemeStore.serverToken()).assertEqual('secret-xyz');
      expect(ThemeStore.calendarSyncEnabled()).assertFalse();
      expect(ThemeStore.isReduceMotion()).assertTrue();

      // Clear AppStorage keys and reload from disk to prove persistence registration
      AppStorage.setOrCreate<string>(KEY_THEME_ID, DEFAULT_THEME_ID);
      AppStorage.setOrCreate<string>(KEY_GLASS_STYLE, DEFAULT_GLASS_STYLE);
      AppStorage.setOrCreate<string>(KEY_GLASS_BLUR, DEFAULT_GLASS_BLUR);
      AppStorage.setOrCreate<string>(KEY_GLASS_OPACITY, DEFAULT_GLASS_OPACITY);
      AppStorage.setOrCreate<string>(KEY_WALLPAPER_URI, '');
      AppStorage.setOrCreate<string>(KEY_REDUCE_MOTION, '0');
      AppStorage.setOrCreate<string>(KEY_PROFILE_NAME, '');
      AppStorage.setOrCreate<string>(KEY_SERVER_URL, DEFAULT_SERVER_URL);
      AppStorage.setOrCreate<string>(KEY_SERVER_TOKEN, DEFAULT_SERVER_TOKEN);
      AppStorage.setOrCreate<string>(KEY_CALENDAR_SYNC_ENABLED, '1');

      ReliableStore.initForTest(storePath);

      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('obsidian_violet');
      expect(AppStorage.get<string>(KEY_GLASS_STYLE)).assertEqual('liquid');
      expect(AppStorage.get<string>(KEY_GLASS_BLUR)).assertEqual('18');
      expect(AppStorage.get<string>(KEY_GLASS_OPACITY)).assertEqual('32');
      expect(AppStorage.get<string>(KEY_WALLPAPER_URI)).assertEqual('preset:aurora');
      expect(AppStorage.get<string>(KEY_REDUCE_MOTION)).assertEqual('1');
      expect(AppStorage.get<string>(KEY_PROFILE_NAME)).assertEqual('哈基米开发机');
      expect(AppStorage.get<string>(KEY_SERVER_URL)).assertEqual('http://192.168.1.25:8765');
      expect(AppStorage.get<string>(KEY_SERVER_TOKEN)).assertEqual('secret-xyz');
      expect(AppStorage.get<string>(KEY_CALENDAR_SYNC_ENABLED)).assertEqual('0');

      try {
        fs.unlinkSync(storePath);
      } catch (e) {}
    });
  });
}
