/**
 * 圆形 HSV 色盘选择器组件（Canvas 180 段色相环 + 中心白渐变 + 明度滑杆 + 常用精选圆点 + 16 槽自定义色板）。
 * 支持顶部直接输入 Hex 色号（#RRGGBB）与右上角 RGB 数值（0-255），双向实时同步；
 * 自定义色板持久化至 ReliableStore，全端（笔记字色、色标、手写画板笔色、思维画板节点色）共享。
 */
import {
  DEFAULT_CUSTOM_COLOR_SLOTS,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_CUSTOM_COLOR_SLOTS,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import {
  hexToHsv,
  hexToRgb,
  HsvColor,
  hsvToHex,
  normalizeHexColor,
  RgbColor,
  rgbToHex,
  RICH_TEXT_PRESET_COLORS
} from '../model/NoteRichText';
import { MacFloat } from './MacFloat';

const WHEEL_SIZE_VP: number = 176;
const WHEEL_RADIUS_VP: number = 84;
const WHEEL_SEGMENTS: number = 180;
const SLIDER_HEIGHT_VP: number = 18;
const SLIDER_WIDTH_VP: number = 256;
const PICKER_WIDTH_VP: number = 288;
const CUSTOM_ROW_INDICES: number[] = [0, 1, 2, 3, 4, 5, 6, 7];
const CUSTOM_ROW2_INDICES: number[] = [8, 9, 10, 11, 12, 13, 14, 15];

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
  @StorageLink(KEY_CUSTOM_COLOR_SLOTS) @Watch('onCustomSlotsStorageChange') private customSlotsRaw: string = DEFAULT_CUSTOM_COLOR_SLOTS;

  @State private hue: number = 210;
  @State private sat: number = 0.8;
  @State private val: number = 0.92;
  @State private selectedHex: string = '';
  @State private hexDraft: string = '';
  @State private rDraft: string = '0';
  @State private gDraft: string = '0';
  @State private bDraft: string = '0';
  @State private customSlots: string[] = [];
  @State private managingSlots: boolean = false;
  @State private slotHint: string = '';

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private lastPickerKey: number = -1;
  private editingField: string = ''; // '' | 'hex' | 'r' | 'g' | 'b'
  private suppressInputSync: boolean = false;

  aboutToAppear(): void {
    this.customSlots = ThemeStore.parseCustomColorSlots(this.customSlotsRaw);
    this.syncFromInitial();
  }

  private onCustomSlotsStorageChange(): void {
    this.customSlots = ThemeStore.parseCustomColorSlots(this.customSlotsRaw);
  }

  private onInitialColorChanged(): void {
    if (this.pickerKey !== this.lastPickerKey) {
      this.syncFromInitial();
    }
  }

  private effectiveHex(): string {
    return this.selectedHex !== '' ? this.selectedHex : hsvToHex(this.hue, this.sat, this.val);
  }

  private syncInputsFromHex(skipField: string): void {
    const activeHex: string = this.effectiveHex();
    const rgb: RgbColor = hexToRgb(activeHex);
    this.suppressInputSync = true;
    if (skipField !== 'hex') {
      this.hexDraft = this.selectedHex === '' ? '' : this.selectedHex;
    }
    if (skipField !== 'r') {
      this.rDraft = String(rgb.r);
    }
    if (skipField !== 'g') {
      this.gDraft = String(rgb.g);
    }
    if (skipField !== 'b') {
      this.bDraft = String(rgb.b);
    }
    this.suppressInputSync = false;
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
    this.editingField = '';
    this.slotHint = '';
    this.managingSlots = false;
    this.syncInputsFromHex('');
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

  private applyHexFromSource(normHex: string, skipField: string): void {
    this.selectedHex = normHex;
    if (normHex !== '') {
      const hsv: HsvColor = hexToHsv(normHex);
      this.hue = hsv.h;
      this.sat = hsv.s;
      this.val = Math.max(0.08, hsv.v);
    }
    this.syncInputsFromHex(skipField);
    this.redrawWheel();
    this.onColorChange(normHex);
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
    this.syncInputsFromHex('');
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
    this.syncInputsFromHex('');
    this.redrawWheel();
    this.onColorChange(hex);
  }

  private pickPreset(hexColor: string): void {
    const norm: string = normalizeHexColor(hexColor);
    this.applyHexFromSource(norm, '');
  }

  private parseHexInput(raw: string): string {
    const trimmed: string = raw.trim();
    if (trimmed === '') {
      return '';
    }
    const withHash: string = trimmed.startsWith('#') ? trimmed : ('#' + trimmed);
    if (withHash.length !== 4 && withHash.length !== 7) {
      return '';
    }
    return normalizeHexColor(withHash);
  }

  private handleHexChange(raw: string): void {
    if (this.suppressInputSync) {
      return;
    }
    this.hexDraft = raw;
    const norm: string = this.parseHexInput(raw);
    if (norm !== '') {
      this.applyHexFromSource(norm, 'hex');
    }
  }

  private commitHexInput(): void {
    const norm: string = this.parseHexInput(this.hexDraft);
    if (norm !== '') {
      this.applyHexFromSource(norm, '');
    } else {
      this.syncInputsFromHex('');
    }
  }

  private parseRgbByte(raw: string): number {
    const trimmed: string = raw.trim();
    if (trimmed === '') {
      return -1;
    }
    const n: number = Math.round(Number(trimmed));
    if (isNaN(n)) {
      return -1;
    }
    return Math.max(0, Math.min(255, n));
  }

  private handleRgbChange(channel: string, raw: string): void {
    if (this.suppressInputSync) {
      return;
    }
    if (channel === 'r') {
      this.rDraft = raw;
    } else if (channel === 'g') {
      this.gDraft = raw;
    } else {
      this.bDraft = raw;
    }
    const curRgb: RgbColor = hexToRgb(this.effectiveHex());
    const rVal: number = channel === 'r' ? this.parseRgbByte(raw) : curRgb.r;
    const gVal: number = channel === 'g' ? this.parseRgbByte(raw) : curRgb.g;
    const bVal: number = channel === 'b' ? this.parseRgbByte(raw) : curRgb.b;
    if (rVal < 0 || gVal < 0 || bVal < 0) {
      return;
    }
    const hex: string = rgbToHex(rVal, gVal, bVal);
    this.applyHexFromSource(hex, channel);
  }

  private commitRgbInput(): void {
    const curRgb: RgbColor = hexToRgb(this.effectiveHex());
    const rVal: number = this.parseRgbByte(this.rDraft);
    const gVal: number = this.parseRgbByte(this.gDraft);
    const bVal: number = this.parseRgbByte(this.bDraft);
    const hex: string = rgbToHex(
      rVal >= 0 ? rVal : curRgb.r,
      gVal >= 0 ? gVal : curRgb.g,
      bVal >= 0 ? bVal : curRgb.b
    );
    this.applyHexFromSource(hex, '');
  }

  private slotColorAt(index: number): string {
    if (index < 0 || index >= this.customSlots.length) {
      return '';
    }
    return normalizeHexColor(this.customSlots[index]);
  }

  private handleCustomSlotTap(index: number): void {
    const existing: string = this.slotColorAt(index);
    if (this.managingSlots) {
      if (existing !== '') {
        this.clearCustomSlot(index);
      }
      return;
    }
    if (existing === '') {
      this.saveCurrentToSlot(index);
    } else {
      this.slotHint = '';
      this.pickPreset(existing);
    }
  }

  private saveCurrentToSlot(index: number): void {
    const colorToSave: string = normalizeHexColor(this.effectiveHex());
    if (colorToSave === '') {
      return;
    }
    const next: string[] = ThemeStore.parseCustomColorSlots(this.customSlotsRaw);
    next[index] = colorToSave;
    this.customSlots = next;
    ThemeStore.setCustomColorSlots(next);
    this.slotHint = '已存 ' + colorToSave;
  }

  private clearCustomSlot(index: number): void {
    const next: string[] = ThemeStore.parseCustomColorSlots(this.customSlotsRaw);
    if (next[index] === '') {
      return;
    }
    next[index] = '';
    this.customSlots = next;
    ThemeStore.setCustomColorSlots(next);
    this.slotHint = '已清除';
  }

  private pureHueHex(): string {
    return hsvToHex(this.hue, this.sat, 1);
  }

  private sliderThumbX(): number {
    const ratio: number = Math.max(0, Math.min(1, (this.val - 0.08) / 0.92));
    return ratio * (SLIDER_WIDTH_VP - SLIDER_HEIGHT_VP);
  }

  @Builder
  rgbInputCell(label: string, channel: string, valueText: string) {
    Column({ space: 2 }) {
      Text(label)
        .fontSize(9)
        .fontColor(ThemeStore.textTertiary(this.textLight))
      TextInput({ text: valueText })
        .width(38)
        .height(24)
        .fontSize(10)
        .textAlign(TextAlign.Center)
        .type(InputType.Number)
        .maxLength(3)
        .fontColor(ThemeStore.textPrimary(this.textLight))
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .borderRadius(6)
        .padding({ left: 2, right: 2, top: 0, bottom: 0 })
        .onEditChange((editing: boolean) => {
          if (editing) {
            this.editingField = channel;
          } else if (this.editingField === channel) {
            this.editingField = '';
            this.commitRgbInput();
          }
        })
        .onChange((val: string) => {
          this.handleRgbChange(channel, val);
        })
        .onSubmit(() => {
          this.editingField = '';
          this.commitRgbInput();
        })
    }
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  customSlotDot(slotIdx: number) {
    MacFloat({ lift: -1, radius: 13, showShadow: false }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.slotColorAt(slotIdx) === '') {
          Circle({ width: 20, height: 20 })
            .fill(Color.Transparent)
            .stroke($r('app.color.gnx_glass_border'))
            .strokeWidth(1)
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(9)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
        } else {
          Circle({ width: 20, height: 20 })
            .fill(this.slotColorAt(slotIdx))
            .stroke(this.selectedHex === this.slotColorAt(slotIdx)
              ? ThemeStore.accent(this.themeId)
              : $r('app.color.gnx_glass_border'))
            .strokeWidth(this.selectedHex === this.slotColorAt(slotIdx) ? 2 : 1)
          if (this.managingSlots) {
            Circle({ width: 20, height: 20 })
              .fill('rgba(0, 0, 0, 0.42)')
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(9)
              .fontColor(['#FFFFFF'])
          }
        }
      }
      .width(26)
      .height(26)
      .borderRadius(13)
      .backgroundColor(Color.Transparent)
      .hoverEffect(HoverEffect.None)
      .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
      .onClick(() => {
        this.handleCustomSlotTap(slotIdx);
      })
      .gesture(LongPressGesture({ repeat: false }).onAction(() => {
        if (this.slotColorAt(slotIdx) !== '') {
          this.clearCustomSlot(slotIdx);
        }
      }))
      .onMouse((ev: MouseEvent) => {
        if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
          if (this.slotColorAt(slotIdx) !== '') {
            this.clearCustomSlot(slotIdx);
          }
        }
      })
    }
  }

  build() {
    Column({ space: 10 }) {
      // 顶部：实时预览 + 可编辑 Hex 色号 + 右上角 RGB 输入
      Row({ space: 6 }) {
        Column({ space: 2 }) {
          Text(' ')
            .fontSize(9)
          Circle({ width: 22, height: 22 })
            .fill(this.selectedHex === '' ? ThemeStore.textPrimary(this.textLight) : this.selectedHex)
            .stroke($r('app.color.gnx_glass_border'))
            .strokeWidth(1.5)
        }
        .alignItems(HorizontalAlign.Center)

        Column({ space: 2 }) {
          Text('HEX')
            .fontSize(9)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          TextInput({ text: this.hexDraft, placeholder: '#RRGGBB' })
            .width(78)
            .height(24)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .maxLength(7)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(6)
            .padding({ left: 6, right: 4, top: 0, bottom: 0 })
            .onEditChange((editing: boolean) => {
              if (editing) {
                this.editingField = 'hex';
              } else if (this.editingField === 'hex') {
                this.editingField = '';
                this.commitHexInput();
              }
            })
            .onChange((val: string) => {
              this.handleHexChange(val);
            })
            .onSubmit(() => {
              this.editingField = '';
              this.commitHexInput();
            })
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Row({ space: 4 }) {
          this.rgbInputCell('R', 'r', this.rDraft)
          this.rgbInputCell('G', 'g', this.gDraft)
          this.rgbInputCell('B', 'b', this.bDraft)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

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

      // 常用预设色圆点快捷行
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
            .width(24)
            .height(24)
            .borderRadius(12)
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

      // 16 个自定义储存色槽（2 行 × 8 个，跨重启持久化）
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text('自定义色板')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
          if (this.slotHint !== '') {
            Text(this.slotHint)
              .fontSize(10)
              .fontColor(ThemeStore.accent(this.themeId))
              .maxLines(1)
          } else {
            Text(this.managingSlots ? '点按清除' : '点空槽保存')
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          Blank()
          MacFloat({ radius: 6, showShadow: false }) {
            Text(this.managingSlots ? '完成' : '管理')
              .fontSize(10)
              .fontColor(this.managingSlots
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.textSecondary(this.textLight))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(this.managingSlots ? ThemeStore.navBg(this.themeId) : Color.Transparent)
              .onClick(() => {
                this.managingSlots = !this.managingSlots;
                this.slotHint = '';
              })
          }
        }
        .width('100%')

        Row() {
          ForEach(CUSTOM_ROW_INDICES, (idx: number) => {
            this.customSlotDot(idx)
          }, (idx: number) => 'cs_' + String(idx) + '_' + this.slotColorAt(idx) + '_' + (this.selectedHex === this.slotColorAt(idx) ? '1' : '0') + '_' + (this.managingSlots ? 'm' : 'n'))
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)

        Row() {
          ForEach(CUSTOM_ROW2_INDICES, (idx: number) => {
            this.customSlotDot(idx)
          }, (idx: number) => 'cs_' + String(idx) + '_' + this.slotColorAt(idx) + '_' + (this.selectedHex === this.slotColorAt(idx) ? '1' : '0') + '_' + (this.managingSlots ? 'm' : 'n'))
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)
      }
      .width('100%')

      // 底部按钮：默认恢复 + 完成
      Row({ space: 8 }) {
        if (this.allowDefault) {
          MacFloat({ radius: 9 }) {
            Text('默认')
              .fontSize(12)
              .fontColor(this.selectedHex === ''
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.textSecondary(this.textLight))
              .textAlign(TextAlign.Center)
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.pickPreset('');
              })
          }
        }

        MacFloat({ radius: 9 }) {
          Text('完成')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.onAccent(this.themeId))
            .textAlign(TextAlign.Center)
            .width(this.allowDefault ? 196 : '100%')
            .padding({ top: 7, bottom: 7 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.accent(this.themeId))
            .onClick(() => {
              this.onDone();
            })
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width(PICKER_WIDTH_VP)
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
