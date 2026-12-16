import { GlassCard } from './GlassCard';
import { DEFAULT_TEXT_LIGHT, DEFAULT_THEME_ID, KEY_TEXT_LIGHT, KEY_THEME_ID, ThemeStore } from '../model/ThemeStore';

@Component
export struct FeaturePlaceholder {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  icon: Resource = $r('sys.symbol.doc_plaintext');
  title: string = '';
  desc: string = '';

  build() {
    Column({ space: 12 }) {
      Text(this.title)
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .width('100%')
        .margin({ top: 28, bottom: 8 })

      Column() {
        GlassCard() {
          Column({ space: 12 }) {
            SymbolGlyph(this.icon)
              .fontSize(34)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.title)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
            Text(this.desc)
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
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
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
