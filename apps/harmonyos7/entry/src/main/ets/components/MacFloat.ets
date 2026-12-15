import { GNX_ANIM_FAST_MS } from './Motion';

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
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;

  build() {
    Column() {
      this.content()
    }
    .translate({ y: this.pressed ? 0.5 : (this.hovered ? this.lift : 0) })
    .shadow(this.hovered && !this.pressed
      ? { radius: 8, color: $r('app.color.gnx_shadow'), offsetY: 2 }
      : { radius: 0, color: Color.Transparent, offsetY: 0 })
    .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .borderRadius(this.radius)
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
