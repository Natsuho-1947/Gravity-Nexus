/**
 * 临时画板分享查看器（零手动导入 Step）：
 * - 有密码时先展示磨砂密码校验门禁；
 * - 解锁后直接以只读可平移/可缩放画布展示内容，复用 MindBoardRenderer；
 * - 点击随包文件 / 图片 / 音频节点可直接预览或调用系统打开（读取隔离的分享快照）；
 * - 点击链接 / 地图节点直接跳转；
 * - 右上角支持「保存到我的笔记」（自动把随包快照恢复进文件库）与「销毁」。
 */
import { common } from '@kit.AbilityKit';
import { MacFloat } from './MacFloat';
import { BoardFilePreviewOverlay } from './MindBoardOverlays';
import { drawBoardDotGrid, drawBoardEdge, drawBoardNode } from './MindBoardRenderer';
import {
  BOARD_NODE_KIND_FILE,
  BOARD_NODE_KIND_LINK,
  BOARD_NODE_KIND_MAP,
  computeFitViewport,
  embedBoardInCanvasJson,
  formatBoardAsMarkdown,
  isBoardImageName,
  MindBoardEdge,
  MindBoardFileRef,
  MindBoardNode,
  MindBoardViewport,
  normalizeBoardNodeKind,
  screenToWorld,
  zoomViewportAroundPoint
} from '../model/NoteBoardModel';
import { BoardImageThumb, NoteBoardFileService } from '../model/NoteBoardFileService';
import { MapLauncher } from '../model/MapLauncher';
import { NoteSyncEngine } from '../model/NoteStore';
import { ChatMsg, formatShareTtlLabel } from '../model/ChatStore';
import {
  BoardShareClient,
  BoardShareOpenResult,
  BoardShareRestoredRef,
  BoardShareRestoreResult
} from '../net/BoardShareClient';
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

@Component
export struct BoardShareViewerOverlay {
  @Prop shareMsg: ChatMsg = new ChatMsg(false, '');
  onDestroyed: (shareId: string) => void = (_id: string) => {
  };
  onSavedToNotes: (title: string) => void = (_t: string) => {
  };
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private unlocked: boolean = false;
  @State private passwordInput: string = '';
  @State private activePassword: string = '';
  @State private loading: boolean = false;
  @State private errorMsg: string = '';
  @State private statusMsg: string = '';
  @State private savingNote: boolean = false;
  @State private destroying: boolean = false;
  @State private zoomPct: number = 100;

  @State private previewOpen: boolean = false;
  @State private previewRef: MindBoardFileRef = { fileId: '', name: '', mime: '', size: 0 };
  @State private previewText: string = '';
  @State private previewPath: string = '';
  @State private previewLoading: boolean = false;
  @State private previewError: string = '';

  private packTitle: string = '';
  private nodes: MindBoardNode[] = [];
  private edges: MindBoardEdge[] = [];
  private vp: MindBoardViewport = { tx: 0, ty: 0, scale: 1.0 };
  private viewW: number = 760;
  private viewH: number = 480;
  private imageThumbs: Map<string, BoardImageThumb> = new Map<string, BoardImageThumb>();
  private loadingThumbIds: Set<string> = new Set<string>();
  private canvasReady: boolean = false;
  private ctx2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private panActive: boolean = false;
  private panMoved: boolean = false;
  private panStartX: number = 0;
  private panStartY: number = 0;
  private panStartTx: number = 0;
  private panStartTy: number = 0;
  private pinchActive: boolean = false;
  private pinchStartDist: number = 0;
  private pinchStartVp: MindBoardViewport = { tx: 0, ty: 0, scale: 1.0 };
  private axisPinchActive: boolean = false;
  private axisPinchStartVp: MindBoardViewport = { tx: 0, ty: 0, scale: 1.0 };
  private thumbQueue: MindBoardFileRef[] = [];
  private thumbInFlight: number = 0;
  private settleTimerId: number = -1;
  private lastDrawMs: number = 0;

  aboutToAppear(): void {
    this.packTitle = this.shareMsg.shareTitle;
    if (!this.shareMsg.shareHasPassword) {
      this.tryOpenWithPassword('');
    }
  }

  aboutToDisappear(): void {
    if (this.settleTimerId >= 0) {
      clearTimeout(this.settleTimerId);
      this.settleTimerId = -1;
    }
    this.releaseThumbs();
  }

  private releaseThumbs(): void {
    this.imageThumbs.forEach((thumb: BoardImageThumb) => {
      try {
        thumb.pm.release();
      } catch (_e) {
        // ignore
      }
    });
    this.imageThumbs.clear();
    this.loadingThumbIds.clear();
    this.thumbQueue = [];
  }

  private hostCtx(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (_e) {
      return undefined;
    }
  }

  private uiCtx(): common.UIAbilityContext | undefined {
    const c: common.Context | undefined = this.hostCtx();
    return c !== undefined ? (c as common.UIAbilityContext) : undefined;
  }

  private tryOpenWithPassword(pw: string): void {
    if (this.loading || this.shareMsg.shareId === '') {
      return;
    }
    this.loading = true;
    this.errorMsg = '';
    BoardShareClient.open(this.shareMsg.shareId, pw)
      .then((res: BoardShareOpenResult) => {
        if (!res.ok || res.pack === null) {
          if (res.status === 410 || res.status === 404 || res.errorCode === 'SHARE_EXPIRED'
            || res.errorCode === 'SHARE_NOT_FOUND') {
            NoteBoardFileService.purgeShareCache(this.hostCtx(), this.shareMsg.shareId);
            this.onDestroyed(this.shareMsg.shareId);
          }
          this.errorMsg = res.errorMessage !== '' ? res.errorMessage : '无法打开该分享';
          return;
        }
        this.activePassword = pw;
        this.packTitle = res.pack.title !== '' ? res.pack.title : this.shareMsg.shareTitle;
        this.nodes = res.pack.nodes;
        this.edges = res.pack.edges;
        this.unlocked = true;
        this.vp = computeFitViewport(this.nodes, this.viewW, this.viewH, 52);
        this.zoomPct = Math.round(this.vp.scale * 100);
        this.redraw(false);
        this.loadImageThumbnails();
      })
      .catch((err: Error) => {
        this.errorMsg = '打开失败：' + err.message;
      })
      .finally(() => {
        this.loading = false;
      });
  }

  private scheduleSettle(): void {
    if (this.settleTimerId >= 0) {
      clearTimeout(this.settleTimerId);
    }
    this.settleTimerId = setTimeout(() => {
      this.settleTimerId = -1;
      this.zoomPct = Math.round(this.vp.scale * 100);
      this.redraw(false);
    }, 120);
  }

  private loadImageThumbnails(): void {
    const ctx: common.Context | undefined = this.hostCtx();
    if (ctx === undefined) {
      return;
    }
    for (const n of this.nodes) {
      if (normalizeBoardNodeKind(n.kind) !== BOARD_NODE_KIND_FILE || n.fileRef === undefined) {
        continue;
      }
      const ref: MindBoardFileRef = n.fileRef;
      if (!isBoardImageName(ref.name, ref.mime)) {
        continue;
      }
      if (this.imageThumbs.has(ref.fileId) || this.loadingThumbIds.has(ref.fileId)) {
        continue;
      }
      this.loadingThumbIds.add(ref.fileId);
      this.thumbQueue.push(ref);
    }
    this.pumpThumbQueue();
  }

  private pumpThumbQueue(): void {
    const ctx: common.Context | undefined = this.hostCtx();
    if (ctx === undefined) {
      return;
    }
    while (this.thumbInFlight < 2 && this.thumbQueue.length > 0) {
      const ref: MindBoardFileRef | undefined = this.thumbQueue.shift();
      if (ref === undefined) {
        break;
      }
      this.thumbInFlight += 1;
      NoteBoardFileService.downloadAndCacheShareFile(ctx, this.shareMsg.shareId, ref, this.activePassword)
        .then((localPath: string) => NoteBoardFileService.loadImageThumb(localPath, 320, 220))
        .then((thumb: BoardImageThumb | null) => {
          if (thumb !== null) {
            this.imageThumbs.set(ref.fileId, thumb);
            this.redraw(true);
            this.scheduleSettle();
          }
        })
        .catch(() => {
          // fallback to file icon in renderer
        })
        .finally(() => {
          this.loadingThumbIds.delete(ref.fileId);
          this.thumbInFlight = Math.max(0, this.thumbInFlight - 1);
          this.pumpThumbQueue();
        });
    }
  }

  private redraw(fastMode: boolean): void {
    if (!this.canvasReady || this.viewW <= 0 || this.viewH <= 0) {
      return;
    }
    const darkSurface: boolean = ThemeStore.surfaceIsDarkOf(this.themeId, this.wallpaperUri, this.wallpaperLumaDark);
    const accentHex: string = ThemeStore.accent(this.themeId);
    const ctx: CanvasRenderingContext2D = this.ctx2d;
    ctx.clearRect(0, 0, this.viewW, this.viewH);
    drawBoardDotGrid(ctx, this.viewW, this.viewH, this.vp, darkSurface);

    const invScale: number = 1.0 / Math.max(0.1, this.vp.scale);
    const padW: number = 56 * invScale;
    const viewMinX: number = -this.vp.tx * invScale - padW;
    const viewMinY: number = -this.vp.ty * invScale - padW;
    const viewMaxX: number = (this.viewW - this.vp.tx) * invScale + padW;
    const viewMaxY: number = (this.viewH - this.vp.ty) * invScale + padW;
    const nodeMap: Map<string, MindBoardNode> = new Map<string, MindBoardNode>();
    for (const n of this.nodes) {
      nodeMap.set(n.id, n);
    }

    ctx.save();
    ctx.translate(this.vp.tx, this.vp.ty);
    ctx.scale(this.vp.scale, this.vp.scale);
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
      drawBoardEdge(ctx, e, this.nodes, false, accentHex, darkSurface);
    }
    for (const n of this.nodes) {
      if (n.x + n.w < viewMinX || n.x > viewMaxX || n.y + n.h < viewMinY || n.y > viewMaxY) {
        continue;
      }
      drawBoardNode(ctx, n, false, false, false, accentHex, darkSurface, false, this.imageThumbs, fastMode);
    }
    ctx.restore();
  }

  private hitNodeAtScreen(sx: number, sy: number): MindBoardNode | null {
    const wp = screenToWorld(sx, sy, this.vp);
    for (let i = this.nodes.length - 1; i >= 0; i--) {
      const n: MindBoardNode = this.nodes[i];
      if (wp.x >= n.x && wp.x <= n.x + n.w && wp.y >= n.y && wp.y <= n.y + n.h) {
        return n;
      }
    }
    return null;
  }

  private openShareFileRef(ref: MindBoardFileRef): void {
    this.previewRef = ref;
    this.previewText = '';
    this.previewPath = '';
    this.previewError = '';
    this.previewLoading = true;
    this.previewOpen = true;
    NoteBoardFileService.downloadAndCacheShareFile(this.hostCtx(), this.shareMsg.shareId, ref, this.activePassword)
      .then((localPath: string) => {
        this.previewPath = localPath;
        if (NoteBoardFileService.isTextPreviewable(ref.name, ref.mime)) {
          this.previewText = NoteBoardFileService.readTextPreview(localPath);
        }
      })
      .catch((err: Error) => {
        this.previewError = '读取随包附件失败：' + err.message;
      })
      .finally(() => {
        this.previewLoading = false;
      });
  }

  private openNodePreview(node: MindBoardNode): void {
    const kind: string = normalizeBoardNodeKind(node.kind);
    if ((kind === BOARD_NODE_KIND_LINK || node.linkRef !== undefined) && node.linkRef !== undefined && node.linkRef.url !== '') {
      NoteBoardFileService.openWebUrl(this.uiCtx(), node.linkRef.url);
      return;
    }
    if ((kind === BOARD_NODE_KIND_MAP || node.mapRef !== undefined) && node.mapRef !== undefined) {
      const query: string = (node.mapRef.address !== undefined && node.mapRef.address.trim() !== '')
        ? node.mapRef.address.trim()
        : node.mapRef.label;
      MapLauncher.open(query, this.uiCtx());
      return;
    }
    if ((kind === BOARD_NODE_KIND_FILE || node.fileRef !== undefined) && node.fileRef !== undefined) {
      this.openShareFileRef(node.fileRef);
      return;
    }
    if (node.excerpt !== undefined && node.excerpt.sourceFileId !== '') {
      this.openShareFileRef({
        fileId: node.excerpt.sourceFileId,
        name: node.excerpt.sourceName,
        mime: node.excerpt.sourceMime !== undefined ? node.excerpt.sourceMime : '',
        size: 0
      });
      return;
    }
  }

  private saveToMyNotes(): void {
    if (this.savingNote || this.nodes.length === 0) {
      return;
    }
    this.savingNote = true;
    this.statusMsg = '';
    BoardShareClient.restoreFiles(this.shareMsg.shareId, this.activePassword)
      .then((restored: BoardShareRestoreResult) => {
        const clonedNodes: MindBoardNode[] = [];
        for (const n of this.nodes) {
          const copy: MindBoardNode = JSON.parse(JSON.stringify(n)) as MindBoardNode;
          if (copy.fileRef !== undefined) {
            const mapped: BoardShareRestoredRef | undefined = restored.mapping.get(copy.fileRef.fileId);
            if (mapped !== undefined) {
              copy.fileRef = {
                fileId: mapped.fileId,
                name: mapped.name,
                mime: mapped.mime,
                size: mapped.size,
                sha256: mapped.sha256
              };
            }
          }
          clonedNodes.push(copy);
        }
        const canvasJson: string = embedBoardInCanvasJson('', clonedNodes, this.edges, this.vp);
        const markdown: string = formatBoardAsMarkdown({
          nodes: clonedNodes,
          edges: this.edges,
          viewport: this.vp
        });
        const title: string = this.packTitle !== '' ? this.packTitle : '收到的思维画板';
        NoteSyncEngine.saveLocalDraft('', title, markdown, [], '', false, 'board', canvasJson);
        this.statusMsg = restored.restoredCount > 0
          ? ('已保存到笔记，并恢复 ' + String(restored.restoredCount) + ' 个附件')
          : '已保存到我的笔记';
        this.onSavedToNotes(title);
      })
      .catch((err: Error) => {
        this.statusMsg = '保存失败：' + err.message;
      })
      .finally(() => {
        this.savingNote = false;
      });
  }

  private destroyShareNow(): void {
    if (this.destroying || this.shareMsg.shareId === '') {
      return;
    }
    this.destroying = true;
    BoardShareClient.destroy(this.shareMsg.shareId)
      .then(() => {
        NoteBoardFileService.purgeShareCache(this.hostCtx(), this.shareMsg.shareId);
        this.onDestroyed(this.shareMsg.shareId);
        this.onClose();
      })
      .catch(() => {
        this.statusMsg = '销毁请求失败，请检查同步服务';
      })
      .finally(() => {
        this.destroying = false;
      });
  }

  private fitView(): void {
    this.vp = computeFitViewport(this.nodes, this.viewW, this.viewH, 52);
    this.zoomPct = Math.round(this.vp.scale * 100);
    this.redraw(false);
  }

  private zoomBy(factor: number): void {
    const cx: number = this.viewW > 0 ? (this.viewW / 2) : 0;
    const cy: number = this.viewH > 0 ? (this.viewH / 2) : 0;
    this.vp = zoomViewportAroundPoint(this.vp, this.vp.scale * factor, cx, cy);
    this.zoomPct = Math.round(this.vp.scale * 100);
    this.redraw(false);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.44)')
        .onClick(() => {
          this.onClose();
        })

      if (!this.unlocked) {
        // 密码校验 / 加载中卡片
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.lock_fill'))
              .fontSize(18)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text(this.packTitle !== '' ? this.packTitle : '画板分享')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
              .padding(6)
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')

          if (this.shareMsg.shareExpiresAt !== '') {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.clock'))
                .fontSize(12)
                .fontColor([ThemeStore.textTertiary(this.textLight)])
              Text('有效期剩余 ' + formatShareTtlLabel(this.shareMsg.shareExpiresAt, this.shareMsg.shareTtlHours))
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .width('100%')
          }

          if (this.shareMsg.shareHasPassword) {
            TextInput({ text: this.passwordInput, placeholder: '请输入访问密码' })
              .type(InputType.Password)
              .height(38)
              .fontSize(13)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .placeholderColor(ThemeStore.textTertiary(this.textLight))
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onChange((v: string) => {
                this.passwordInput = v;
              })
              .onSubmit(() => {
                if (this.passwordInput !== '') {
                  this.tryOpenWithPassword(this.passwordInput);
                }
              })
          } else if (this.loading) {
            Text('正在读取分享画板…')
              .fontSize(12)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .width('100%')
          }

          if (this.errorMsg !== '') {
            Text(this.errorMsg)
              .fontSize(11)
              .fontColor($r('app.color.gnx_error'))
              .width('100%')
          }

          if (this.shareMsg.shareHasPassword) {
            Row({ space: 8 }) {
              Blank()
              Text('取消')
                .fontSize(12)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .onClick(() => {
                  this.onClose();
                })
              MacFloat({ radius: 9, showShadow: false }) {
                Text(this.loading ? '验证中…' : '解锁打开')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.onAccent(this.themeId))
                  .padding({ left: 16, right: 16, top: 7, bottom: 7 })
                  .borderRadius(9)
                  .backgroundColor(ThemeStore.accent(this.themeId))
                  .onClick(() => {
                    if (this.passwordInput !== '' && !this.loading) {
                      this.tryOpenWithPassword(this.passwordInput);
                    }
                  })
              }
            }
            .width('100%')
          }
        }
        .width('90%')
        .constraintSize({ maxWidth: 340, maxHeight: '88%' })
        .clip(true)
        .padding(18)
        .borderRadius(16)
        .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
        .backdropBlur(18)
        .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
        .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.30)', offsetY: 8 })
      } else {
        // 已解锁：只读可交互画板查看器
        Column() {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.square_grid_2x2'))
              .fontSize(16)
              .fontColor([ThemeStore.accent(this.themeId)])
            Column({ space: 2 }) {
              Text(this.packTitle !== '' ? this.packTitle : '画板分享')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 8 }) {
                if (this.shareMsg.shareHasPassword) {
                  Row({ space: 2 }) {
                    SymbolGlyph($r('sys.symbol.lock_fill'))
                      .fontSize(10)
                      .fontColor([ThemeStore.textTertiary(this.textLight)])
                    Text('加密')
                      .fontSize(10)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                }
                if (this.shareMsg.shareExpiresAt !== '') {
                  Row({ space: 2 }) {
                    SymbolGlyph($r('sys.symbol.clock'))
                      .fontSize(10)
                      .fontColor([ThemeStore.textTertiary(this.textLight)])
                    Text(formatShareTtlLabel(this.shareMsg.shareExpiresAt, this.shareMsg.shareTtlHours))
                      .fontSize(10)
                      .fontColor(ThemeStore.textTertiary(this.textLight))
                  }
                }
                Text(String(this.nodes.length) + ' 节点 · ' + String(this.edges.length) + ' 连线')
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 2 }) {
              Text('−')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                .borderRadius(7)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.zoomBy(0.8);
                })

              Text('自适应')
                .fontSize(11)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                .borderRadius(7)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.fitView();
                })

              Text('+')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textSecondary(this.textLight))
                .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                .borderRadius(7)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.zoomBy(1.25);
                })
            }

            Text(this.destroying ? '销毁中…' : '销毁')
              .fontSize(11)
              .fontColor($r('app.color.gnx_error'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.destroyShareNow();
              })

            MacFloat({ radius: 9, showShadow: false }) {
              Text(this.savingNote ? '保存中…' : '保存到我的笔记')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.onAccent(this.themeId))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(9)
                .backgroundColor(ThemeStore.accent(this.themeId))
                .onClick(() => {
                  this.saveToMyNotes();
                })
            }

            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor([ThemeStore.textTertiary(this.textLight)])
              .padding(6)
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')
          .padding({ left: 14, right: 12, top: 10, bottom: 10 })

          Divider().color($r('app.color.gnx_separator'))

          Stack({ alignContent: Alignment.BottomStart }) {
            Canvas(this.ctx2d)
              .width('100%')
              .height('100%')
              .onAreaChange((_old: Area, now: Area) => {
                const w: number = Number(now.width);
                const h: number = Number(now.height);
                if (w > 0 && h > 0) {
                  const firstSize: boolean = !this.canvasReady;
                  this.viewW = w;
                  this.viewH = h;
                  if (firstSize) {
                    this.canvasReady = true;
                    this.vp = computeFitViewport(this.nodes, w, h, 52);
                    this.zoomPct = Math.round(this.vp.scale * 100);
                  }
                  this.redraw(false);
                }
              })
              .onReady(() => {
                this.canvasReady = true;
                this.redraw(false);
              })
              .onTouch((ev: TouchEvent) => {
                ev.stopPropagation();
                // 双指捏合缩放
                if (ev.touches.length >= 2) {
                  const t0: TouchObject = ev.touches[0];
                  const t1: TouchObject = ev.touches[1];
                  const pdx: number = t1.x - t0.x;
                  const pdy: number = t1.y - t0.y;
                  const dist: number = Math.sqrt(pdx * pdx + pdy * pdy);
                  const midX: number = (t0.x + t1.x) / 2;
                  const midY: number = (t0.y + t1.y) / 2;
                  if (!this.pinchActive) {
                    this.pinchActive = true;
                    this.panActive = false;
                    this.panMoved = true;
                    this.pinchStartDist = Math.max(10, dist);
                    this.pinchStartVp = {
                      tx: this.vp.tx,
                      ty: this.vp.ty,
                      scale: this.vp.scale
                    };
                  } else if (dist > 10) {
                    const nextScale: number = this.pinchStartVp.scale * (dist / this.pinchStartDist);
                    this.vp = zoomViewportAroundPoint(this.pinchStartVp, nextScale, midX, midY);
                    const nowMs: number = Date.now();
                    if (nowMs - this.lastDrawMs >= 16) {
                      this.lastDrawMs = nowMs;
                      this.redraw(true);
                    }
                  }
                  return;
                }
                if (this.pinchActive) {
                  if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
                    this.pinchActive = false;
                    this.zoomPct = Math.round(this.vp.scale * 100);
                    this.redraw(false);
                  }
                  return;
                }

                const t: TouchObject | undefined = ev.changedTouches.length > 0
                  ? ev.changedTouches[0]
                  : (ev.touches.length > 0 ? ev.touches[0] : undefined);
                if (t === undefined) {
                  return;
                }
                if (ev.type === TouchType.Down) {
                  this.panActive = true;
                  this.panMoved = false;
                  this.panStartX = t.x;
                  this.panStartY = t.y;
                  this.panStartTx = this.vp.tx;
                  this.panStartTy = this.vp.ty;
                } else if (ev.type === TouchType.Move && this.panActive) {
                  const dx: number = t.x - this.panStartX;
                  const dy: number = t.y - this.panStartY;
                  if (Math.abs(dx) > 4 || Math.abs(dy) > 4) {
                    this.panMoved = true;
                  }
                  this.vp = {
                    tx: this.panStartTx + dx,
                    ty: this.panStartTy + dy,
                    scale: this.vp.scale
                  };
                  const nowMs: number = Date.now();
                  if (nowMs - this.lastDrawMs >= 16) {
                    this.lastDrawMs = nowMs;
                    this.redraw(true);
                  }
                } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
                  const wasTap: boolean = this.panActive && !this.panMoved && ev.type === TouchType.Up;
                  this.panActive = false;
                  this.redraw(false);
                  if (wasTap) {
                    const hit: MindBoardNode | null = this.hitNodeAtScreen(t.x, t.y);
                    if (hit !== null) {
                      this.openNodePreview(hit);
                    }
                  }
                }
              })
              .onAxisEvent((ev?: AxisEvent) => {
                if (ev === undefined) {
                  return;
                }
                const anchorX: number = !isNaN(ev.x) ? ev.x : (this.viewW / 2);
                const anchorY: number = !isNaN(ev.y) ? ev.y : (this.viewH / 2);
                const pinchScale: number = ev.getPinchAxisScaleValue();
                if (pinchScale > 0 && !isNaN(pinchScale)) {
                  if (ev.action === AxisAction.BEGIN || !this.axisPinchActive) {
                    this.axisPinchActive = true;
                    this.axisPinchStartVp = {
                      tx: this.vp.tx,
                      ty: this.vp.ty,
                      scale: this.vp.scale
                    };
                  }
                  if (ev.action === AxisAction.END || ev.action === AxisAction.CANCEL) {
                    this.axisPinchActive = false;
                    this.scheduleSettle();
                    return;
                  }
                  this.vp = zoomViewportAroundPoint(
                    this.axisPinchStartVp,
                    this.axisPinchStartVp.scale * pinchScale,
                    anchorX,
                    anchorY
                  );
                  const nowP: number = Date.now();
                  if (nowP - this.lastDrawMs >= 16) {
                    this.lastDrawMs = nowP;
                    this.redraw(true);
                  }
                  this.scheduleSettle();
                  return;
                }
                if (this.axisPinchActive && (ev.action === AxisAction.END || ev.action === AxisAction.CANCEL)) {
                  this.axisPinchActive = false;
                  this.scheduleSettle();
                  return;
                }

                const horiz: number = ev.getHorizontalAxisValue();
                const vert: number = ev.getVerticalAxisValue();
                const hSafe: number = isNaN(horiz) ? 0 : horiz;
                const vSafe: number = isNaN(vert) ? 0 : vert;
                if (hSafe === 0 && vSafe === 0) {
                  return;
                }
                if (ev.sourceTool === SourceTool.TOUCHPAD || Math.abs(hSafe) > 0.001) {
                  this.vp = {
                    tx: this.vp.tx - hSafe,
                    ty: this.vp.ty - vSafe,
                    scale: this.vp.scale
                  };
                  const nowPan: number = Date.now();
                  if (nowPan - this.lastDrawMs >= 16) {
                    this.lastDrawMs = nowPan;
                    this.redraw(true);
                  }
                  this.scheduleSettle();
                  return;
                }
                if (vSafe !== 0) {
                  const factorRaw: number = Math.pow(0.994, vSafe);
                  const factor: number = Math.max(0.76, Math.min(1.32, factorRaw));
                  this.vp = zoomViewportAroundPoint(this.vp, this.vp.scale * factor, anchorX, anchorY);
                  const nowZ: number = Date.now();
                  if (nowZ - this.lastDrawMs >= 16) {
                    this.lastDrawMs = nowZ;
                    this.redraw(true);
                  }
                  this.scheduleSettle();
                }
              })

            Row({ space: 10 }) {
              Text(String(this.zoomPct) + '% · 触控板双指平移/捏合 · 滚轮缩放 · 点击文件/图片/音频/链接预览')
                .fontSize(10)
                .fontColor(ThemeStore.textSecondary(this.textLight))
              if (this.statusMsg !== '') {
                Text(this.statusMsg)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ThemeStore.accent(this.themeId))
              }
            }
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .margin({ left: 12, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
          }
          .layoutWeight(1)
          .width('100%')
        }
        .width('92%')
        .height('86%')
        .constraintSize({ maxWidth: 1060, maxHeight: 740 })
        .borderRadius(16)
        .clip(true)
        .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
        .backdropBlur(18)
        .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
        .shadow({ radius: 28, color: 'rgba(0, 0, 0, 0.34)', offsetY: 10 })
      }

      if (this.previewOpen) {
        BoardFilePreviewOverlay({
          fileRef: this.previewRef,
          previewText: this.previewText,
          loading: this.previewLoading,
          errorMsg: this.previewError,
          localPath: this.previewPath,
          onOpenExternal: (): void => {
            if (this.previewPath !== '') {
              NoteBoardFileService.openFileExternally(this.hostCtx(), this.previewPath, this.previewRef.name);
            }
          },
          onCreateExcerpt: (_excerptText: string): void => {
            this.previewOpen = false;
          },
          onClose: (): void => {
            this.previewOpen = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
