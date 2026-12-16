import { GNX_ANIM_FAST_MS } from './Motion';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_THEME_ID,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_REDUCE_MOTION,
  KEY_THEME_ID,
  ThemePalette,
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
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;

  private activeLift(): number {
    if (!this.interactive || !this.hovered || this.reduceMotion === '1') {
      return 0;
    }
    return -1.5;
  }

  private cardBorder(): BorderOptions {
    const palette: ThemePalette = ThemeStore.paletteById(this.themeId);
    if (this.glassStyle === 'liquid') {
      return {
        width: { top: 1, left: 0.85, right: 0.65, bottom: 0.6 },
        color: {
          top: palette.liquidSpecularTop,
          left: palette.liquidSpecularLeft,
          right: palette.liquidSpecularEdge,
          bottom: palette.liquidSpecularBottom
        }
      };
    }
    return { width: 0.6, color: palette.frostedBorder };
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
    .backgroundColor(Color.Transparent)
    .backgroundEffect(ThemeStore.buildGlassEffect(this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity))
    .border(this.cardBorder())
    .onHover((isHover: boolean) => {
      if (this.interactive) {
        this.hovered = isHover;
      }
    })
  }
}
