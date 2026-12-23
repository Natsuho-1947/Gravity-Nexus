/**
 * 正文叠加层「直接在笔记上手写 → 自动转文字 + 可选数学计算」组件（V1 实机体验版）。
 *
 * 实现要点：
 * - 透明全区域 Canvas 直接覆在 `RichEditor` 上方，用户在正文纸面上直接落笔书写；
 * - 停笔 950ms（或点击「转写」）将当前笔迹渲染到白底黑字 `OffscreenCanvas`，
 *   提取 `RGBA_8888` `PixelMap` 喂给鸿蒙端侧离线 `@kit.CoreVisionKit` `textRecognition.recognizeText`；
 * - 识别成功后执行「手写笔迹淡出收缩 → 印刷体文字上浮显现」变字动画，再写入正文；
 * - 若开启「手写计算」开关且末尾为 `=`（如 `1+1=`），经安全递归下降解析器自动补上结果（`1+1=2`），绝不使用 `eval`。
 */
import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import {
  DEFAULT_HANDWRITE_MATH,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_HANDWRITE_MATH,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import { ReliableStore } from '../model/ReliableStore';
import {
  EquationEvalResult,
  tryEvaluateEquation
} from '../model/HandwriteMath';
import {
  normalizeTouchPressure,
  sketchStrokeWidthAt,
  SKETCH_TOOL_PEN
} from '../model/NoteRichText';
import { MacFloat } from './MacFloat';

const AUTO_RECOGNIZE_DELAY_MS: number = 950;
const OCR_SCALE_FACTOR: number = 2.0;
const OCR_PADDING_VP: number = 24;
const OCR_MAX_SIDE_PX: number = 1280;

interface HwStroke {
  pts: number[]; // flat [x, y, p, ...]
}

interface HwBounds {
  minX: number;
  minY: number;
  maxX: number;
  maxY: number;
}

@Component
export struct HandwriteOverlay {
  onCommitText: (text: string) => void = (_t: string) => {
  };
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_HANDWRITE_MATH) private mathRaw: string = DEFAULT_HANDWRITE_MATH;

  @State private hasInk: boolean = false;
  @State private recognizing: boolean = false;
  @State private statusMsg: string = '直接在笔记上手写，停笔自动转字';
  @State private ocrAvailable: boolean = true;

  // 变字动画状态
  @State private inkOpacity: number = 1.0;
  @State private inkScale: number = 1.0;
  @State private showMorphText: boolean = false;
  @State private morphPrefix: string = '';
  @State private morphResultSuffix: string = '';
  @State private morphX: number = 24;
  @State private morphY: number = 60;
  @State private morphOpacity: number = 0.0;
  @State private morphOffsetY: number = 10;

  private strokes: HwStroke[] = [];
  private activeStroke: HwStroke | null = null;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private canvasW: number = 0;
  private canvasH: number = 0;
  private autoTimerId: number = -1;
  private commitTimerId: number = -1;
  private ocrInitialized: boolean = false;

  aboutToAppear(): void {
    this.initOcrEngine();
  }

  aboutToDisappear(): void {
    this.clearTimers();
    if (this.ocrInitialized) {
      this.ocrInitialized = false;
      textRecognition.release().catch(() => {});
    }
  }

  private clearTimers(): void {
    if (this.autoTimerId >= 0) {
      clearTimeout(this.autoTimerId);
      this.autoTimerId = -1;
    }
    if (this.commitTimerId >= 0) {
      clearTimeout(this.commitTimerId);
      this.commitTimerId = -1;
    }
  }

  private isMathEnabled(): boolean {
    return this.mathRaw !== '0';
  }

  private toggleMath(): void {
    const next: string = this.isMathEnabled() ? '0' : '1';
    this.mathRaw = next;
    ReliableStore.setString(KEY_HANDWRITE_MATH, next);
    this.statusMsg = next === '1' ? '已开启手写计算（例：1+1= → 2）' : '已关闭手写计算';
  }

  private async initOcrEngine(): Promise<void> {
    try {
      const ok: boolean = await textRecognition.init();
      this.ocrInitialized = ok;
      this.ocrAvailable = ok;
      if (!ok) {
        this.statusMsg = '当前设备暂不支持端侧手写识别';
      }
    } catch (_e) {
      this.ocrInitialized = false;
      this.ocrAvailable = false;
      this.statusMsg = '当前设备暂不支持 CoreVisionKit 识别';
    }
  }

  private inkColor(): string {
    return ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark)
      ? '#F5F7F6'
      : '#1D1D1F';
  }

  private redrawInk(): void {
    if (!this.canvasReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.ctx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    const color: string = this.inkColor();
    for (const s of this.strokes) {
      this.drawStroke(ctx, s, color, 3.6);
    }
    if (this.activeStroke !== null) {
      this.drawStroke(ctx, this.activeStroke, color, 3.6);
    }
  }

  private drawStroke(ctx: CanvasRenderingContext2D, stroke: HwStroke, color: string, baseW: number): void {
    const pts: number[] = stroke.pts;
    if (pts.length < 3) {
      return;
    }
    ctx.save();
    ctx.strokeStyle = color;
    ctx.fillStyle = color;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    if (pts.length < 6) {
      const r: number = Math.max(1.2, sketchStrokeWidthAt(baseW, SKETCH_TOOL_PEN, pts[2]) / 2);
      ctx.beginPath();
      ctx.arc(pts[0], pts[1], r, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
      return;
    }
    let prevMidX: number = pts[0];
    let prevMidY: number = pts[1];
    for (let i: number = 3; i + 2 < pts.length; i += 3) {
      const px: number = pts[i - 3];
      const py: number = pts[i - 2];
      const pp: number = pts[i - 1];
      const cx: number = pts[i];
      const cy: number = pts[i + 1];
      const cp: number = pts[i + 2];
      const mx: number = (px + cx) / 2;
      const my: number = (py + cy) / 2;
      ctx.lineWidth = sketchStrokeWidthAt(baseW, SKETCH_TOOL_PEN, (pp + cp) / 2);
      ctx.beginPath();
      ctx.moveTo(prevMidX, prevMidY);
      ctx.quadraticCurveTo(px, py, mx, my);
      ctx.stroke();
      prevMidX = mx;
      prevMidY = my;
    }
    const lastIdx: number = Math.floor(pts.length / 3) * 3 - 3;
    ctx.lineWidth = sketchStrokeWidthAt(baseW, SKETCH_TOOL_PEN, pts[lastIdx + 2]);
    ctx.beginPath();
    ctx.moveTo(prevMidX, prevMidY);
    ctx.lineTo(pts[lastIdx], pts[lastIdx + 1]);
    ctx.stroke();
    ctx.restore();
  }

  private computeBounds(list: HwStroke[]): HwBounds | null {
    let hasPt: boolean = false;
    let minX: number = 0;
    let minY: number = 0;
    let maxX: number = 0;
    let maxY: number = 0;
    for (const s of list) {
      for (let i: number = 0; i + 2 < s.pts.length; i += 3) {
        const x: number = s.pts[i];
        const y: number = s.pts[i + 1];
        if (!hasPt) {
          minX = x;
          maxX = x;
          minY = y;
          maxY = y;
          hasPt = true;
        } else {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (!hasPt) {
      return null;
    }
    return { minX: minX, minY: minY, maxX: maxX, maxY: maxY };
  }

  private renderToOcrPixelMap(list: HwStroke[], bounds: HwBounds): image.PixelMap | null {
    const rawW: number = Math.max(48, bounds.maxX - bounds.minX + OCR_PADDING_VP * 2);
    const rawH: number = Math.max(48, bounds.maxY - bounds.minY + OCR_PADDING_VP * 2);
    const maxScale: number = Math.min(OCR_SCALE_FACTOR, OCR_MAX_SIDE_PX / Math.max(rawW, rawH));
    const scale: number = Math.max(0.8, maxScale);
    const outW: number = Math.max(64, Math.round(rawW * scale));
    const outH: number = Math.max(64, Math.round(rawH * scale));
    try {
      const off: OffscreenCanvas = new OffscreenCanvas(outW, outH);
      const octx: OffscreenCanvasRenderingContext2D = off.getContext('2d');
      octx.fillStyle = '#FFFFFF';
      octx.fillRect(0, 0, outW, outH);
      octx.save();
      octx.scale(scale, scale);
      octx.translate(OCR_PADDING_VP - bounds.minX, OCR_PADDING_VP - bounds.minY);
      octx.strokeStyle = '#000000';
      octx.fillStyle = '#000000';
      octx.lineCap = 'round';
      octx.lineJoin = 'round';
      for (const s of list) {
        const pts: number[] = s.pts;
        if (pts.length < 3) continue;
        if (pts.length < 6) {
          octx.beginPath();
          octx.arc(pts[0], pts[1], 2.5, 0, Math.PI * 2);
          octx.fill();
          continue;
        }
        octx.lineWidth = 4.6;
        octx.beginPath();
        octx.moveTo(pts[0], pts[1]);
        for (let i: number = 3; i + 2 < pts.length; i += 3) {
          const mx: number = (pts[i - 3] + pts[i]) / 2;
          const my: number = (pts[i - 2] + pts[i + 1]) / 2;
          octx.quadraticCurveTo(pts[i - 3], pts[i - 2], mx, my);
        }
        const lastIdx: number = Math.floor(pts.length / 3) * 3 - 3;
        octx.lineTo(pts[lastIdx], pts[lastIdx + 1]);
        octx.stroke();
      }
      octx.restore();
      return octx.getPixelMap(0, 0, outW, outH);
    } catch (_e) {
      return null;
    }
  }

  private scheduleAutoRecognize(): void {
    if (this.autoTimerId >= 0) {
      clearTimeout(this.autoTimerId);
    }
    this.autoTimerId = setTimeout(() => {
      this.autoTimerId = -1;
      this.runRecognition();
    }, AUTO_RECOGNIZE_DELAY_MS);
  }

  private clearPendingInk(): void {
    this.clearTimers();
    this.strokes = [];
    this.activeStroke = null;
    this.hasInk = false;
    this.inkOpacity = 1.0;
    this.inkScale = 1.0;
    this.showMorphText = false;
    this.redrawInk();
  }

  private async runRecognition(): Promise<void> {
    if (this.recognizing || this.strokes.length === 0) {
      return;
    }
    if (!this.ocrInitialized) {
      await this.initOcrEngine();
    }
    if (!this.ocrInitialized) {
      this.statusMsg = '端侧识别服务不可用，请确认设备支持 CoreVisionKit';
      return;
    }
    const snapshot: HwStroke[] = this.strokes.slice();
    const bounds: HwBounds | null = this.computeBounds(snapshot);
    if (bounds === null) {
      return;
    }
    this.recognizing = true;
    this.statusMsg = '识别中…';
    let pm: image.PixelMap | null = null;
    try {
      pm = this.renderToOcrPixelMap(snapshot, bounds);
      if (pm === null) {
        this.statusMsg = '笔迹渲染失败，请重试';
        return;
      }
      const visionInfo: textRecognition.VisionInfo = { pixelMap: pm };
      const cfg: textRecognition.TextRecognitionConfiguration = {
        isDirectionDetectionSupported: false
      };
      const result: textRecognition.TextRecognitionResult = await textRecognition.recognizeText(visionInfo, cfg);
      const rawText: string = result.value !== undefined ? result.value.trim() : '';
      if (rawText === '') {
        this.statusMsg = '未识别到文字，可写工整一点再试';
        return;
      }

      // 判断是否触发手写计算（1+1= → 1+1=2）
      let prefixText: string = rawText;
      let suffixResult: string = '';
      if (this.isMathEnabled()) {
        const evalRes: EquationEvalResult | null = tryEvaluateEquation(rawText);
        if (evalRes !== null) {
          prefixText = evalRes.expression + '=';
          suffixResult = evalRes.resultText;
        }
      }
      const finalCommit: string = prefixText + suffixResult;
      this.playMorphAndCommit(prefixText, suffixResult, finalCommit, bounds);
    } catch (_e) {
      this.statusMsg = '识别失败，请稍后重试';
    } finally {
      this.recognizing = false;
      if (pm !== null) {
        try {
          pm.release();
        } catch (_releaseErr) {
          // ignore
        }
      }
    }
  }

  private playMorphAndCommit(
    prefix: string,
    resultSuffix: string,
    finalText: string,
    bounds: HwBounds
  ): void {
    const safeX: number = Math.max(16, Math.min(Math.max(16, this.canvasW - 180), bounds.minX));
    const safeY: number = Math.max(52, Math.min(Math.max(52, this.canvasH - 54), bounds.minY));
    this.morphPrefix = prefix;
    this.morphResultSuffix = resultSuffix;
    this.morphX = safeX;
    this.morphY = safeY;
    this.morphOpacity = 0.0;
    this.morphOffsetY = 10;
    this.showMorphText = true;
    this.statusMsg = resultSuffix !== '' ? ('已计算：' + finalText) : ('已识别：' + finalText);

    // 动画：笔迹淡出缩收 → 印刷体文字上浮显现
    try {
      this.getUIContext().animateTo({ duration: 260, curve: Curve.EaseOut }, () => {
        this.inkOpacity = 0.0;
        this.inkScale = 0.86;
        this.morphOpacity = 1.0;
        this.morphOffsetY = 0;
      });
    } catch (_e) {
      this.inkOpacity = 0.0;
      this.morphOpacity = 1.0;
      this.morphOffsetY = 0;
    }

    this.commitTimerId = setTimeout(() => {
      this.commitTimerId = -1;
      this.onCommitText(finalText);
      this.strokes = [];
      this.activeStroke = null;
      this.hasInk = false;
      this.showMorphText = false;
      this.inkOpacity = 1.0;
      this.inkScale = 1.0;
      this.redrawInk();
      this.statusMsg = '已写入正文，继续手写或点右上「退出」';
    }, 640);
  }

  private handleTouch(ev: TouchEvent): void {
    ev.stopPropagation();
    if (this.recognizing || this.showMorphText) {
      return;
    }
    const t: TouchObject | undefined = ev.changedTouches.length > 0
      ? ev.changedTouches[0]
      : (ev.touches.length > 0 ? ev.touches[0] : undefined);
    if (t === undefined) {
      return;
    }
    const x: number = t.x;
    const y: number = t.y;
    const p: number = normalizeTouchPressure(t.pressure);

    if (ev.type === TouchType.Down) {
      if (this.autoTimerId >= 0) {
        clearTimeout(this.autoTimerId);
        this.autoTimerId = -1;
      }
      this.activeStroke = { pts: [x, y, p] };
      this.hasInk = true;
      this.redrawInk();
    } else if (ev.type === TouchType.Move && this.activeStroke !== null) {
      const pts: number[] = this.activeStroke.pts;
      if (pts.length >= 3) {
        const dx: number = x - pts[pts.length - 3];
        const dy: number = y - pts[pts.length - 2];
        if (dx * dx + dy * dy < 2.2) {
          return;
        }
      }
      pts.push(x);
      pts.push(y);
      pts.push(p);
      this.redrawInk();
    } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
      if (this.activeStroke !== null) {
        this.strokes.push(this.activeStroke);
        this.activeStroke = null;
        this.redrawInk();
        this.scheduleAutoRecognize();
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 透明全屏手写墨迹层（直接覆盖正文纸面）
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .opacity(this.inkOpacity)
        .scale({ x: this.inkScale, y: this.inkScale })
        .onReady(() => {
          this.canvasReady = true;
          this.redrawInk();
        })
        .onTouch((ev: TouchEvent) => {
          this.handleTouch(ev);
        })

      // 变字动画浮层：手写笔迹原地变成印刷体（计算结果用主题色高亮）
      if (this.showMorphText) {
        Row({ space: 2 }) {
          Text(this.morphPrefix)
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
          if (this.morphResultSuffix !== '') {
            Text(this.morphResultSuffix)
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeStore.accent(this.themeId))
          }
        }
        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
        .border({ width: 1, color: ThemeStore.accent(this.themeId) })
        .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.22)', offsetY: 4 })
        .opacity(this.morphOpacity)
        .translate({ y: this.morphOffsetY })
        .position({ left: this.morphX, top: this.morphY })
        .hitTestBehavior(HitTestMode.None)
      }

      // 顶部悬浮轻量控制条
      Row({ space: 6 }) {
        Text(this.statusMsg)
          .fontSize(11)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 230 })
          .padding({ left: 4, right: 4 })

        MacFloat({ radius: 8, showShadow: false }) {
          Text('手写计算')
            .fontSize(11)
            .fontWeight(this.isMathEnabled() ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.isMathEnabled()
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
            .borderRadius(8)
            .backgroundColor(this.isMathEnabled()
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.toggleMath();
            })
        }

        if (this.hasInk) {
          MacFloat({ radius: 8, showShadow: false }) {
            Text(this.recognizing ? '识别中' : '转写')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.accent(this.themeId))
              .onClick(() => {
                if (this.autoTimerId >= 0) {
                  clearTimeout(this.autoTimerId);
                  this.autoTimerId = -1;
                }
                this.runRecognition();
              })
          }

          MacFloat({ radius: 8, showShadow: false }) {
            Text('清空')
              .fontSize(11)
              .fontColor($r('app.color.gnx_error'))
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.clearPendingInk();
                this.statusMsg = '已清空，重新书写即可';
              })
          }
        }

        MacFloat({ radius: 8, showShadow: false }) {
          Text('退出')
            .fontSize(11)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.clearTimers();
              this.onClose();
            })
        }
      }
      .padding({ left: 10, right: 8, top: 6, bottom: 6 })
      .borderRadius(12)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 12, color: 'rgba(0, 0, 0, 0.18)', offsetY: 3 })
      .position({ right: 20, top: 10 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.ocrAvailable ? 'rgba(0, 0, 0, 0.02)' : 'rgba(0, 0, 0, 0.06)')
    .onAreaChange((_oldA: Area, newA: Area) => {
      const w: number = Number(newA.width);
      const h: number = Number(newA.height);
      if (!isNaN(w) && !isNaN(h) && w > 0 && h > 0) {
        this.canvasW = w;
        this.canvasH = h;
        this.redrawInk();
      }
    })
  }
}
