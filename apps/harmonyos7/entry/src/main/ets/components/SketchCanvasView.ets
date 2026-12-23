/**
 * M-Pencil 手写压感画板组件（阶段 2）与瀑布流缩略图预览组件。
 *
 * 架构要点：
 * - 双层 Canvas：底层（committed）仅在提交/撤销/擦除/切纸张时重绘，顶层（active）仅绘制当前正在落下的一笔与橡皮光标，
 *   荧光笔单笔内零叠加发黑、M-Pencil 书写帧率丝滑稳定；
 * - 矢量笔迹：扁平交错 `pts: [x, y, p, ...]` 存入 `canvasData.strokes`，零后端改动，与富文本/待办共存；
 * - 防误触：支持一键开启「仅笔」（忽略 `SourceTool.Finger`，保留 `SourceTool.Pen` 与鼠标）；
 * - 颜色复用既有 `RainbowColorButton`（HSV 圆形色盘），所有按钮统一使用 `MacFloat`，圆形色标均使用 `stroke()`。
 */
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { stylusInteraction } from '@kit.Penkit';
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import {
  clampSketchWidth,
  cloneSketchStroke,
  cloneSketchStrokes,
  computeSketchBounds,
  embedSketchInCanvasJson,
  EraserSplitResult,
  extractSketchFromCanvasJson,
  isPenFamilyTool,
  newSketchStroke,
  normalizeHexColor,
  normalizeSketchPaper,
  normalizeTouchPressure,
  NoteSketchStroke,
  roundSketchCoord,
  roundSketchPressure,
  SKETCH_MAX_CANVAS_BYTES,
  SKETCH_PAPER_BLANK,
  SKETCH_PAPER_DOTS,
  SKETCH_PAPER_GRID,
  SKETCH_PAPER_LINED,
  SKETCH_PRESET_COLORS_DARK,
  SKETCH_PRESET_COLORS_LIGHT,
  SKETCH_TOOL_BALLPOINT,
  SKETCH_TOOL_BRUSH,
  SKETCH_TOOL_ERASER,
  SKETCH_TOOL_HIGHLIGHTER,
  SKETCH_TOOL_PEN,
  SKETCH_TOOL_PENCIL,
  SketchBounds,
  SketchDocument,
  sketchStrokeWidthAt,
  sketchToolAlpha,
  sketchToolLabel,
  splitStrokeByEraser,
  utf8ByteLength
} from '../model/NoteRichText';
import { MacFloat } from './MacFloat';
import { RainbowColorButton } from './RainbowColorButton';

const MAX_UNDO_DEPTH: number = 40;
const MIN_POINT_DIST_VP: number = 1.6;
const TOOLBAR_HEIGHT_EST_VP: number = 52;
const STYLUS_DOMAIN: number = 0x0013;
const STYLUS_TAG: string = 'GNXSketch';

class BrushOption {
  key: string;
  label: string;
  desc: string;
  defaultWidth: number;
  sampleAlpha: number;

  constructor(key: string, label: string, desc: string, defaultWidth: number, sampleAlpha: number) {
    this.key = key;
    this.label = label;
    this.desc = desc;
    this.defaultWidth = defaultWidth;
    this.sampleAlpha = sampleAlpha;
  }
}

const PEN_BRUSH_OPTIONS: BrushOption[] = [
  new BrushOption(SKETCH_TOOL_PEN, '钢笔', '压感收锋 · 适合写字与签名', 3.5, 1.0),
  new BrushOption(SKETCH_TOOL_BALLPOINT, '圆珠笔', '均匀顺滑 · 适合记小字与速记', 2.5, 1.0),
  new BrushOption(SKETCH_TOOL_PENCIL, '铅笔', '柔和半透 · 适合草稿与线框', 2.5, 0.70),
  new BrushOption(SKETCH_TOOL_BRUSH, '毛笔', '大动态压感 · 适合圈重点与批注', 6.0, 1.0)
];

function drawSingleStroke(ctx: CanvasRenderingContext2D, stroke: NoteSketchStroke): void {
  const pts: number[] = stroke.pts;
  if (pts.length < 3) {
    return;
  }
  const isHighlighter: boolean = stroke.tool === SKETCH_TOOL_HIGHLIGHTER;
  const isContinuousAlpha: boolean = isHighlighter || stroke.tool === SKETCH_TOOL_PENCIL;
  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  ctx.strokeStyle = stroke.color;
  ctx.fillStyle = stroke.color;
  ctx.globalAlpha = sketchToolAlpha(stroke.tool);

  if (pts.length < 6) {
    const r: number = Math.max(0.8, sketchStrokeWidthAt(stroke.width, stroke.tool, pts[2]) / 2);
    ctx.beginPath();
    ctx.arc(pts[0], pts[1], r, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
    return;
  }

  // 半透明笔具（荧光笔 / 铅笔）用单条连续二次贝塞尔路径，避免线段接缝叠加发深
  if (isContinuousAlpha) {
    ctx.lineWidth = isHighlighter
      ? clampSketchWidth(stroke.width, SKETCH_TOOL_HIGHLIGHTER)
      : clampSketchWidth(stroke.width, stroke.tool);
    ctx.beginPath();
    ctx.moveTo(pts[0], pts[1]);
    for (let i = 3; i + 2 < pts.length; i += 3) {
      const prevX: number = pts[i - 3];
      const prevY: number = pts[i - 2];
      const curX: number = pts[i];
      const curY: number = pts[i + 1];
      const midX: number = (prevX + curX) / 2;
      const midY: number = (prevY + curY) / 2;
      ctx.quadraticCurveTo(prevX, prevY, midX, midY);
    }
    const lastIdx: number = Math.floor(pts.length / 3) * 3 - 3;
    ctx.lineTo(pts[lastIdx], pts[lastIdx + 1]);
    ctx.stroke();
    ctx.restore();
    return;
  }

  // 实色压感笔具（钢笔 / 圆珠笔 / 毛笔）：分段二次贝塞尔中点平滑 + 动态线宽
  let prevMidX: number = pts[0];
  let prevMidY: number = pts[1];
  for (let i = 3; i + 2 < pts.length; i += 3) {
    const prevX: number = pts[i - 3];
    const prevY: number = pts[i - 2];
    const prevP: number = pts[i - 1];
    const curX: number = pts[i];
    const curY: number = pts[i + 1];
    const curP: number = pts[i + 2];
    const midX: number = (prevX + curX) / 2;
    const midY: number = (prevY + curY) / 2;
    ctx.lineWidth = sketchStrokeWidthAt(stroke.width, stroke.tool, (prevP + curP) / 2);
    ctx.beginPath();
    ctx.moveTo(prevMidX, prevMidY);
    ctx.quadraticCurveTo(prevX, prevY, midX, midY);
    ctx.stroke();
    prevMidX = midX;
    prevMidY = midY;
  }
  const lastIdx: number = Math.floor(pts.length / 3) * 3 - 3;
  ctx.lineWidth = sketchStrokeWidthAt(stroke.width, stroke.tool, pts[lastIdx + 2]);
  ctx.beginPath();
  ctx.moveTo(prevMidX, prevMidY);
  ctx.lineTo(pts[lastIdx], pts[lastIdx + 1]);
  ctx.stroke();
  ctx.restore();
}

function drawPaperGuide(
  ctx: CanvasRenderingContext2D,
  w: number,
  h: number,
  paper: string,
  darkSurface: boolean
): void {
  if (w <= 0 || h <= 0 || paper === SKETCH_PAPER_BLANK) {
    return;
  }
  ctx.save();
  const lineColor: string = darkSurface ? 'rgba(255, 255, 255, 0.08)' : 'rgba(0, 0, 0, 0.08)';
  const dotColor: string = darkSurface ? 'rgba(255, 255, 255, 0.14)' : 'rgba(0, 0, 0, 0.14)';
  ctx.strokeStyle = lineColor;
  ctx.fillStyle = dotColor;
  ctx.lineWidth = 0.8;

  if (paper === SKETCH_PAPER_LINED) {
    const step: number = 32;
    ctx.beginPath();
    for (let y: number = step; y < h; y += step) {
      ctx.moveTo(16, y);
      ctx.lineTo(w - 16, y);
    }
    ctx.stroke();
  } else if (paper === SKETCH_PAPER_GRID) {
    const step: number = 28;
    ctx.beginPath();
    for (let x: number = step; x < w; x += step) {
      ctx.moveTo(x, 0);
      ctx.lineTo(x, h);
    }
    for (let y: number = step; y < h; y += step) {
      ctx.moveTo(0, y);
      ctx.lineTo(w, y);
    }
    ctx.stroke();
  } else if (paper === SKETCH_PAPER_DOTS) {
    const step: number = 24;
    for (let y: number = step; y < h; y += step) {
      for (let x: number = step; x < w; x += step) {
        ctx.beginPath();
        ctx.arc(x, y, 1.15, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  }
  ctx.restore();
}

@Component
export struct SketchCanvasView {
  @Prop @Watch('onSessionKeyChange') sessionKey: string = '';
  @Prop initialCanvasJson: string = '';
  @Prop viewWidth: number = 0;
  @Prop viewHeight: number = 0;
  onCanvasJsonChange: (nextCanvasJson: string) => void = (_json: string) => {
  };

  @StorageLink(KEY_THEME_ID) @Watch('onThemeChange') private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) @Watch('onThemeChange') private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) @Watch('onThemeChange') private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private activeTool: string = SKETCH_TOOL_PEN;
  @State private lastPenTool: string = SKETCH_TOOL_PEN;
  @State private penColor: string = '#34D399';
  @State private penWidth: number = 3.5;
  @State private highlighterWidth: number = 18;
  @State private eraserRadius: number = 18;
  @State private paperStyle: string = SKETCH_PAPER_BLANK;
  @State private penOnly: boolean = false;
  @State private showWidthPopover: boolean = false;
  @State private showBrushPopover: boolean = false;
  @State private confirmClear: boolean = false;
  @State private canUndo: boolean = false;
  @State private canRedo: boolean = false;
  @State private strokeCount: number = 0;
  @State private statusHint: string = '';
  @State private stylusToast: string = '';
  @State private toolbarHeightVp: number = TOOLBAR_HEIGHT_EST_VP;

  private lastNonEraserTool: string = SKETCH_TOOL_PEN;
  private stylusToastTimer: number = -1;
  private stylusSubscribed: boolean = false;
  private doubleTapHandler: (event: stylusInteraction.DoubleTapEvent) => void = (_ev: stylusInteraction.DoubleTapEvent): void => {
    this.toggleEraserFromStylus('双击');
  };
  private squeezeHandler: (event: stylusInteraction.SqueezeEvent) => void = (_ev: stylusInteraction.SqueezeEvent): void => {
    this.toggleEraserFromStylus('轻捏');
  };

  private strokes: NoteSketchStroke[] = [];
  private activeStroke: NoteSketchStroke | null = null;
  private undoStack: NoteSketchStroke[][] = [];
  private redoStack: NoteSketchStroke[][] = [];
  private eraseBatchDirty: boolean = false;
  private eraseSnapshotBefore: NoteSketchStroke[] = [];
  private eraserActive: boolean = false;
  private eraserX: number = -1;
  private eraserY: number = -1;
  private lastLoadedSession: string = '';
  private currentCanvasJson: string = '';
  private canvasW: number = 0;
  private canvasH: number = 0;

  private baseSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private baseCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.baseSettings);
  private baseReady: boolean = false;

  private liveSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private liveCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.liveSettings);
  private liveReady: boolean = false;

  aboutToAppear(): void {
    this.penColor = this.isDarkSurface() ? SKETCH_PRESET_COLORS_DARK[0] : SKETCH_PRESET_COLORS_LIGHT[0];
    this.loadFromProps();
    this.subscribeStylusButtons();
  }

  aboutToDisappear(): void {
    this.unsubscribeStylusButtons();
    if (this.stylusToastTimer >= 0) {
      clearTimeout(this.stylusToastTimer);
      this.stylusToastTimer = -1;
    }
  }

  private subscribeStylusButtons(): void {
    if (this.stylusSubscribed) {
      return;
    }
    try {
      if (!canIUse('SystemCapability.Stylus.StylusService')) {
        return;
      }
      stylusInteraction.on('doubleTap', this.doubleTapHandler);
      this.stylusSubscribed = true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      const msg: string = err.message !== '' ? err.message : String(err.code);
      hilog.warn(STYLUS_DOMAIN, STYLUS_TAG, 'doubleTap subscribe skipped: %{public}s', msg);
    }
    try {
      if (canIUse('SystemCapability.Stylus.StylusService')) {
        stylusInteraction.on('squeeze', this.squeezeHandler);
        this.stylusSubscribed = true;
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      const msg: string = err.message !== '' ? err.message : String(err.code);
      hilog.warn(STYLUS_DOMAIN, STYLUS_TAG, 'squeeze subscribe skipped: %{public}s', msg);
    }
  }

  private unsubscribeStylusButtons(): void {
    if (!this.stylusSubscribed) {
      return;
    }
    this.stylusSubscribed = false;
    try {
      stylusInteraction.off('doubleTap', this.doubleTapHandler);
    } catch (_e) {
      // ignore
    }
    try {
      stylusInteraction.off('squeeze', this.squeezeHandler);
    } catch (_e) {
      // ignore
    }
  }

  private showStylusFeedback(text: string): void {
    this.stylusToast = text;
    if (this.stylusToastTimer >= 0) {
      clearTimeout(this.stylusToastTimer);
    }
    this.stylusToastTimer = setTimeout(() => {
      this.stylusToastTimer = -1;
      this.stylusToast = '';
    }, 1500);
  }

  private toggleEraserFromStylus(gestureLabel: string): void {
    this.showBrushPopover = false;
    this.showWidthPopover = false;
    this.confirmClear = false;
    if (this.activeTool === SKETCH_TOOL_ERASER) {
      const restore: string = this.lastNonEraserTool === SKETCH_TOOL_ERASER ? this.lastPenTool : this.lastNonEraserTool;
      this.activeTool = restore;
      this.showStylusFeedback('M-Pencil ' + gestureLabel + '：切回' + sketchToolLabel(restore));
    } else {
      this.lastNonEraserTool = this.activeTool;
      this.activeTool = SKETCH_TOOL_ERASER;
      this.showStylusFeedback('M-Pencil ' + gestureLabel + '：已切换橡皮');
    }
  }

  private selectPenBrush(opt: BrushOption): void {
    this.activeTool = opt.key;
    this.lastPenTool = opt.key;
    this.lastNonEraserTool = opt.key;
    this.penWidth = opt.defaultWidth;
    this.showBrushPopover = false;
    this.confirmClear = false;
  }

  private isDarkSurface(): boolean {
    return ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark);
  }

  private presetColors(): string[] {
    return this.isDarkSurface() ? SKETCH_PRESET_COLORS_DARK : SKETCH_PRESET_COLORS_LIGHT;
  }

  private onSessionKeyChange(): void {
    if (this.sessionKey !== this.lastLoadedSession) {
      this.loadFromProps();
    }
  }

  private onThemeChange(): void {
    this.redrawBase();
  }

  private loadFromProps(): void {
    this.lastLoadedSession = this.sessionKey;
    this.currentCanvasJson = this.initialCanvasJson;
    const doc: SketchDocument = extractSketchFromCanvasJson(this.initialCanvasJson);
    this.strokes = doc.strokes;
    this.paperStyle = doc.paper;
    this.activeStroke = null;
    this.undoStack = [];
    this.redoStack = [];
    this.eraseBatchDirty = false;
    this.eraseSnapshotBefore = [];
    this.confirmClear = false;
    this.showWidthPopover = false;
    this.statusHint = '';
    this.syncCounters();
    this.redrawBase();
    this.clearLive();
  }

  private syncCounters(): void {
    this.strokeCount = this.strokes.length;
    this.canUndo = this.undoStack.length > 0;
    this.canRedo = this.redoStack.length > 0;
  }

  private pushUndoSnapshot(snapshot: NoteSketchStroke[]): void {
    this.undoStack.push(cloneSketchStrokes(snapshot));
    if (this.undoStack.length > MAX_UNDO_DEPTH) {
      this.undoStack.shift();
    }
    this.redoStack = [];
    this.syncCounters();
  }

  private commitCanvasJson(): void {
    const nextJson: string = embedSketchInCanvasJson(this.currentCanvasJson, this.strokes, this.paperStyle);
    this.currentCanvasJson = nextJson;
    this.syncCounters();
    this.onCanvasJsonChange(nextJson);
  }

  private redrawBase(): void {
    if (!this.baseReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.baseCtx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    drawPaperGuide(ctx, this.canvasW, this.canvasH, this.paperStyle, this.isDarkSurface());
    for (const s of this.strokes) {
      drawSingleStroke(ctx, s);
    }
  }

  private clearLive(): void {
    if (!this.liveReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    this.liveCtx.clearRect(0, 0, this.canvasW, this.canvasH);
  }

  private redrawLive(): void {
    if (!this.liveReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.liveCtx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    if (this.activeStroke !== null) {
      drawSingleStroke(ctx, this.activeStroke);
    } else if (this.eraserActive && this.eraserX >= 0 && this.eraserY >= 0) {
      ctx.save();
      ctx.strokeStyle = this.isDarkSurface() ? 'rgba(255, 255, 255, 0.55)' : 'rgba(0, 0, 0, 0.45)';
      ctx.fillStyle = this.isDarkSurface() ? 'rgba(255, 255, 255, 0.08)' : 'rgba(0, 0, 0, 0.06)';
      ctx.lineWidth = 1.2;
      ctx.beginPath();
      ctx.arc(this.eraserX, this.eraserY, this.eraserRadius, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
      ctx.restore();
    }
  }

  private currentToolWidth(): number {
    if (this.activeTool === SKETCH_TOOL_HIGHLIGHTER) {
      return this.highlighterWidth;
    }
    if (this.activeTool === SKETCH_TOOL_ERASER) {
      return this.eraserRadius;
    }
    return this.penWidth;
  }

  private setCurrentToolWidth(val: number): void {
    if (this.activeTool === SKETCH_TOOL_HIGHLIGHTER) {
      this.highlighterWidth = clampSketchWidth(val, SKETCH_TOOL_HIGHLIGHTER);
    } else if (this.activeTool === SKETCH_TOOL_ERASER) {
      this.eraserRadius = Math.max(8, Math.min(44, Math.round(val)));
    } else {
      this.penWidth = clampSketchWidth(val, SKETCH_TOOL_PEN);
    }
  }

  private widthSliderMin(): number {
    if (this.activeTool === SKETCH_TOOL_HIGHLIGHTER) return 8;
    if (this.activeTool === SKETCH_TOOL_ERASER) return 8;
    return 1;
  }

  private widthSliderMax(): number {
    if (this.activeTool === SKETCH_TOOL_HIGHLIGHTER) return 40;
    if (this.activeTool === SKETCH_TOOL_ERASER) return 44;
    return 24;
  }

  private cyclePaperStyle(): void {
    if (this.paperStyle === SKETCH_PAPER_BLANK) {
      this.paperStyle = SKETCH_PAPER_LINED;
    } else if (this.paperStyle === SKETCH_PAPER_LINED) {
      this.paperStyle = SKETCH_PAPER_GRID;
    } else if (this.paperStyle === SKETCH_PAPER_GRID) {
      this.paperStyle = SKETCH_PAPER_DOTS;
    } else {
      this.paperStyle = SKETCH_PAPER_BLANK;
    }
    this.redrawBase();
    this.commitCanvasJson();
  }

  private paperLabel(): string {
    if (this.paperStyle === SKETCH_PAPER_LINED) return '横线';
    if (this.paperStyle === SKETCH_PAPER_GRID) return '方格';
    if (this.paperStyle === SKETCH_PAPER_DOTS) return '点阵';
    return '空白';
  }

  private handleUndo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const prev: NoteSketchStroke[] | undefined = this.undoStack.pop();
    if (prev === undefined) {
      return;
    }
    this.redoStack.push(cloneSketchStrokes(this.strokes));
    this.strokes = prev;
    this.statusHint = '';
    this.confirmClear = false;
    this.redrawBase();
    this.commitCanvasJson();
  }

  private handleRedo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next: NoteSketchStroke[] | undefined = this.redoStack.pop();
    if (next === undefined) {
      return;
    }
    this.undoStack.push(cloneSketchStrokes(this.strokes));
    this.strokes = next;
    this.statusHint = '';
    this.confirmClear = false;
    this.redrawBase();
    this.commitCanvasJson();
  }

  private handleClear(): void {
    if (this.strokes.length === 0) {
      this.confirmClear = false;
      return;
    }
    if (!this.confirmClear) {
      this.confirmClear = true;
      return;
    }
    this.pushUndoSnapshot(this.strokes);
    this.strokes = [];
    this.confirmClear = false;
    this.statusHint = '';
    this.redrawBase();
    this.clearLive();
    this.commitCanvasJson();
  }

  private eraseAt(x: number, y: number): void {
    let changedAny: boolean = false;
    const nextStrokes: NoteSketchStroke[] = [];
    for (const s of this.strokes) {
      const res: EraserSplitResult = splitStrokeByEraser(s, x, y, this.eraserRadius);
      if (res.changed) {
        changedAny = true;
      }
      for (const piece of res.strokes) {
        nextStrokes.push(piece);
      }
    }
    if (changedAny) {
      this.strokes = nextStrokes;
      this.eraseBatchDirty = true;
      this.redrawBase();
      this.syncCounters();
    }
  }

  private eraseSweep(fromX: number, fromY: number, toX: number, toY: number): void {
    const dx: number = toX - fromX;
    const dy: number = toY - fromY;
    const dist: number = Math.sqrt(dx * dx + dy * dy);
    const step: number = Math.max(4, this.eraserRadius * 0.45);
    if (dist <= step) {
      this.eraseAt(toX, toY);
      return;
    }
    const steps: number = Math.min(24, Math.ceil(dist / step));
    let changedAny: boolean = false;
    let working: NoteSketchStroke[] = this.strokes;
    for (let k = 1; k <= steps; k++) {
      const t: number = k / steps;
      const sx: number = fromX + dx * t;
      const sy: number = fromY + dy * t;
      const nextRound: NoteSketchStroke[] = [];
      let roundChanged: boolean = false;
      for (const s of working) {
        const res: EraserSplitResult = splitStrokeByEraser(s, sx, sy, this.eraserRadius);
        if (res.changed) {
          roundChanged = true;
        }
        for (const piece of res.strokes) {
          nextRound.push(piece);
        }
      }
      if (roundChanged) {
        changedAny = true;
        working = nextRound;
      }
    }
    if (changedAny) {
      this.strokes = working;
      this.eraseBatchDirty = true;
      this.redrawBase();
      this.syncCounters();
    }
  }

  private handleCanvasTouch(ev: TouchEvent): void {
    ev.stopPropagation();
    if (this.penOnly && ev.sourceTool === SourceTool.Finger) {
      return;
    }
    if (this.showWidthPopover) {
      this.showWidthPopover = false;
    }
    if (this.showBrushPopover) {
      this.showBrushPopover = false;
    }
    if (this.confirmClear) {
      this.confirmClear = false;
    }
    const touch: TouchObject | undefined = ev.changedTouches.length > 0
      ? ev.changedTouches[0]
      : (ev.touches.length > 0 ? ev.touches[0] : undefined);
    if (touch === undefined) {
      return;
    }
    const x: number = touch.x;
    const y: number = touch.y;
    const pressure: number = normalizeTouchPressure(touch.pressure);

    if (this.activeTool === SKETCH_TOOL_ERASER) {
      if (ev.type === TouchType.Down) {
        this.eraserActive = true;
        this.eraserX = x;
        this.eraserY = y;
        this.eraseBatchDirty = false;
        this.eraseSnapshotBefore = cloneSketchStrokes(this.strokes);
        this.eraseAt(x, y);
        this.redrawLive();
      } else if (ev.type === TouchType.Move && this.eraserActive) {
        const prevX: number = this.eraserX;
        const prevY: number = this.eraserY;
        this.eraserX = x;
        this.eraserY = y;
        if (prevX >= 0 && prevY >= 0) {
          this.eraseSweep(prevX, prevY, x, y);
        } else {
          this.eraseAt(x, y);
        }
        this.redrawLive();
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.eraserActive = false;
        this.eraserX = -1;
        this.eraserY = -1;
        this.clearLive();
        if (this.eraseBatchDirty) {
          this.pushUndoSnapshot(this.eraseSnapshotBefore);
          this.eraseBatchDirty = false;
          this.statusHint = '';
          this.commitCanvasJson();
        }
        this.eraseSnapshotBefore = [];
      }
      return;
    }

    if (ev.type === TouchType.Down) {
      const width: number = this.activeTool === SKETCH_TOOL_HIGHLIGHTER ? this.highlighterWidth : this.penWidth;
      this.activeStroke = newSketchStroke(this.activeTool, this.penColor, width, x, y, pressure);
      this.redrawLive();
    } else if (ev.type === TouchType.Move && this.activeStroke !== null) {
      const pts: number[] = this.activeStroke.pts;
      if (pts.length >= 3) {
        const lastX: number = pts[pts.length - 3];
        const lastY: number = pts[pts.length - 2];
        const dx: number = x - lastX;
        const dy: number = y - lastY;
        if (dx * dx + dy * dy < MIN_POINT_DIST_VP * MIN_POINT_DIST_VP) {
          return;
        }
      }
      pts.push(roundSketchCoord(x));
      pts.push(roundSketchCoord(y));
      pts.push(roundSketchPressure(pressure));
      this.redrawLive();
    } else if ((ev.type === TouchType.Up || ev.type === TouchType.Cancel) && this.activeStroke !== null) {
      const finished: NoteSketchStroke = cloneSketchStroke(this.activeStroke);
      this.activeStroke = null;
      this.clearLive();

      const candidate: NoteSketchStroke[] = this.strokes.slice();
      candidate.push(finished);
      const testJson: string = embedSketchInCanvasJson(this.currentCanvasJson, candidate, this.paperStyle);
      if (utf8ByteLength(testJson) > SKETCH_MAX_CANVAS_BYTES) {
        this.statusHint = '笔迹已达同步上限（约 480KB），请撤销或清空部分笔迹';
        return;
      }
      this.pushUndoSnapshot(this.strokes);
      this.strokes = candidate;
      this.statusHint = '';
      if (this.baseReady) {
        drawSingleStroke(this.baseCtx, finished);
      }
      this.commitCanvasJson();
    }
  }

  private canvasHeightAttr(): Length {
    if (this.viewHeight > 0) {
      const topH: number = this.toolbarHeightVp > 0 ? this.toolbarHeightVp : TOOLBAR_HEIGHT_EST_VP;
      return Math.max(180, this.viewHeight - topH - 20);
    }
    return 380;
  }

  private outerWidthAttr(): Length {
    return this.viewWidth > 0 ? this.viewWidth : '100%';
  }

  private canvasWidthAttr(): Length {
    return this.viewWidth > 64 ? (this.viewWidth - 48) : '100%';
  }

  private isColorSelected(hex: string): boolean {
    return normalizeHexColor(this.penColor) === normalizeHexColor(hex);
  }

  @Builder
  toolChip(label: string, toolKey: string) {
    MacFloat({ radius: 9 }) {
      Row({ space: 4 }) {
        if (toolKey === SKETCH_TOOL_PEN) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(12)
            .fontColor([isPenFamilyTool(this.activeTool)
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textSecondary(this.textLight)])
        } else if (toolKey === SKETCH_TOOL_HIGHLIGHTER) {
          Row()
            .width(10)
            .height(5)
            .borderRadius(2)
            .backgroundColor(this.activeTool === toolKey
              ? ThemeStore.onAccent(this.themeId)
              : this.penColor)
            .opacity(this.activeTool === toolKey ? 0.9 : 0.7)
        } else {
          Row()
            .width(10)
            .height(8)
            .borderRadius(2)
            .border({
              width: 1.2,
              color: this.activeTool === toolKey
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textSecondary(this.textLight)
            })
        }

        Text(toolKey === SKETCH_TOOL_PEN ? (sketchToolLabel(this.lastPenTool) + ' ▾') : label)
          .fontSize(11)
          .fontWeight((toolKey === SKETCH_TOOL_PEN ? isPenFamilyTool(this.activeTool) : this.activeTool === toolKey)
            ? FontWeight.Medium
            : FontWeight.Regular)
          .fontColor((toolKey === SKETCH_TOOL_PEN ? isPenFamilyTool(this.activeTool) : this.activeTool === toolKey)
            ? ThemeStore.onAccent(this.themeId)
            : ThemeStore.textSecondary(this.textLight))
      }
      .height(28)
      .padding({ left: 9, right: 9 })
      .borderRadius(9)
      .backgroundColor((toolKey === SKETCH_TOOL_PEN ? isPenFamilyTool(this.activeTool) : this.activeTool === toolKey)
        ? ThemeStore.accent(this.themeId)
        : ThemeStore.navBg(this.themeId))
      .onClick(() => {
        if (toolKey === SKETCH_TOOL_PEN) {
          if (isPenFamilyTool(this.activeTool)) {
            this.showBrushPopover = !this.showBrushPopover;
            this.showWidthPopover = false;
          } else {
            this.activeTool = this.lastPenTool;
            this.lastNonEraserTool = this.lastPenTool;
            this.showBrushPopover = false;
          }
        } else {
          this.activeTool = toolKey;
          if (toolKey !== SKETCH_TOOL_ERASER) {
            this.lastNonEraserTool = toolKey;
          }
          this.showBrushPopover = false;
        }
        this.confirmClear = false;
      })
    }
  }

  @Builder
  brushPopover() {
    Column({ space: 4 }) {
      ForEach(PEN_BRUSH_OPTIONS, (opt: BrushOption) => {
        MacFloat({ radius: 9, showShadow: false }) {
          Row({ space: 10 }) {
            Row()
              .width(18)
              .height(Math.max(2, Math.min(7, opt.defaultWidth * 0.9)))
              .borderRadius(4)
              .backgroundColor(this.penColor)
              .opacity(opt.sampleAlpha)

            Column({ space: 1 }) {
              Text(opt.label)
                .fontSize(12)
                .fontWeight(this.lastPenTool === opt.key ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.lastPenTool === opt.key
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.textPrimary(this.textLight))
              Text(opt.desc)
                .fontSize(10)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.lastPenTool === opt.key) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(12)
                .fontColor([ThemeStore.accent(this.themeId)])
            }
          }
          .width(216)
          .padding({ left: 10, right: 10, top: 7, bottom: 7 })
          .borderRadius(9)
          .backgroundColor(this.lastPenTool === opt.key ? ThemeStore.navBg(this.themeId) : Color.Transparent)
          .onClick(() => {
            this.selectPenBrush(opt);
          })
        }
      }, (opt: BrushOption) => opt.key + '_' + (this.lastPenTool === opt.key ? '1' : '0') + '_' + this.penColor)
    }
    .padding(6)
    .borderRadius(12)
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
    .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.20)', offsetY: 4 })
    .margin({ left: 12, top: 10 })
  }

  @Builder
  toolbar() {
    Row({ space: 8 }) {
      Scroll() {
        Row({ space: 8 }) {
          this.toolChip('钢笔', SKETCH_TOOL_PEN)
          this.toolChip('荧光', SKETCH_TOOL_HIGHLIGHTER)
          this.toolChip('橡皮', SKETCH_TOOL_ERASER)

          // 粗细弹窗触发钮
          MacFloat({ radius: 9 }) {
            Row({ space: 4 }) {
              Circle({
                width: Math.max(4, Math.min(12, Math.round(this.currentToolWidth() * (this.activeTool === SKETCH_TOOL_PEN ? 1.0 : 0.45)))),
                height: Math.max(4, Math.min(12, Math.round(this.currentToolWidth() * (this.activeTool === SKETCH_TOOL_PEN ? 1.0 : 0.45))))
              })
                .fill(this.activeTool === SKETCH_TOOL_ERASER
                  ? ThemeStore.textSecondary(this.textLight)
                  : this.penColor)
              Text(String(this.currentToolWidth()))
                .fontSize(11)
                .fontColor(ThemeStore.textSecondary(this.textLight))
            }
            .height(28)
            .padding({ left: 9, right: 9 })
            .borderRadius(9)
            .backgroundColor(this.showWidthPopover ? ThemeStore.navBg(this.themeId) : 'rgba(128,128,128,0.10)')
            .onClick(() => {
              this.showWidthPopover = !this.showWidthPopover;
              this.showBrushPopover = false;
              this.confirmClear = false;
            })
          }

          Row()
            .width(1)
            .height(16)
            .backgroundColor($r('app.color.gnx_separator'))

          // 预设笔色圆点（stroke 替代 border + 26×26 热区方便 M-Pencil 点选）
          Row({ space: 2 }) {
            ForEach(this.presetColors(), (hex: string) => {
              MacFloat({ radius: 13, showShadow: false }) {
                Stack({ alignContent: Alignment.Center }) {
                  Circle({ width: this.isColorSelected(hex) ? 16 : 13, height: this.isColorSelected(hex) ? 16 : 13 })
                    .fill(hex)
                    .stroke(this.isColorSelected(hex)
                      ? ThemeStore.accent(this.themeId)
                      : $r('app.color.gnx_glass_border'))
                    .strokeWidth(this.isColorSelected(hex) ? 2 : 0.8)
                }
                .width(26)
                .height(26)
                .borderRadius(13)
                .backgroundColor(Color.Transparent)
                .hoverEffect(HoverEffect.None)
                .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
                .onClick(() => {
                  this.penColor = hex;
                  if (this.activeTool === SKETCH_TOOL_ERASER) {
                    this.activeTool = this.lastPenTool;
                    this.lastNonEraserTool = this.lastPenTool;
                  }
                })
              }
            }, (hex: string) => hex + '_' + (this.isColorSelected(hex) ? '1' : '0'))

            RainbowColorButton({
              currentColor: this.penColor,
              presetColors: this.presetColors(),
              dotSize: 16,
              hitSize: 26,
              onColorPicked: (picked: string): void => {
                if (picked !== '') {
                  this.penColor = picked;
                  if (this.activeTool === SKETCH_TOOL_ERASER) {
                    this.activeTool = this.lastPenTool;
                    this.lastNonEraserTool = this.lastPenTool;
                  }
                }
              }
            })
          }

          Row()
            .width(1)
            .height(16)
            .backgroundColor($r('app.color.gnx_separator'))

          // 纸张底纹
          MacFloat({ radius: 9 }) {
            Text(this.paperLabel())
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .height(28)
              .padding({ left: 9, right: 9 })
              .borderRadius(9)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.cyclePaperStyle();
              })
          }

          // 防误触：仅笔模式
          MacFloat({ radius: 9 }) {
            Text(this.penOnly ? '仅笔' : '笔+触控')
              .fontSize(11)
              .fontWeight(this.penOnly ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.penOnly ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
              .height(28)
              .padding({ left: 9, right: 9 })
              .borderRadius(9)
              .backgroundColor(this.penOnly ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.penOnly = !this.penOnly;
              })
          }
        }
        .alignItems(VerticalAlign.Center)
        // 为横向 Scroll 内部按钮预留上下留白，避免 MacFloat 上浮与阴影被 Scroll 边界裁切（“隐形白墙”）
        .padding({ top: 7, bottom: 7, left: 3, right: 3 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .layoutWeight(1)

      // 右侧：撤销 / 重做 / 清空
      Row({ space: 6 }) {
        MacFloat({ radius: 9 }) {
          Text('撤销')
            .fontSize(11)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .height(28)
            .padding({ left: 9, right: 9 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .opacity(this.canUndo ? 1.0 : 0.38)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.handleUndo();
            })
        }

        MacFloat({ radius: 9 }) {
          Text('重做')
            .fontSize(11)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .height(28)
            .padding({ left: 9, right: 9 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .opacity(this.canRedo ? 1.0 : 0.38)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.handleRedo();
            })
        }

        MacFloat({ radius: 9 }) {
          Text(this.confirmClear ? '确认清空' : '清空')
            .fontSize(11)
            .fontWeight(this.confirmClear ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.confirmClear ? '#FFFFFF' : $r('app.color.gnx_error'))
            .height(28)
            .padding({ left: 9, right: 9 })
            .borderRadius(9)
            .backgroundColor(this.confirmClear ? $r('app.color.gnx_error') : ThemeStore.navBg(this.themeId))
            .opacity(this.strokeCount > 0 || this.confirmClear ? 1.0 : 0.38)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.handleClear();
            })
        }
      }
    }
    .width(this.outerWidthAttr())
    .padding({ left: 21, right: 24, top: 1, bottom: 1 })
    .alignItems(VerticalAlign.Center)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const h: number = Number(newArea.height);
      if (!isNaN(h) && h > 0 && Math.abs(h - this.toolbarHeightVp) >= 1) {
        this.toolbarHeightVp = h;
      }
    })
  }

  build() {
    Column({ space: 0 }) {
      this.toolbar()

      if (this.statusHint !== '') {
        Text(this.statusHint)
          .fontSize(11)
          .fontColor($r('app.color.gnx_error'))
          .padding({ left: 24, right: 24, bottom: 4 })
          .width(this.outerWidthAttr())
      }

      Stack({ alignContent: Alignment.TopStart }) {
        // 底层已提交笔迹与纸张底纹
        Canvas(this.baseCtx)
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.baseReady = true;
            this.redrawBase();
          })

        // 顶层实时绘制笔迹与橡皮光标（单层清空重绘 O(1)）
        Canvas(this.liveCtx)
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.liveReady = true;
            this.redrawLive();
          })
          .onTouch((ev: TouchEvent) => {
            this.handleCanvasTouch(ev);
          })

        if (this.strokeCount === 0 && this.activeStroke === null) {
          Column({ space: 6 }) {
            Text(this.penOnly ? '已开启防误触，请使用 M-Pencil 开始书写' : '使用 M-Pencil、手指或鼠标自由书写')
              .fontSize(13)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Text('支持压感收锋 · 荧光标记 · 矢量橡皮 · 纸张底纹自动同步')
              .fontSize(11)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .hitTestBehavior(HitTestMode.None)
        }

        if (this.stylusToast !== '') {
          Row() {
            Text(this.stylusToast)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(12)
              .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
              .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
              .shadow({ radius: 12, color: 'rgba(0, 0, 0, 0.16)', offsetY: 3 })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 10 })
          .hitTestBehavior(HitTestMode.None)
        }

        if (this.showBrushPopover) {
          this.brushPopover()
        }

        if (this.showWidthPopover) {
          Row({ space: 10 }) {
            Text(this.activeTool === SKETCH_TOOL_ERASER ? '橡皮大小' : '笔迹粗细')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
            Slider({
              value: this.currentToolWidth(),
              min: this.widthSliderMin(),
              max: this.widthSliderMax(),
              step: this.activeTool === SKETCH_TOOL_PEN ? 0.5 : 1
            })
              .selectedColor(ThemeStore.accent(this.themeId))
              .width(150)
              .onChange((v: number) => {
                this.setCurrentToolWidth(v);
              })
            Text(String(this.currentToolWidth()) + ' vp')
              .fontSize(11)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .width(42)
          }
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(12)
          .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
          .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
          .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.18)', offsetY: 4 })
          .margin({ left: 12, top: 10 })
        }
      }
      .width(this.canvasWidthAttr())
      .height(this.canvasHeightAttr())
      .margin({ left: 24, right: 24, bottom: 16 })
      .borderRadius(14)
      .clip(true)
      .backgroundColor(this.isDarkSurface() ? 'rgba(0, 0, 0, 0.22)' : 'rgba(255, 255, 255, 0.62)')
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const w: number = Number(newArea.width);
        const h: number = Number(newArea.height);
        if (!isNaN(w) && !isNaN(h) && w > 0 && h > 0) {
          if (Math.abs(w - this.canvasW) >= 1 || Math.abs(h - this.canvasH) >= 1) {
            this.canvasW = w;
            this.canvasH = h;
            this.redrawBase();
            this.redrawLive();
          }
        }
      })
    }
    .width(this.outerWidthAttr())
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct SketchThumbnail {
  @Prop @Watch('onCanvasJsonChange') canvasJson: string = '';
  @Prop thumbHeight: number = 96;

  @StorageLink(KEY_THEME_ID) @Watch('onThemeChange') private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_WALLPAPER_URI) @Watch('onThemeChange') private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) @Watch('onThemeChange') private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private thumbW: number = 0;
  private thumbH: number = 0;

  private onCanvasJsonChange(): void {
    this.render();
  }

  private onThemeChange(): void {
    this.render();
  }

  private render(): void {
    if (!this.ready || this.thumbW <= 0 || this.thumbH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.ctx;
    ctx.clearRect(0, 0, this.thumbW, this.thumbH);
    const doc: SketchDocument = extractSketchFromCanvasJson(this.canvasJson);
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark);
    drawPaperGuide(ctx, this.thumbW, this.thumbH, doc.paper, darkSurface);
    if (doc.strokes.length === 0) {
      return;
    }
    const bounds: SketchBounds | null = computeSketchBounds(doc.strokes);
    if (bounds === null) {
      return;
    }
    const pad: number = 8;
    const availW: number = Math.max(8, this.thumbW - pad * 2);
    const availH: number = Math.max(8, this.thumbH - pad * 2);
    const scale: number = Math.min(availW / bounds.width, availH / bounds.height);
    const offsetX: number = pad + (availW - bounds.width * scale) / 2 - bounds.minX * scale;
    const offsetY: number = pad + (availH - bounds.height * scale) / 2 - bounds.minY * scale;

    ctx.save();
    ctx.translate(offsetX, offsetY);
    ctx.scale(scale, scale);
    for (const s of doc.strokes) {
      drawSingleStroke(ctx, s);
    }
    ctx.restore();
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height(this.thumbHeight)
      .borderRadius(10)
      .backgroundColor(ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark)
        ? 'rgba(0, 0, 0, 0.20)'
        : 'rgba(255, 255, 255, 0.55)')
      .border({ width: 0.6, color: $r('app.color.gnx_glass_border') })
      .onReady(() => {
        this.ready = true;
        this.render();
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const w: number = Number(newArea.width);
        const h: number = Number(newArea.height);
        if (!isNaN(w) && !isNaN(h) && w > 0 && h > 0) {
          this.thumbW = w;
          this.thumbH = h;
          this.render();
        }
      })
  }
}
