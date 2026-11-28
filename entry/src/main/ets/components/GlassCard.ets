@Component
export struct GlassCard {
  @BuilderParam content: () => void;

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.gnx_glass_surface'))
    .backdropBlur(8)
    .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
    .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
  }
}
