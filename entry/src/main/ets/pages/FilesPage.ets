import { GlassCard } from '../components/GlassCard';

@Component
export struct FilesPage {
  build() {
    Column({ space: 12 }) {
      Text('文件库')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.gnx_text_primary'))
        .width('100%')
        .margin({ top: 28, bottom: 8 })

      Column() {
        GlassCard() {
          Column({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(34)
              .fontColor([$r('app.color.gnx_accent')])
            Text('暂无同步文件夹')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('文件同步将在 Phase 4 提供，支持平板、Mac 与 Windows')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .textAlign(TextAlign.Center)
          }
          .alignItems(HorizontalAlign.Center)
          .width('100%')
          .padding({ top: 20, bottom: 20 })
        }
      }
      .width(300)
      .margin({ top: 32 })
    }
    .width('100%')
    .constraintSize({ maxWidth: 560 })
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
