import { GNX_ANIM_FAST_MS } from './Motion';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_TEXT_CONTRAST_MODE,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_REDUCE_MOTION,
  KEY_TEXT_CONTRAST_MODE,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';

@Component
export struct GlassCard {
  @BuilderParam content: () => void;
  @Prop interactive: boolean = false;
  @State private hovered: boolean = false;
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_TEXT_CONTRAST_MODE) private textContrastMode: string = DEFAULT_TEXT_CONTRAST_MODE;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;

  private activeLift(): number {
    if (!this.interactive || !this.hovered || this.reduceMotion === '1') {
      return 0;
    }
    return -1.5;
  }

  build() {
    Column() {
      this.content()
    }
    .translate({ y: this.activeLift() })
    .shadow(this.interactive && this.hovered && this.reduceMotion !== '1'
      ? { radius: 24, color: $r('app.color.gnx_shadow'), offsetY: 8 }
      : { radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
    .animation({ duration: this.reduceMotion === '1' ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundEffect(ThemeStore.buildGlassEffect(
      this.themeId,
      this.glassStyle,
      this.glassBlur,
      this.glassOpacity,
      this.wallpaperUri,
      this.wallpaperLumaDark,
      this.textContrastMode
    ))
    .linearGradient(ThemeStore.glassGradient(
      this.glassStyle,
      this.themeId,
      this.wallpaperUri,
      this.wallpaperLumaDark,
      this.textContrastMode
    ))
    .border(ThemeStore.glassBorder(
      this.glassStyle,
      this.themeId,
      this.wallpaperUri,
      this.wallpaperLumaDark,
      this.textContrastMode
    ))
    .onHover((isHover: boolean) => {
      if (this.interactive) {
        this.hovered = isHover;
      }
    })
  }
}
