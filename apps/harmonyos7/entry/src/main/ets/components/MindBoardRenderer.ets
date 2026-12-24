/**
 * 无限思维画板 Canvas 2D 绘制辅助模块（主画布、缩略图、小地图共用）。
 * 严格兼容 ArkTS，所有字体使用 `vp` 单位对齐画布逻辑坐标。
 */
import {
  BOARD_EDGE_STYLE_DASHED,
  BOARD_EDGE_STYLE_STEP,
  BOARD_EDGE_STYLE_STRAIGHT,
  BOARD_NODE_KIND_CONTACT,
  BOARD_NODE_KIND_EXCERPT,
  BOARD_NODE_KIND_FILE,
  BOARD_NODE_KIND_LINK,
  BOARD_NODE_KIND_MAP,
  BOARD_NODE_KIND_TEXT,
  BOARD_NODE_SHAPE_DIAMOND,
  BOARD_NODE_SHAPE_NOTE,
  BOARD_NODE_SHAPE_PILL,
  BoardBounds,
  computeBoardBounds,
  computeEdgeGeometry,
  EdgeCurveGeometry,
  findBoardNodeById,
  isBoardImageName,
  MindBoardEdge,
  MindBoardNode,
  MindBoardViewport,
  normalizeBoardEdgeStyle,
  normalizeBoardNodeKind,
  normalizeBoardShape
} from '../model/NoteBoardModel';
import { formatFileSize } from '../model/FileWorkspace';
import { BoardImageThumb } from '../model/NoteBoardFileService';

export const PORT_BTN_RADIUS: number = 11;
export const RESIZE_HANDLE_SIZE: number = 16;

export function pathRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  rawR: number
): void {
  const r: number = Math.max(0, Math.min(rawR, Math.min(w, h) / 2));
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.lineTo(x + w - r, y);
  ctx.arcTo(x + w, y, x + w, y + r, r);
  ctx.lineTo(x + w, y + h - r);
  ctx.arcTo(x + w, y + h, x + w - r, y + h, r);
  ctx.lineTo(x + r, y + h);
  ctx.arcTo(x, y + h, x, y + h - r, r);
  ctx.lineTo(x, y + r);
  ctx.arcTo(x, y, x + r, y, r);
  ctx.closePath();
}

export function drawBoardDotGrid(
  ctx: CanvasRenderingContext2D,
  w: number,
  h: number,
  vp: MindBoardViewport,
  darkSurface: boolean
): void {
  if (vp.scale < 0.42) {
    return;
  }
  let stepWorld: number = 24;
  while (stepWorld * vp.scale < 14) {
    stepWorld *= 2;
  }
  const stepScreen: number = stepWorld * vp.scale;
  if (stepScreen < 10 || w <= 0 || h <= 0) {
    return;
  }
  let startX: number = vp.tx % stepScreen;
  if (startX < 0) startX += stepScreen;
  let startY: number = vp.ty % stepScreen;
  if (startY < 0) startY += stepScreen;

  ctx.save();
  ctx.fillStyle = darkSurface ? 'rgba(255, 255, 255, 0.11)' : 'rgba(0, 0, 0, 0.12)';
  const d: number = Math.max(1.6, Math.min(2.8, 2.1 * Math.sqrt(vp.scale)));
  const half: number = d / 2;
  for (let y: number = startY; y < h; y += stepScreen) {
    for (let x: number = startX; x < w; x += stepScreen) {
      ctx.fillRect(x - half, y - half, d, d);
    }
  }
  ctx.restore();
}

function drawArrowTip(
  ctx: CanvasRenderingContext2D,
  ex: number,
  ey: number,
  dx: number,
  dy: number,
  color: string,
  size: number
): void {
  const len: number = Math.sqrt(dx * dx + dy * dy);
  if (len <= 0.001) {
    return;
  }
  const ux: number = dx / len;
  const uy: number = dy / len;
  const px: number = -uy;
  const py: number = ux;
  ctx.save();
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.moveTo(ex, ey);
  ctx.lineTo(ex - ux * size + px * (size * 0.56), ey - uy * size + py * (size * 0.56));
  ctx.lineTo(ex - ux * size - px * (size * 0.56), ey - uy * size - py * (size * 0.56));
  ctx.closePath();
  ctx.fill();
  ctx.restore();
}

export function drawBoardEdgeCurve(
  ctx: CanvasRenderingContext2D,
  g: EdgeCurveGeometry,
  style: string,
  color: string,
  lineW: number,
  dashed: boolean
): void {
  ctx.save();
  ctx.strokeStyle = color;
  ctx.lineWidth = lineW;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  ctx.setLineDash(dashed || style === BOARD_EDGE_STYLE_DASHED ? [7, 5] : []);
  ctx.beginPath();
  ctx.moveTo(g.sx, g.sy);
  let adx: number = g.dx;
  let ady: number = g.dy;
  if (style === BOARD_EDGE_STYLE_STRAIGHT) {
    ctx.lineTo(g.ex, g.ey);
    adx = g.ex - g.sx;
    ady = g.ey - g.sy;
  } else if (style === BOARD_EDGE_STYLE_STEP) {
    if (g.isHorizontal) {
      const midX: number = (g.sx + g.ex) / 2;
      ctx.lineTo(midX, g.sy);
      ctx.lineTo(midX, g.ey);
      ctx.lineTo(g.ex, g.ey);
      adx = g.ex - midX;
      ady = 0;
    } else {
      const midY: number = (g.sy + g.ey) / 2;
      ctx.lineTo(g.sx, midY);
      ctx.lineTo(g.ex, midY);
      ctx.lineTo(g.ex, g.ey);
      adx = 0;
      ady = g.ey - midY;
    }
  } else {
    ctx.bezierCurveTo(g.c1x, g.c1y, g.c2x, g.c2y, g.ex, g.ey);
  }
  ctx.stroke();
  ctx.setLineDash([]);
  drawArrowTip(ctx, g.ex, g.ey, adx, ady, color, Math.max(6, lineW * 3.4));
  ctx.restore();
}

export function drawBoardEdge(
  ctx: CanvasRenderingContext2D,
  edge: MindBoardEdge,
  nodes: MindBoardNode[],
  selected: boolean,
  accentHex: string,
  darkSurface: boolean
): void {
  const from: MindBoardNode | null = findBoardNodeById(nodes, edge.from);
  const to: MindBoardNode | null = findBoardNodeById(nodes, edge.to);
  if (from === null || to === null) {
    return;
  }
  const g: EdgeCurveGeometry = computeEdgeGeometry(from, to);
  const style: string = normalizeBoardEdgeStyle(edge.style);
  const baseColor: string = (edge.color !== undefined && edge.color !== '')
    ? edge.color
    : (darkSurface ? 'rgba(255, 255, 255, 0.42)' : 'rgba(0, 0, 0, 0.34)');
  const strokeColor: string = selected ? accentHex : baseColor;
  drawBoardEdgeCurve(ctx, g, style, strokeColor, selected ? 2.8 : 1.9, false);

  if (edge.label !== undefined && edge.label.trim() !== '') {
    const labelText: string = edge.label.trim();
    ctx.save();
    ctx.font = '500 11vp sans-serif';
    const textW: number = ctx.measureText(labelText).width;
    const pw: number = textW + 14;
    const ph: number = 20;
    let lx: number = g.mx;
    let ly: number = g.my;
    if (style === BOARD_EDGE_STYLE_STRAIGHT) {
      lx = (g.sx + g.ex) / 2;
      ly = (g.sy + g.ey) / 2;
    }
    pathRoundedRect(ctx, lx - pw / 2, ly - ph / 2, pw, ph, 10);
    ctx.fillStyle = darkSurface ? 'rgba(24, 34, 30, 0.94)' : 'rgba(255, 255, 255, 0.94)';
    ctx.fill();
    ctx.lineWidth = selected ? 1.4 : 0.8;
    ctx.strokeStyle = strokeColor;
    ctx.stroke();
    ctx.fillStyle = darkSurface ? '#F2F4F3' : '#1D1D1F';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(labelText, lx, ly + 0.5);
    ctx.restore();
  }
}

const TEXT_WRAP_CACHE_LIMIT: number = 400;
const TEXT_WRAP_CACHE: Map<string, string[]> = new Map<string, string[]>();

function wrapTextLines(
  ctx: CanvasRenderingContext2D,
  rawText: string,
  maxW: number,
  maxLines: number
): string[] {
  const safeMaxW: number = Math.round(maxW);
  const cacheKey: string = ctx.font + '|' + String(safeMaxW) + '|' + String(maxLines) + '|' + rawText;
  const cached: string[] | undefined = TEXT_WRAP_CACHE.get(cacheKey);
  if (cached !== undefined) {
    return cached;
  }
  const out: string[] = [];
  const paragraphs: string[] = rawText.split('\n');
  let truncated: boolean = false;
  for (const para of paragraphs) {
    if (para === '') {
      out.push('');
      if (out.length >= maxLines) {
        truncated = true;
        break;
      }
      continue;
    }
    let line: string = '';
    for (let i = 0; i < para.length; i++) {
      const ch: string = para.charAt(i);
      const next: string = line + ch;
      if (line !== '' && ctx.measureText(next).width > maxW) {
        out.push(line);
        if (out.length >= maxLines) {
          const lastIdx: number = out.length - 1;
          out[lastIdx] = out[lastIdx].slice(0, Math.max(1, out[lastIdx].length - 1)) + '…';
          truncated = true;
          break;
        }
        line = ch;
      } else {
        line = next;
      }
    }
    if (truncated) {
      break;
    }
    out.push(line);
    if (out.length >= maxLines) {
      break;
    }
  }
  if (TEXT_WRAP_CACHE.size >= TEXT_WRAP_CACHE_LIMIT) {
    TEXT_WRAP_CACHE.clear();
  }
  TEXT_WRAP_CACHE.set(cacheKey, out);
  return out;
}

export function drawBoardNode(
  ctx: CanvasRenderingContext2D,
  node: MindBoardNode,
  selected: boolean,
  singleSelected: boolean,
  connectHighlight: boolean,
  accentHex: string,
  darkSurface: boolean,
  showHandles: boolean,
  imageThumbs?: Map<string, BoardImageThumb>,
  fastMode: boolean = false
): void {
  const kind: string = normalizeBoardNodeKind(node.kind);
  const shape: string = normalizeBoardShape(node.shape);
  const nodeColor: string = (node.color !== undefined && node.color !== '') ? node.color : accentHex;
  const x: number = node.x;
  const y: number = node.y;
  const w: number = node.w;
  const h: number = node.h;

  ctx.save();
  // 背景填充与形状
  const bgFill: string = kind === BOARD_NODE_KIND_EXCERPT
    ? (darkSurface ? 'rgba(38, 48, 44, 0.92)' : 'rgba(255, 252, 240, 0.96)')
    : (shape === BOARD_NODE_SHAPE_NOTE
      ? (darkSurface ? 'rgba(54, 48, 30, 0.90)' : 'rgba(255, 248, 210, 0.96)')
      : (darkSurface ? 'rgba(28, 38, 34, 0.92)' : 'rgba(255, 255, 255, 0.95)'));

  if (!fastMode) {
    if (selected || connectHighlight) {
      ctx.shadowColor = connectHighlight ? accentHex : 'rgba(0, 0, 0, 0.28)';
      ctx.shadowBlur = connectHighlight ? 14 : 12;
      ctx.shadowOffsetY = 3;
    } else {
      ctx.shadowColor = darkSurface ? 'rgba(0, 0, 0, 0.30)' : 'rgba(0, 0, 0, 0.10)';
      ctx.shadowBlur = 8;
      ctx.shadowOffsetY = 2;
    }
  }

  if (kind === BOARD_NODE_KIND_TEXT && shape === BOARD_NODE_SHAPE_DIAMOND) {
    ctx.beginPath();
    ctx.moveTo(x + w / 2, y);
    ctx.lineTo(x + w, y + h / 2);
    ctx.lineTo(x + w / 2, y + h);
    ctx.lineTo(x, y + h / 2);
    ctx.closePath();
    ctx.fillStyle = bgFill;
    ctx.fill();
    ctx.shadowColor = 'transparent';
    ctx.lineWidth = (selected || connectHighlight) ? 2.4 : 1.3;
    ctx.strokeStyle = (selected || connectHighlight) ? nodeColor : (darkSurface ? 'rgba(255,255,255,0.22)' : 'rgba(0,0,0,0.16)');
    ctx.stroke();
  } else {
    const r: number = (kind === BOARD_NODE_KIND_TEXT && shape === BOARD_NODE_SHAPE_PILL) ? (h / 2) : 12;
    pathRoundedRect(ctx, x, y, w, h, r);
    ctx.fillStyle = bgFill;
    ctx.fill();
    ctx.shadowColor = 'transparent';
    ctx.lineWidth = (selected || connectHighlight) ? 2.3 : 1.0;
    ctx.strokeStyle = (selected || connectHighlight)
      ? nodeColor
      : (darkSurface ? 'rgba(255, 255, 255, 0.16)' : 'rgba(0, 0, 0, 0.12)');
    ctx.stroke();

    // 左侧色条（借鉴 TaskGraph 视觉层次）
    if (shape !== BOARD_NODE_SHAPE_PILL) {
      pathRoundedRect(ctx, x + 2, y + 8, 3.5, Math.max(12, h - 16), 2);
      ctx.fillStyle = nodeColor;
      ctx.fill();
    }
  }

  // 内容绘制
  ctx.textBaseline = 'middle';
  const primaryText: string = darkSurface ? '#F5F7F6' : '#1D1D1F';
  const secondaryText: string = darkSurface ? 'rgba(245, 247, 246, 0.60)' : 'rgba(29, 29, 31, 0.56)';

  if (kind === BOARD_NODE_KIND_FILE) {
    const fileName: string = node.fileRef !== undefined ? node.fileRef.name : node.text;
    const fileMime: string = node.fileRef !== undefined ? node.fileRef.mime : '';
    const isImg: boolean = isBoardImageName(fileName, fileMime);
    const thumb: BoardImageThumb | undefined = (isImg && imageThumbs !== undefined && node.fileRef !== undefined)
      ? imageThumbs.get(node.fileRef.fileId)
      : undefined;
    if (isImg && h >= 100) {
      const imgPad: number = 10;
      const imgX: number = x + imgPad;
      const imgY: number = y + 9;
      const imgW: number = Math.max(40, w - imgPad * 2);
      const imgH: number = Math.max(40, h - 38);
      ctx.save();
      ctx.fillStyle = '#FFFFFF';
      if (fastMode) {
        // 交互拖拽/缩放期间跳过圆角 clip 蒙版与高阶插值，避免多图重绘掉帧；松手后 settle 恢复锐利圆角
        ctx.fillRect(imgX, imgY, imgW, imgH);
        ctx.imageSmoothingEnabled = false;
      } else {
        pathRoundedRect(ctx, imgX, imgY, imgW, imgH, 8);
        ctx.fill();
        ctx.clip();
        ctx.imageSmoothingEnabled = true;
      }
      if (thumb !== undefined && thumb.w > 0 && thumb.h > 0) {
        try {
          const fitScale: number = Math.min(imgW / thumb.w, imgH / thumb.h);
          const drawW: number = thumb.w * fitScale;
          const drawH: number = thumb.h * fitScale;
          const drawX: number = imgX + (imgW - drawW) / 2;
          const drawY: number = imgY + (imgH - drawH) / 2;
          ctx.drawImage(thumb.pm, drawX, drawY, drawW, drawH);
        } catch (_e) {
          ctx.fillStyle = '#6B7280';
          ctx.font = '11vp sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('图片', imgX + imgW / 2, imgY + imgH / 2);
        }
      } else {
        ctx.fillStyle = '#6B7280';
        ctx.font = '11vp sans-serif';
        ctx.textAlign = 'center';
        ctx.fillText('加载缩略图…', imgX + imgW / 2, imgY + imgH / 2);
      }
      ctx.restore();

      ctx.textAlign = 'left';
      ctx.fillStyle = primaryText;
      ctx.font = '500 11vp sans-serif';
      const titleLines: string[] = wrapTextLines(ctx, fileName, Math.max(40, w - 24), 1);
      ctx.fillText(titleLines[0] !== undefined ? titleLines[0] : fileName, x + 12, y + h - 15);
    } else {
      pathRoundedRect(ctx, x + 13, y + (h - 32) / 2, 30, 32, 7);
      ctx.fillStyle = darkSurface ? 'rgba(255, 255, 255, 0.10)' : 'rgba(0, 0, 0, 0.06)';
      ctx.fill();
      ctx.fillStyle = nodeColor;
      ctx.font = 'bold 9vp sans-serif';
      ctx.textAlign = 'center';
      const dotIdx: number = fileName.lastIndexOf('.');
      const extBadge: string = (dotIdx >= 0 && dotIdx < fileName.length - 1)
        ? fileName.substring(dotIdx + 1).toUpperCase().slice(0, 4)
        : 'FILE';
      ctx.fillText(extBadge, x + 28, y + h / 2 + 0.5);

      ctx.textAlign = 'left';
      ctx.fillStyle = primaryText;
      ctx.font = '500 12vp sans-serif';
      const titleLines: string[] = wrapTextLines(ctx, fileName, Math.max(40, w - 62), 1);
      ctx.fillText(titleLines[0] !== undefined ? titleLines[0] : fileName, x + 51, y + h / 2 - 8);
      ctx.fillStyle = secondaryText;
      ctx.font = '10vp sans-serif';
      const sizeStr: string = node.fileRef !== undefined && node.fileRef.size > 0
        ? formatFileSize(node.fileRef.size)
        : '文件引用';
      ctx.fillText(sizeStr + ' · 双击打开', x + 51, y + h / 2 + 10);
    }
  } else if (kind === BOARD_NODE_KIND_LINK) {
    pathRoundedRect(ctx, x + 13, y + (h - 32) / 2, 30, 32, 8);
    ctx.fillStyle = darkSurface ? 'rgba(96, 165, 250, 0.18)' : 'rgba(37, 99, 235, 0.12)';
    ctx.fill();
    ctx.fillStyle = '#3B82F6';
    ctx.font = 'bold 10vp sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText('WEB', x + 28, y + h / 2 + 0.5);

    const linkTitle: string = (node.linkRef !== undefined && node.linkRef.title !== undefined && node.linkRef.title !== '')
      ? node.linkRef.title
      : node.text;
    const linkUrl: string = node.linkRef !== undefined ? node.linkRef.url : '';
    ctx.textAlign = 'left';
    ctx.fillStyle = primaryText;
    ctx.font = '500 12vp sans-serif';
    const lt: string[] = wrapTextLines(ctx, linkTitle, Math.max(40, w - 62), 1);
    ctx.fillText(lt[0] !== undefined ? lt[0] : linkTitle, x + 51, y + h / 2 - 8);
    ctx.fillStyle = secondaryText;
    ctx.font = '10vp sans-serif';
    const lu: string[] = wrapTextLines(ctx, linkUrl !== '' ? linkUrl : '双击打开网页', Math.max(40, w - 62), 1);
    ctx.fillText(lu[0] !== undefined ? lu[0] : '双击打开网页', x + 51, y + h / 2 + 10);
  } else if (kind === BOARD_NODE_KIND_MAP) {
    pathRoundedRect(ctx, x + 13, y + (h - 32) / 2, 30, 32, 8);
    ctx.fillStyle = darkSurface ? 'rgba(52, 211, 153, 0.18)' : 'rgba(22, 163, 74, 0.12)';
    ctx.fill();
    ctx.fillStyle = '#10B981';
    ctx.font = 'bold 10vp sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText('导航', x + 28, y + h / 2 + 0.5);

    const mapTitle: string = node.mapRef !== undefined ? node.mapRef.label : node.text;
    const mapAddr: string = (node.mapRef !== undefined && node.mapRef.address !== undefined) ? node.mapRef.address : '';
    ctx.textAlign = 'left';
    ctx.fillStyle = primaryText;
    ctx.font = '500 12vp sans-serif';
    const mt: string[] = wrapTextLines(ctx, mapTitle, Math.max(40, w - 62), 1);
    ctx.fillText(mt[0] !== undefined ? mt[0] : mapTitle, x + 51, y + h / 2 - 8);
    ctx.fillStyle = secondaryText;
    ctx.font = '10vp sans-serif';
    const ma: string[] = wrapTextLines(ctx, mapAddr !== '' ? mapAddr : '双击打开地图', Math.max(40, w - 62), 1);
    ctx.fillText(ma[0] !== undefined ? ma[0] : '双击打开地图', x + 51, y + h / 2 + 10);
  } else if (kind === BOARD_NODE_KIND_CONTACT) {
    const cname: string = node.contactRef !== undefined ? node.contactRef.name : node.text;
    const ctitle: string = (node.contactRef !== undefined && node.contactRef.title !== undefined && node.contactRef.title !== '')
      ? node.contactRef.title
      : '项目关系人';
    ctx.beginPath();
    ctx.arc(x + 28, y + h / 2, 15, 0, Math.PI * 2);
    ctx.fillStyle = nodeColor;
    ctx.fill();
    ctx.fillStyle = darkSurface ? '#0F1512' : '#FFFFFF';
    ctx.font = 'bold 12vp sans-serif';
    ctx.textAlign = 'center';
    ctx.fillText(cname.slice(0, 1), x + 28, y + h / 2 + 0.5);

    ctx.textAlign = 'left';
    ctx.fillStyle = primaryText;
    ctx.font = '500 13vp sans-serif';
    const cn: string[] = wrapTextLines(ctx, cname, Math.max(40, w - 62), 1);
    ctx.fillText(cn[0] !== undefined ? cn[0] : cname, x + 51, y + h / 2 - 8);
    ctx.fillStyle = secondaryText;
    ctx.font = '10vp sans-serif';
    const ct: string[] = wrapTextLines(ctx, ctitle, Math.max(40, w - 62), 1);
    ctx.fillText(ct[0] !== undefined ? ct[0] : ctitle, x + 51, y + h / 2 + 10);
  } else if (kind === BOARD_NODE_KIND_EXCERPT) {
    ctx.textAlign = 'left';
    ctx.fillStyle = primaryText;
    ctx.font = '12vp sans-serif';
    const maxTextLines: number = Math.max(1, Math.floor((h - 38) / 18));
    const lines: string[] = wrapTextLines(ctx, node.text, Math.max(40, w - 26), maxTextLines);
    const startY: number = y + 20;
    for (let i = 0; i < lines.length; i++) {
      ctx.fillText(lines[i], x + 14, startY + i * 18);
    }
    ctx.fillStyle = nodeColor;
    ctx.font = '500 10vp sans-serif';
    const srcName: string = node.excerpt !== undefined ? node.excerpt.sourceName : '节选';
    const srcLines: string[] = wrapTextLines(ctx, '↳ ' + srcName, Math.max(40, w - 26), 1);
    ctx.fillText(srcLines[0] !== undefined ? srcLines[0] : '↳ 节选', x + 14, y + h - 12);
  } else {
    const isDiamond: boolean = shape === BOARD_NODE_SHAPE_DIAMOND;
    ctx.font = '500 13vp sans-serif';
    const maxTextW: number = Math.max(40, isDiamond ? (w * 0.56) : (w - 28));
    const maxLines: number = Math.max(1, Math.floor((h - 18) / 19));
    const labelStr: string = node.text.trim() === '' ? '双击或右键编辑' : node.text;
    const lines: string[] = wrapTextLines(ctx, labelStr, maxTextW, maxLines);
    ctx.fillStyle = node.text.trim() === '' ? secondaryText : primaryText;
    ctx.textAlign = isDiamond || shape === BOARD_NODE_SHAPE_PILL ? 'center' : 'left';
    const lineH: number = 19;
    const totalH: number = lines.length * lineH;
    const firstY: number = y + (h - totalH) / 2 + lineH / 2;
    const tx: number = (isDiamond || shape === BOARD_NODE_SHAPE_PILL) ? (x + w / 2) : (x + 14);
    for (let i = 0; i < lines.length; i++) {
      ctx.fillText(lines[i], tx, firstY + i * lineH);
    }
  }

  // 单选节点：右侧一键「+」子节点端口 + 右下角缩放把手
  if (showHandles && singleSelected) {
    const px: number = x + w + PORT_BTN_RADIUS + 4;
    const py: number = y + h / 2;
    ctx.beginPath();
    ctx.arc(px, py, PORT_BTN_RADIUS, 0, Math.PI * 2);
    ctx.fillStyle = nodeColor;
    ctx.fill();
    ctx.strokeStyle = darkSurface ? '#141A18' : '#FFFFFF';
    ctx.lineWidth = 1.6;
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(px - 4, py);
    ctx.lineTo(px + 4, py);
    ctx.moveTo(px, py - 4);
    ctx.lineTo(px, py + 4);
    ctx.stroke();

    // 缩放角标（文字/节选/链接/地图/联系人与图片卡片均支持自由拖拽缩放）
    const isImgCard: boolean = kind === BOARD_NODE_KIND_FILE && node.fileRef !== undefined
      && isBoardImageName(node.fileRef.name, node.fileRef.mime);
    if (kind !== BOARD_NODE_KIND_FILE || isImgCard) {
      ctx.strokeStyle = nodeColor;
      ctx.lineWidth = 1.8;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(x + w - 10, y + h - 4);
      ctx.lineTo(x + w - 4, y + h - 10);
      ctx.moveTo(x + w - 6, y + h - 4);
      ctx.lineTo(x + w - 4, y + h - 6);
      ctx.stroke();
    }
  }

  ctx.restore();
}

export function drawBoardMiniMap(
  ctx: CanvasRenderingContext2D,
  mw: number,
  mh: number,
  nodes: MindBoardNode[],
  viewW: number,
  viewH: number,
  vp: MindBoardViewport,
  accentHex: string,
  darkSurface: boolean
): void {
  ctx.clearRect(0, 0, mw, mh);
  if (nodes.length === 0 || mw <= 0 || mh <= 0) {
    return;
  }
  const bounds: BoardBounds | null = computeBoardBounds(nodes);
  if (bounds === null) {
    return;
  }
  const pad: number = 8;
  const availW: number = Math.max(10, mw - pad * 2);
  const availH: number = Math.max(10, mh - pad * 2);
  const scale: number = Math.min(availW / (bounds.width + 80), availH / (bounds.height + 80));
  const offX: number = pad + (availW - bounds.width * scale) / 2 - bounds.minX * scale;
  const offY: number = pad + (availH - bounds.height * scale) / 2 - bounds.minY * scale;

  ctx.save();
  for (const n of nodes) {
    const rx: number = n.x * scale + offX;
    const ry: number = n.y * scale + offY;
    const rw: number = Math.max(4, n.w * scale);
    const rh: number = Math.max(3, n.h * scale);
    ctx.fillStyle = (n.color !== undefined && n.color !== '')
      ? n.color
      : (darkSurface ? 'rgba(255,255,255,0.45)' : 'rgba(0,0,0,0.32)');
    pathRoundedRect(ctx, rx, ry, rw, rh, 1.5);
    ctx.fill();
  }
  if (viewW > 0 && viewH > 0) {
    const worldLeft: number = -vp.tx / vp.scale;
    const worldTop: number = -vp.ty / vp.scale;
    const worldW: number = viewW / vp.scale;
    const worldH: number = viewH / vp.scale;
    ctx.strokeStyle = accentHex;
    ctx.lineWidth = 1.2;
    ctx.strokeRect(
      worldLeft * scale + offX,
      worldTop * scale + offY,
      worldW * scale,
      worldH * scale
    );
  }
  ctx.restore();
}
