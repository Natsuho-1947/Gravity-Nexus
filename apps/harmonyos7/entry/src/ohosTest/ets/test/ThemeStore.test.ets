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
  DEFAULT_TEXT_CONTRAST_MODE,
  DEFAULT_THEME_ID,
  KEY_CALENDAR_SYNC_ENABLED,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_SERVER_TOKEN,
  KEY_SERVER_URL,
  KEY_TEAM_SIDEBAR_WIDTH,
  KEY_TEXT_CONTRAST_MODE,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  THEME_PALETTES,
  ThemePalette,
  ThemeStore,
  isClearGlassStyle,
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

    it('buildsDistinctFrostedAndClearGlassEffectsAndGradients', 0, () => {
      expect(isClearGlassStyle('clear')).assertTrue();
      expect(isClearGlassStyle('liquid')).assertTrue();
      expect(isClearGlassStyle('frosted')).assertFalse();

      const frosted: BackgroundEffectOptions = ThemeStore.buildGlassEffect('minimal_aluminum', 'frosted', '20', '34');
      const clear: BackgroundEffectOptions = ThemeStore.buildGlassEffect('minimal_aluminum', 'clear', '20', '34');
      expect(frosted.radius).assertEqual(20);
      expect(frosted.saturation).assertEqual(1.02);
      expect(clear.radius).assertEqual(4);
      expect(clear.saturation).assertEqual(1.72);
      expect(ThemeStore.glassGradient('frosted', 'minimal_aluminum') === undefined).assertTrue();
      expect(ThemeStore.glassGradient('clear', 'minimal_aluminum') !== undefined).assertTrue();

      const clamped: BackgroundEffectOptions = ThemeStore.buildGlassEffect('warm_gold', 'frosted', '999', '1');
      expect(clamped.radius).assertEqual(36);
      expect(clamped.color).assertEqual(rgbaHex('FFFFFF', 20));
    });

    it('adaptsColorModeToWallpaperLuminanceAndManualContrastOverride', 0, () => {
      // 浅色主题选深色壁纸或深色图库照片时，自动反转为深底浅字
      expect(ThemeStore.effectiveIsDarkOf('warm_gold', 'preset:aurora', '', 'auto')).assertTrue();
      expect(ThemeStore.effectiveIsDarkOf('obsidian_violet', 'preset:linen', '', 'auto')).assertFalse();
      expect(ThemeStore.effectiveIsDarkOf('warm_gold', 'file:///tmp/night.jpg', '1', 'auto')).assertTrue();
      expect(ThemeStore.effectiveIsDarkOf('obsidian_violet', 'file:///tmp/snow.jpg', '0', 'auto')).assertFalse();
      // 手动覆盖优先于自动识别
      expect(ThemeStore.effectiveIsDarkOf('warm_gold', 'preset:linen', '', 'light_text')).assertTrue();
      expect(ThemeStore.effectiveIsDarkOf('obsidian_violet', 'preset:aurora', '', 'dark_text')).assertFalse();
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
      ThemeStore.setGlassStyle('clear');
      ThemeStore.setGlassBlur(18);
      ThemeStore.setGlassOpacity(32);
      ThemeStore.setWallpaperUri('file:///tmp/custom.jpg', undefined, true);
      ThemeStore.setTextContrastMode('light_text');
      ThemeStore.setReduceMotion(true);
      ThemeStore.setProfileName('  哈基米开发机  ');
      ThemeStore.setTeamSidebarWidth(328);
      ThemeStore.setServerConfig('http://192.168.1.25:8765///', 'secret-xyz');
      ThemeStore.setCalendarSyncEnabled(false);

      expect(ThemeStore.teamSidebarWidth()).assertEqual(328);
      expect(ThemeStore.serverUrl()).assertEqual('http://192.168.1.25:8765');
      expect(ThemeStore.serverToken()).assertEqual('secret-xyz');
      expect(ThemeStore.calendarSyncEnabled()).assertFalse();
      expect(ThemeStore.isReduceMotion()).assertTrue();

      AppStorage.setOrCreate<string>(KEY_THEME_ID, DEFAULT_THEME_ID);
      AppStorage.setOrCreate<string>(KEY_GLASS_STYLE, DEFAULT_GLASS_STYLE);
      AppStorage.setOrCreate<string>(KEY_GLASS_BLUR, DEFAULT_GLASS_BLUR);
      AppStorage.setOrCreate<string>(KEY_GLASS_OPACITY, DEFAULT_GLASS_OPACITY);
      AppStorage.setOrCreate<string>(KEY_WALLPAPER_URI, '');
      AppStorage.setOrCreate<string>(KEY_WALLPAPER_LUMA_DARK, '');
      AppStorage.setOrCreate<string>(KEY_TEXT_CONTRAST_MODE, DEFAULT_TEXT_CONTRAST_MODE);
      AppStorage.setOrCreate<string>(KEY_REDUCE_MOTION, '0');
      AppStorage.setOrCreate<string>(KEY_PROFILE_NAME, '');
      AppStorage.setOrCreate<string>(KEY_TEAM_SIDEBAR_WIDTH, '240');
      AppStorage.setOrCreate<string>(KEY_SERVER_URL, DEFAULT_SERVER_URL);
      AppStorage.setOrCreate<string>(KEY_SERVER_TOKEN, DEFAULT_SERVER_TOKEN);
      AppStorage.setOrCreate<string>(KEY_CALENDAR_SYNC_ENABLED, '1');

      ReliableStore.initForTest(storePath);

      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('obsidian_violet');
      expect(AppStorage.get<string>(KEY_GLASS_STYLE)).assertEqual('clear');
      expect(AppStorage.get<string>(KEY_GLASS_BLUR)).assertEqual('18');
      expect(AppStorage.get<string>(KEY_GLASS_OPACITY)).assertEqual('32');
      expect(AppStorage.get<string>(KEY_WALLPAPER_URI)).assertEqual('file:///tmp/custom.jpg');
      expect(AppStorage.get<string>(KEY_WALLPAPER_LUMA_DARK)).assertEqual('1');
      expect(AppStorage.get<string>(KEY_TEXT_CONTRAST_MODE)).assertEqual('light_text');
      expect(AppStorage.get<string>(KEY_REDUCE_MOTION)).assertEqual('1');
      expect(AppStorage.get<string>(KEY_PROFILE_NAME)).assertEqual('哈基米开发机');
      expect(AppStorage.get<string>(KEY_TEAM_SIDEBAR_WIDTH)).assertEqual('328');
      expect(AppStorage.get<string>(KEY_SERVER_URL)).assertEqual('http://192.168.1.25:8765');
      expect(AppStorage.get<string>(KEY_SERVER_TOKEN)).assertEqual('secret-xyz');
      expect(AppStorage.get<string>(KEY_CALENDAR_SYNC_ENABLED)).assertEqual('0');

      try {
        fs.unlinkSync(storePath);
      } catch (e) {}
    });
  });
}
