/**
 * PR 2 · 方案 2：左侧一体书脊轨（跟随条目自定义色，无关联时不渲染）。
 * Scheme 2 integrated left glass spine tinted by the item's custom color.
 * 使用原生 Polygon 矢量书签描边，不依赖系统符号名；自动按浅/深色模式调整同色系文字对比度。
 */
import { DEFAULT_TEXT_LIGHT, KEY_TEXT_LIGHT } from '../model/ThemeStore';

export function parseHexRgb(hex: string): number[] {
  let clean: string = hex.trim();
  if (clean.startsWith('#')) {
    clean = clean.substring(1);
  }
  if (clean.length === 8) {
    clean = clean.substring(2);
  }
  if (clean.length !== 6) {
    return [184, 134, 11]; // fallback #B8860B
  }
  const r: number = parseInt(clean.substring(0, 2), 16);
  const g: number = parseInt(clean.substring(2, 4), 16);
  const b: number = parseInt(clean.substring(4, 6), 16);
  if (isNaN(r) || isNaN(g) || isNaN(b)) {
    return [184, 134, 11];
  }
  return [r, g, b];
}

export function tintRgba(hex: string, alpha: number): string {
  const rgb: number[] = parseHexRgb(hex);
  return 'rgba(' + rgb[0] + ', ' + rgb[1] + ', ' + rgb[2] + ', ' + alpha.toFixed(3) + ')';
}

// 按浅色/深色主题对条目自定义色做同色系对比度校准，避免浅自定义色发白或深自定义色发暗看不清
export function contrastInkHex(hex: string, isDarkMode: boolean): string {
  const rgb: number[] = parseHexRgb(hex);
  const r: number = rgb[0];
  const g: number = rgb[1];
  const b: number = rgb[2];
  const luma: number = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
  let nr: number = r;
  let ng: number = g;
  let nb: number = b;
  if (isDarkMode) {
    if (luma < 0.56) {
      const lift: number = luma < 0.3 ? 0.52 : 0.34;
      nr = Math.min(255, Math.round(r + (255 - r) * lift));
      ng = Math.min(255, Math.round(g + (255 - g) * lift));
      nb = Math.min(255, Math.round(b + (255 - b) * lift));
    }
  } else {
    if (luma > 0.48) {
      const dim: number = luma > 0.7 ? 0.56 : 0.74;
      nr = Math.max(0, Math.round(r * dim));
      ng = Math.max(0, Math.round(g * dim));
      nb = Math.max(0, Math.round(b * dim));
    }
  }
  return 'rgb(' + nr + ', ' + ng + ', ' + nb + ')';
}

@Component
export struct LinkedResourceSpine {
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @Prop itemColor: string = '#B8860B';
  @Prop count: number = 0;
  @Prop spineWidth: number = 36;
  @Prop spineHeight: number = 68;
  @Prop compact: boolean = false;
  onOpen: () => void = () => {};

  private isDark(): boolean {
    return this.textLight === '1';
  }

  private inkColor(): string {
    return contrastInkHex(this.itemColor, this.isDark());
  }

  build() {
    Row({ space: 0 }) {
      Column({ space: this.compact ? 4 : 5 }) {
        Polygon({ width: this.compact ? 10 : 12, height: this.compact ? 14 : 17 })
          .points(this.compact
            ? [[0, 0], [10, 0], [10, 14], [5, 10.5], [0, 14]]
            : [[0, 0], [12, 0], [12, 17], [6, 12.5], [0, 17]])
          .fill(Color.Transparent)
          .stroke(this.inkColor())
          .strokeWidth(1.5)
          .strokeLineJoin(LineJoinStyle.Round)
        Text(String(this.count))
          .fontSize(this.compact ? 10 : 11)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.inkColor())
        if (!this.compact) {
          Column({ space: 3 }) {
            Circle({ width: 2.5, height: 2.5 })
              .fill(tintRgba(this.itemColor, this.isDark() ? 0.55 : 0.45))
            Circle({ width: 2.5, height: 2.5 })
              .fill(tintRgba(this.itemColor, this.isDark() ? 0.36 : 0.28))
          }
          .margin({ top: 1 })
        }
      }
      .width(this.spineWidth - 1)
      .height(this.spineHeight)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [
          [tintRgba(this.itemColor, this.isDark() ? 0.26 : 0.16), 0.0],
          [tintRgba(this.itemColor, this.isDark() ? 0.12 : 0.07), 1.0]
        ]
      })

      Column()
        .width(1)
        .height(this.spineHeight)
        .backgroundColor(tintRgba(this.itemColor, this.isDark() ? 0.32 : 0.22))
    }
    .width(this.spineWidth)
    .height(this.spineHeight)
    .onClick(() => {
      this.onOpen();
    })
  }
}

/**
 * 卡片级书脊容器：用 onAreaChange 精确对齐右侧正文真实高度，
 * 保证左侧一体书脊轨与卡片等高、圆角无缝贴合且绝不拉爆高度（同 PR #66 验证方案）。
 */
@Component
export struct LinkedSpineFrame {
  @BuilderParam body: () => void;
  @Prop itemColor: string = '#B8860B';
  @Prop count: number = 0;
  @Prop spineWidth: number = 36;
  @Prop compact: boolean = false;
  @Prop radius: number = 16;
  onOpenSpine: () => void = () => {};

  @State private bodyHeight: number = 72;

  build() {
    Row({ space: 0 }) {
      if (this.count > 0) {
        LinkedResourceSpine({
          itemColor: this.itemColor,
          count: this.count,
          spineWidth: this.spineWidth,
          spineHeight: this.bodyHeight,
          compact: this.compact,
          onOpen: (): void => {
            this.onOpenSpine();
          }
        })
      }
      Column() {
        this.body()
      }
      .layoutWeight(1)
      .padding({ left: this.count > 0 ? 14 : 16, right: 16, top: 16, bottom: 16 })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const h: number = Number(newArea.height);
        if (h > 0 && Math.abs(h - this.bodyHeight) > 0.5) {
          this.bodyHeight = h;
        }
      })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .borderRadius(this.radius)
    .clip(true)
  }
}
