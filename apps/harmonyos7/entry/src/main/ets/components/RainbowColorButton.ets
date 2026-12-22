/**
 * 自定义色标圆形按钮：外观为一圈彩虹圆环（选中自定义色时圆心显示当前自定义色并高亮外圈），
 * 点击弹出内嵌 `ColorWheelPicker`（HSV 圆形色盘 + 明度滑杆）的轻量气泡。
 * 供笔记、日程、项目、日历色标行统一复用。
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

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;

  private isUsingCustomColor(): boolean {
    const norm: string = normalizeHexColor(this.currentColor);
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
      initialColor: this.currentColor,
      pickerKey: this.pickerKey,
      allowDefault: this.allowDefault,
      defaultLabel: this.defaultLabel,
      onColorChange: (hexColor: string): void => {
        this.onColorPicked(hexColor);
      },
      onDone: (): void => {
        this.showPicker = false;
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Canvas(this.canvasCtx)
        .width(this.dotSize)
        .height(this.dotSize)
        .onReady(() => {
          this.canvasReady = true;
          this.drawRainbowRing();
        })

      if (this.isUsingCustomColor()) {
        Circle({ width: Math.max(6, Math.round(this.dotSize * 0.48)), height: Math.max(6, Math.round(this.dotSize * 0.48)) })
          .fill(normalizeHexColor(this.currentColor))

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
    .onClick(() => {
      if (!this.showPicker) {
        this.pickerKey += 1;
      }
      this.showPicker = !this.showPicker;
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
        if (!e.isVisible) {
          this.showPicker = false;
        }
      }
    })
  }
}
