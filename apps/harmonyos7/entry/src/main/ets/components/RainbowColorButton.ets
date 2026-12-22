/**
 * 自定义色标圆形按钮：外观为一圈彩虹圆环（选中自定义色时圆心显示当前自定义色并高亮外圈），
 * 点击弹出内嵌 `ColorWheelPicker`（HSV 圆形色盘 + 明度滑杆）的轻量气泡。
 *
 * 关键交互保护：
 * - 拖动色轮期间仅更新组件内部 `draftColor`（实时预览），**不**逐帧回调父组件触发列表/ForEach 重建与写盘；
 * - 点击「完成」或点击弹窗外部关闭时一次性提交最终色值，彻底避免拖动/点击瞬间组件重建导致弹窗自动关闭。
 */
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  ThemeStore
} from '../model/ThemeStore';
import { hsvToHex, normalizeHexColor } from '../model/NoteRichText';
import { ColorWheelPicker } from './ColorWheelPicker';
import { MacFloat } from './MacFloat';

const RAINBOW_SEGMENTS: number = 90;

@Component
export struct RainbowColorButton {
  @Prop currentColor: string = '';
  @Prop presetColors: string[] = [];
  @Prop dotSize: number = 18;
  @Prop hitSize: number = 24;
  @Prop allowDefault: boolean = false;
  @Prop defaultLabel: string = '无色标';
  onColorPicked: (hexColor: string) => void = (_c: string) => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;

  @State private showPicker: boolean = false;
  @State private pickerKey: number = 0;
  @State private draftColor: string = '';

  private hasPendingPick: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;

  private displayedColor(): string {
    return this.showPicker ? this.draftColor : this.currentColor;
  }

  private isUsingCustomColor(): boolean {
    const norm: string = normalizeHexColor(this.displayedColor());
    if (norm === '') {
      return false;
    }
    for (const p of this.presetColors) {
      if (normalizeHexColor(p) === norm) {
        return false;
      }
    }
    return true;
  }

  private commitAndClose(): void {
    const shouldCommit: boolean = this.hasPendingPick;
    const picked: string = this.draftColor;
    this.hasPendingPick = false;
    this.showPicker = false;
    if (shouldCommit && picked !== this.currentColor) {
      this.onColorPicked(picked);
    }
  }

  private drawRainbowRing(): void {
    if (!this.canvasReady) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.canvasCtx;
    const size: number = this.dotSize;
    const cx: number = size / 2;
    const cy: number = size / 2;
    const outerR: number = size / 2 - 0.5;
    const ringW: number = Math.max(2.6, size * 0.21);
    const midR: number = Math.max(1.5, outerR - ringW / 2);

    ctx.clearRect(0, 0, size, size);

    const stepDeg: number = 360 / RAINBOW_SEGMENTS;
    ctx.lineCap = 'butt';
    ctx.lineWidth = ringW;
    for (let i = 0; i < RAINBOW_SEGMENTS; i++) {
      const deg: number = i * stepDeg;
      const startRad: number = (deg - 0.6) * Math.PI / 180;
      const endRad: number = (deg + stepDeg + 0.6) * Math.PI / 180;
      ctx.beginPath();
      ctx.arc(cx, cy, midR, startRad, endRad);
      ctx.strokeStyle = hsvToHex(deg, 0.92, 0.98);
      ctx.stroke();
    }
  }

  @Builder
  wheelPopupBuilder() {
    ColorWheelPicker({
      initialColor: this.draftColor,
      pickerKey: this.pickerKey,
      allowDefault: this.allowDefault,
      defaultLabel: this.defaultLabel,
      onColorChange: (hexColor: string): void => {
        this.draftColor = hexColor;
        this.hasPendingPick = true;
      },
      onDone: (): void => {
        this.commitAndClose();
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      MacFloat({ lift: -1, radius: Math.round(this.hitSize / 2), showShadow: false }) {
        Stack({ alignContent: Alignment.Center }) {
          Canvas(this.canvasCtx)
            .width(this.dotSize)
            .height(this.dotSize)
            .onReady(() => {
              this.canvasReady = true;
              this.drawRainbowRing();
            })

          if (this.isUsingCustomColor()) {
            Circle({
              width: Math.max(6, Math.round(this.dotSize * 0.48)),
              height: Math.max(6, Math.round(this.dotSize * 0.48))
            })
              .fill(normalizeHexColor(this.displayedColor()))

            Circle({ width: this.dotSize, height: this.dotSize })
              .stroke(this.allowDefault
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.textPrimary(this.textLight))
              .strokeWidth(1.6)
              .fill(Color.Transparent)
          }
        }
        .width(this.hitSize)
        .height(this.hitSize)
        .borderRadius(Math.round(this.hitSize / 2))
      }
    }
    .width(this.hitSize)
    .height(this.hitSize)
    .borderRadius(Math.round(this.hitSize / 2))
    .backgroundColor(Color.Transparent)
    .hoverEffect(HoverEffect.None)
    .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
    .onClick(() => {
      if (this.showPicker) {
        this.commitAndClose();
      } else {
        this.draftColor = this.currentColor;
        this.hasPendingPick = false;
        this.pickerKey += 1;
        this.showPicker = true;
      }
    })
    .bindPopup(this.showPicker, {
      builder: () => {
        this.wheelPopupBuilder();
      },
      placement: Placement.Bottom,
      enableArrow: false,
      popupColor: Color.Transparent,
      backgroundBlurStyle: BlurStyle.NONE,
      radius: 16,
      showInSubWindow: false,
      onStateChange: (e) => {
        if (!e.isVisible && this.showPicker) {
          this.commitAndClose();
        }
      }
    })
  }
}
