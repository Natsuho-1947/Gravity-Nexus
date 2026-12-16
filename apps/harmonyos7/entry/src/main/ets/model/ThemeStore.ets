/**
 * 应用主题、玻璃质感、自定义壁纸、账号资料与全局设置状态中心。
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
export const KEY_REDUCE_MOTION = 'gnx_reduce_motion';

export const KEY_PROFILE_NAME = 'gnx_profile_name';
export const KEY_PROFILE_AVATAR = 'gnx_profile_avatar';
export const KEY_PROFILE_DEVICE_LABEL = 'gnx_profile_device_label';

export const KEY_SERVER_URL = 'gnx_server_url';
export const KEY_SERVER_TOKEN = 'gnx_server_token';
export const KEY_CALENDAR_SYNC_ENABLED = 'gnx_calendar_sync_enabled';

export const KEY_NOTIFY_ENABLED = 'gnx_notify_enabled';
export const KEY_NOTIFY_PROPOSALS = 'gnx_notify_proposals';
export const KEY_NOTIFY_LEAD_MINUTES = 'gnx_notify_lead_minutes';

export const DEFAULT_THEME_ID = 'warm_gold';
export const DEFAULT_GLASS_STYLE = 'frosted'; // 'frosted' | 'liquid'
export const DEFAULT_GLASS_BLUR = '16';
export const DEFAULT_GLASS_OPACITY = '28';
export const DEFAULT_WALLPAPER_URI = '';
export const DEFAULT_WALLPAPER_SCRIM = '32';
export const DEFAULT_WALLPAPER_BLUR = '8';
export const DEFAULT_REDUCE_MOTION = '0';

export const DEFAULT_PROFILE_NAME = 'Natsuho';
export const DEFAULT_PROFILE_AVATAR = '';
export const DEFAULT_PROFILE_DEVICE_LABEL = 'Fold S 工作台';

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
  topColor: string;
  midColor: string;
  bottomColor: string;
  glowA: string;
  glowB: string;

  constructor(
    id: string,
    name: string,
    desc: string,
    topColor: string,
    midColor: string,
    bottomColor: string,
    glowA: string,
    glowB: string
  ) {
    this.id = id;
    this.name = name;
    this.desc = desc;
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
    '#1A000000',
    '#B8FFFFFF',
    '#78FFFFFF',
    '#24000000',
    '#34000000',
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
    '#1F000000',
    '#CCFFFFFF',
    '#88FFFFFF',
    '#22475569',
    '#300F172A',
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
    '#1A1E3A8A',
    '#CCFFFFFF',
    '#88E0F2FE',
    '#262563EB',
    '#2E1E3A8A',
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
    '#28FFFFFF',
    '#66C4B5FD',
    '#44A78BFA',
    '#22FFFFFF',
    '#18000000',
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
    '#24FFFFFF',
    '#556EE7B7',
    '#3B34D399',
    '#20FFFFFF',
    '#18000000',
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
    '#2AFFFFFF',
    '#70FFFFFF',
    '#48E5E7EB',
    '#26FFFFFF',
    '#18000000',
    '#2A2C32'
  )
];

export const WALLPAPER_PRESETS: WallpaperPreset[] = [
  new WallpaperPreset(
    'preset:horizon',
    '晨雾地平线',
    '冷调微光层叠',
    '#0F172A',
    '#1E293B',
    '#334155',
    '#3838BDF8',
    '#2B818CF8'
  ),
  new WallpaperPreset(
    'preset:aurora',
    '静谧极光',
    '曜石深空与紫青极光',
    '#0B1020',
    '#1B1738',
    '#111827',
    '#40A78BFA',
    '#302DD4BF'
  ),
  new WallpaperPreset(
    'preset:linen',
    '极简铝箔',
    'Mac 银灰漫反射光面',
    '#F8FAFC',
    '#E2E8F0',
    '#CBD5E1',
    '#30FFFFFF',
    '#2864748B'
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

export class ThemeStore {
  static initDefaults(): void {
    AppStorage.setOrCreate<string>(KEY_THEME_ID, DEFAULT_THEME_ID);
    AppStorage.setOrCreate<string>(KEY_GLASS_STYLE, DEFAULT_GLASS_STYLE);
    AppStorage.setOrCreate<string>(KEY_GLASS_BLUR, DEFAULT_GLASS_BLUR);
    AppStorage.setOrCreate<string>(KEY_GLASS_OPACITY, DEFAULT_GLASS_OPACITY);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_URI, DEFAULT_WALLPAPER_URI);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_SCRIM, DEFAULT_WALLPAPER_SCRIM);
    AppStorage.setOrCreate<string>(KEY_WALLPAPER_BLUR, DEFAULT_WALLPAPER_BLUR);
    AppStorage.setOrCreate<string>(KEY_REDUCE_MOTION, DEFAULT_REDUCE_MOTION);
    AppStorage.setOrCreate<string>(KEY_PROFILE_NAME, DEFAULT_PROFILE_NAME);
    AppStorage.setOrCreate<string>(KEY_PROFILE_AVATAR, DEFAULT_PROFILE_AVATAR);
    AppStorage.setOrCreate<string>(KEY_PROFILE_DEVICE_LABEL, DEFAULT_PROFILE_DEVICE_LABEL);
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

  static applyColorMode(context: common.Context | undefined): void {
    if (context === undefined) {
      return;
    }
    const palette: ThemePalette = ThemeStore.currentPalette();
    try {
      const mode: ConfigurationConstant.ColorMode = palette.isDark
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
    const clean: string = style === 'liquid' ? 'liquid' : 'frosted';
    ReliableStore.setString(KEY_GLASS_STYLE, clean);
  }

  static setGlassBlur(radius: number): void {
    const clamped: number = Math.max(4, Math.min(32, Math.round(radius)));
    ReliableStore.setString(KEY_GLASS_BLUR, String(clamped));
  }

  static setGlassOpacity(pct: number): void {
    const clamped: number = Math.max(10, Math.min(55, Math.round(pct)));
    ReliableStore.setString(KEY_GLASS_OPACITY, String(clamped));
  }

  static setWallpaperUri(uri: string): void {
    ReliableStore.setString(KEY_WALLPAPER_URI, uri);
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
    glassOpacityRaw: string
  ): BackgroundEffectOptions {
    const palette: ThemePalette = ThemeStore.paletteById(themeId);
    const baseBlur: number = clampInt(glassBlurRaw, 16, 4, 32);
    const baseOpacity: number = clampInt(glassOpacityRaw, 28, 10, 55);
    const isLiquid: boolean = glassStyle === 'liquid';
    if (isLiquid) {
      const liquidRadius: number = Math.max(4, Math.round(baseBlur * 0.65));
      const liquidAlpha: number = Math.max(8, Math.round(baseOpacity * 0.58));
      return {
        radius: liquidRadius,
        saturation: 1.58,
        brightness: palette.isDark ? 1.12 : 1.07,
        color: rgbaHex(palette.glassRgb, liquidAlpha)
      };
    }
    return {
      radius: baseBlur,
      saturation: 1.05,
      brightness: palette.isDark ? 0.96 : 1.02,
      color: rgbaHex(palette.glassRgb, baseOpacity)
    };
  }
}
