/**
 * 应用主题、跟随系统深浅、玻璃质感（磨砂 / 清透）、自定义壁纸与背景/文字解耦状态中心。
 * 核心约束（Issue #32）：
 * - 表面/侧栏/玻璃/遮罩/ColorMode 明暗由 surfaceIsDarkOf(themeId, wallpaperUri, lumaDark) 决定，绝不受手动文字反色影响；
 * - 手动文字颜色（自动 / 浅色文字 / 深色文字）仅作用于文本前景色 key `gnx_text_light`，绝不反白侧栏或卡片背景；
 * - 支持「跟随系统自动切换深浅配色」与「自定义配色」双模式切换。
 */
import { ConfigurationConstant, common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';

const DOMAIN = 0x0000;
const TAG = 'GNX';

export const KEY_THEME_ID = 'gnx_theme_id';
export const KEY_FOLLOW_SYSTEM_THEME = 'gnx_follow_system_theme';
export const KEY_LAST_LIGHT_THEME = 'gnx_last_light_theme';
export const KEY_LAST_DARK_THEME = 'gnx_last_dark_theme';
export const KEY_SYSTEM_DARK = 'gnx_system_dark';
export const KEY_TEXT_LIGHT = 'gnx_text_light';

export const KEY_GLASS_STYLE = 'gnx_glass_style';
export const KEY_GLASS_BLUR = 'gnx_glass_blur';
export const KEY_GLASS_OPACITY = 'gnx_glass_opacity';
export const KEY_WALLPAPER_URI = 'gnx_wallpaper_uri';
export const KEY_WALLPAPER_SCRIM = 'gnx_wallpaper_scrim';
export const KEY_WALLPAPER_BLUR = 'gnx_wallpaper_blur';
export const KEY_WALLPAPER_LUMA_DARK = 'gnx_wallpaper_luma_dark';
export const KEY_TEXT_CONTRAST_MODE = 'gnx_text_contrast_mode'; // 'auto' | 'light_text' | 'dark_text'
export const KEY_REDUCE_MOTION = 'gnx_reduce_motion';

export const KEY_PROFILE_NAME = 'gnx_profile_name';
export const KEY_PROFILE_AVATAR = 'gnx_profile_avatar';
export const KEY_PROFILE_DEVICE_LABEL = 'gnx_profile_device_label';
export const KEY_TEAM_SIDEBAR_WIDTH = 'gnx_team_sidebar_width';

export const KEY_SERVER_URL = 'gnx_server_url';
export const KEY_SERVER_TOKEN = 'gnx_server_token';
export const KEY_CALENDAR_SYNC_ENABLED = 'gnx_calendar_sync_enabled';
export const KEY_CLIPBOARD_SYNC_ENABLED = 'gnx_clipboard_sync_enabled';
export const KEY_CLIPBOARD_AUTO_WRITE = 'gnx_clipboard_auto_write';
export const KEY_CLIPBOARD_NOTIFY_ENABLED = 'gnx_clipboard_notify_enabled';
export const KEY_CLIPBOARD_RETENTION_MINUTES = 'gnx_clipboard_retention_minutes';
export const KEY_CLIPBOARD_STATE = 'gnx_clipboard_state';
export const KEY_NOTES_SYNC_ENABLED = 'gnx_notes_sync_enabled';
export const KEY_NOTES_STATE = 'gnx_notes_state';
export const KEY_CUSTOM_COLOR_SLOTS = 'gnx_custom_color_slots';
export const KEY_HANDWRITE_MATH = 'gnx_handwrite_math';
export const CUSTOM_COLOR_SLOT_COUNT: number = 16;

export const KEY_NOTIFY_ENABLED = 'gnx_notify_enabled';
export const KEY_NOTIFY_PROPOSALS = 'gnx_notify_proposals';
export const KEY_NOTIFY_LEAD_MINUTES = 'gnx_notify_lead_minutes';

export const DEFAULT_THEME_ID = 'warm_gold';
export const DEFAULT_FOLLOW_SYSTEM_THEME = '0';
export const DEFAULT_LAST_LIGHT_THEME = 'warm_gold';
export const DEFAULT_LAST_DARK_THEME = 'obsidian_violet';
export const DEFAULT_SYSTEM_DARK = '0';
export const DEFAULT_TEXT_LIGHT = '0';

export const DEFAULT_GLASS_STYLE = 'frosted'; // 'frosted'(磨砂) | 'clear'(清透)
export const DEFAULT_GLASS_BLUR = '20';
export const DEFAULT_GLASS_OPACITY = '34';
export const DEFAULT_WALLPAPER_URI = '';
export const DEFAULT_WALLPAPER_SCRIM = '22';
export const DEFAULT_WALLPAPER_BLUR = '4';
export const DEFAULT_WALLPAPER_LUMA_DARK = '';
export const DEFAULT_TEXT_CONTRAST_MODE = 'auto';
export const DEFAULT_REDUCE_MOTION = '0';

export const DEFAULT_PROFILE_NAME = 'Natsuho';
export const DEFAULT_PROFILE_AVATAR = '';
export const DEFAULT_PROFILE_DEVICE_LABEL = 'Fold S 工作台';
export const DEFAULT_TEAM_SIDEBAR_WIDTH = '240';

export const DEFAULT_SERVER_URL = 'http://127.0.0.1:8765';
export const DEFAULT_SERVER_TOKEN = 'gnx-dev-token';
export const DEFAULT_CALENDAR_SYNC_ENABLED = '1';
export const DEFAULT_CLIPBOARD_SYNC_ENABLED = '0';
export const DEFAULT_CLIPBOARD_AUTO_WRITE = '1';
export const DEFAULT_CLIPBOARD_NOTIFY_ENABLED = '1';
export const DEFAULT_CLIPBOARD_RETENTION_MINUTES = '60';
export const DEFAULT_CLIPBOARD_STATE = '';
export const DEFAULT_NOTES_SYNC_ENABLED = '1';
export const DEFAULT_NOTES_STATE = '';
export const DEFAULT_CUSTOM_COLOR_SLOTS = '';
export const DEFAULT_HANDWRITE_MATH = '1';

export const DEFAULT_NOTIFY_ENABLED = '1';
export const DEFAULT_NOTIFY_PROPOSALS = '1';
export const DEFAULT_NOTIFY_LEAD_MINUTES = '15';

export class ThemePalette {
  id: string;
  name: string;
  subtitle: string;
  isDark: boolean;
  bgTop: string;
  bgBottom: string;
  blobPrimary: string;
  blobSecondary: string;
  sidebarSolid: string;
  accent: string;
  navActiveBg: string;
  glassRgb: string;
  frostedBorder: string;
  liquidSpecularTop: string;
  liquidSpecularLeft: string;
  liquidSpecularEdge: string;
  liquidSpecularBottom: string;
  previewSurface: string;

  constructor(
    id: string,
    name: string,
    subtitle: string,
    isDark: boolean,
    bgTop: string,
    bgBottom: string,
    blobPrimary: string,
    blobSecondary: string,
    sidebarSolid: string,
    accent: string,
    navActiveBg: string,
    glassRgb: string,
    frostedBorder: string,
    liquidSpecularTop: string,
    liquidSpecularLeft: string,
    liquidSpecularEdge: string,
    liquidSpecularBottom: string,
    previewSurface: string
  ) {
    this.id = id;
    this.name = name;
    this.subtitle = subtitle;
    this.isDark = isDark;
    this.bgTop = bgTop;
    this.bgBottom = bgBottom;
    this.blobPrimary = blobPrimary;
    this.blobSecondary = blobSecondary;
    this.sidebarSolid = sidebarSolid;
    this.accent = accent;
    this.navActiveBg = navActiveBg;
    this.glassRgb = glassRgb;
    this.frostedBorder = frostedBorder;
    this.liquidSpecularTop = liquidSpecularTop;
    this.liquidSpecularLeft = liquidSpecularLeft;
    this.liquidSpecularEdge = liquidSpecularEdge;
    this.liquidSpecularBottom = liquidSpecularBottom;
    this.previewSurface = previewSurface;
  }
}

export class WallpaperPreset {
  id: string;
  name: string;
  desc: string;
  isDarkBg: boolean;
  topColor: string;
  midColor: string;
  bottomColor: string;
  glowA: string;
  glowB: string;

  constructor(
    id: string,
    name: string,
    desc: string,
    isDarkBg: boolean,
    topColor: string,
    midColor: string,
    bottomColor: string,
    glowA: string,
    glowB: string
  ) {
    this.id = id;
    this.name = name;
    this.desc = desc;
    this.isDarkBg = isDarkBg;
    this.topColor = topColor;
    this.midColor = midColor;
    this.bottomColor = bottomColor;
    this.glowA = glowA;
    this.glowB = glowB;
  }
}

export const THEME_PALETTES: ThemePalette[] = [
  new ThemePalette(
    'warm_gold',
    '暖金 · 引枢',
    '象牙纸感与克制琥珀金',
    false,
    '#FDFDFE',
    '#F0F0F3',
    '#1FB8860B',
    '#14D4AF37',
    '#F4F4F6',
    '#B8860B',
    '#14B8860B',
    'FFFFFF',
    '#1E000000',
    '#D8FFFFFF',
    '#99FFFFFF',
    '#2E000000',
    '#3B000000',
    '#FFFFFF'
  ),
  new ThemePalette(
    'minimal_aluminum',
    '白灰 · 极简铝',
    '阳极氧化银灰与石墨锚点',
    false,
    '#FAFAFC',
    '#E8EAEF',
    '#16475569',
    '#1264748B',
    '#F1F2F5',
    '#475569',
    '#14475569',
    'FFFFFF',
    '#22000000',
    '#E0FFFFFF',
    '#AAFFFFFF',
    '#2C475569',
    '#380F172A',
    '#F8FAFC'
  ),
  new ThemePalette(
    'glacier_blue',
    '冰川 · 精密蓝',
    '冷调雾白与精确工程蓝',
    false,
    '#F7FAFF',
    '#EAF1FA',
    '#1A2563EB',
    '#140EA5E9',
    '#F0F4FA',
    '#2563EB',
    '#142563EB',
    'FFFFFF',
    '#1F1E3A8A',
    '#E0FFFFFF',
    '#A8E0F2FE',
    '#2E2563EB',
    '#361E3A8A',
    '#F8FBFF'
  ),
  new ThemePalette(
    'obsidian_violet',
    '黑紫 · 曜石星云',
    '深邃曜石底与静谧星云紫',
    true,
    '#161520',
    '#0C0B12',
    '#2B8B6CF6',
    '#1E6366F1',
    '#14131D',
    '#A78BFA',
    '#268B6CF6',
    '1E1C2B',
    '#2AFFFFFF',
    '#88C4B5FD',
    '#55A78BFA',
    '#2CFFFFFF',
    '#24000000',
    '#232133'
  ),
  new ThemePalette(
    'pine_terminal',
    '墨绿 · 松烟终端',
    '冷杉暗夜与低饱和翡翠光',
    true,
    '#111917',
    '#0A100F',
    '#2434D399',
    '#1A10B981',
    '#101715',
    '#34D399',
    '#2234D399',
    '172420',
    '#26FFFFFF',
    '#776EE7B7',
    '#4A34D399',
    '#28FFFFFF',
    '#24000000',
    '#1A2824'
  ),
  new ThemePalette(
    'titanium_silver',
    '深空 · 钛银',
    '深空灰黑与拉丝原色钛银',
    true,
    '#1C1D21',
    '#101114',
    '#1E9CA3AF',
    '#14E5E7EB',
    '#16171A',
    '#D1D5DB',
    '#1FFFFFFF',
    '25272C',
    '#2CFFFFFF',
    '#88FFFFFF',
    '#5CE5E7EB',
    '#2EFFFFFF',
    '#24000000',
    '#2A2C32'
  )
];

export const WALLPAPER_PRESETS: WallpaperPreset[] = [
  new WallpaperPreset(
    'preset:horizon',
    '晨雾地平线',
    '冷调微光层叠',
    true,
    '#0F172A',
    '#1E293B',
    '#334155',
    '#4838BDF8',
    '#36818CF8'
  ),
  new WallpaperPreset(
    'preset:aurora',
    '静谧极光',
    '曜石深空与紫青极光',
    true,
    '#0B1020',
    '#1B1738',
    '#111827',
    '#52A78BFA',
    '#3B2DD4BF'
  ),
  new WallpaperPreset(
    'preset:linen',
    '极简铝箔',
    'Mac 银灰漫反射光面',
    false,
    '#F8FAFC',
    '#E2E8F0',
    '#CBD5E1',
    '#38FFFFFF',
    '#2E64748B'
  )
];

export function rgbaHex(rgb6: string, alphaPercent: number): string {
  const cleanRgb: string = rgb6.startsWith('#') ? rgb6.substring(1) : rgb6;
  const clamped: number = Math.max(0, Math.min(100, Math.round(alphaPercent)));
  const alphaByte: number = Math.round((clamped / 100) * 255);
  let hex: string = alphaByte.toString(16).toUpperCase();
  if (hex.length < 2) {
    hex = '0' + hex;
  }
  return '#' + hex + cleanRgb;
}

export function clampInt(raw: string | undefined, fallback: number, min: number, max: number): number {
  if (raw === undefined || raw === '') {
    return fallback;
  }
  const n: number = Math.round(Number(raw));
  if (isNaN(n)) {
    return fallback;
  }
  return Math.max(min, Math.min(max, n));
}

export function isClearGlassStyle(style: string | undefined): boolean {
  return style === 'clear' || style === 'liquid';
}

export class ThemeStore {
  // 防止 setColorMode -> onConfigurationUpdate -> handleSystemColorModeChange -> syncResolvedStates 递归栈溢出（Issue #33）
  private static applyingColorMode: boolean = false;
  private static lastAppliedColorMode: number = -999;

  static initDefaults(): void {
    ThemeStore.applyingColorMode = false;
    ThemeStore.lastAppliedColorMode = -999;
    AppStorage.setOrCreate<string>(KEY_THEME_ID, DEFAULT_THEME_ID);
    AppStorage.setOrCreate<string>(KEY_FOLLOW_SYSTEM_THEME, DEFAULT_FOLLOW_SYSTEM_THEME);
    AppStorage.setOrCreate<string>(KEY_LAST_LIGHT_THEME, DEFAULT_LAST_LIGHT_THEME);
    AppStorage.setOrCreate<string>(KEY_LAST_DARK_THEME, DEFAULT_LAST_DARK_THEME);
    AppStorage.setOrCreate<string>(KEY_SYSTEM_DARK, DEFAULT_SYSTEM_DARK);
    AppStorage.setOrCreate<string>(KEY_TEXT_LIGHT, DEFAULT_TEXT_LIGHT);

    AppStorage.setOrCreate<string>(KEY_GLASS_STYLE, DEFAULT_GLASS_STYLE);
    AppStorage.setOrCreate<string>(KEY_GLASS_BLUR, DEFAULT_GLASS_BLUR);
    AppStorage.setOrCreate<string>(KEY_GLASS_OPACITY, DEFAULT_GLASS_OPACITY);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_URI, DEFAULT_WALLPAPER_URI);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_SCRIM, DEFAULT_WALLPAPER_SCRIM);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_BLUR, DEFAULT_WALLPAPER_BLUR);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_LUMA_DARK, DEFAULT_WALLPAPER_LUMA_DARK);
    AppStorage.setOrCreate<string>(KEY_TEXT_CONTRAST_MODE, DEFAULT_TEXT_CONTRAST_MODE);
    AppStorage.setOrCreate<string>(KEY_REDUCE_MOTION, DEFAULT_REDUCE_MOTION);
    AppStorage.setOrCreate<string>(KEY_PROFILE_NAME, DEFAULT_PROFILE_NAME);
    AppStorage.setOrCreate<string>(KEY_PROFILE_AVATAR, DEFAULT_PROFILE_AVATAR);
    AppStorage.setOrCreate<string>(KEY_PROFILE_DEVICE_LABEL, DEFAULT_PROFILE_DEVICE_LABEL);
    AppStorage.setOrCreate<string>(KEY_TEAM_SIDEBAR_WIDTH, DEFAULT_TEAM_SIDEBAR_WIDTH);
    AppStorage.setOrCreate<string>(KEY_SERVER_URL, DEFAULT_SERVER_URL);
    AppStorage.setOrCreate<string>(KEY_SERVER_TOKEN, DEFAULT_SERVER_TOKEN);
    AppStorage.setOrCreate<string>(KEY_CALENDAR_SYNC_ENABLED, DEFAULT_CALENDAR_SYNC_ENABLED);
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_SYNC_ENABLED, DEFAULT_CLIPBOARD_SYNC_ENABLED);
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_AUTO_WRITE, DEFAULT_CLIPBOARD_AUTO_WRITE);
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_NOTIFY_ENABLED, DEFAULT_CLIPBOARD_NOTIFY_ENABLED);
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_RETENTION_MINUTES, DEFAULT_CLIPBOARD_RETENTION_MINUTES);
    AppStorage.setOrCreate<string>(KEY_CLIPBOARD_STATE, DEFAULT_CLIPBOARD_STATE);
    AppStorage.setOrCreate<string>(KEY_NOTES_SYNC_ENABLED, DEFAULT_NOTES_SYNC_ENABLED);
    AppStorage.setOrCreate<string>(KEY_NOTES_STATE, DEFAULT_NOTES_STATE);
    AppStorage.setOrCreate<string>(KEY_CUSTOM_COLOR_SLOTS, DEFAULT_CUSTOM_COLOR_SLOTS);
    AppStorage.setOrCreate<string>(KEY_NOTIFY_ENABLED, DEFAULT_NOTIFY_ENABLED);
    AppStorage.setOrCreate<string>(KEY_NOTIFY_PROPOSALS, DEFAULT_NOTIFY_PROPOSALS);
    AppStorage.setOrCreate<string>(KEY_NOTIFY_LEAD_MINUTES, DEFAULT_NOTIFY_LEAD_MINUTES);
  }

  static paletteById(id: string | undefined): ThemePalette {
    for (const p of THEME_PALETTES) {
      if (p.id === id) {
        return p;
      }
    }
    return THEME_PALETTES[0];
  }

  static currentPalette(): ThemePalette {
    return ThemeStore.paletteById(AppStorage.get<string>(KEY_THEME_ID));
  }

  static accent(themeId: string | undefined): string {
    return ThemeStore.paletteById(themeId).accent;
  }

  static onAccent(themeId: string | undefined): string {
    const id: string = ThemeStore.paletteById(themeId).id;
    return id === 'titanium_silver' ? '#111215' : '#FFFFFF';
  }

  static navBg(themeId: string | undefined): string {
    return ThemeStore.paletteById(themeId).navActiveBg;
  }

  static textPrimary(textLight: string | undefined): string {
    return textLight === '1' ? '#F5F5F7' : '#1D1D1F';
  }

  static textSecondary(textLight: string | undefined): string {
    return textLight === '1' ? '#A1A1AA' : '#6E6E73';
  }

  static textTertiary(textLight: string | undefined): string {
    return textLight === '1' ? '#71717A' : '#AEAEB2';
  }

  static teamSidebarWidth(): number {
    return clampInt(AppStorage.get<string>(KEY_TEAM_SIDEBAR_WIDTH), 240, 168, 420);
  }

  static setTeamSidebarWidth(width: number): void {
    const clamped: number = Math.max(168, Math.min(420, Math.round(width)));
    ReliableStore.setString(KEY_TEAM_SIDEBAR_WIDTH, String(clamped));
  }

  static presetById(uri: string | undefined): WallpaperPreset | null {
    if (uri === undefined || !uri.startsWith('preset:')) {
      return null;
    }
    for (const preset of WALLPAPER_PRESETS) {
      if (preset.id === uri) {
        return preset;
      }
    }
    return null;
  }

  /**
   * 仅决定“背景/侧栏/玻璃面/系统 ColorMode”的深浅，完全忽略手动文字反色开关（防止 Issue #32 白底错乱）。
   */
  static surfaceIsDarkOf(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined
  ): boolean {
    if (wallpaperUri !== undefined && wallpaperUri.startsWith('preset:')) {
      const preset: WallpaperPreset | null = ThemeStore.presetById(wallpaperUri);
      if (preset !== null) {
        return preset.isDarkBg;
      }
    }
    if (wallpaperUri !== undefined && wallpaperUri.startsWith('file://') && lumaDark !== undefined && lumaDark !== '') {
      return lumaDark === '1';
    }
    return ThemeStore.paletteById(themeId).isDark;
  }

  /**
   * 仅决定“文字前景色”是否为浅色文字：auto 时对齐表面深浅；手动模式下只改字色、不动背景！
   */
  static textIsLightOf(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined,
    contrastMode: string | undefined
  ): boolean {
    if (contrastMode === 'light_text') {
      return true;
    }
    if (contrastMode === 'dark_text') {
      return false;
    }
    return ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
  }

  static isFollowSystem(): boolean {
    return AppStorage.get<string>(KEY_FOLLOW_SYSTEM_THEME) === '1';
  }

  static resolveFollowSystemThemeId(isSysDark: boolean): string {
    const lightId: string | undefined = AppStorage.get<string>(KEY_LAST_LIGHT_THEME);
    const darkId: string | undefined = AppStorage.get<string>(KEY_LAST_DARK_THEME);
    if (isSysDark) {
      const p: ThemePalette = ThemeStore.paletteById(darkId);
      return p.isDark ? p.id : DEFAULT_LAST_DARK_THEME;
    }
    const p: ThemePalette = ThemeStore.paletteById(lightId);
    return !p.isDark ? p.id : DEFAULT_LAST_LIGHT_THEME;
  }

  static adaptiveSidebarSolid(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined
  ): string {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkBg: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    if (darkBg === palette.isDark) {
      return palette.sidebarSolid;
    }
    return darkBg ? '#15161B' : '#F3F4F7';
  }

  static adaptiveScrimRgb(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined
  ): string {
    const darkBg: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    return darkBg ? '0D0F14' : 'F5F6FA';
  }

  // 仅同步 AppStorage 中的派生状态（不调用 appCtx.setColorMode），供系统配置变更回调使用
  static syncStateOnly(): void {
    if (ThemeStore.isFollowSystem()) {
      const sysDark: boolean = AppStorage.get<string>(KEY_SYSTEM_DARK) === '1';
      const targetId: string = ThemeStore.resolveFollowSystemThemeId(sysDark);
      if (AppStorage.get<string>(KEY_THEME_ID) !== targetId) {
        AppStorage.setOrCreate<string>(KEY_THEME_ID, targetId);
      }
    }

    const themeId: string | undefined = AppStorage.get<string>(KEY_THEME_ID);
    const wallpaperUri: string | undefined = AppStorage.get<string>(KEY_WALLPAPER_URI);
    const lumaDark: string | undefined = AppStorage.get<string>(KEY_WALLPAPER_LUMA_DARK);
    const contrastMode: string | undefined = AppStorage.get<string>(KEY_TEXT_CONTRAST_MODE);

    const textLight: boolean = ThemeStore.textIsLightOf(themeId, wallpaperUri, lumaDark, contrastMode);
    AppStorage.setOrCreate<string>(KEY_TEXT_LIGHT, textLight ? '1' : '0');
  }

  private static applyAppColorMode(context?: common.Context): void {
    if (context === undefined || ThemeStore.applyingColorMode) {
      return;
    }
    const themeId: string | undefined = AppStorage.get<string>(KEY_THEME_ID);
    const wallpaperUri: string | undefined = AppStorage.get<string>(KEY_WALLPAPER_URI);
    const lumaDark: string | undefined = AppStorage.get<string>(KEY_WALLPAPER_LUMA_DARK);
    const surfaceDark: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);

    const targetMode: ConfigurationConstant.ColorMode =
      (ThemeStore.isFollowSystem() && (wallpaperUri === undefined || wallpaperUri === ''))
        ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
        : (surfaceDark
          ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
          : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);

    // 幂等去重：相同 ColorMode 不重复下发（避免 COLOR_MODE_NOT_SET 触发系统连续回调）
    if (ThemeStore.lastAppliedColorMode === targetMode) {
      return;
    }

    ThemeStore.applyingColorMode = true;
    try {
      const appCtx = context.getApplicationContext();
      // 先记录 lastAppliedColorMode，即使 setColorMode 同步触发回调也能拦截再次下发
      ThemeStore.lastAppliedColorMode = targetMode;
      appCtx.setColorMode(targetMode);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'ThemeStore.applyAppColorMode failed: %{public}s', JSON.stringify(err));
    } finally {
      ThemeStore.applyingColorMode = false;
    }
  }

  static syncResolvedStates(context?: common.Context): void {
    ThemeStore.syncStateOnly();
    ThemeStore.applyAppColorMode(context);
  }

  static applyColorMode(context: common.Context | undefined): void {
    ThemeStore.syncResolvedStates(context);
  }

  static setFollowSystem(enabled: boolean, context?: common.Context): void {
    ReliableStore.setString(KEY_FOLLOW_SYSTEM_THEME, enabled ? '1' : '0');
    if (enabled) {
      const sysDark: boolean = AppStorage.get<string>(KEY_SYSTEM_DARK) === '1';
      const targetId: string = ThemeStore.resolveFollowSystemThemeId(sysDark);
      ReliableStore.setString(KEY_THEME_ID, targetId);
    }
    ThemeStore.syncResolvedStates(context);
  }

  static handleSystemColorModeChange(isSysDark: boolean, _context?: common.Context): void {
    if (!ThemeStore.isFollowSystem()) {
      return;
    }
    const prevSysDark: boolean = AppStorage.get<string>(KEY_SYSTEM_DARK) === '1';
    const targetId: string = ThemeStore.resolveFollowSystemThemeId(isSysDark);
    if (prevSysDark === isSysDark && AppStorage.get<string>(KEY_THEME_ID) === targetId) {
      return;
    }
    AppStorage.setOrCreate<string>(KEY_SYSTEM_DARK, isSysDark ? '1' : '0');
    if (AppStorage.get<string>(KEY_THEME_ID) !== targetId) {
      ReliableStore.setString(KEY_THEME_ID, targetId);
    }
    // 系统已主动通知深浅变化：只更新派生主题/文字状态，严禁再向 appCtx 回写 setColorMode
    ThemeStore.syncStateOnly();
  }

  static setThemeId(id: string, context?: common.Context): void {
    const valid: ThemePalette = ThemeStore.paletteById(id);
    if (valid.isDark) {
      ReliableStore.setString(KEY_LAST_DARK_THEME, valid.id);
    } else {
      ReliableStore.setString(KEY_LAST_LIGHT_THEME, valid.id);
    }
    // 用户在自定义网格点选具体配色时，自动退出跟随系统模式
    if (ThemeStore.isFollowSystem()) {
      ReliableStore.setString(KEY_FOLLOW_SYSTEM_THEME, '0');
    }
    ReliableStore.setString(KEY_THEME_ID, valid.id);
    ThemeStore.syncResolvedStates(context);
  }

  static setGlassStyle(style: string): void {
    const clean: string = isClearGlassStyle(style) ? 'clear' : 'frosted';
    ReliableStore.setString(KEY_GLASS_STYLE, clean);
  }

  static setGlassBlur(radius: number): void {
    const clamped: number = Math.max(4, Math.min(36, Math.round(radius)));
    ReliableStore.setString(KEY_GLASS_BLUR, String(clamped));
  }

  static setGlassOpacity(pct: number): void {
    const clamped: number = Math.max(8, Math.min(55, Math.round(pct)));
    ReliableStore.setString(KEY_GLASS_OPACITY, String(clamped));
  }

  static setWallpaperUri(uri: string, context?: common.Context, lumaDark?: boolean): void {
    ReliableStore.setString(KEY_WALLPAPER_URI, uri);
    if (lumaDark !== undefined) {
      ReliableStore.setString(KEY_WALLPAPER_LUMA_DARK, lumaDark ? '1' : '0');
    } else if (!uri.startsWith('file://')) {
      ReliableStore.setString(KEY_WALLPAPER_LUMA_DARK, '');
    }
    ThemeStore.syncResolvedStates(context);
  }

  static setTextContrastMode(mode: string, context?: common.Context): void {
    const clean: string = (mode === 'light_text' || mode === 'dark_text') ? mode : 'auto';
    ReliableStore.setString(KEY_TEXT_CONTRAST_MODE, clean);
    ThemeStore.syncResolvedStates(context);
  }

  static setWallpaperScrim(pct: number): void {
    const clamped: number = Math.max(0, Math.min(80, Math.round(pct)));
    ReliableStore.setString(KEY_WALLPAPER_SCRIM, String(clamped));
  }

  static setWallpaperBlur(radius: number): void {
    const clamped: number = Math.max(0, Math.min(28, Math.round(radius)));
    ReliableStore.setString(KEY_WALLPAPER_BLUR, String(clamped));
  }

  static setReduceMotion(enabled: boolean): void {
    ReliableStore.setString(KEY_REDUCE_MOTION, enabled ? '1' : '0');
  }

  static isReduceMotion(): boolean {
    return AppStorage.get<string>(KEY_REDUCE_MOTION) === '1';
  }

  static setProfileName(name: string): void {
    const trimmed: string = name.trim();
    ReliableStore.setString(KEY_PROFILE_NAME, trimmed === '' ? DEFAULT_PROFILE_NAME : trimmed);
  }

  static setProfileAvatar(uri: string): void {
    ReliableStore.setString(KEY_PROFILE_AVATAR, uri);
  }

  static setProfileDeviceLabel(label: string): void {
    ReliableStore.setString(KEY_PROFILE_DEVICE_LABEL, label.trim());
  }

  static serverUrl(): string {
    const raw: string | undefined = AppStorage.get<string>(KEY_SERVER_URL);
    if (raw === undefined) {
      return DEFAULT_SERVER_URL;
    }
    const clean: string = raw.trim().replace(/\/+$/, '');
    return clean === '' ? DEFAULT_SERVER_URL : clean;
  }

  static serverToken(): string {
    const raw: string | undefined = AppStorage.get<string>(KEY_SERVER_TOKEN);
    if (raw === undefined || raw.trim() === '') {
      return DEFAULT_SERVER_TOKEN;
    }
    return raw.trim();
  }

  static setServerConfig(url: string, token: string): void {
    const cleanUrl: string = url.trim().replace(/\/+$/, '');
    const cleanToken: string = token.trim();
    ReliableStore.setString(KEY_SERVER_URL, cleanUrl === '' ? DEFAULT_SERVER_URL : cleanUrl);
    ReliableStore.setString(KEY_SERVER_TOKEN, cleanToken === '' ? DEFAULT_SERVER_TOKEN : cleanToken);
  }

  static calendarSyncEnabled(): boolean {
    return AppStorage.get<string>(KEY_CALENDAR_SYNC_ENABLED) !== '0';
  }

  static setCalendarSyncEnabled(enabled: boolean): void {
    ReliableStore.setString(KEY_CALENDAR_SYNC_ENABLED, enabled ? '1' : '0');
  }

  static clipboardSyncEnabled(): boolean {
    return AppStorage.get<string>(KEY_CLIPBOARD_SYNC_ENABLED) === '1';
  }

  static setClipboardSyncEnabled(enabled: boolean): void {
    ReliableStore.setString(KEY_CLIPBOARD_SYNC_ENABLED, enabled ? '1' : '0');
  }

  static notesSyncEnabled(): boolean {
    return AppStorage.get<string>(KEY_NOTES_SYNC_ENABLED) !== '0';
  }

  static setNotesSyncEnabled(enabled: boolean): void {
    ReliableStore.setString(KEY_NOTES_SYNC_ENABLED, enabled ? '1' : '0');
  }

  static customColorSlots(): string[] {
    return ThemeStore.parseCustomColorSlots(AppStorage.get<string>(KEY_CUSTOM_COLOR_SLOTS));
  }

  static parseCustomColorSlots(raw: string | undefined): string[] {
    const out: string[] = [];
    if (raw !== undefined && raw.trim() !== '') {
      try {
        const parsed: string[] = JSON.parse(raw) as string[];
        if (parsed instanceof Array) {
          for (let i = 0; i < parsed.length && out.length < CUSTOM_COLOR_SLOT_COUNT; i++) {
            const v: string = parsed[i];
            out.push(typeof v === 'string' ? v.trim() : '');
          }
        }
      } catch (_e) {
        // ignore malformed custom color slots json
      }
    }
    while (out.length < CUSTOM_COLOR_SLOT_COUNT) {
      out.push('');
    }
    return out;
  }

  static setCustomColorSlots(slots: string[]): void {
    const normalized: string[] = [];
    for (let i = 0; i < CUSTOM_COLOR_SLOT_COUNT; i++) {
      const v: string = i < slots.length ? slots[i].trim() : '';
      normalized.push(v);
    }
    ReliableStore.setString(KEY_CUSTOM_COLOR_SLOTS, JSON.stringify(normalized));
  }

  static clipboardAutoWrite(): boolean {
    return AppStorage.get<string>(KEY_CLIPBOARD_AUTO_WRITE) !== '0';
  }

  static setClipboardAutoWrite(enabled: boolean): void {
    ReliableStore.setString(KEY_CLIPBOARD_AUTO_WRITE, enabled ? '1' : '0');
  }

  static clipboardNotifyEnabled(): boolean {
    return AppStorage.get<string>(KEY_CLIPBOARD_NOTIFY_ENABLED) !== '0';
  }

  static setClipboardNotifyEnabled(enabled: boolean): void {
    ReliableStore.setString(KEY_CLIPBOARD_NOTIFY_ENABLED, enabled ? '1' : '0');
  }

  static clipboardRetentionMinutes(): number {
    return clampInt(AppStorage.get<string>(KEY_CLIPBOARD_RETENTION_MINUTES), 60, 5, 1440);
  }

  static setClipboardRetentionMinutes(minutes: number): void {
    const clamped: number = Math.max(5, Math.min(1440, Math.round(minutes)));
    ReliableStore.setString(KEY_CLIPBOARD_RETENTION_MINUTES, String(clamped));
  }

  static setNotifyEnabled(enabled: boolean): void {
    ReliableStore.setString(KEY_NOTIFY_ENABLED, enabled ? '1' : '0');
  }

  static setNotifyProposals(enabled: boolean): void {
    ReliableStore.setString(KEY_NOTIFY_PROPOSALS, enabled ? '1' : '0');
  }

  static setNotifyLeadMinutes(minutes: number): void {
    ReliableStore.setString(KEY_NOTIFY_LEAD_MINUTES, String(minutes));
  }

  static buildGlassEffect(
    themeId: string,
    glassStyle: string,
    glassBlurRaw: string,
    glassOpacityRaw: string,
    wallpaperUri?: string,
    lumaDark?: string
  ): BackgroundEffectOptions {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    const baseBlur: number = clampInt(glassBlurRaw, 20, 4, 36);
    const baseOpacity: number = clampInt(glassOpacityRaw, 34, 8, 55);
    const tintRgb: string = darkSurface === palette.isDark
      ? palette.glassRgb
      : (darkSurface ? '1B1D24' : 'FFFFFF');

    if (isClearGlassStyle(glassStyle)) {
      const clearRadius: number = Math.max(2, Math.round(baseBlur * 0.2));
      const clearAlpha: number = Math.max(6, Math.round(baseOpacity * 0.3));
      return {
        radius: clearRadius,
        saturation: darkSurface ? 1.38 : 1.65,
        brightness: darkSurface ? 0.96 : 1.04,
        color: rgbaHex(tintRgb, clearAlpha)
      };
    }

    const frostedRadius: number = Math.max(14, Math.min(36, baseBlur));
    const frostedAlpha: number = Math.max(20, Math.min(72, baseOpacity + 12));
    return {
      radius: frostedRadius,
      saturation: 1.02,
      brightness: darkSurface ? 0.94 : 1.02,
      color: rgbaHex(tintRgb, frostedAlpha)
    };
  }

  static glassGradient(
    glassStyle: string,
    themeId: string,
    wallpaperUri?: string,
    lumaDark?: string
  ): LinearGradientOptions | undefined {
    if (!isClearGlassStyle(glassStyle)) {
      return undefined;
    }
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    if (darkSurface) {
      // 深色清透模式移除 145° 低透明度黑白渐变（#0DFFFFFF → #00000000 → #1E000000）：
      // 在无抖动的 8-bit OLED 表面上仅有 13/30 级 alpha 步进，会形成明显斜向色阶条带；
      // 液态玻璃质感由 backgroundEffect 与 glassBorder 四边高光承担即可
      return undefined;
    }
    return {
      angle: 145,
      colors: [['#54FFFFFF', 0], ['#16FFFFFF', 0.48], ['#06FFFFFF', 1]]
    };
  }

  static glassBorder(
    glassStyle: string,
    themeId: string,
    wallpaperUri?: string,
    lumaDark?: string
  ): BorderOptions {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    if (isClearGlassStyle(glassStyle)) {
      return {
        width: { top: 1.2, left: 1.0, right: 0.7, bottom: 0.7 },
        color: darkSurface
          ? {
              top: palette.isDark ? palette.liquidSpecularTop : '#78FFFFFF',
              left: palette.isDark ? palette.liquidSpecularLeft : '#4DFFFFFF',
              right: '#2CFFFFFF',
              bottom: '#20000000'
            }
          : {
              top: !palette.isDark ? palette.liquidSpecularTop : '#D8FFFFFF',
              left: !palette.isDark ? palette.liquidSpecularLeft : '#99FFFFFF',
              right: '#2E000000',
              bottom: '#38000000'
            }
      };
    }
    return {
      width: 0.6,
      color: darkSurface ? '#26FFFFFF' : '#22000000'
    };
  }

  static rowBorder(
    themeId: string,
    glassStyle: string,
    wallpaperUri?: string,
    lumaDark?: string
  ): BorderOptions {
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(themeId, wallpaperUri, lumaDark);
    if (isClearGlassStyle(glassStyle)) {
      return {
        width: 0.75,
        color: darkSurface ? '#38FFFFFF' : '#26000000'
      };
    }
    return {
      width: 0.5,
      color: darkSurface ? '#1EFFFFFF' : '#14000000'
    };
  }
}
