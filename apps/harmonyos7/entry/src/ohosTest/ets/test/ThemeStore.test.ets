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
  KEY_FOLLOW_SYSTEM_THEME,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_LAST_DARK_THEME,
  KEY_LAST_LIGHT_THEME,
  KEY_PROFILE_NAME,
  KEY_REDUCE_MOTION,
  KEY_SERVER_TOKEN,
  KEY_SERVER_URL,
  KEY_SYSTEM_DARK,
  KEY_TEAM_SIDEBAR_WIDTH,
  KEY_TEXT_CONTRAST_MODE,
  KEY_TEXT_LIGHT,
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
      const darkClear: BackgroundEffectOptions = ThemeStore.buildGlassEffect('obsidian_violet', 'clear', '20', '34');
      expect(frosted.radius).assertEqual(20);
      expect(frosted.saturation).assertEqual(1.02);
      expect(clear.radius).assertEqual(4);
      expect(clear.saturation).assertEqual(1.65);
      expect(darkClear.brightness !== undefined && darkClear.brightness <= 1.0).assertTrue();
      expect(ThemeStore.glassGradient('frosted', 'minimal_aluminum') === undefined).assertTrue();
      expect(ThemeStore.glassGradient('clear', 'minimal_aluminum') !== undefined).assertTrue();

      const clamped: BackgroundEffectOptions = ThemeStore.buildGlassEffect('warm_gold', 'frosted', '999', '1');
      expect(clamped.radius).assertEqual(36);
      expect(clamped.color).assertEqual(rgbaHex('FFFFFF', 20));
    });

    it('decouplesSurfaceDarknessFromManualTextContrastMode', 0, () => {
      // Issue #32 回归守护：深色主题 + 手动深色文字时，侧栏/表面仍保持深色，仅文字颜色反转
      ThemeStore.initDefaults();
      ThemeStore.setThemeId('obsidian_violet');
      ThemeStore.setWallpaperUri('');
      ThemeStore.setTextContrastMode('dark_text');

      expect(ThemeStore.surfaceIsDarkOf('obsidian_violet', '', '')).assertTrue();
      expect(ThemeStore.adaptiveSidebarSolid('obsidian_violet', '', '')).assertEqual('#14131D');
      expect(ThemeStore.adaptiveScrimRgb('obsidian_violet', '', '')).assertEqual('0D0F14');
      expect(ThemeStore.textIsLightOf('obsidian_violet', '', '', 'dark_text')).assertFalse();
      expect(AppStorage.get<string>(KEY_TEXT_LIGHT)).assertEqual('0');

      // 浅色主题 + 深色壁纸自动反色；手动切换浅/深文字只改文字，不翻白背景
      expect(ThemeStore.surfaceIsDarkOf('warm_gold', 'preset:aurora', '')).assertTrue();
      expect(ThemeStore.surfaceIsDarkOf('obsidian_violet', 'preset:linen', '')).assertFalse();
      expect(ThemeStore.surfaceIsDarkOf('warm_gold', 'file:///tmp/night.jpg', '1')).assertTrue();
      expect(ThemeStore.surfaceIsDarkOf('obsidian_violet', 'file:///tmp/snow.jpg', '0')).assertFalse();
      expect(ThemeStore.textIsLightOf('obsidian_violet', 'preset:aurora', '', 'dark_text')).assertFalse();
      expect(ThemeStore.textIsLightOf('warm_gold', 'preset:linen', '', 'light_text')).assertTrue();
    });

    it('switchesBetweenFollowSystemAndCustomPaletteModes', 0, () => {
      ThemeStore.initDefaults();
      ThemeStore.setThemeId('minimal_aluminum');
      ThemeStore.setThemeId('pine_terminal');
      expect(AppStorage.get<string>(KEY_LAST_LIGHT_THEME)).assertEqual('minimal_aluminum');
      expect(AppStorage.get<string>(KEY_LAST_DARK_THEME)).assertEqual('pine_terminal');

      ThemeStore.setFollowSystem(true);
      ThemeStore.handleSystemColorModeChange(false);
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('minimal_aluminum');
      ThemeStore.handleSystemColorModeChange(true);
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('pine_terminal');

      // 手动选自定义配色时自动退出跟随系统
      ThemeStore.setThemeId('glacier_blue');
      expect(ThemeStore.isFollowSystem()).assertFalse();
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('glacier_blue');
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
      AppStorage.setOrCreate<string>(KEY_SYSTEM_DARK, '1');
      ThemeStore.setFollowSystem(true);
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
      AppStorage.setOrCreate<string>(KEY_FOLLOW_SYSTEM_THEME, '0');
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
      expect(AppStorage.get<string>(KEY_FOLLOW_SYSTEM_THEME)).assertEqual('1');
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

    it('preventsRecursiveColorModeUpdatesUnderFollowSystem', 0, () => {
      // Issue #33 回归守护：跟随系统 + 无壁纸下，连续触发配置回调与 syncResolvedStates 不得栈溢出
      const ctx: common.Context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      ThemeStore.initDefaults();
      ThemeStore.setThemeId('minimal_aluminum');
      ThemeStore.setThemeId('obsidian_violet');
      ThemeStore.setWallpaperUri('');
      AppStorage.setOrCreate<string>(KEY_SYSTEM_DARK, '0');
      ThemeStore.setFollowSystem(true, ctx);

      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('minimal_aluminum');
      expect(AppStorage.get<string>(KEY_TEXT_LIGHT)).assertEqual('0');

      // 模拟系统连续下发相同的浅色配置及深浅切换，不应递归调用 setColorMode 或崩溃
      for (let i: number = 0; i < 40; i++) {
        ThemeStore.handleSystemColorModeChange(false, ctx);
        ThemeStore.syncResolvedStates(ctx);
      }
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('minimal_aluminum');
      expect(AppStorage.get<string>(KEY_TEXT_LIGHT)).assertEqual('0');

      ThemeStore.handleSystemColorModeChange(true, ctx);
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('obsidian_violet');
      expect(AppStorage.get<string>(KEY_TEXT_LIGHT)).assertEqual('1');

      ThemeStore.handleSystemColorModeChange(false, ctx);
      expect(AppStorage.get<string>(KEY_THEME_ID)).assertEqual('minimal_aluminum');
      expect(AppStorage.get<string>(KEY_TEXT_LIGHT)).assertEqual('0');
    });
  });
}
