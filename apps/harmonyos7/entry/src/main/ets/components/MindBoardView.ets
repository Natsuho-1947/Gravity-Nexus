/**
 * 无限思维画板主组件（阶段 3）与瀑布流缩略图预览组件。
 *
 * 特点：
 * - 双层 Canvas + 统一 onTouch（60fps 拖拽节点/连线/框选/缩放，零 ForEach 重建与手势中断）；
 * - 节点形态：卡片 / 胶囊 / 便签 / 菱形 + 文件库引用卡片 + 带来源回跳的文本节选卡片；
 * - 实用工具：四向智能锚点连线（曲线/折线/直线/虚线 + 标注）、树形自动整理、网格吸附、
 *   复制粘贴、Undo/Redo、右上角小地图点击跳转、框选/整图一键打包 `.gnxboard.json` 导入导出；
 * - 零系统弹窗崩溃风险：所有浮层均为 sibling scrim 玻璃卡片。
 */
import { common } from '@kit.AbilityKit';
import { MapLauncher, MapLaunchResult } from '../model/MapLauncher';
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
import { utf8ByteLength } from '../model/NoteRichText';
import { FileMeta } from '../net/StorageClient';
import {
  autoEstimateNodeHeight,
  autoLayoutMindTree,
  BOARD_DEFAULT_NODE_H,
  BOARD_DEFAULT_NODE_W,
  BOARD_EDGE_STYLE_CURVE,
  BOARD_EDGE_STYLE_DASHED,
  BOARD_EDGE_STYLE_STEP,
  BOARD_EDGE_STYLE_STRAIGHT,
  BOARD_MAX_CANVAS_BYTES,
  BOARD_MAX_IMAGE_H,
  BOARD_MAX_IMAGE_W,
  BOARD_MAX_NODE_H,
  BOARD_MAX_NODE_W,
  BOARD_MAX_NODES,
  BOARD_MIN_IMAGE_H,
  BOARD_MIN_IMAGE_W,
  BOARD_MIN_NODE_H,
  BOARD_MIN_NODE_W,
  BOARD_NODE_KIND_CONTACT,
  BOARD_NODE_KIND_EXCERPT,
  BOARD_NODE_KIND_FILE,
  BOARD_NODE_KIND_LINK,
  BOARD_NODE_KIND_MAP,
  BOARD_NODE_KIND_TEXT,
  BOARD_NODE_SHAPE_CARD,
  BOARD_PRESET_COLORS_DARK,
  BOARD_PRESET_COLORS_LIGHT,
  BoardBounds,
  BoardPoint,
  buildBoardPack,
  clampBoardScale,
  cloneBoardDocument,
  cloneBoardEdge,
  cloneBoardNode,
  cloneSelectedSubgraph,
  computeBoardBounds,
  computeEdgeGeometry,
  computeFitViewport,
  createChildNodePlacement,
  defaultBoardViewport,
  EdgeCurveGeometry,
  embedBoardInCanvasJson,
  extractBoardFromCanvasJson,
  findBoardNodeById,
  findNodesInRect,
  hitTestBoardEdge,
  isBoardImageName,
  MergedSubgraphResult,
  mergeSubgraphIntoDocument,
  MindBoardDocument,
  MindBoardEdge,
  MindBoardFileRef,
  MindBoardNode,
  MindBoardPack,
  MindBoardViewport,
  newBoardEdge,
  newBoardNode,
  newContactBoardNode,
  newExcerptBoardNode,
  newFileBoardNode,
  newLinkBoardNode,
  newMapBoardNode,
  normalizeBoardEdgeStyle,
  normalizeBoardNodeKind,
  normalizeBoardShape,
  parseBoardPack,
  roundBoardNum,
  screenToWorld,
  serializeBoardPack,
  snapBoardCoord,
  zoomViewportAroundPoint
} from '../model/NoteBoardModel';
import { BoardImageThumb, NoteBoardFileService } from '../model/NoteBoardFileService';
import { ChatMsg, ChatStore } from '../model/ChatStore';
import { BoardShareClient, BoardShareMeta } from '../net/BoardShareClient';
import {
  drawBoardDotGrid,
  drawBoardEdge,
  drawBoardEdgeCurve,
  drawBoardMiniMap,
  drawBoardNode,
  PORT_BTN_RADIUS,
  RESIZE_HANDLE_SIZE
} from './MindBoardRenderer';
import {
  BoardFilePickerOverlay,
  BoardFilePreviewOverlay,
  BoardPackOverlay,
  BoardTextEditorOverlay
} from './MindBoardOverlays';
import {
  BoardContactPickerOverlay,
  BoardLinkEditorOverlay,
  BoardMapEditorOverlay
} from './MindBoardExtraOverlays';
import { MacFloat } from './MacFloat';
import { RainbowColorButton } from './RainbowColorButton';

const MAX_UNDO_DEPTH: number = 40;
const MINIMAP_W: number = 116;
const MINIMAP_H: number = 72;

interface DragNodeOrigin {
  id: string;
  x: number;
  y: number;
}

@Component
export struct MindBoardView {
  @Prop @Watch('onSessionKeyChange') sessionKey: string = '';
  @Prop initialCanvasJson: string = '';
  @Prop noteTitle: string = '';
  @Prop viewWidth: number = 0;
  @Prop viewHeight: number = 0;
  onCanvasJsonChange: (nextCanvasJson: string) => void = (_json: string) => {
  };

  @StorageLink(KEY_THEME_ID) @Watch('onThemeChange') private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) @Watch('onThemeChange') private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) @Watch('onThemeChange') private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private toolMode: string = 'select'; // 'select' | 'box' | 'connect'
  @State private snapGrid: boolean = false;
  @State private confirmClear: boolean = false;
  @State private nodeCount: number = 0;
  @State private edgeCount: number = 0;
  @State private zoomPct: number = 100;
  @State private selectedIds: string[] = [];
  @State private selectedEdgeId: string = '';
  @State private selectedNodeKind: string = BOARD_NODE_KIND_TEXT;
  @State private selectedNodeColor: string = '';
  @State private selectedEdgeStyle: string = BOARD_EDGE_STYLE_CURVE;
  @State private selectedEdgeColor: string = '';
  @State private hasExcerptSource: boolean = false;
  @State private canUndo: boolean = false;
  @State private canRedo: boolean = false;
  @State private statusToast: string = '';
  @State private toolbarHeightVp: number = 50;

  // 浮层状态
  @State private showTextEditor: boolean = false;
  @State private textEditorMode: string = 'node';
  @State private textEditorInit: string = '';
  @State private textEditorShape: string = BOARD_NODE_SHAPE_CARD;
  @State private textEditorSession: number = 0;
  @State private showFilePicker: boolean = false;
  @State private libraryFiles: FileMeta[] = [];
  @State private libraryLoading: boolean = false;
  @State private libraryError: string = '';
  @State private showPreview: boolean = false;
  @State private previewRef: MindBoardFileRef = { fileId: '', name: '', mime: '', size: 0 };
  @State private previewText: string = '';
  @State private previewLoading: boolean = false;
  @State private previewError: string = '';
  @State private previewLocalPath: string = '';
  @State private showPackOverlay: boolean = false;
  @State private packBusy: boolean = false;
  @State private packStatus: string = '';
  @State private packScopeEdges: number = 0;
  @State private packScopeFiles: number = 0;
  @State private packScopeFileRefs: MindBoardFileRef[] = [];
  @State private packInitialTitle: string = '思维画板分享';
  @State private showLinkEditor: boolean = false;
  @State private showMapEditor: boolean = false;
  @State private showContactPicker: boolean = false;
  @State private showContextMenu: boolean = false;
  @State private contextMenuKind: string = 'canvas'; // 'node' | 'edge' | 'canvas'
  @State private contextMenuX: number = 24;
  @State private contextMenuY: number = 24;
  @State private contextMenuTargetId: string = '';

  // 非响应式画布与撤销栈（避免 60fps 交互触发组件重渲染）
  private nodes: MindBoardNode[] = [];
  private edges: MindBoardEdge[] = [];
  private viewport: MindBoardViewport = defaultBoardViewport();
  private undoStack: MindBoardDocument[] = [];
  private redoStack: MindBoardDocument[] = [];
  private lastCanvasJson: string = '';
  private loadedSessionKey: string = '__uninit__';
  private editingTargetId: string = '';
  private previewSourceNodeId: string = '';
  private packUseSelection: boolean = true;
  private contextMenuWX: number = 0;
  private contextMenuWY: number = 0;
  private insertAtWX: number = 0;
  private insertAtWY: number = 0;
  private hasInsertTarget: boolean = false;
  private imageThumbs: Map<string, BoardImageThumb> = new Map<string, BoardImageThumb>();
  private imageThumbLoading: Set<string> = new Set<string>();
  private drawTimerId: number = -1;
  private pendingBaseDraw: boolean = false;
  private settleTimerId: number = -1;

  private baseSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private baseCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.baseSettings);
  private liveSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private liveCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.liveSettings);
  private miniSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private miniCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.miniSettings);
  private baseReady: boolean = false;
  private liveReady: boolean = false;
  private miniReady: boolean = false;
  private canvasW: number = 0;
  private canvasH: number = 0;

  // 手势状态
  private dragKind: string = 'none'; // 'none' | 'pan' | 'dragNodes' | 'resizeNode' | 'connect' | 'marquee'
  private dragStartSX: number = 0;
  private dragStartSY: number = 0;
  private dragMoved: boolean = false;
  private panOriginTx: number = 0;
  private panOriginTy: number = 0;
  private dragNodeOrigins: DragNodeOrigin[] = [];
  private dragUndoSnapshot: MindBoardDocument | null = null;
  private resizeOriginW: number = 0;
  private resizeOriginH: number = 0;
  private resizeTargetId: string = '';
  private connectFromId: string = '';
  private connectHoverId: string = '';
  private pointerWX: number = 0;
  private pointerWY: number = 0;
  private marqueeStartWX: number = 0;
  private marqueeStartWY: number = 0;
  private pinchActive: boolean = false;
  private pinchStartDist: number = 0;
  private pinchStartVp: MindBoardViewport = defaultBoardViewport();
  private axisPinchActive: boolean = false;
  private axisPinchStartVp: MindBoardViewport = defaultBoardViewport();
  private imageThumbQueue: MindBoardFileRef[] = [];
  private imageThumbInFlight: number = 0;
  private lastTapAt: number = 0;
  private lastTapTarget: string = '';
  private lastTapX: number = 0;
  private lastTapY: number = 0;
  private toastTimerId: number = -1;

  aboutToAppear(): void {
    this.loadFromSession(this.sessionKey, this.initialCanvasJson);
  }

  aboutToDisappear(): void {
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
      this.toastTimerId = -1;
    }
    if (this.drawTimerId >= 0) {
      clearTimeout(this.drawTimerId);
      this.drawTimerId = -1;
    }
    if (this.settleTimerId >= 0) {
      clearTimeout(this.settleTimerId);
      this.settleTimerId = -1;
    }
    this.imageThumbQueue = [];
  }

  private getHostCtx(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (_e) {
      return undefined;
    }
  }

  private onSessionKeyChange(): void {
    if (this.sessionKey !== this.loadedSessionKey) {
      this.loadFromSession(this.sessionKey, this.initialCanvasJson);
    }
  }

  private onThemeChange(): void {
    this.redrawAll();
  }

  private isDarkSurface(): boolean {
    return ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark);
  }

  private loadFromSession(key: string, json: string): void {
    this.loadedSessionKey = key;
    this.lastCanvasJson = json;
    const doc: MindBoardDocument = extractBoardFromCanvasJson(json);
    this.nodes = doc.nodes;
    this.edges = doc.edges;
    this.viewport = doc.viewport;
    this.undoStack = [];
    this.redoStack = [];
    this.selectedIds = [];
    this.selectedEdgeId = '';
    this.confirmClear = false;
    this.showContextMenu = false;
    this.syncUiMeta();
    this.ensureBoardImageThumbs();
    if (this.nodes.length > 0 && this.canvasW > 0 && this.canvasH > 0
      && Math.abs(this.viewport.tx) < 0.5 && Math.abs(this.viewport.ty) < 0.5) {
      this.viewport = computeFitViewport(this.nodes, this.canvasW, this.canvasH, 52);
      this.zoomPct = Math.round(this.viewport.scale * 100);
    }
    this.redrawAll();
  }

  private showToast(msg: string): void {
    this.statusToast = msg;
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
    }
    this.toastTimerId = setTimeout(() => {
      this.statusToast = '';
      this.toastTimerId = -1;
    }, 1800);
  }

  private snapshot(): MindBoardDocument {
    return cloneBoardDocument({
      nodes: this.nodes,
      edges: this.edges,
      viewport: this.viewport
    });
  }

  private pushUndo(snap: MindBoardDocument): void {
    this.undoStack.push(snap);
    if (this.undoStack.length > MAX_UNDO_DEPTH) {
      this.undoStack.shift();
    }
    this.redoStack = [];
  }

  private commitChange(): void {
    const nextJson: string = embedBoardInCanvasJson(this.lastCanvasJson, this.nodes, this.edges, this.viewport);
    if (utf8ByteLength(nextJson) > BOARD_MAX_CANVAS_BYTES) {
      this.showToast('画板数据已接近 480KB 上限，请精简后保存');
      return;
    }
    this.lastCanvasJson = nextJson;
    this.onCanvasJsonChange(nextJson);
    this.syncUiMeta();
    this.redrawAll();
  }

  private syncUiMeta(): void {
    this.nodeCount = this.nodes.length;
    this.edgeCount = this.edges.length;
    this.zoomPct = Math.round(this.viewport.scale * 100);
    this.canUndo = this.undoStack.length > 0;
    this.canRedo = this.redoStack.length > 0;
    if (this.selectedIds.length === 1) {
      const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
      if (n !== null) {
        this.selectedNodeKind = normalizeBoardNodeKind(n.kind);
        this.selectedNodeColor = n.color !== undefined ? n.color : '';
        this.hasExcerptSource = n.excerpt !== undefined && n.excerpt.sourceFileId !== '';
      } else {
        this.selectedIds = [];
      }
    } else {
      this.hasExcerptSource = false;
    }
    if (this.selectedEdgeId !== '') {
      let foundEdge: MindBoardEdge | null = null;
      for (const e of this.edges) {
        if (e.id === this.selectedEdgeId) {
          foundEdge = e;
          break;
        }
      }
      if (foundEdge !== null) {
        this.selectedEdgeStyle = normalizeBoardEdgeStyle(foundEdge.style);
        this.selectedEdgeColor = foundEdge.color !== undefined ? foundEdge.color : '';
      } else {
        this.selectedEdgeId = '';
      }
    }
  }

  private redrawAll(fastMode: boolean = false): void {
    this.redrawBase(fastMode);
    this.redrawLive();
    if (!fastMode) {
      this.redrawMini();
    }
  }

  private scheduleInteractiveDraw(): void {
    this.pendingBaseDraw = true;
    if (this.drawTimerId >= 0) {
      return;
    }
    this.drawTimerId = setTimeout(() => {
      this.drawTimerId = -1;
      if (this.pendingBaseDraw) {
        this.pendingBaseDraw = false;
        this.redrawBase(true);
      }
    }, 16);
  }

  private scheduleViewSettle(): void {
    if (this.settleTimerId >= 0) {
      clearTimeout(this.settleTimerId);
    }
    this.settleTimerId = setTimeout(() => {
      this.settleTimerId = -1;
      this.zoomPct = Math.round(this.viewport.scale * 100);
      this.redrawBase(false);
      this.redrawMini();
    }, 120);
  }

  private redrawBase(fastMode: boolean = false): void {
    if (!this.baseReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.baseCtx;
    const dark: boolean = this.isDarkSurface();
    const accent: string = ThemeStore.accent(this.themeId);
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    drawBoardDotGrid(ctx, this.canvasW, this.canvasH, this.viewport, dark);

    // 视口裁剪（Frustum Culling）：屏幕外节点与连线完全跳过绘制，显著提升多图画板帧率
    const invScale: number = 1.0 / Math.max(0.1, this.viewport.scale);
    const padW: number = 56 * invScale;
    const viewMinX: number = -this.viewport.tx * invScale - padW;
    const viewMinY: number = -this.viewport.ty * invScale - padW;
    const viewMaxX: number = (this.canvasW - this.viewport.tx) * invScale + padW;
    const viewMaxY: number = (this.canvasH - this.viewport.ty) * invScale + padW;
    const nodeMap: Map<string, MindBoardNode> = new Map<string, MindBoardNode>();
    for (const n of this.nodes) {
      nodeMap.set(n.id, n);
    }

    ctx.save();
    ctx.translate(this.viewport.tx, this.viewport.ty);
    ctx.scale(this.viewport.scale, this.viewport.scale);
    for (const e of this.edges) {
      const fn: MindBoardNode | undefined = nodeMap.get(e.from);
      const tn: MindBoardNode | undefined = nodeMap.get(e.to);
      if (fn !== undefined && tn !== undefined) {
        const eminX: number = Math.min(fn.x, tn.x);
        const eminY: number = Math.min(fn.y, tn.y);
        const emaxX: number = Math.max(fn.x + fn.w, tn.x + tn.w);
        const emaxY: number = Math.max(fn.y + fn.h, tn.y + tn.h);
        if (emaxX < viewMinX || eminX > viewMaxX || emaxY < viewMinY || eminY > viewMaxY) {
          continue;
        }
      }
      drawBoardEdge(ctx, e, this.nodes, e.id === this.selectedEdgeId, accent, dark);
    }
    const singleSel: boolean = this.selectedIds.length === 1;
    for (const n of this.nodes) {
      if (n.x + n.w < viewMinX || n.x > viewMaxX || n.y + n.h < viewMinY || n.y > viewMaxY) {
        continue;
      }
      const sel: boolean = this.selectedIds.indexOf(n.id) >= 0;
      const hi: boolean = this.dragKind === 'connect' && this.connectHoverId === n.id;
      drawBoardNode(ctx, n, sel, sel && singleSel, hi, accent, dark, this.toolMode === 'select', this.imageThumbs, fastMode);
    }
    ctx.restore();
  }

  private redrawLive(): void {
    if (!this.liveReady || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.liveCtx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    const accent: string = ThemeStore.accent(this.themeId);

    ctx.save();
    ctx.translate(this.viewport.tx, this.viewport.ty);
    ctx.scale(this.viewport.scale, this.viewport.scale);

    if (this.dragKind === 'connect' && this.connectFromId !== '') {
      const fromNode: MindBoardNode | null = findBoardNodeById(this.nodes, this.connectFromId);
      if (fromNode !== null) {
        const fakeTarget: MindBoardNode = {
          id: '__tmp__',
          text: '',
          x: this.pointerWX - 2,
          y: this.pointerWY - 2,
          w: 4,
          h: 4
        };
        const g: EdgeCurveGeometry = computeEdgeGeometry(fromNode, fakeTarget);
        drawBoardEdgeCurve(ctx, g, BOARD_EDGE_STYLE_DASHED, accent, 2.2, true);
      }
    }

    if (this.dragKind === 'marquee') {
      const rx: number = Math.min(this.marqueeStartWX, this.pointerWX);
      const ry: number = Math.min(this.marqueeStartWY, this.pointerWY);
      const rw: number = Math.abs(this.pointerWX - this.marqueeStartWX);
      const rh: number = Math.abs(this.pointerWY - this.marqueeStartWY);
      ctx.fillStyle = this.isDarkSurface() ? 'rgba(52, 211, 153, 0.12)' : 'rgba(22, 163, 74, 0.10)';
      ctx.fillRect(rx, ry, rw, rh);
      ctx.strokeStyle = accent;
      ctx.lineWidth = 1.4 / Math.max(0.4, this.viewport.scale);
      ctx.setLineDash([6, 4]);
      ctx.strokeRect(rx, ry, rw, rh);
      ctx.setLineDash([]);
    }
    ctx.restore();
  }

  private redrawMini(): void {
    if (!this.miniReady || this.nodes.length === 0) {
      return;
    }
    drawBoardMiniMap(
      this.miniCtx,
      MINIMAP_W,
      MINIMAP_H,
      this.nodes,
      this.canvasW,
      this.canvasH,
      this.viewport,
      ThemeStore.accent(this.themeId),
      this.isDarkSurface()
    );
  }

  private hitNode(wx: number, wy: number): MindBoardNode | null {
    for (let i = this.nodes.length - 1; i >= 0; i--) {
      const n: MindBoardNode = this.nodes[i];
      if (wx >= n.x && wx <= n.x + n.w && wy >= n.y && wy <= n.y + n.h) {
        return n;
      }
    }
    return null;
  }

  private hitChildPort(wx: number, wy: number): MindBoardNode | null {
    if (this.selectedIds.length !== 1 || this.toolMode !== 'select') {
      return null;
    }
    const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
    if (n === null) {
      return null;
    }
    const px: number = n.x + n.w + PORT_BTN_RADIUS + 4;
    const py: number = n.y + n.h / 2;
    const dx: number = wx - px;
    const dy: number = wy - py;
    const hitR: number = PORT_BTN_RADIUS + 8 / Math.max(0.5, this.viewport.scale);
    return (dx * dx + dy * dy <= hitR * hitR) ? n : null;
  }

  private hitResizeHandle(wx: number, wy: number): MindBoardNode | null {
    if (this.selectedIds.length !== 1 || this.toolMode !== 'select') {
      return null;
    }
    const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
    if (n === null) {
      return null;
    }
    const nKind: string = normalizeBoardNodeKind(n.kind);
    const isImgNode: boolean = nKind === BOARD_NODE_KIND_FILE && n.fileRef !== undefined
      && isBoardImageName(n.fileRef.name, n.fileRef.mime);
    if (nKind === BOARD_NODE_KIND_FILE && !isImgNode) {
      return null;
    }
    const hs: number = RESIZE_HANDLE_SIZE / Math.max(0.5, this.viewport.scale);
    if (wx >= n.x + n.w - hs && wx <= n.x + n.w + 8 && wy >= n.y + n.h - hs && wy <= n.y + n.h + 8) {
      return n;
    }
    return null;
  }

  private viewCenterWorld(): BoardPoint {
    const cx: number = this.canvasW > 0 ? (this.canvasW / 2) : 260;
    const cy: number = this.canvasH > 0 ? (this.canvasH / 2) : 200;
    return screenToWorld(cx, cy, this.viewport);
  }

  private handleAddNodeAt(wx: number, wy: number, openEdit: boolean): void {
    if (this.nodes.length >= BOARD_MAX_NODES) {
      this.showToast('已达到节点数量上限');
      return;
    }
    this.pushUndo(this.snapshot());
    const n: MindBoardNode = newBoardNode(
      '',
      snapBoardCoord(wx - BOARD_DEFAULT_NODE_W / 2, this.snapGrid),
      snapBoardCoord(wy - BOARD_DEFAULT_NODE_H / 2, this.snapGrid)
    );
    this.nodes.push(n);
    this.selectedIds = [n.id];
    this.selectedEdgeId = '';
    this.commitChange();
    if (openEdit) {
      this.openNodeEditor(n);
    }
  }

  private handleAddChildNode(parentId: string, openEdit: boolean = false): void {
    if (this.nodes.length >= BOARD_MAX_NODES) {
      this.showToast('已达到节点数量上限');
      return;
    }
    const parent: MindBoardNode | null = findBoardNodeById(this.nodes, parentId);
    if (parent === null) {
      return;
    }
    this.pushUndo(this.snapshot());
    const pos: BoardPoint = createChildNodePlacement(parent, this.nodes, this.edges);
    const child: MindBoardNode = newBoardNode(
      '',
      snapBoardCoord(pos.x, this.snapGrid),
      snapBoardCoord(pos.y, this.snapGrid)
    );
    this.nodes.push(child);
    this.edges.push(newBoardEdge(parent.id, child.id));
    this.selectedIds = [child.id];
    this.selectedEdgeId = '';
    this.commitChange();
    if (openEdit) {
      this.openNodeEditor(child);
    }
  }

  private ensureBoardImageThumbs(): void {
    const ctx: common.Context | undefined = this.getHostCtx();
    if (ctx === undefined) {
      return;
    }
    for (const n of this.nodes) {
      if (n.fileRef === undefined || !isBoardImageName(n.fileRef.name, n.fileRef.mime)) {
        continue;
      }
      const fid: string = n.fileRef.fileId;
      if (fid === '' || this.imageThumbs.has(fid) || this.imageThumbLoading.has(fid)) {
        continue;
      }
      this.imageThumbLoading.add(fid);
      this.imageThumbQueue.push(n.fileRef);
    }
    this.pumpThumbQueue();
  }

  // 限制并发解码缩略图（最多 2 张），避免打开多图画板时解码风暴卡死主线程
  private pumpThumbQueue(): void {
    const ctx: common.Context | undefined = this.getHostCtx();
    if (ctx === undefined) {
      return;
    }
    while (this.imageThumbInFlight < 2 && this.imageThumbQueue.length > 0) {
      const ref: MindBoardFileRef | undefined = this.imageThumbQueue.shift();
      if (ref === undefined) {
        break;
      }
      const fid: string = ref.fileId;
      this.imageThumbInFlight += 1;
      NoteBoardFileService.downloadAndCacheFile(ctx, ref)
        .then(async (localPath: string) => {
          const thumb: BoardImageThumb | null = await NoteBoardFileService.loadImageThumb(localPath, 320, 220);
          if (thumb !== null) {
            this.imageThumbs.set(fid, thumb);
            this.scheduleInteractiveDraw();
            this.scheduleViewSettle();
          }
        })
        .catch(() => {
          // ignore thumb failure
        })
        .finally(() => {
          this.imageThumbLoading.delete(fid);
          this.imageThumbInFlight = Math.max(0, this.imageThumbInFlight - 1);
          this.pumpThumbQueue();
        });
    }
  }

  private consumeInsertPoint(fallbackW: number, fallbackH: number): BoardPoint {
    if (this.hasInsertTarget) {
      this.hasInsertTarget = false;
      return {
        x: snapBoardCoord(this.insertAtWX - fallbackW / 2, this.snapGrid),
        y: snapBoardCoord(this.insertAtWY - fallbackH / 2, this.snapGrid)
      };
    }
    const c: BoardPoint = this.viewCenterWorld();
    return {
      x: snapBoardCoord(c.x - fallbackW / 2, this.snapGrid),
      y: snapBoardCoord(c.y - fallbackH / 2, this.snapGrid)
    };
  }

  private handleAddLinkNode(url: string, title: string): void {
    this.showLinkEditor = false;
    const pos: BoardPoint = this.consumeInsertPoint(212, 68);
    this.pushUndo(this.snapshot());
    const n: MindBoardNode = newLinkBoardNode({ url: url, title: title }, pos.x, pos.y);
    this.nodes.push(n);
    this.selectedIds = [n.id];
    this.selectedEdgeId = '';
    this.commitChange();
    this.showToast('已添加网页超链接');
  }

  private handleAddMapNode(label: string, address: string): void {
    this.showMapEditor = false;
    const pos: BoardPoint = this.consumeInsertPoint(204, 68);
    this.pushUndo(this.snapshot());
    const n: MindBoardNode = newMapBoardNode({ label: label, address: address }, pos.x, pos.y);
    this.nodes.push(n);
    this.selectedIds = [n.id];
    this.selectedEdgeId = '';
    this.commitChange();
    this.showToast('已添加地图导航标');
  }

  private handleAddContactNode(contactId: string, name: string, title: string): void {
    this.showContactPicker = false;
    const pos: BoardPoint = this.consumeInsertPoint(196, 66);
    this.pushUndo(this.snapshot());
    const n: MindBoardNode = newContactBoardNode({ contactId: contactId, name: name, title: title }, pos.x, pos.y);
    this.nodes.push(n);
    this.selectedIds = [n.id];
    this.selectedEdgeId = '';
    this.commitChange();
    this.showToast('已关联联系人');
  }

  private openContextMenuAt(sx: number, sy: number): void {
    const wp: BoardPoint = screenToWorld(sx, sy, this.viewport);
    this.contextMenuWX = wp.x;
    this.contextMenuWY = wp.y;
    const menuW: number = 196;
    const menuH: number = 276;
    const maxX: number = this.canvasW > menuW + 12 ? (this.canvasW - menuW - 8) : 8;
    const maxY: number = this.canvasH > menuH + 12 ? (this.canvasH - menuH - 8) : 8;
    this.contextMenuX = Math.max(8, Math.min(maxX, sx));
    this.contextMenuY = Math.max(8, Math.min(maxY, sy));

    const hit: MindBoardNode | null = this.hitNode(wp.x, wp.y);
    if (hit !== null) {
      if (this.selectedIds.indexOf(hit.id) < 0) {
        this.selectedIds = [hit.id];
      }
      this.selectedEdgeId = '';
      this.contextMenuKind = 'node';
      this.contextMenuTargetId = hit.id;
      this.syncUiMeta();
      this.redrawAll();
      this.showContextMenu = true;
      return;
    }
    const edgeHit: string = hitTestBoardEdge(wp.x, wp.y, this.nodes, this.edges, 12 / Math.max(0.5, this.viewport.scale));
    if (edgeHit !== '') {
      this.selectedEdgeId = edgeHit;
      this.selectedIds = [];
      this.contextMenuKind = 'edge';
      this.contextMenuTargetId = edgeHit;
      this.syncUiMeta();
      this.redrawAll();
      this.showContextMenu = true;
      return;
    }
    this.contextMenuKind = 'canvas';
    this.contextMenuTargetId = '';
    this.showContextMenu = true;
  }

  private openNodeEditor(node: MindBoardNode): void {
    this.editingTargetId = node.id;
    this.textEditorMode = 'node';
    this.textEditorInit = node.text;
    this.textEditorShape = normalizeBoardShape(node.shape);
    this.textEditorSession += 1;
    this.showTextEditor = true;
  }

  private openEdgeEditor(edgeId: string): void {
    let found: MindBoardEdge | null = null;
    for (const e of this.edges) {
      if (e.id === edgeId) {
        found = e;
        break;
      }
    }
    if (found === null) {
      return;
    }
    this.editingTargetId = found.id;
    this.textEditorMode = 'edge';
    this.textEditorInit = found.label !== undefined ? found.label : '';
    this.textEditorSession += 1;
    this.showTextEditor = true;
  }

  private applyTextEditorConfirm(text: string, shape: string): void {
    this.showTextEditor = false;
    if (this.textEditorMode === 'edge') {
      for (const e of this.edges) {
        if (e.id === this.editingTargetId) {
          this.pushUndo(this.snapshot());
          const trimmed: string = text.trim();
          if (trimmed === '') {
            e.label = undefined;
          } else {
            e.label = trimmed;
          }
          this.commitChange();
          return;
        }
      }
      return;
    }
    const target: MindBoardNode | null = findBoardNodeById(this.nodes, this.editingTargetId);
    if (target === null) {
      return;
    }
    this.pushUndo(this.snapshot());
    target.text = text;
    if (normalizeBoardNodeKind(target.kind) === BOARD_NODE_KIND_TEXT) {
      target.shape = shape === BOARD_NODE_SHAPE_CARD ? undefined : shape;
    }
    const estH: number = autoEstimateNodeHeight(text, target.w, normalizeBoardNodeKind(target.kind), shape);
    target.h = Math.max(BOARD_MIN_NODE_H, Math.min(BOARD_MAX_NODE_H, estH));
    this.commitChange();
  }

  private handleDeleteSelection(): void {
    if (this.selectedEdgeId !== '') {
      this.pushUndo(this.snapshot());
      this.edges = this.edges.filter((e: MindBoardEdge) => e.id !== this.selectedEdgeId);
      this.selectedEdgeId = '';
      this.commitChange();
      return;
    }
    if (this.selectedIds.length === 0) {
      return;
    }
    this.pushUndo(this.snapshot());
    const delIds: string[] = this.selectedIds.slice();
    this.nodes = this.nodes.filter((n: MindBoardNode) => delIds.indexOf(n.id) < 0);
    this.edges = this.edges.filter((e: MindBoardEdge) => delIds.indexOf(e.from) < 0 && delIds.indexOf(e.to) < 0);
    this.selectedIds = [];
    this.commitChange();
  }

  private handleDuplicateSelection(): void {
    if (this.selectedIds.length === 0) {
      return;
    }
    this.pushUndo(this.snapshot());
    const merged: MergedSubgraphResult = cloneSelectedSubgraph(this.nodes, this.edges, this.selectedIds, 40, 40);
    this.nodes = merged.nodes;
    this.edges = merged.edges;
    this.selectedIds = merged.addedNodeIds;
    this.commitChange();
    this.showToast('已复制 ' + String(merged.addedNodeIds.length) + ' 个节点');
  }

  private handleAutoLayout(): void {
    if (this.nodes.length === 0) {
      return;
    }
    this.pushUndo(this.snapshot());
    this.nodes = autoLayoutMindTree(this.nodes, this.edges);
    this.viewport = computeFitViewport(this.nodes, this.canvasW, this.canvasH, 52);
    this.commitChange();
    this.showToast('已自动树形整理');
  }

  private handleFitView(): void {
    this.viewport = computeFitViewport(this.nodes, this.canvasW, this.canvasH, 52);
    this.commitChange();
  }

  private handleZoomBy(factor: number): void {
    const cx: number = this.canvasW > 0 ? this.canvasW / 2 : 200;
    const cy: number = this.canvasH > 0 ? this.canvasH / 2 : 180;
    this.viewport = zoomViewportAroundPoint(this.viewport, this.viewport.scale * factor, cx, cy);
    this.zoomPct = Math.round(this.viewport.scale * 100);
    this.redrawAll();
  }

  private handleUndo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    this.redoStack.push(this.snapshot());
    const prev: MindBoardDocument = this.undoStack.pop() as MindBoardDocument;
    this.nodes = prev.nodes;
    this.edges = prev.edges;
    this.viewport = prev.viewport;
    this.selectedIds = [];
    this.selectedEdgeId = '';
    this.commitChange();
  }

  private handleRedo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    this.undoStack.push(this.snapshot());
    const next: MindBoardDocument = this.redoStack.pop() as MindBoardDocument;
    this.nodes = next.nodes;
    this.edges = next.edges;
    this.viewport = next.viewport;
    this.selectedIds = [];
    this.selectedEdgeId = '';
    this.commitChange();
  }

  private handleClear(): void {
    if (!this.confirmClear) {
      this.confirmClear = true;
      return;
    }
    this.confirmClear = false;
    if (this.nodes.length === 0) {
      return;
    }
    this.pushUndo(this.snapshot());
    this.nodes = [];
    this.edges = [];
    this.selectedIds = [];
    this.selectedEdgeId = '';
    this.viewport = defaultBoardViewport();
    this.commitChange();
  }

  private applyNodeColor(colorHex: string): void {
    if (this.selectedIds.length === 0) {
      return;
    }
    this.pushUndo(this.snapshot());
    for (const id of this.selectedIds) {
      const n: MindBoardNode | null = findBoardNodeById(this.nodes, id);
      if (n !== null) {
        n.color = colorHex === '' ? undefined : colorHex;
      }
    }
    this.commitChange();
  }

  private applyEdgeColor(colorHex: string): void {
    if (this.selectedEdgeId === '') {
      return;
    }
    for (const e of this.edges) {
      if (e.id === this.selectedEdgeId) {
        this.pushUndo(this.snapshot());
        e.color = colorHex === '' ? undefined : colorHex;
        this.commitChange();
        return;
      }
    }
  }

  private applyEdgeStyle(style: string): void {
    if (this.selectedEdgeId === '') {
      return;
    }
    for (const e of this.edges) {
      if (e.id === this.selectedEdgeId) {
        this.pushUndo(this.snapshot());
        e.style = style === BOARD_EDGE_STYLE_CURVE ? undefined : style;
        this.commitChange();
        return;
      }
    }
  }

  // 文件库贴入 & 预览节选
  private openFilePicker(): void {
    this.showFilePicker = true;
    this.refreshFileLibrary();
  }

  private refreshFileLibrary(): void {
    this.libraryLoading = true;
    this.libraryError = '';
    NoteBoardFileService.listLibraryFiles()
      .then((list: FileMeta[]) => {
        this.libraryFiles = list;
      })
      .catch((_e: Error) => {
        this.libraryError = '读取文件库失败，请确认已连接 sync 服务器';
      })
      .finally(() => {
        this.libraryLoading = false;
      });
  }

  private attachFileNode(meta: FileMeta): void {
    this.showFilePicker = false;
    const isImg: boolean = isBoardImageName(meta.name, meta.mimeType);
    const pos: BoardPoint = this.consumeInsertPoint(isImg ? 208 : 212, isImg ? 148 : 68);
    const ref: MindBoardFileRef = {
      fileId: meta.id,
      name: meta.name,
      mime: meta.mimeType,
      size: meta.size,
      sha256: meta.sha256
    };
    this.pushUndo(this.snapshot());
    const n: MindBoardNode = newFileBoardNode(ref, pos.x, pos.y);
    this.nodes.push(n);
    this.selectedIds = [n.id];
    this.selectedEdgeId = '';
    this.commitChange();
    if (isImg) {
      this.ensureBoardImageThumbs();
    }
    this.showToast('已贴入文件引用');
  }

  private openFileRefPreview(ref: MindBoardFileRef, sourceNodeId: string): void {
    this.previewRef = ref;
    this.previewSourceNodeId = sourceNodeId;
    this.previewText = '';
    this.previewError = '';
    this.previewLocalPath = '';
    this.previewLoading = true;
    this.showPreview = true;
    const ctx: common.Context | undefined = this.getHostCtx();
    NoteBoardFileService.downloadAndCacheFile(ctx, ref)
      .then((localPath: string) => {
        this.previewLocalPath = localPath;
        if (NoteBoardFileService.isTextPreviewable(ref.name, ref.mime)) {
          this.previewText = NoteBoardFileService.readTextPreview(localPath);
        } else {
          this.previewText = '该文件类型暂不支持文本预览，可点击右上角「系统打开」直接查看。';
        }
      })
      .catch((err: Error) => {
        this.previewError = err.message !== '' ? err.message : '下载校验失败';
      })
      .finally(() => {
        this.previewLoading = false;
      });
  }

  private openNodeAction(n: MindBoardNode): void {
    if (n.fileRef !== undefined) {
      this.openFileRefPreview(n.fileRef, n.id);
      return;
    }
    if (n.excerpt !== undefined && n.excerpt.sourceFileId !== '') {
      this.openFileRefPreview({
        fileId: n.excerpt.sourceFileId,
        name: n.excerpt.sourceName,
        mime: n.excerpt.sourceMime !== undefined ? n.excerpt.sourceMime : '',
        size: 0
      }, n.id);
      return;
    }
    if (n.linkRef !== undefined && n.linkRef.url !== '') {
      const ctx: common.UIAbilityContext | undefined = this.getHostCtx() as common.UIAbilityContext | undefined;
      NoteBoardFileService.openWebUrl(ctx, n.linkRef.url).then((ok: boolean) => {
        this.showToast(ok ? '已打开网页链接' : '无法打开该链接');
      });
      return;
    }
    if (n.mapRef !== undefined) {
      const query: string = (n.mapRef.address !== undefined && n.mapRef.address !== '')
        ? n.mapRef.address
        : n.mapRef.label;
      const ctx: common.UIAbilityContext | undefined = this.getHostCtx() as common.UIAbilityContext | undefined;
      MapLauncher.open(query, ctx).then((res: MapLaunchResult) => {
        this.showToast(MapLauncher.messageOf(res));
      });
      return;
    }
    this.openNodeEditor(n);
  }

  private openSelectedNodeSource(): void {
    if (this.selectedIds.length !== 1) {
      return;
    }
    const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
    if (n !== null) {
      this.openNodeAction(n);
    }
  }

  private createExcerptFromPreview(excerptText: string): void {
    const srcNode: MindBoardNode | null = findBoardNodeById(this.nodes, this.previewSourceNodeId);
    const center: BoardPoint = this.viewCenterWorld();
    const pos: BoardPoint = srcNode !== null
      ? createChildNodePlacement(srcNode, this.nodes, this.edges)
      : { x: center.x - 118, y: center.y - 40 };
    this.pushUndo(this.snapshot());
    const card: MindBoardNode = newExcerptBoardNode({
      sourceFileId: this.previewRef.fileId,
      sourceName: this.previewRef.name,
      sourceMime: this.previewRef.mime,
      text: excerptText
    }, snapBoardCoord(pos.x, this.snapGrid), snapBoardCoord(pos.y, this.snapGrid));
    this.nodes.push(card);
    if (srcNode !== null) {
      this.edges.push(newBoardEdge(srcNode.id, card.id, '节选'));
    }
    this.selectedIds = [card.id];
    this.selectedEdgeId = '';
    this.showPreview = false;
    this.commitChange();
    this.showToast('已生成节选卡片');
  }

  // 打包发送给联系人 / 备份导入还原
  private refreshPackMeta(useSel: boolean): void {
    this.packUseSelection = useSel;
    const pack: MindBoardPack = buildBoardPack(
      this.noteTitle,
      this.nodes,
      this.edges,
      useSel ? this.selectedIds : []
    );
    this.packScopeEdges = pack.edges.length;
    this.packScopeFiles = pack.fileRefs.length;
    this.packScopeFileRefs = pack.fileRefs;
  }

  private openPackOverlay(): void {
    this.packStatus = '';
    this.packBusy = false;
    let suggested: string = this.noteTitle.trim();
    if (this.selectedIds.length === 1) {
      const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
      if (n !== null && n.text.trim() !== '') {
        const firstLine: string = n.text.trim().split('\n')[0];
        if (firstLine.trim() !== '') {
          suggested = firstLine.trim().slice(0, 32);
        }
      }
    }
    this.packInitialTitle = suggested !== '' ? suggested : '思维画板分享';
    this.refreshPackMeta(this.selectedIds.length > 0);
    this.showPackOverlay = true;
  }

  private handleSendShareToContacts(
    title: string,
    useSel: boolean,
    contactIds: string[],
    password: string,
    ttlHours: number
  ): void {
    if (contactIds.length === 0) {
      this.packStatus = '请先选择至少一位联系人';
      return;
    }
    const cleanTitle: string = title.trim() !== '' ? title.trim() : this.packInitialTitle;
    const pack: MindBoardPack = buildBoardPack(
      cleanTitle,
      this.nodes,
      this.edges,
      useSel ? this.selectedIds : []
    );
    if (pack.nodes.length === 0) {
      this.packStatus = '当前没有可打包的节点';
      return;
    }
    this.packBusy = true;
    this.packStatus = '';
    BoardShareClient.create(cleanTitle, pack, password, ttlHours, contactIds)
      .then((meta: BoardShareMeta) => {
        for (const cid of contactIds) {
          const msg: ChatMsg = ChatMsg.boardShare(
            true,
            meta.id,
            meta.title,
            meta.hasPassword,
            meta.expiresAt,
            meta.ttlHours,
            meta.nodeCount,
            meta.fileCount
          );
          ChatStore.appendToContact(cid, msg);
        }
        this.showPackOverlay = false;
        const missingNote: string = meta.missingFileIds.length > 0
          ? ('（' + String(meta.missingFileIds.length) + ' 个离线引用未找到）')
          : '';
        this.showToast('已发送给 ' + String(contactIds.length) + ' 位联系人' + missingNote);
      })
      .catch((err: Error) => {
        this.packStatus = '发送失败：' + err.message;
      })
      .finally(() => {
        this.packBusy = false;
      });
  }

  private handleUploadPack(title: string, useSel: boolean): void {
    const pack: MindBoardPack = buildBoardPack(
      title.trim() !== '' ? title : this.noteTitle,
      this.nodes,
      this.edges,
      useSel ? this.selectedIds : []
    );
    if (pack.nodes.length === 0) {
      this.packStatus = '当前没有可打包的节点';
      return;
    }
    this.packBusy = true;
    this.packStatus = '';
    NoteBoardFileService.uploadBoardPackToLibrary(pack.title, serializeBoardPack(pack))
      .then((meta: FileMeta) => {
        this.packStatus = '已存入文件库：' + meta.name;
      })
      .catch(() => {
        this.packStatus = '上传失败，请检查同步服务连接';
      })
      .finally(() => {
        this.packBusy = false;
      });
  }

  private mergeImportedPack(pack: MindBoardPack): void {
    const bounds: BoardBounds | null = computeBoardBounds(pack.nodes);
    const center: BoardPoint = this.viewCenterWorld();
    const ox: number = bounds !== null ? (center.x - (bounds.minX + bounds.width / 2)) : 0;
    const oy: number = bounds !== null ? (center.y - (bounds.minY + bounds.height / 2)) : 0;
    this.pushUndo(this.snapshot());
    const merged: MergedSubgraphResult = mergeSubgraphIntoDocument(
      this.nodes,
      this.edges,
      pack.nodes,
      pack.edges,
      roundBoardNum(ox),
      roundBoardNum(oy)
    );
    this.nodes = merged.nodes;
    this.edges = merged.edges;
    this.selectedIds = merged.addedNodeIds;
    this.selectedEdgeId = '';
    this.showPackOverlay = false;
    this.showFilePicker = false;
    this.commitChange();
    this.ensureBoardImageThumbs();
    this.showToast('已导入 ' + String(merged.addedNodeIds.length) + ' 个节点');
  }

  private handleImportPackJson(rawJson: string): void {
    const pack: MindBoardPack | null = parseBoardPack(rawJson);
    if (pack === null) {
      this.packStatus = '格式无效，请粘贴正确的 .gnxboard.json 内容';
      return;
    }
    this.mergeImportedPack(pack);
  }

  private handleImportPackFromLibrary(meta: FileMeta): void {
    this.libraryLoading = true;
    NoteBoardFileService.downloadBoardPackFromLibrary(meta.id)
      .then((pack: MindBoardPack | null) => {
        if (pack === null) {
          this.libraryError = '该画板包格式无效或已损坏';
          return;
        }
        this.mergeImportedPack(pack);
      })
      .catch(() => {
        this.libraryError = '下载画板包失败';
      })
      .finally(() => {
        this.libraryLoading = false;
      });
  }

  private handleCanvasTouch(ev: TouchEvent): void {
    ev.stopPropagation();
    if (this.confirmClear) {
      this.confirmClear = false;
    }
    // 双指捏合缩放
    if (ev.touches.length >= 2) {
      const t0: TouchObject = ev.touches[0];
      const t1: TouchObject = ev.touches[1];
      const dx: number = t1.x - t0.x;
      const dy: number = t1.y - t0.y;
      const dist: number = Math.sqrt(dx * dx + dy * dy);
      const midX: number = (t0.x + t1.x) / 2;
      const midY: number = (t0.y + t1.y) / 2;
      if (!this.pinchActive) {
        this.pinchActive = true;
        this.dragKind = 'none';
        this.pinchStartDist = Math.max(10, dist);
        this.pinchStartVp = {
          tx: this.viewport.tx,
          ty: this.viewport.ty,
          scale: this.viewport.scale
        };
      } else if (dist > 10) {
        const nextScale: number = this.pinchStartVp.scale * (dist / this.pinchStartDist);
        this.viewport = zoomViewportAroundPoint(this.pinchStartVp, nextScale, midX, midY);
        this.scheduleInteractiveDraw();
        this.scheduleViewSettle();
      }
      return;
    }
    if (this.pinchActive) {
      if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pinchActive = false;
        this.zoomPct = Math.round(this.viewport.scale * 100);
        this.redrawAll(false);
      }
      return;
    }

    const touch: TouchObject | undefined = ev.changedTouches.length > 0
      ? ev.changedTouches[0]
      : (ev.touches.length > 0 ? ev.touches[0] : undefined);
    if (touch === undefined) {
      return;
    }
    const sx: number = touch.x;
    const sy: number = touch.y;
    const wp: BoardPoint = screenToWorld(sx, sy, this.viewport);
    this.pointerWX = wp.x;
    this.pointerWY = wp.y;

    if (ev.type === TouchType.Down) {
      this.dragStartSX = sx;
      this.dragStartSY = sy;
      this.dragMoved = false;

      if (this.toolMode === 'box') {
        this.dragKind = 'marquee';
        this.marqueeStartWX = wp.x;
        this.marqueeStartWY = wp.y;
        this.selectedEdgeId = '';
        this.redrawLive();
        return;
      }

      if (this.toolMode === 'connect') {
        const fromNode: MindBoardNode | null = this.hitNode(wp.x, wp.y);
        if (fromNode !== null) {
          this.dragKind = 'connect';
          this.connectFromId = fromNode.id;
          this.connectHoverId = '';
          this.selectedIds = [fromNode.id];
          this.selectedEdgeId = '';
          this.redrawAll();
        } else {
          this.dragKind = 'pan';
          this.panOriginTx = this.viewport.tx;
          this.panOriginTy = this.viewport.ty;
        }
        return;
      }

      // 优先命中单选节点右侧「+」子节点端口
      const portNode: MindBoardNode | null = this.hitChildPort(wp.x, wp.y);
      if (portNode !== null) {
        this.handleAddChildNode(portNode.id, true);
        this.dragKind = 'none';
        return;
      }

      // 其次命中缩放角标
      const resizeNode: MindBoardNode | null = this.hitResizeHandle(wp.x, wp.y);
      if (resizeNode !== null) {
        this.dragKind = 'resizeNode';
        this.resizeTargetId = resizeNode.id;
        this.resizeOriginW = resizeNode.w;
        this.resizeOriginH = resizeNode.h;
        this.dragUndoSnapshot = this.snapshot();
        return;
      }

      const hit: MindBoardNode | null = this.hitNode(wp.x, wp.y);
      if (hit !== null) {
        if (this.selectedIds.indexOf(hit.id) < 0) {
          this.selectedIds = [hit.id];
        }
        this.selectedEdgeId = '';
        this.dragKind = 'dragNodes';
        this.dragUndoSnapshot = this.snapshot();
        this.dragNodeOrigins = [];
        for (const id of this.selectedIds) {
          const item: MindBoardNode | null = findBoardNodeById(this.nodes, id);
          if (item !== null) {
            this.dragNodeOrigins.push({ id: item.id, x: item.x, y: item.y });
          }
        }
        this.syncUiMeta();
        this.redrawAll();
        return;
      }

      const edgeHit: string = hitTestBoardEdge(wp.x, wp.y, this.nodes, this.edges, 12 / Math.max(0.5, this.viewport.scale));
      if (edgeHit !== '') {
        this.selectedEdgeId = edgeHit;
        this.selectedIds = [];
        this.dragKind = 'none';
        this.syncUiMeta();
        this.redrawAll();
        return;
      }

      this.dragKind = 'pan';
      this.panOriginTx = this.viewport.tx;
      this.panOriginTy = this.viewport.ty;
      return;
    }

    if (ev.type === TouchType.Move) {
      const dxS: number = sx - this.dragStartSX;
      const dyS: number = sy - this.dragStartSY;
      if (Math.abs(dxS) > 3 || Math.abs(dyS) > 3) {
        this.dragMoved = true;
      }
      if (this.dragKind === 'pan') {
        this.viewport = {
          tx: roundBoardNum(this.panOriginTx + dxS),
          ty: roundBoardNum(this.panOriginTy + dyS),
          scale: this.viewport.scale
        };
        this.scheduleInteractiveDraw();
      } else if (this.dragKind === 'dragNodes') {
        const dxW: number = dxS / this.viewport.scale;
        const dyW: number = dyS / this.viewport.scale;
        for (const orig of this.dragNodeOrigins) {
          const target: MindBoardNode | null = findBoardNodeById(this.nodes, orig.id);
          if (target !== null) {
            target.x = snapBoardCoord(orig.x + dxW, this.snapGrid);
            target.y = snapBoardCoord(orig.y + dyW, this.snapGrid);
          }
        }
        this.scheduleInteractiveDraw();
      } else if (this.dragKind === 'resizeNode') {
        const target: MindBoardNode | null = findBoardNodeById(this.nodes, this.resizeTargetId);
        if (target !== null) {
          const isImgTarget: boolean = normalizeBoardNodeKind(target.kind) === BOARD_NODE_KIND_FILE
            && target.fileRef !== undefined && isBoardImageName(target.fileRef.name, target.fileRef.mime);
          const minW: number = isImgTarget ? BOARD_MIN_IMAGE_W : BOARD_MIN_NODE_W;
          const maxW: number = isImgTarget ? BOARD_MAX_IMAGE_W : BOARD_MAX_NODE_W;
          const minH: number = isImgTarget ? BOARD_MIN_IMAGE_H : BOARD_MIN_NODE_H;
          const maxH: number = isImgTarget ? BOARD_MAX_IMAGE_H : BOARD_MAX_NODE_H;
          const nextW: number = this.resizeOriginW + dxS / this.viewport.scale;
          const nextH: number = this.resizeOriginH + dyS / this.viewport.scale;
          target.w = Math.max(minW, Math.min(maxW, roundBoardNum(nextW)));
          target.h = Math.max(minH, Math.min(maxH, roundBoardNum(nextH)));
          this.scheduleInteractiveDraw();
        }
      } else if (this.dragKind === 'connect') {
        const hover: MindBoardNode | null = this.hitNode(wp.x, wp.y);
        const nextHover: string = (hover !== null && hover.id !== this.connectFromId) ? hover.id : '';
        if (nextHover !== this.connectHoverId) {
          this.connectHoverId = nextHover;
          this.redrawBase(true);
        }
        this.redrawLive();
      } else if (this.dragKind === 'marquee') {
        this.redrawLive();
      }
      return;
    }

    if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
      if (this.drawTimerId >= 0) {
        clearTimeout(this.drawTimerId);
        this.drawTimerId = -1;
      }
      this.pendingBaseDraw = false;
      if (this.dragKind === 'dragNodes' || this.dragKind === 'resizeNode') {
        if (this.dragMoved && this.dragUndoSnapshot !== null) {
          this.pushUndo(this.dragUndoSnapshot);
          this.commitChange();
        } else if (!this.dragMoved && this.dragKind === 'dragNodes' && this.selectedIds.length === 1) {
          this.handleTapOnNode(this.selectedIds[0], sx, sy);
        }
      } else if (this.dragKind === 'pan' && this.dragMoved) {
        this.redrawAll(false);
      } else if (this.dragKind === 'connect') {
        if (this.connectFromId !== '' && this.connectHoverId !== '') {
          let dup: boolean = false;
          for (const e of this.edges) {
            if (e.from === this.connectFromId && e.to === this.connectHoverId) {
              dup = true;
              break;
            }
          }
          if (!dup) {
            this.pushUndo(this.snapshot());
            this.edges.push(newBoardEdge(this.connectFromId, this.connectHoverId));
            this.commitChange();
          }
        }
        this.connectFromId = '';
        this.connectHoverId = '';
        this.redrawAll();
      } else if (this.dragKind === 'marquee') {
        this.selectedIds = findNodesInRect(this.nodes, this.marqueeStartWX, this.marqueeStartWY, wp.x, wp.y);
        this.dragKind = 'none';
        this.syncUiMeta();
        this.redrawAll();
        return;
      } else if (this.dragKind === 'pan' && !this.dragMoved) {
        const now: number = Date.now();
        const isDbl: boolean = this.lastTapTarget === '__bg__'
          && (now - this.lastTapAt < 340)
          && Math.abs(sx - this.lastTapX) < 22
          && Math.abs(sy - this.lastTapY) < 22;
        this.lastTapAt = now;
        this.lastTapTarget = '__bg__';
        this.lastTapX = sx;
        this.lastTapY = sy;
        if (isDbl && this.toolMode === 'select') {
          this.handleAddNodeAt(wp.x, wp.y, true);
        } else {
          this.selectedIds = [];
          this.selectedEdgeId = '';
          this.syncUiMeta();
          this.redrawAll();
        }
      }
      this.dragKind = 'none';
      this.dragUndoSnapshot = null;
      this.dragNodeOrigins = [];
    }
  }

  private handleTapOnNode(nodeId: string, sx: number, sy: number): void {
    const now: number = Date.now();
    const isDbl: boolean = this.lastTapTarget === nodeId
      && (now - this.lastTapAt < 340)
      && Math.abs(sx - this.lastTapX) < 22
      && Math.abs(sy - this.lastTapY) < 22;
    this.lastTapAt = now;
    this.lastTapTarget = nodeId;
    this.lastTapX = sx;
    this.lastTapY = sy;
    if (!isDbl) {
      return;
    }
    const n: MindBoardNode | null = findBoardNodeById(this.nodes, nodeId);
    if (n === null) {
      return;
    }
    this.openNodeAction(n);
  }

  private handleMiniMapTap(mx: number, my: number): void {
    const bounds: BoardBounds | null = computeBoardBounds(this.nodes);
    if (bounds === null || this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const pad: number = 8;
    const availW: number = Math.max(10, MINIMAP_W - pad * 2);
    const availH: number = Math.max(10, MINIMAP_H - pad * 2);
    const scale: number = Math.min(availW / (bounds.width + 80), availH / (bounds.height + 80));
    const offX: number = pad + (availW - bounds.width * scale) / 2 - bounds.minX * scale;
    const offY: number = pad + (availH - bounds.height * scale) / 2 - bounds.minY * scale;
    const worldX: number = (mx - offX) / scale;
    const worldY: number = (my - offY) / scale;
    this.viewport = {
      tx: roundBoardNum(this.canvasW / 2 - worldX * this.viewport.scale),
      ty: roundBoardNum(this.canvasH / 2 - worldY * this.viewport.scale),
      scale: this.viewport.scale
    };
    this.redrawAll();
  }

  private presetColors(): string[] {
    return this.isDarkSurface() ? BOARD_PRESET_COLORS_DARK : BOARD_PRESET_COLORS_LIGHT;
  }

  private canvasHeightAttr(): number | string {
    if (this.viewHeight > 0) {
      return Math.max(200, this.viewHeight - this.toolbarHeightVp - 18);
    }
    return 440;
  }

  @Builder
  modeToolChip(modeKey: string, label: string) {
    MacFloat({ radius: 9, showShadow: false }) {
      Text(label)
        .fontSize(11)
        .fontWeight(this.toolMode === modeKey ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.toolMode === modeKey ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(9)
        .backgroundColor(this.toolMode === modeKey ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.toolMode = modeKey;
          this.showContextMenu = false;
          this.redrawBase();
        })
    }
  }

  @Builder
  snapToolChip() {
    MacFloat({ radius: 9, showShadow: false }) {
      Text('吸附')
        .fontSize(11)
        .fontWeight(this.snapGrid ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.snapGrid ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(9)
        .backgroundColor(this.snapGrid ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.snapGrid = !this.snapGrid;
        })
    }
  }

  @Builder
  edgeStyleToolChip(styleKey: string, label: string) {
    MacFloat({ radius: 9, showShadow: false }) {
      Text(label)
        .fontSize(11)
        .fontWeight(this.selectedEdgeStyle === styleKey ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.selectedEdgeStyle === styleKey ? ThemeStore.onAccent(this.themeId) : ThemeStore.textSecondary(this.textLight))
        .padding({ left: 9, right: 9, top: 5, bottom: 5 })
        .borderRadius(9)
        .backgroundColor(this.selectedEdgeStyle === styleKey ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.applyEdgeStyle(styleKey);
        })
    }
  }

  @Builder
  toolChip(label: string, onTap: () => void) {
    MacFloat({ radius: 9, showShadow: false }) {
      Text(label)
        .fontSize(11)
        .fontWeight(FontWeight.Normal)
        .fontColor(ThemeStore.textSecondary(this.textLight))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(9)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(onTap)
    }
  }

  @Builder
  boardToolbar() {
    Scroll() {
      Row({ space: 6 }) {
        this.modeToolChip('select', '选择')
        this.modeToolChip('box', '框选')
        this.modeToolChip('connect', '连线')

        Row().width(1).height(16).backgroundColor($r('app.color.gnx_glass_border'))

        this.toolChip('+ 卡片', () => {
          const c: BoardPoint = this.viewCenterWorld();
          this.handleAddNodeAt(c.x, c.y, true);
        })
        this.toolChip('贴文件', () => {
          this.hasInsertTarget = false;
          this.openFilePicker();
        })
        this.toolChip('网页', () => {
          this.hasInsertTarget = false;
          this.showLinkEditor = true;
        })
        this.toolChip('地图标', () => {
          this.hasInsertTarget = false;
          this.showMapEditor = true;
        })
        this.toolChip('联系人', () => {
          this.hasInsertTarget = false;
          this.showContactPicker = true;
        })
        this.toolChip('整理', () => {
          this.handleAutoLayout();
        })
        this.toolChip('发送', () => {
          this.openPackOverlay();
        })

        Row().width(1).height(16).backgroundColor($r('app.color.gnx_glass_border'))

        this.snapToolChip()
        this.toolChip('-', () => {
          this.handleZoomBy(0.82);
        })
        MacFloat({ radius: 9, showShadow: false }) {
          Text('自适应')
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.handleFitView();
            })
        }
        this.toolChip('+', () => {
          this.handleZoomBy(1.22);
        })

        MacFloat({ radius: 9, showShadow: false }) {
          Text('撤销')
            .fontSize(11)
            .fontColor(this.canUndo ? ThemeStore.textPrimary(this.textLight) : ThemeStore.textTertiary(this.textLight))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .opacity(this.canUndo ? 1 : 0.45)
            .onClick(() => {
              this.handleUndo();
            })
        }
        MacFloat({ radius: 9, showShadow: false }) {
          Text('重做')
            .fontSize(11)
            .fontColor(this.canRedo ? ThemeStore.textPrimary(this.textLight) : ThemeStore.textTertiary(this.textLight))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .opacity(this.canRedo ? 1 : 0.45)
            .onClick(() => {
              this.handleRedo();
            })
        }
        MacFloat({ radius: 9, showShadow: false }) {
          Text(this.confirmClear ? '确认?' : '清空')
            .fontSize(11)
            .fontColor(this.confirmClear ? '#FFFFFF' : $r('app.color.gnx_error'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor(this.confirmClear ? $r('app.color.gnx_error') : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.handleClear();
            })
        }
      }
      .padding({ left: 3, right: 3, top: 7, bottom: 7 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width(this.viewWidth > 0 ? this.viewWidth : '100%')
    .padding({ left: 21, right: 24 })
    .onAreaChange((_oldA: Area, newA: Area) => {
      const h: number = Number(newA.height);
      if (!isNaN(h) && h > 0 && Math.abs(h - this.toolbarHeightVp) >= 1) {
        this.toolbarHeightVp = h;
      }
    })
  }

  @Builder
  selectionPropertyBar() {
    Row({ space: 6 }) {
      if (this.selectedEdgeId !== '') {
        this.edgeStyleToolChip(BOARD_EDGE_STYLE_CURVE, '曲线')
        this.edgeStyleToolChip(BOARD_EDGE_STYLE_STEP, '折线')
        this.edgeStyleToolChip(BOARD_EDGE_STYLE_STRAIGHT, '直线')
        this.edgeStyleToolChip(BOARD_EDGE_STYLE_DASHED, '虚线')
        this.toolChip('标注', () => {
          this.openEdgeEditor(this.selectedEdgeId);
        })
        RainbowColorButton({
          currentColor: this.selectedEdgeColor,
          presetColors: this.presetColors(),
          dotSize: 16,
          hitSize: 24,
          allowDefault: true,
          defaultLabel: '默认线色',
          onColorPicked: (hex: string): void => {
            this.applyEdgeColor(hex);
          }
        })
        this.toolChip('删除', () => {
          this.handleDeleteSelection();
        })
      } else if (this.selectedIds.length === 1) {
        if (this.selectedNodeKind === BOARD_NODE_KIND_FILE
          || this.selectedNodeKind === BOARD_NODE_KIND_LINK
          || this.selectedNodeKind === BOARD_NODE_KIND_MAP
          || this.hasExcerptSource) {
          this.toolChip(this.selectedNodeKind === BOARD_NODE_KIND_MAP ? '导航' : '打开', () => {
            this.openSelectedNodeSource();
          })
        }
        if (this.selectedNodeKind === BOARD_NODE_KIND_TEXT || this.selectedNodeKind === BOARD_NODE_KIND_EXCERPT) {
          this.toolChip('编辑', () => {
            const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.selectedIds[0]);
            if (n !== null) {
              this.openNodeEditor(n);
            }
          })
        }
        this.toolChip('+ 子', () => {
          this.handleAddChildNode(this.selectedIds[0], true);
        })
        this.toolChip('复制', () => {
          this.handleDuplicateSelection();
        })
        ForEach(this.presetColors().slice(0, 5), (hex: string) => {
          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 16, height: 16 })
              .fill(hex === '' ? (this.isDarkSurface() ? 'rgba(255,255,255,0.22)' : 'rgba(0,0,0,0.16)') : hex)
              .stroke(this.selectedNodeColor === hex ? ThemeStore.textPrimary(this.textLight) : Color.Transparent)
              .strokeWidth(1.6)
          }
          .width(24)
          .height(24)
          .onClick(() => {
            this.applyNodeColor(hex);
          })
        }, (hex: string) => 'bc_' + hex)
        RainbowColorButton({
          currentColor: this.selectedNodeColor,
          presetColors: this.presetColors(),
          dotSize: 16,
          hitSize: 24,
          allowDefault: true,
          defaultLabel: '默认色',
          onColorPicked: (hex: string): void => {
            this.applyNodeColor(hex);
          }
        })
        this.toolChip('分享', () => {
          this.openPackOverlay();
        })
        this.toolChip('删除', () => {
          this.handleDeleteSelection();
        })
      } else {
        Text('已选 ' + String(this.selectedIds.length))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .padding({ left: 6, right: 4 })
        this.toolChip('复制', () => {
          this.handleDuplicateSelection();
        })
        this.toolChip('打包发送', () => {
          this.openPackOverlay();
        })
        this.toolChip('删除', () => {
          this.handleDeleteSelection();
        })
      }
    }
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .borderRadius(14)
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
    .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.22)', offsetY: 4 })
  }

  @Builder
  ctxMenuItem(label: string, danger: boolean, onTap: () => void) {
    Text(label)
      .fontSize(12)
      .fontColor(danger ? $r('app.color.gnx_error') : ThemeStore.textPrimary(this.textLight))
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(8)
      .onClick(() => {
        this.showContextMenu = false;
        onTap();
      })
  }

  @Builder
  contextMenuOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.04)')
        .onClick(() => {
          this.showContextMenu = false;
        })

      Column({ space: 2 }) {
        if (this.contextMenuKind === 'node') {
          if (this.selectedIds.length === 1 && (this.selectedNodeKind === BOARD_NODE_KIND_FILE
            || this.selectedNodeKind === BOARD_NODE_KIND_LINK
            || this.selectedNodeKind === BOARD_NODE_KIND_MAP
            || this.hasExcerptSource)) {
            this.ctxMenuItem(this.selectedNodeKind === BOARD_NODE_KIND_MAP ? '打开地图导航' : '打开 / 预览', false, () => {
              this.openSelectedNodeSource();
            })
          }
          if (this.selectedIds.length === 1
            && (this.selectedNodeKind === BOARD_NODE_KIND_TEXT || this.selectedNodeKind === BOARD_NODE_KIND_EXCERPT)) {
            this.ctxMenuItem('编辑内容', false, () => {
              const n: MindBoardNode | null = findBoardNodeById(this.nodes, this.contextMenuTargetId);
              if (n !== null) {
                this.openNodeEditor(n);
              }
            })
          }
          if (this.selectedIds.length === 1) {
            this.ctxMenuItem('添加关联子节点', false, () => {
              this.handleAddChildNode(this.contextMenuTargetId, true);
            })
          }
          this.ctxMenuItem('复制节点', false, () => {
            this.handleDuplicateSelection();
          })
          this.ctxMenuItem('打包发给联系人…', false, () => {
            this.openPackOverlay();
          })
          Divider().height(0.6).color($r('app.color.gnx_separator')).margin({ top: 2, bottom: 2 })
          Text('调整颜色')
            .fontSize(10)
            .fontColor(ThemeStore.textTertiary(this.textLight))
            .padding({ left: 12, top: 2, bottom: 2 })
            .width('100%')
          Row({ space: 2 }) {
            ForEach(this.presetColors().slice(0, 5), (hex: string) => {
              Stack({ alignContent: Alignment.Center }) {
                Circle({ width: 16, height: 16 })
                  .fill(hex === '' ? (this.isDarkSurface() ? 'rgba(255,255,255,0.22)' : 'rgba(0,0,0,0.16)') : hex)
                  .stroke(this.selectedNodeColor === hex ? ThemeStore.textPrimary(this.textLight) : Color.Transparent)
                  .strokeWidth(1.5)
              }
              .width(24)
              .height(24)
              .onClick(() => {
                this.applyNodeColor(hex);
                this.showContextMenu = false;
              })
            }, (hex: string) => 'mc_' + hex)
            RainbowColorButton({
              currentColor: this.selectedNodeColor,
              presetColors: this.presetColors(),
              dotSize: 16,
              hitSize: 24,
              allowDefault: true,
              defaultLabel: '默认色',
              onColorPicked: (hex: string): void => {
                this.applyNodeColor(hex);
                this.showContextMenu = false;
              }
            })
          }
          .padding({ left: 8, right: 8, bottom: 4 })
          Divider().height(0.6).color($r('app.color.gnx_separator')).margin({ top: 2, bottom: 2 })
          this.ctxMenuItem('删除', true, () => {
            this.handleDeleteSelection();
          })
        } else if (this.contextMenuKind === 'edge') {
          this.ctxMenuItem('编辑连线标注', false, () => {
            this.openEdgeEditor(this.contextMenuTargetId);
          })
          this.ctxMenuItem('改为曲线', false, () => {
            this.applyEdgeStyle(BOARD_EDGE_STYLE_CURVE);
          })
          this.ctxMenuItem('改为折线', false, () => {
            this.applyEdgeStyle(BOARD_EDGE_STYLE_STEP);
          })
          this.ctxMenuItem('改为直线', false, () => {
            this.applyEdgeStyle(BOARD_EDGE_STYLE_STRAIGHT);
          })
          this.ctxMenuItem('改为虚线', false, () => {
            this.applyEdgeStyle(BOARD_EDGE_STYLE_DASHED);
          })
          Divider().height(0.6).color($r('app.color.gnx_separator')).margin({ top: 2, bottom: 2 })
          this.ctxMenuItem('删除连线', true, () => {
            this.handleDeleteSelection();
          })
        } else {
          this.ctxMenuItem('新建卡片', false, () => {
            this.handleAddNodeAt(this.contextMenuWX, this.contextMenuWY, true);
          })
          this.ctxMenuItem('贴入文件 / 图片', false, () => {
            this.insertAtWX = this.contextMenuWX;
            this.insertAtWY = this.contextMenuWY;
            this.hasInsertTarget = true;
            this.openFilePicker();
          })
          this.ctxMenuItem('添加网页超链接', false, () => {
            this.insertAtWX = this.contextMenuWX;
            this.insertAtWY = this.contextMenuWY;
            this.hasInsertTarget = true;
            this.showLinkEditor = true;
          })
          this.ctxMenuItem('添加地图导航标', false, () => {
            this.insertAtWX = this.contextMenuWX;
            this.insertAtWY = this.contextMenuWY;
            this.hasInsertTarget = true;
            this.showMapEditor = true;
          })
          this.ctxMenuItem('关联联系人', false, () => {
            this.insertAtWX = this.contextMenuWX;
            this.insertAtWY = this.contextMenuWY;
            this.hasInsertTarget = true;
            this.showContactPicker = true;
          })
          Divider().height(0.6).color($r('app.color.gnx_separator')).margin({ top: 2, bottom: 2 })
          this.ctxMenuItem('导入画板包', false, () => {
            this.openPackOverlay();
          })
          if (this.nodeCount > 0) {
            this.ctxMenuItem('树形自动整理', false, () => {
              this.handleAutoLayout();
            })
            this.ctxMenuItem('适应全部内容', false, () => {
              this.handleFitView();
            })
          }
        }
      }
      .width(196)
      .padding(6)
      .borderRadius(12)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 18, color: 'rgba(0, 0, 0, 0.26)', offsetY: 6 })
      .position({ left: this.contextMenuX, top: this.contextMenuY })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column({ space: 0 }) {
      this.boardToolbar()

      Stack({ alignContent: Alignment.TopStart }) {
        Canvas(this.baseCtx)
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.baseReady = true;
            this.redrawBase();
          })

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
          .onAxisEvent((ev?: AxisEvent) => {
            if (ev === undefined) {
              return;
            }
            const anchorX: number = !isNaN(ev.x) ? ev.x : (this.canvasW / 2);
            const anchorY: number = !isNaN(ev.y) ? ev.y : (this.canvasH / 2);
            // 1. 触控板双指捏合缩放（API 21+ getPinchAxisScaleValue 返回相对 BEGIN 的累积比值）
            const pinchScale: number = ev.getPinchAxisScaleValue();
            if (pinchScale > 0 && !isNaN(pinchScale)) {
              if (ev.action === AxisAction.BEGIN || !this.axisPinchActive) {
                this.axisPinchActive = true;
                this.axisPinchStartVp = {
                  tx: this.viewport.tx,
                  ty: this.viewport.ty,
                  scale: this.viewport.scale
                };
              }
              if (ev.action === AxisAction.END || ev.action === AxisAction.CANCEL) {
                this.axisPinchActive = false;
                this.scheduleViewSettle();
                return;
              }
              this.viewport = zoomViewportAroundPoint(
                this.axisPinchStartVp,
                this.axisPinchStartVp.scale * pinchScale,
                anchorX,
                anchorY
              );
              this.scheduleInteractiveDraw();
              this.scheduleViewSettle();
              return;
            }
            if (this.axisPinchActive && (ev.action === AxisAction.END || ev.action === AxisAction.CANCEL)) {
              this.axisPinchActive = false;
              this.scheduleViewSettle();
              return;
            }

            const horiz: number = ev.getHorizontalAxisValue();
            const vert: number = ev.getVerticalAxisValue();
            const hSafe: number = isNaN(horiz) ? 0 : horiz;
            const vSafe: number = isNaN(vert) ? 0 : vert;
            if (hSafe === 0 && vSafe === 0) {
              return;
            }
            // 2. 触控板双指滑动（或含水平分量）：平滑平移画板
            if (ev.sourceTool === SourceTool.TOUCHPAD || Math.abs(hSafe) > 0.001) {
              this.viewport = {
                tx: this.viewport.tx - hSafe,
                ty: this.viewport.ty - vSafe,
                scale: this.viewport.scale
              };
              this.scheduleInteractiveDraw();
              this.scheduleViewSettle();
              return;
            }
            // 3. 物理鼠标滚轮：围绕光标缩放
            if (vSafe !== 0) {
              const factorRaw: number = Math.pow(0.994, vSafe);
              const factor: number = Math.max(0.76, Math.min(1.32, factorRaw));
              this.viewport = zoomViewportAroundPoint(this.viewport, this.viewport.scale * factor, anchorX, anchorY);
              this.scheduleInteractiveDraw();
              this.scheduleViewSettle();
            }
          })
          .onMouse((ev: MouseEvent) => {
            if (ev.button === MouseButton.Right) {
              ev.stopPropagation();
              if (ev.action === MouseAction.Press) {
                this.dragKind = 'none';
              } else if (ev.action === MouseAction.Release) {
                this.dragKind = 'none';
                this.openContextMenuAt(ev.x, ev.y);
              }
            }
          })
          .gesture(LongPressGesture({ repeat: false }).onAction((ev: GestureEvent) => {
            if (this.showContextMenu || ev.fingerList.length === 0 || this.dragMoved) {
              return;
            }
            const f: FingerInfo = ev.fingerList[0];
            this.dragKind = 'none';
            this.openContextMenuAt(f.localX, f.localY);
          }))

        if (this.nodeCount === 0) {
          Column({ space: 12 }) {
            Text('自由无限画布 · 右键或双击放置内容')
              .fontSize(13)
              .fontColor(ThemeStore.textTertiary(this.textLight))
            Row({ space: 8 }) {
              this.toolChip('+ 卡片', () => {
                const c: BoardPoint = this.viewCenterWorld();
                this.handleAddNodeAt(c.x, c.y, true);
              })
              this.toolChip('贴文件', () => {
                this.hasInsertTarget = false;
                this.openFilePicker();
              })
              this.toolChip('网页链接', () => {
                this.hasInsertTarget = false;
                this.showLinkEditor = true;
              })
              this.toolChip('地图标', () => {
                this.hasInsertTarget = false;
                this.showMapEditor = true;
              })
              this.toolChip('联系人', () => {
                this.hasInsertTarget = false;
                this.showContactPicker = true;
              })
              this.toolChip('导入包', () => {
                this.openPackOverlay();
              })
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .hitTestBehavior(HitTestMode.Transparent)
        }

        // 右上角轻量小地图（点击可跳转视野）
        if (this.nodeCount > 0) {
          Canvas(this.miniCtx)
            .width(MINIMAP_W)
            .height(MINIMAP_H)
            .borderRadius(10)
            .backgroundColor(this.isDarkSurface() ? 'rgba(18, 24, 22, 0.72)' : 'rgba(255, 255, 255, 0.78)')
            .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
            .position({ right: 12, top: 12 })
            .onReady(() => {
              this.miniReady = true;
              this.redrawMini();
            })
            .onClick((ev: ClickEvent) => {
              this.handleMiniMapTap(ev.x, ev.y);
            })
        }

        // 顶部提示胶囊
        if (this.statusToast !== '') {
          Row() {
            Text(this.statusToast)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(12)
              .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
              .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 12 })
          .hitTestBehavior(HitTestMode.None)
        }

        // 底部精简状态条
        Text(String(this.nodeCount) + ' 节点 · ' + String(this.edgeCount) + ' 连线 · ' + String(this.zoomPct) + '%')
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(this.isDarkSurface() ? 'rgba(18, 24, 22, 0.65)' : 'rgba(255, 255, 255, 0.72)')
          .position({ left: 12, bottom: 10 })
          .hitTestBehavior(HitTestMode.None)

        // 选中属性浮条
        if (this.selectedIds.length > 0 || this.selectedEdgeId !== '') {
          Row() {
            this.selectionPropertyBar()
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .position({ left: 0, bottom: 34 })
        }

        if (this.showTextEditor) {
          BoardTextEditorOverlay({
            mode: this.textEditorMode,
            initialText: this.textEditorInit,
            initialShape: this.textEditorShape,
            showShapePicker: this.selectedNodeKind === BOARD_NODE_KIND_TEXT,
            sessionKey: this.textEditorSession,
            onConfirm: (text: string, shape: string): void => {
              this.applyTextEditorConfirm(text, shape);
            },
            onCancel: (): void => {
              this.showTextEditor = false;
            }
          })
        }

        if (this.showFilePicker) {
          BoardFilePickerOverlay({
            files: this.libraryFiles,
            loading: this.libraryLoading,
            errorMsg: this.libraryError,
            onRefresh: (): void => {
              this.refreshFileLibrary();
            },
            onPickFile: (meta: FileMeta): void => {
              this.attachFileNode(meta);
            },
            onImportPack: (meta: FileMeta): void => {
              this.handleImportPackFromLibrary(meta);
            },
            onClose: (): void => {
              this.showFilePicker = false;
            }
          })
        }

        if (this.showPreview) {
          BoardFilePreviewOverlay({
            fileRef: this.previewRef,
            previewText: this.previewText,
            loading: this.previewLoading,
            errorMsg: this.previewError,
            localPath: this.previewLocalPath,
            onOpenExternal: (): void => {
              if (this.previewLocalPath !== '') {
                NoteBoardFileService.openFileExternally(
                  this.getHostCtx(),
                  this.previewLocalPath,
                  this.previewRef.name
                ).catch(() => {
                  this.previewError = '系统打开失败，请确认设备已安装对应应用';
                });
              }
            },
            onCreateExcerpt: (excerptText: string): void => {
              this.createExcerptFromPreview(excerptText);
            },
            onClose: (): void => {
              this.showPreview = false;
            }
          })
        }

        if (this.showPackOverlay) {
          BoardPackOverlay({
            initialTitle: this.packInitialTitle,
            hasSelection: this.selectedIds.length > 0,
            selectedCount: this.selectedIds.length,
            totalNodeCount: this.nodeCount,
            packEdgeCount: this.packScopeEdges,
            packFileRefCount: this.packScopeFiles,
            packFileRefs: this.packScopeFileRefs,
            busy: this.packBusy,
            statusMsg: this.packStatus,
            onScopeChange: (useSel: boolean): void => {
              this.refreshPackMeta(useSel);
            },
            onSendToContacts: (title: string, contactIds: string[], password: string, ttlHours: number): void => {
              this.handleSendShareToContacts(
                title,
                this.packUseSelection && this.selectedIds.length > 0,
                contactIds,
                password,
                ttlHours
              );
            },
            onUploadPack: (title: string): void => {
              this.handleUploadPack(title, this.packUseSelection && this.selectedIds.length > 0);
            },
            onImportJson: (rawJson: string): void => {
              this.handleImportPackJson(rawJson);
            },
            onClose: (): void => {
              this.showPackOverlay = false;
            }
          })
        }

        if (this.showContextMenu) {
          this.contextMenuOverlay()
        }

        if (this.showLinkEditor) {
          BoardLinkEditorOverlay({
            onConfirm: (url: string, title: string): void => {
              this.handleAddLinkNode(url, title);
            },
            onCancel: (): void => {
              this.showLinkEditor = false;
            }
          })
        }

        if (this.showMapEditor) {
          BoardMapEditorOverlay({
            onConfirm: (label: string, address: string): void => {
              this.handleAddMapNode(label, address);
            },
            onCancel: (): void => {
              this.showMapEditor = false;
            }
          })
        }

        if (this.showContactPicker) {
          BoardContactPickerOverlay({
            onPick: (contactId: string, name: string, title: string): void => {
              this.handleAddContactNode(contactId, name, title);
            },
            onCancel: (): void => {
              this.showContactPicker = false;
            }
          })
        }
      }
      .width(this.viewWidth > 0 ? Math.max(200, this.viewWidth - 48) : '100%')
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
            this.redrawAll();
          }
        }
      })
    }
    .width(this.viewWidth > 0 ? this.viewWidth : '100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct MindBoardThumbnail {
  @Prop @Watch('render') canvasJson: string = '';
  @Prop thumbHeight: number = 96;

  @StorageLink(KEY_THEME_ID) @Watch('render') private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_WALLPAPER_URI) @Watch('render') private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) @Watch('render') private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private thumbW: number = 0;
  private thumbH: number = 0;

  private render(): void {
    if (!this.ready || this.thumbW <= 0 || this.thumbH <= 0) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.ctx;
    ctx.clearRect(0, 0, this.thumbW, this.thumbH);
    const doc: MindBoardDocument = extractBoardFromCanvasJson(this.canvasJson);
    if (doc.nodes.length === 0) {
      return;
    }
    const bounds: BoardBounds | null = computeBoardBounds(doc.nodes);
    if (bounds === null) {
      return;
    }
    const dark: boolean = ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark);
    const accent: string = ThemeStore.accent(this.themeId);
    const pad: number = 8;
    const availW: number = Math.max(8, this.thumbW - pad * 2);
    const availH: number = Math.max(8, this.thumbH - pad * 2);
    const scale: number = Math.min(availW / bounds.width, availH / bounds.height, 0.9);
    const ox: number = pad + (availW - bounds.width * scale) / 2 - bounds.minX * scale;
    const oy: number = pad + (availH - bounds.height * scale) / 2 - bounds.minY * scale;

    ctx.save();
    ctx.translate(ox, oy);
    ctx.scale(scale, scale);
    for (const e of doc.edges) {
      drawBoardEdge(ctx, e, doc.nodes, false, accent, dark);
    }
    for (const n of doc.nodes) {
      drawBoardNode(ctx, n, false, false, false, accent, dark, false);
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
      .onAreaChange((_oldA: Area, newA: Area) => {
        const w: number = Number(newA.width);
        const h: number = Number(newA.height);
        if (!isNaN(w) && !isNaN(h) && w > 0 && h > 0) {
          this.thumbW = w;
          this.thumbH = h;
          this.render();
        }
      })
  }
}
