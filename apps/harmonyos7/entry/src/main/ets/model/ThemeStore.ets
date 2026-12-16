/**
 * 应用主题、玻璃质感（磨砂 / 清透）、自定义壁纸与背景亮度自适应状态中心。
 * 所有持久化键均注册于 ReliableStore.STRING_KEYS，支持实时 @StorageLink 响应与原子落盘。
 */
import { ConfigurationConstant, common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';

const DOMAIN = 0x0000;
const TAG = 'GNX';

export const KEY_THEME_ID = 'gnx_theme_id';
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

export const KEY_NOTIFY_ENABLED = 'gnx_notify_enabled';
export const KEY_NOTIFY_PROPOSALS = 'gnx_notify_proposals';
export const KEY_NOTIFY_LEAD_MINUTES = 'gnx_notify_lead_minutes';

export const DEFAULT_THEME_ID = 'warm_gold';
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
  static initDefaults(): void {
    AppStorage.setOrCreate<string>(KEY_THEME_ID, DEFAULT_THEME_ID);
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

  static effectiveIsDarkOf(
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

  static effectiveIsDark(): boolean {
    return ThemeStore.effectiveIsDarkOf(
      AppStorage.get<string>(KEY_THEME_ID),
      AppStorage.get<string>(KEY_WALLPAPER_URI),
      AppStorage.get<string>(KEY_WALLPAPER_LUMA_DARK),
      AppStorage.get<string>(KEY_TEXT_CONTRAST_MODE)
    );
  }

  static adaptiveSidebarSolid(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined,
    contrastMode: string | undefined
  ): string {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkBg: boolean = ThemeStore.effectiveIsDarkOf(themeId, wallpaperUri, lumaDark, contrastMode);
    if (darkBg === palette.isDark) {
      return palette.sidebarSolid;
    }
    return darkBg ? '#15161B' : '#F3F4F7';
  }

  static adaptiveScrimRgb(
    themeId: string | undefined,
    wallpaperUri: string | undefined,
    lumaDark: string | undefined,
    contrastMode: string | undefined
  ): string {
    const darkBg: boolean = ThemeStore.effectiveIsDarkOf(themeId, wallpaperUri, lumaDark, contrastMode);
    return darkBg ? '0D0F14' : 'F5F6FA';
  }

  static applyColorMode(context: common.Context | undefined): void {
    if (context === undefined) {
      return;
    }
    const dark: boolean = ThemeStore.effectiveIsDark();
    try {
      const mode: ConfigurationConstant.ColorMode = dark
        ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      context.getApplicationContext().setColorMode(mode);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'ThemeStore.applyColorMode failed: %{public}s', JSON.stringify(err));
    }
  }

  static setThemeId(id: string, context?: common.Context): void {
    const valid: ThemePalette = ThemeStore.paletteById(id);
    ReliableStore.setString(KEY_THEME_ID, valid.id);
    ThemeStore.applyColorMode(context);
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
    ThemeStore.applyColorMode(context);
  }

  static setTextContrastMode(mode: string, context?: common.Context): void {
    const clean: string = (mode === 'light_text' || mode === 'dark_text') ? mode : 'auto';
    ReliableStore.setString(KEY_TEXT_CONTRAST_MODE, clean);
    ThemeStore.applyColorMode(context);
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
    lumaDark?: string,
    contrastMode?: string
  ): BackgroundEffectOptions {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkSurface: boolean = ThemeStore.effectiveIsDarkOf(themeId, wallpaperUri, lumaDark, contrastMode);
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
        saturation: 1.72,
        brightness: darkSurface ? 1.15 : 1.08,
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
    lumaDark?: string,
    contrastMode?: string
  ): LinearGradientOptions | undefined {
    if (!isClearGlassStyle(glassStyle)) {
      return undefined;
    }
    const darkSurface: boolean = ThemeStore.effectiveIsDarkOf(themeId, wallpaperUri, lumaDark, contrastMode);
    if (darkSurface) {
      return {
        angle: 145,
        colors: [['#26FFFFFF', 0], ['#0AFFFFFF', 0.45], ['#14000000', 1]]
      };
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
    lumaDark?: string,
    contrastMode?: string
  ): BorderOptions {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const darkSurface: boolean = ThemeStore.effectiveIsDarkOf(themeId, wallpaperUri, lumaDark, contrastMode);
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
}
