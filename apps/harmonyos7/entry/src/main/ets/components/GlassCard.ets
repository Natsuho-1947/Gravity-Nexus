@Component
export struct GlassCard {
  @BuilderParam content: () => void;
  @Prop interactive: boolean = false;
  @State private hovered: boolean = false;

  build() {
    Column() {
      this.content()
    }
    .translate({ y: this.interactive && this.hovered ? -1.5 : 0 })
    .shadow(this.interactive && this.hovered
      ? { radius: 24, color: $r('app.color.gnx_shadow'), offsetY: 8 }
      : { radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
    .animation({ duration: 120, curve: Curve.EaseOut })
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.gnx_glass_surface'))
    .backdropBlur(8)
    .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
    .onHover((isHover: boolean) => {
      if (this.interactive) {
        this.hovered = isHover;
      }
    })
  }
}
