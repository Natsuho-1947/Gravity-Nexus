/**
 * 圆形 HSV 色盘选择器组件（Canvas 180 段色相环 + 中心白渐变 + 明度滑杆 + 常用精选圆点）。
 * 可复用于笔记字体颜色、后续手写画板画笔颜色与思维画板节点色。
 */
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import {
  hexToHsv,
  HsvColor,
  hsvToHex,
  normalizeHexColor,
  RICH_TEXT_PRESET_COLORS
} from '../model/NoteRichText';
import { MacFloat } from './MacFloat';

const WHEEL_SIZE_VP: number = 176;
const WHEEL_RADIUS_VP: number = 84;
const WHEEL_SEGMENTS: number = 180;
const SLIDER_HEIGHT_VP: number = 18;
const SLIDER_WIDTH_VP: number = 212;

@Component
export struct ColorWheelPicker {
  @Prop initialColor: string = '';
  @Prop @Watch('onInitialColorChanged') pickerKey: number = 0;
  @Prop allowDefault: boolean = true;
  @Prop defaultLabel: string = '默认文字色';
  @Prop presetColors: string[] = RICH_TEXT_PRESET_COLORS;
  onColorChange: (hexColor: string) => void = (_c: string) => {
  };
  onDone: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private hue: number = 210;
  @State private sat: number = 0.8;
  @State private val: number = 0.92;
  @State private selectedHex: string = '';

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private lastPickerKey: number = -1;

  aboutToAppear(): void {
    this.syncFromInitial();
  }

  private onInitialColorChanged(): void {
    if (this.pickerKey !== this.lastPickerKey) {
      this.syncFromInitial();
    }
  }

  private syncFromInitial(): void {
    this.lastPickerKey = this.pickerKey;
    const norm: string = normalizeHexColor(this.initialColor);
    this.selectedHex = norm;
    if (norm !== '') {
      const hsv: HsvColor = hexToHsv(norm);
      this.hue = hsv.h;
      this.sat = hsv.s;
      this.val = Math.max(0.1, hsv.v);
    } else {
      this.hue = 210;
      this.sat = 0.78;
      this.val = 0.92;
    }
    this.redrawWheel();
  }

  private visiblePresetColors(): string[] {
    if (this.allowDefault) {
      return this.presetColors;
    }
    const out: string[] = [];
    for (const c of this.presetColors) {
      if (c !== '') {
        out.push(c);
      }
    }
    return out;
  }

  private redrawWheel(): void {
    if (!this.canvasReady) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.canvasCtx;
    const cx: number = WHEEL_SIZE_VP / 2;
    const cy: number = WHEEL_SIZE_VP / 2;
    const r: number = WHEEL_RADIUS_VP;

    ctx.clearRect(0, 0, WHEEL_SIZE_VP, WHEEL_SIZE_VP);

    // 1. 180 段色相扇区（略微重叠 0.6° 避免抗锯齿缝隙，兼容全版本 Canvas 2D）
    const stepDeg: number = 360 / WHEEL_SEGMENTS;
    for (let i = 0; i < WHEEL_SEGMENTS; i++) {
      const deg: number = i * stepDeg;
      const startRad: number = (deg - 0.3) * Math.PI / 180;
      const endRad: number = (deg + stepDeg + 0.3) * Math.PI / 180;
      ctx.beginPath();
      ctx.moveTo(cx, cy);
      ctx.arc(cx, cy, r, startRad, endRad);
      ctx.closePath();
      ctx.fillStyle = hsvToHex(deg, 1, 1);
      ctx.fill();
    }

    // 2. 中心向外的白→透明径向渐变（饱和度映射）
    const satGrad: CanvasGradient = ctx.createRadialGradient(cx, cy, 0, cx, cy, r);
    satGrad.addColorStop(0, 'rgba(255, 255, 255, 1)');
    satGrad.addColorStop(1, 'rgba(255, 255, 255, 0)');
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.closePath();
    ctx.fillStyle = satGrad;
    ctx.fill();

    // 3. 明度暗化遮罩（随明度滑杆实时预览深色）
    if (this.val < 0.999) {
      const darkAlpha: number = Math.max(0, Math.min(0.92, 1 - this.val));
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, Math.PI * 2);
      ctx.closePath();
      ctx.fillStyle = 'rgba(0, 0, 0, ' + darkAlpha.toFixed(3) + ')';
      ctx.fill();
    }

    // 4. 外描边
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.strokeStyle = 'rgba(128, 128, 128, 0.25)';
    ctx.lineWidth = 1;
    ctx.stroke();

    // 5. 当前选色双环指示器
    const angleRad: number = this.hue * Math.PI / 180;
    const dist: number = this.sat * r;
    const ix: number = cx + Math.cos(angleRad) * dist;
    const iy: number = cy + Math.sin(angleRad) * dist;

    ctx.beginPath();
    ctx.arc(ix, iy, 8, 0, Math.PI * 2);
    ctx.strokeStyle = '#FFFFFF';
    ctx.lineWidth = 2.5;
    ctx.stroke();

    ctx.beginPath();
    ctx.arc(ix, iy, 9.5, 0, Math.PI * 2);
    ctx.strokeStyle = 'rgba(0, 0, 0, 0.35)';
    ctx.lineWidth = 1;
    ctx.stroke();
  }

  private handleWheelTouch(event: TouchEvent): void {
    event.stopPropagation();
    if (event.touches.length === 0) {
      return;
    }
    if (event.type !== TouchType.Down && event.type !== TouchType.Move && event.type !== TouchType.Up) {
      return;
    }
    const cx: number = WHEEL_SIZE_VP / 2;
    const cy: number = WHEEL_SIZE_VP / 2;
    const dx: number = event.touches[0].x - cx;
    const dy: number = event.touches[0].y - cy;
    const dist: number = Math.sqrt(dx * dx + dy * dy);
    const clampedSat: number = Math.max(0, Math.min(1, dist / WHEEL_RADIUS_VP));
    let deg: number = Math.atan2(dy, dx) * 180 / Math.PI;
    if (deg < 0) {
      deg += 360;
    }
    this.hue = deg;
    this.sat = clampedSat;
    const hex: string = hsvToHex(this.hue, this.sat, this.val);
    this.selectedHex = hex;
    this.redrawWheel();
    this.onColorChange(hex);
  }

  private handleSliderTouch(event: TouchEvent): void {
    event.stopPropagation();
    if (event.touches.length === 0) {
      return;
    }
    if (event.type !== TouchType.Down && event.type !== TouchType.Move && event.type !== TouchType.Up) {
      return;
    }
    const ratio: number = Math.max(0.08, Math.min(1, event.touches[0].x / SLIDER_WIDTH_VP));
    this.val = ratio;
    const hex: string = hsvToHex(this.hue, this.sat, this.val);
    this.selectedHex = hex;
    this.redrawWheel();
    this.onColorChange(hex);
  }

  private pickPreset(hexColor: string): void {
    const norm: string = normalizeHexColor(hexColor);
    this.selectedHex = norm;
    if (norm !== '') {
      const hsv: HsvColor = hexToHsv(norm);
      this.hue = hsv.h;
      this.sat = hsv.s;
      this.val = Math.max(0.1, hsv.v);
    }
    this.redrawWheel();
    this.onColorChange(norm);
  }

  private pureHueHex(): string {
    return hsvToHex(this.hue, this.sat, 1);
  }

  private sliderThumbX(): number {
    const ratio: number = Math.max(0, Math.min(1, (this.val - 0.08) / 0.92));
    return ratio * (SLIDER_WIDTH_VP - SLIDER_HEIGHT_VP);
  }

  build() {
    Column({ space: 12 }) {
      // 顶部：实时预览 + Hex 色值 + 默认恢复
      Row({ space: 8 }) {
        Circle({ width: 20, height: 20 })
          .fill(this.selectedHex === '' ? ThemeStore.textPrimary(this.textLight) : this.selectedHex)
          .stroke($r('app.color.gnx_glass_border'))
          .strokeWidth(1.5)

        Text(this.selectedHex === '' ? this.defaultLabel : this.selectedHex)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .layoutWeight(1)

        if (this.allowDefault) {
          MacFloat({ radius: 8 }) {
            Text('默认')
              .fontSize(11)
              .fontColor(this.selectedHex === ''
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.textSecondary(this.textLight))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.pickPreset('');
              })
          }
        }
      }
      .width('100%')

      // 中间：HSV 圆形色盘
      Canvas(this.canvasCtx)
        .width(WHEEL_SIZE_VP)
        .height(WHEEL_SIZE_VP)
        .onReady(() => {
          this.canvasReady = true;
          this.redrawWheel();
        })
        .onTouch((event: TouchEvent) => {
          this.handleWheelTouch(event);
        })

      // 明度滑杆（黑 → 当前纯色渐变）
      Column({ space: 4 }) {
        Row() {
          Text('明度')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          Blank()
          Text(String(Math.round(this.val * 100)) + '%')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
        }
        .width(SLIDER_WIDTH_VP)

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width(SLIDER_WIDTH_VP)
            .height(10)
            .borderRadius(5)
            .linearGradient({
              direction: GradientDirection.Right,
              colors: [['#0A0A0A', 0.0], [this.pureHueHex(), 1.0]]
            })
            .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })

          Circle({ width: SLIDER_HEIGHT_VP, height: SLIDER_HEIGHT_VP })
            .fill(this.selectedHex === '' ? this.pureHueHex() : this.selectedHex)
            .stroke('#FFFFFF')
            .strokeWidth(2)
            .margin({ left: this.sliderThumbX() })
        }
        .width(SLIDER_WIDTH_VP)
        .height(SLIDER_HEIGHT_VP)
        .onTouch((event: TouchEvent) => {
          this.handleSliderTouch(event);
        })
      }

      // 常用色圆点快捷行
      Row({ space: 2 }) {
        ForEach(this.visiblePresetColors(), (col: string) => {
          MacFloat({ lift: -1, radius: 11, showShadow: false }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle({ width: 18, height: 18 })
                .fill(col === '' ? ThemeStore.textPrimary(this.textLight) : col)
                .stroke(this.selectedHex === col
                  ? ThemeStore.accent(this.themeId)
                  : $r('app.color.gnx_glass_border'))
                .strokeWidth(this.selectedHex === col ? 2 : 1)
            }
            .width(22)
            .height(22)
            .borderRadius(11)
            .backgroundColor(Color.Transparent)
            .hoverEffect(HoverEffect.None)
            .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
            .onClick(() => {
              this.pickPreset(col);
            })
          }
        }, (col: string) => 'rt_preset_' + col)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)

      // 底部完成按钮
      MacFloat({ radius: 9 }) {
        Text('完成')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.onAccent(this.themeId))
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding({ top: 7, bottom: 7 })
          .borderRadius(9)
          .backgroundColor(ThemeStore.accent(this.themeId))
          .onClick(() => {
            this.onDone();
          })
      }
    }
    .width(244)
    .padding(14)
    .borderRadius(16)
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .border({ width: 1, color: $r('app.color.gnx_glass_border') })
    .shadow({ radius: 18, color: 'rgba(0, 0, 0, 0.22)', offsetY: 6 })
    .onClick(() => {
      // 阻止点击色盘卡片内部冒泡至外层关闭逻辑
    })
    .onTouch((event: TouchEvent) => {
      event.stopPropagation();
    })
  }
}
