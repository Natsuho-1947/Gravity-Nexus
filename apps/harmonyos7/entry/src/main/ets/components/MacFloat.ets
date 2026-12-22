import { GNX_ANIM_FAST_MS } from './Motion';
import { DEFAULT_REDUCE_MOTION, KEY_REDUCE_MOTION } from '../model/ThemeStore';

/**
 * 轻量 Mac 风格按钮/选项微交互容器：
 * - hover/press 状态私有关在自身内部，绝不触发父页面重绘；
 * - .animation 只作用于 translateY 与 shadow，不插值背景色/前景色/透明度/缩放。
 */
@Component
export struct MacFloat {
  @BuilderParam content: () => void;
  lift: number = -1;
  radius: number = 8;
  showShadow: boolean = true;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;

  build() {
    Column() {
      this.content()
    }
    .borderRadius(this.radius)
    .hoverEffect(HoverEffect.None)
    .translate({
      y: this.reduceMotion === '1'
        ? 0
        : (this.pressed ? 0.5 : (this.hovered ? this.lift : 0))
    })
    .shadow(this.showShadow && this.hovered && !this.pressed && this.reduceMotion !== '1'
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: this.reduceMotion === '1' ? 0 : GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressed = true;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
  }
}
