/**
 * 无限思维画板（阶段 3）数据模型、canvasData 编解码、几何命中检测、
 * 文件引用/节选节点、树形自动排版、框选/子图打包与 Markdown 大纲导出。
 *
 * 设计约束：
 * - 复用既有 `canvasData.nodes` / `canvasData.edges` / `canvasData.viewport` 字段，零后端改动；
 * - 与 `richText` / `todos` / `strokes` / `sketchBg` / `attachments` 完整双向共存；
 * - 文件节点只存轻量 `fileRef` 元数据，不内联文件本体（避免触碰 512KB 上限）；
 * - 严格兼容 ArkTS（无 any、无 indexed signatures、无 untyped object literals）。
 */
import {
  CanvasDataContainer,
  hasExtraCanvasFields,
  normalizeHexColor,
  parseCanvasContainer
} from './NoteRichText';

export const BOARD_NODE_KIND_TEXT: string = 'text';
export const BOARD_NODE_KIND_FILE: string = 'file';
export const BOARD_NODE_KIND_EXCERPT: string = 'excerpt';
export const BOARD_NODE_KIND_LINK: string = 'link';
export const BOARD_NODE_KIND_MAP: string = 'map';
export const BOARD_NODE_KIND_CONTACT: string = 'contact';

export const BOARD_NODE_SHAPE_CARD: string = 'card';
export const BOARD_NODE_SHAPE_PILL: string = 'pill';
export const BOARD_NODE_SHAPE_NOTE: string = 'note';
export const BOARD_NODE_SHAPE_DIAMOND: string = 'diamond';

export const BOARD_EDGE_STYLE_CURVE: string = 'curve';
export const BOARD_EDGE_STYLE_STEP: string = 'step';
export const BOARD_EDGE_STYLE_STRAIGHT: string = 'straight';
export const BOARD_EDGE_STYLE_DASHED: string = 'dashed';

export const BOARD_PACK_FORMAT: string = 'gnx-board-pack';
export const BOARD_PACK_VERSION: number = 1;
export const BOARD_PACK_EXT: string = '.gnxboard.json';

export const BOARD_DEFAULT_NODE_W: number = 176;
export const BOARD_DEFAULT_NODE_H: number = 56;
export const BOARD_FILE_NODE_W: number = 212;
export const BOARD_FILE_NODE_H: number = 68;
export const BOARD_IMAGE_NODE_W: number = 208;
export const BOARD_IMAGE_NODE_H: number = 148;
export const BOARD_LINK_NODE_W: number = 212;
export const BOARD_LINK_NODE_H: number = 68;
export const BOARD_MAP_NODE_W: number = 204;
export const BOARD_MAP_NODE_H: number = 68;
export const BOARD_CONTACT_NODE_W: number = 196;
export const BOARD_CONTACT_NODE_H: number = 66;
export const BOARD_EXCERPT_NODE_W: number = 236;
export const BOARD_MIN_NODE_W: number = 104;
export const BOARD_MAX_NODE_W: number = 420;
export const BOARD_MIN_NODE_H: number = 42;
export const BOARD_MAX_NODE_H: number = 320;
export const BOARD_MIN_IMAGE_W: number = 120;
export const BOARD_MAX_IMAGE_W: number = 840;
export const BOARD_MIN_IMAGE_H: number = 104;
export const BOARD_MAX_IMAGE_H: number = 680;
export const BOARD_MAX_TEXT_CHARS: number = 800;
export const BOARD_MAX_EDGE_LABEL_CHARS: number = 40;
export const BOARD_MIN_SCALE: number = 0.25;
export const BOARD_MAX_SCALE: number = 3.0;
export const BOARD_GRID_SNAP_STEP: number = 20;
export const BOARD_MAX_CANVAS_BYTES: number = 480 * 1024;
export const BOARD_MAX_NODES: number = 200;

export const BOARD_PRESET_COLORS_DARK: string[] = [
  '',
  '#34D399',
  '#60A5FA',
  '#FBBF24',
  '#F87171',
  '#C084FC',
  '#F472B6'
];

export const BOARD_PRESET_COLORS_LIGHT: string[] = [
  '',
  '#16A34A',
  '#2563EB',
  '#D97706',
  '#E03E3E',
  '#7C3AED',
  '#DB2777'
];

export interface MindBoardFileRef {
  fileId: string;
  name: string;
  mime: string;
  size: number;
  sha256?: string;
}

export interface MindBoardExcerptRef {
  sourceFileId: string;
  sourceName: string;
  sourceMime?: string;
  text: string;
}

export interface MindBoardLinkRef {
  url: string;
  title?: string;
}

export interface MindBoardMapRef {
  label: string;
  address?: string;
}

export interface MindBoardContactRef {
  contactId?: string;
  name: string;
  title?: string;
  note?: string;
}

export interface MindBoardNode {
  id: string;
  kind?: string; // 'text' | 'file' | 'excerpt' | 'link' | 'map' | 'contact'
  text: string;
  x: number;
  y: number;
  w: number;
  h: number;
  color?: string;
  shape?: string; // 'card' | 'pill' | 'note' | 'diamond'
  fileRef?: MindBoardFileRef;
  excerpt?: MindBoardExcerptRef;
  linkRef?: MindBoardLinkRef;
  mapRef?: MindBoardMapRef;
  contactRef?: MindBoardContactRef;
}

export interface MindBoardEdge {
  id: string;
  from: string;
  to: string;
  label?: string;
  color?: string;
  style?: string; // 'curve' | 'step' | 'straight' | 'dashed'
}

export interface MindBoardViewport {
  tx: number;
  ty: number;
  scale: number;
}

export interface MindBoardDocument {
  nodes: MindBoardNode[];
  edges: MindBoardEdge[];
  viewport: MindBoardViewport;
}

export interface MindBoardPack {
  format: string;
  v: number;
  title: string;
  createdAt: string;
  nodes: MindBoardNode[];
  edges: MindBoardEdge[];
  fileRefs: MindBoardFileRef[];
}

export interface MergedSubgraphResult {
  nodes: MindBoardNode[];
  edges: MindBoardEdge[];
  addedNodeIds: string[];
  addedEdgeIds: string[];
}

export interface BoardBounds {
  minX: number;
  minY: number;
  maxX: number;
  maxY: number;
  width: number;
  height: number;
}

export interface BoardPoint {
  x: number;
  y: number;
}

export interface EdgeCurveGeometry {
  sx: number;
  sy: number;
  ex: number;
  ey: number;
  c1x: number;
  c1y: number;
  c2x: number;
  c2y: number;
  mx: number;
  my: number;
  dx: number;
  dy: number;
  isHorizontal: boolean;
}

interface RawFileRef {
  fileId?: string;
  name?: string;
  mime?: string;
  size?: number;
  sha256?: string;
}

interface RawExcerptRef {
  sourceFileId?: string;
  sourceName?: string;
  sourceMime?: string;
  text?: string;
}

interface RawLinkRef {
  url?: string;
  title?: string;
}

interface RawMapRef {
  label?: string;
  address?: string;
}

interface RawContactRef {
  contactId?: string;
  name?: string;
  title?: string;
  note?: string;
}

interface RawBoardNode {
  id?: string;
  kind?: string;
  text?: string;
  x?: number;
  y?: number;
  w?: number;
  h?: number;
  color?: string;
  shape?: string;
  fileRef?: RawFileRef;
  excerpt?: RawExcerptRef;
  linkRef?: RawLinkRef;
  mapRef?: RawMapRef;
  contactRef?: RawContactRef;
}

interface RawBoardEdge {
  id?: string;
  from?: string;
  to?: string;
  label?: string;
  color?: string;
  style?: string;
}

interface RawBoardViewport {
  tx?: number;
  ty?: number;
  scale?: number;
}

interface RawBoardPack {
  format?: string;
  v?: number;
  title?: string;
  createdAt?: string;
  nodes?: Object[];
  edges?: Object[];
  fileRefs?: Object[];
}

interface IdMapEntry {
  oldId: string;
  newId: string;
}

interface LayoutSizeEntry {
  id: string;
  subtreeH: number;
}

interface LayoutPosEntry {
  id: string;
  x: number;
  y: number;
}

interface ChildListEntry {
  parentId: string;
  children: string[];
}

let boardNodeSeq: number = 0;
let boardEdgeSeq: number = 0;

export function roundBoardNum(v: number): number {
  if (isNaN(v) || !isFinite(v)) {
    return 0;
  }
  return Math.round(v * 10) / 10;
}

export function snapBoardCoord(v: number, enabled: boolean, gridStep: number = BOARD_GRID_SNAP_STEP): number {
  if (!enabled || gridStep <= 1) {
    return roundBoardNum(v);
  }
  return roundBoardNum(Math.round(v / gridStep) * gridStep);
}

export function clampBoardScale(rawScale: number): number {
  if (isNaN(rawScale) || !isFinite(rawScale) || rawScale <= 0) {
    return 1.0;
  }
  const clamped: number = Math.max(BOARD_MIN_SCALE, Math.min(BOARD_MAX_SCALE, rawScale));
  return Math.round(clamped * 1000) / 1000;
}

export function isBoardImageName(name: string, mime: string = ''): boolean {
  const lowerMime: string = mime.trim().toLowerCase();
  if (lowerMime.startsWith('image/')) {
    return true;
  }
  const lower: string = name.trim().toLowerCase();
  return lower.endsWith('.png')
    || lower.endsWith('.jpg')
    || lower.endsWith('.jpeg')
    || lower.endsWith('.webp')
    || lower.endsWith('.gif')
    || lower.endsWith('.bmp')
    || lower.endsWith('.heic');
}

export function normalizeBoardUrl(raw: string): string {
  const trimmed: string = raw.trim();
  if (trimmed === '') {
    return '';
  }
  const lower: string = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return trimmed;
  }
  return 'https://' + trimmed;
}

export function normalizeBoardNodeKind(raw: string | undefined): string {
  if (raw === BOARD_NODE_KIND_FILE
    || raw === BOARD_NODE_KIND_EXCERPT
    || raw === BOARD_NODE_KIND_LINK
    || raw === BOARD_NODE_KIND_MAP
    || raw === BOARD_NODE_KIND_CONTACT) {
    return raw;
  }
  return BOARD_NODE_KIND_TEXT;
}

export function normalizeBoardShape(raw: string | undefined): string {
  if (raw === BOARD_NODE_SHAPE_PILL
    || raw === BOARD_NODE_SHAPE_NOTE
    || raw === BOARD_NODE_SHAPE_DIAMOND) {
    return raw;
  }
  return BOARD_NODE_SHAPE_CARD;
}

export function normalizeBoardEdgeStyle(raw: string | undefined): string {
  if (raw === BOARD_EDGE_STYLE_STEP
    || raw === BOARD_EDGE_STYLE_STRAIGHT
    || raw === BOARD_EDGE_STYLE_DASHED) {
    return raw;
  }
  return BOARD_EDGE_STYLE_CURVE;
}

export function boardShapeLabel(shape: string | undefined): string {
  if (shape === BOARD_NODE_SHAPE_PILL) return '胶囊';
  if (shape === BOARD_NODE_SHAPE_NOTE) return '便签';
  if (shape === BOARD_NODE_SHAPE_DIAMOND) return '菱形';
  return '卡片';
}

export function boardEdgeStyleLabel(style: string | undefined): string {
  if (style === BOARD_EDGE_STYLE_STEP) return '折线';
  if (style === BOARD_EDGE_STYLE_STRAIGHT) return '直线';
  if (style === BOARD_EDGE_STYLE_DASHED) return '虚线';
  return '曲线';
}

export function defaultBoardViewport(): MindBoardViewport {
  return { tx: 0, ty: 0, scale: 1.0 };
}

export function normalizeBoardViewport(raw: Object | undefined): MindBoardViewport {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return defaultBoardViewport();
  }
  const rv: RawBoardViewport = raw as RawBoardViewport;
  return {
    tx: typeof rv.tx === 'number' ? roundBoardNum(rv.tx) : 0,
    ty: typeof rv.ty === 'number' ? roundBoardNum(rv.ty) : 0,
    scale: typeof rv.scale === 'number' ? clampBoardScale(rv.scale) : 1.0
  };
}

function normalizeFileRef(raw: RawFileRef | undefined): MindBoardFileRef | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return undefined;
  }
  const fileId: string = typeof raw.fileId === 'string' ? raw.fileId.trim() : '';
  const name: string = typeof raw.name === 'string' ? raw.name.trim() : '';
  if (fileId === '' || name === '') {
    return undefined;
  }
  const ref: MindBoardFileRef = {
    fileId: fileId,
    name: name.slice(0, 180),
    mime: typeof raw.mime === 'string' ? raw.mime.trim().slice(0, 120) : '',
    size: (typeof raw.size === 'number' && !isNaN(raw.size) && raw.size >= 0) ? Math.round(raw.size) : 0
  };
  if (typeof raw.sha256 === 'string' && raw.sha256.trim() !== '') {
    ref.sha256 = raw.sha256.trim().slice(0, 80);
  }
  return ref;
}

function normalizeExcerptRef(raw: RawExcerptRef | undefined): MindBoardExcerptRef | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return undefined;
  }
  const sourceFileId: string = typeof raw.sourceFileId === 'string' ? raw.sourceFileId.trim() : '';
  const sourceName: string = typeof raw.sourceName === 'string' ? raw.sourceName.trim() : '';
  const text: string = typeof raw.text === 'string' ? raw.text.slice(0, BOARD_MAX_TEXT_CHARS) : '';
  if (sourceName === '' && text.trim() === '') {
    return undefined;
  }
  const ref: MindBoardExcerptRef = {
    sourceFileId: sourceFileId,
    sourceName: sourceName.slice(0, 180),
    text: text
  };
  if (typeof raw.sourceMime === 'string' && raw.sourceMime.trim() !== '') {
    ref.sourceMime = raw.sourceMime.trim().slice(0, 120);
  }
  return ref;
}

function cloneFileRef(src: MindBoardFileRef): MindBoardFileRef {
  const out: MindBoardFileRef = {
    fileId: src.fileId,
    name: src.name,
    mime: src.mime,
    size: src.size
  };
  if (src.sha256 !== undefined && src.sha256 !== '') {
    out.sha256 = src.sha256;
  }
  return out;
}

function cloneExcerptRef(src: MindBoardExcerptRef): MindBoardExcerptRef {
  const out: MindBoardExcerptRef = {
    sourceFileId: src.sourceFileId,
    sourceName: src.sourceName,
    text: src.text
  };
  if (src.sourceMime !== undefined && src.sourceMime !== '') {
    out.sourceMime = src.sourceMime;
  }
  return out;
}

function normalizeLinkRef(raw: RawLinkRef | undefined): MindBoardLinkRef | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return undefined;
  }
  const url: string = typeof raw.url === 'string' ? normalizeBoardUrl(raw.url) : '';
  if (url === '') {
    return undefined;
  }
  const ref: MindBoardLinkRef = { url: url.slice(0, 500) };
  if (typeof raw.title === 'string' && raw.title.trim() !== '') {
    ref.title = raw.title.trim().slice(0, 140);
  }
  return ref;
}

function cloneLinkRef(src: MindBoardLinkRef): MindBoardLinkRef {
  const out: MindBoardLinkRef = { url: src.url };
  if (src.title !== undefined && src.title !== '') {
    out.title = src.title;
  }
  return out;
}

function normalizeMapRef(raw: RawMapRef | undefined): MindBoardMapRef | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return undefined;
  }
  const label: string = typeof raw.label === 'string' ? raw.label.trim() : '';
  const address: string = typeof raw.address === 'string' ? raw.address.trim() : '';
  if (label === '' && address === '') {
    return undefined;
  }
  const ref: MindBoardMapRef = {
    label: (label !== '' ? label : address).slice(0, 120)
  };
  if (address !== '') {
    ref.address = address.slice(0, 200);
  }
  return ref;
}

function cloneMapRef(src: MindBoardMapRef): MindBoardMapRef {
  const out: MindBoardMapRef = { label: src.label };
  if (src.address !== undefined && src.address !== '') {
    out.address = src.address;
  }
  return out;
}

function normalizeContactRef(raw: RawContactRef | undefined): MindBoardContactRef | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return undefined;
  }
  const name: string = typeof raw.name === 'string' ? raw.name.trim() : '';
  if (name === '') {
    return undefined;
  }
  const ref: MindBoardContactRef = { name: name.slice(0, 80) };
  if (typeof raw.contactId === 'string' && raw.contactId.trim() !== '') {
    ref.contactId = raw.contactId.trim().slice(0, 80);
  }
  if (typeof raw.title === 'string' && raw.title.trim() !== '') {
    ref.title = raw.title.trim().slice(0, 80);
  }
  if (typeof raw.note === 'string' && raw.note.trim() !== '') {
    ref.note = raw.note.trim().slice(0, 160);
  }
  return ref;
}

function cloneContactRef(src: MindBoardContactRef): MindBoardContactRef {
  const out: MindBoardContactRef = { name: src.name };
  if (src.contactId !== undefined && src.contactId !== '') {
    out.contactId = src.contactId;
  }
  if (src.title !== undefined && src.title !== '') {
    out.title = src.title;
  }
  if (src.note !== undefined && src.note !== '') {
    out.note = src.note;
  }
  return out;
}

/**
 * 估算节点内容在指定宽度下的合适高度（兼容文本、文件卡、节选引用卡与菱形）。
 */
export function autoEstimateNodeHeight(
  text: string,
  width: number = BOARD_DEFAULT_NODE_W,
  kind: string = BOARD_NODE_KIND_TEXT,
  shape: string = BOARD_NODE_SHAPE_CARD
): number {
  if (kind === BOARD_NODE_KIND_FILE) {
    return BOARD_FILE_NODE_H;
  }
  if (kind === BOARD_NODE_KIND_LINK) {
    return BOARD_LINK_NODE_H;
  }
  if (kind === BOARD_NODE_KIND_MAP) {
    return BOARD_MAP_NODE_H;
  }
  if (kind === BOARD_NODE_KIND_CONTACT) {
    return BOARD_CONTACT_NODE_H;
  }
  const safeW: number = Math.max(BOARD_MIN_NODE_W, Math.min(BOARD_MAX_NODE_W, width));
  const innerW: number = Math.max(64, shape === BOARD_NODE_SHAPE_DIAMOND ? (safeW * 0.56) : (safeW - 30));
  const charsPerLine: number = Math.max(5, Math.floor(innerW / 13.5));
  const lines: string[] = text.split('\n');
  let visualLines: number = 0;
  for (const line of lines) {
    let units: number = 0;
    for (let i = 0; i < line.length; i++) {
      const code: number = line.charCodeAt(i);
      units += code > 0x7F ? 1.0 : 0.56;
    }
    const wrapped: number = units <= 0 ? 1 : Math.ceil(units / charsPerLine);
    visualLines += Math.max(1, wrapped);
  }
  let est: number = 28 + visualLines * 20;
  if (kind === BOARD_NODE_KIND_EXCERPT) {
    est += 22; // 预留底部来源引用条空间
  }
  if (shape === BOARD_NODE_SHAPE_DIAMOND) {
    est = Math.max(88, Math.round(est * 1.35));
  }
  return Math.max(BOARD_MIN_NODE_H, Math.min(BOARD_MAX_NODE_H, Math.round(est)));
}

export function newBoardNode(
  text: string,
  x: number,
  y: number,
  color: string = '',
  shape: string = BOARD_NODE_SHAPE_CARD,
  width: number = BOARD_DEFAULT_NODE_W
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanText: string = text.slice(0, BOARD_MAX_TEXT_CHARS);
  const normShape: string = normalizeBoardShape(shape);
  const safeW: number = Math.max(BOARD_MIN_NODE_W, Math.min(BOARD_MAX_NODE_W, roundBoardNum(width)));
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    text: cleanText,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: safeW,
    h: autoEstimateNodeHeight(cleanText, safeW, BOARD_NODE_KIND_TEXT, normShape)
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  if (normShape !== BOARD_NODE_SHAPE_CARD) {
    node.shape = normShape;
  }
  return node;
}

export function newFileBoardNode(
  fileRef: MindBoardFileRef,
  x: number,
  y: number,
  color: string = ''
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanRef: MindBoardFileRef = cloneFileRef(fileRef);
  const isImg: boolean = isBoardImageName(cleanRef.name, cleanRef.mime);
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    kind: BOARD_NODE_KIND_FILE,
    text: cleanRef.name,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: isImg ? BOARD_IMAGE_NODE_W : BOARD_FILE_NODE_W,
    h: isImg ? BOARD_IMAGE_NODE_H : BOARD_FILE_NODE_H,
    fileRef: cleanRef
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  return node;
}

export function newLinkBoardNode(
  linkRef: MindBoardLinkRef,
  x: number,
  y: number,
  color: string = ''
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanUrl: string = normalizeBoardUrl(linkRef.url);
  const titleStr: string = (linkRef.title !== undefined && linkRef.title.trim() !== '')
    ? linkRef.title.trim().slice(0, 140)
    : cleanUrl;
  const cleanRef: MindBoardLinkRef = { url: cleanUrl.slice(0, 500) };
  if (linkRef.title !== undefined && linkRef.title.trim() !== '') {
    cleanRef.title = linkRef.title.trim().slice(0, 140);
  }
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    kind: BOARD_NODE_KIND_LINK,
    text: titleStr,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: BOARD_LINK_NODE_W,
    h: BOARD_LINK_NODE_H,
    linkRef: cleanRef
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  return node;
}

export function newMapBoardNode(
  mapRef: MindBoardMapRef,
  x: number,
  y: number,
  color: string = ''
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanLabel: string = mapRef.label.trim() !== ''
    ? mapRef.label.trim().slice(0, 120)
    : (mapRef.address !== undefined ? mapRef.address.trim().slice(0, 120) : '地图地点');
  const cleanRef: MindBoardMapRef = { label: cleanLabel };
  if (mapRef.address !== undefined && mapRef.address.trim() !== '') {
    cleanRef.address = mapRef.address.trim().slice(0, 200);
  }
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    kind: BOARD_NODE_KIND_MAP,
    text: cleanLabel,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: BOARD_MAP_NODE_W,
    h: BOARD_MAP_NODE_H,
    mapRef: cleanRef
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  return node;
}

export function newContactBoardNode(
  contactRef: MindBoardContactRef,
  x: number,
  y: number,
  color: string = ''
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanRef: MindBoardContactRef = cloneContactRef({
    contactId: contactRef.contactId,
    name: contactRef.name.trim() !== '' ? contactRef.name.trim().slice(0, 80) : '联系人',
    title: contactRef.title,
    note: contactRef.note
  });
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    kind: BOARD_NODE_KIND_CONTACT,
    text: cleanRef.name,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: BOARD_CONTACT_NODE_W,
    h: BOARD_CONTACT_NODE_H,
    contactRef: cleanRef
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  return node;
}

export function newExcerptBoardNode(
  excerpt: MindBoardExcerptRef,
  x: number,
  y: number,
  color: string = ''
): MindBoardNode {
  boardNodeSeq += 1;
  const cleanText: string = excerpt.text.trim().slice(0, BOARD_MAX_TEXT_CHARS);
  const cleanExcerpt: MindBoardExcerptRef = {
    sourceFileId: excerpt.sourceFileId.trim(),
    sourceName: excerpt.sourceName.trim().slice(0, 180),
    text: cleanText
  };
  if (excerpt.sourceMime !== undefined && excerpt.sourceMime.trim() !== '') {
    cleanExcerpt.sourceMime = excerpt.sourceMime.trim().slice(0, 120);
  }
  const node: MindBoardNode = {
    id: 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36),
    kind: BOARD_NODE_KIND_EXCERPT,
    text: cleanText,
    x: roundBoardNum(x),
    y: roundBoardNum(y),
    w: BOARD_EXCERPT_NODE_W,
    h: autoEstimateNodeHeight(cleanText, BOARD_EXCERPT_NODE_W, BOARD_NODE_KIND_EXCERPT, BOARD_NODE_SHAPE_CARD),
    excerpt: cleanExcerpt
  };
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    node.color = normColor;
  }
  return node;
}

export function newBoardEdge(
  fromId: string,
  toId: string,
  label: string = '',
  color: string = '',
  style: string = BOARD_EDGE_STYLE_CURVE
): MindBoardEdge {
  boardEdgeSeq += 1;
  const edge: MindBoardEdge = {
    id: 'ed_' + Date.now().toString(36) + '_' + boardEdgeSeq.toString(36),
    from: fromId.trim(),
    to: toId.trim()
  };
  const cleanLabel: string = label.trim().slice(0, BOARD_MAX_EDGE_LABEL_CHARS);
  if (cleanLabel !== '') {
    edge.label = cleanLabel;
  }
  const normColor: string = normalizeHexColor(color);
  if (normColor !== '') {
    edge.color = normColor;
  }
  const normStyle: string = normalizeBoardEdgeStyle(style);
  if (normStyle !== BOARD_EDGE_STYLE_CURVE) {
    edge.style = normStyle;
  }
  return edge;
}

export function cloneBoardNode(src: MindBoardNode): MindBoardNode {
  const out: MindBoardNode = {
    id: src.id,
    text: src.text,
    x: src.x,
    y: src.y,
    w: src.w,
    h: src.h
  };
  const normKind: string = normalizeBoardNodeKind(src.kind);
  if (normKind !== BOARD_NODE_KIND_TEXT) {
    out.kind = normKind;
  }
  if (src.color !== undefined && src.color !== '') {
    out.color = src.color;
  }
  if (src.shape !== undefined && src.shape !== '' && src.shape !== BOARD_NODE_SHAPE_CARD) {
    out.shape = src.shape;
  }
  if (src.fileRef !== undefined) {
    out.fileRef = cloneFileRef(src.fileRef);
  }
  if (src.excerpt !== undefined) {
    out.excerpt = cloneExcerptRef(src.excerpt);
  }
  if (src.linkRef !== undefined) {
    out.linkRef = cloneLinkRef(src.linkRef);
  }
  if (src.mapRef !== undefined) {
    out.mapRef = cloneMapRef(src.mapRef);
  }
  if (src.contactRef !== undefined) {
    out.contactRef = cloneContactRef(src.contactRef);
  }
  return out;
}

export function cloneBoardEdge(src: MindBoardEdge): MindBoardEdge {
  const out: MindBoardEdge = {
    id: src.id,
    from: src.from,
    to: src.to
  };
  if (src.label !== undefined && src.label !== '') {
    out.label = src.label;
  }
  if (src.color !== undefined && src.color !== '') {
    out.color = src.color;
  }
  if (src.style !== undefined && src.style !== '' && src.style !== BOARD_EDGE_STYLE_CURVE) {
    out.style = src.style;
  }
  return out;
}

export function cloneBoardDocument(doc: MindBoardDocument): MindBoardDocument {
  const nodes: MindBoardNode[] = [];
  for (const n of doc.nodes) {
    nodes.push(cloneBoardNode(n));
  }
  const edges: MindBoardEdge[] = [];
  for (const e of doc.edges) {
    edges.push(cloneBoardEdge(e));
  }
  return {
    nodes: nodes,
    edges: edges,
    viewport: {
      tx: doc.viewport.tx,
      ty: doc.viewport.ty,
      scale: doc.viewport.scale
    }
  };
}

export function normalizeBoardNodes(raw: Object[] | undefined): MindBoardNode[] {
  if (raw === undefined || !(raw instanceof Array)) {
    return [];
  }
  const seenIds: string[] = [];
  const out: MindBoardNode[] = [];
  for (const item of raw) {
    if (item === undefined || item === null || typeof item !== 'object') {
      continue;
    }
    const r: RawBoardNode = item as RawBoardNode;
    const rawId: string = typeof r.id === 'string' ? r.id.trim() : '';
    const idStr: string = rawId !== '' ? rawId : ('nd_imp_' + String(out.length + 1));
    if (seenIds.indexOf(idStr) >= 0) {
      continue;
    }
    seenIds.push(idStr);
    const kindStr: string = normalizeBoardNodeKind(typeof r.kind === 'string' ? r.kind : undefined);
    const shapeStr: string = normalizeBoardShape(typeof r.shape === 'string' ? r.shape : undefined);
    const fileRef: MindBoardFileRef | undefined = normalizeFileRef(r.fileRef);
    const excerpt: MindBoardExcerptRef | undefined = normalizeExcerptRef(r.excerpt);
    const linkRef: MindBoardLinkRef | undefined = normalizeLinkRef(r.linkRef);
    const mapRef: MindBoardMapRef | undefined = normalizeMapRef(r.mapRef);
    const contactRef: MindBoardContactRef | undefined = normalizeContactRef(r.contactRef);
    let textStr: string = typeof r.text === 'string' ? r.text.slice(0, BOARD_MAX_TEXT_CHARS) : '';
    if (kindStr === BOARD_NODE_KIND_FILE && textStr === '' && fileRef !== undefined) {
      textStr = fileRef.name;
    }
    if (kindStr === BOARD_NODE_KIND_EXCERPT && textStr === '' && excerpt !== undefined) {
      textStr = excerpt.text;
    }
    if (kindStr === BOARD_NODE_KIND_LINK && textStr === '' && linkRef !== undefined) {
      textStr = linkRef.title !== undefined && linkRef.title !== '' ? linkRef.title : linkRef.url;
    }
    if (kindStr === BOARD_NODE_KIND_MAP && textStr === '' && mapRef !== undefined) {
      textStr = mapRef.label;
    }
    if (kindStr === BOARD_NODE_KIND_CONTACT && textStr === '' && contactRef !== undefined) {
      textStr = contactRef.name;
    }
    const xNum: number = typeof r.x === 'number' ? roundBoardNum(r.x) : 0;
    const yNum: number = typeof r.y === 'number' ? roundBoardNum(r.y) : 0;
    const isImgFile: boolean = kindStr === BOARD_NODE_KIND_FILE
      && fileRef !== undefined
      && isBoardImageName(fileRef.name, fileRef.mime);
    const fallbackW: number = isImgFile
      ? BOARD_IMAGE_NODE_W
      : (kindStr === BOARD_NODE_KIND_FILE
        ? BOARD_FILE_NODE_W
        : (kindStr === BOARD_NODE_KIND_EXCERPT
          ? BOARD_EXCERPT_NODE_W
          : (kindStr === BOARD_NODE_KIND_LINK
            ? BOARD_LINK_NODE_W
            : (kindStr === BOARD_NODE_KIND_MAP
              ? BOARD_MAP_NODE_W
              : (kindStr === BOARD_NODE_KIND_CONTACT ? BOARD_CONTACT_NODE_W : BOARD_DEFAULT_NODE_W)))));
    const minWBound: number = isImgFile ? BOARD_MIN_IMAGE_W : BOARD_MIN_NODE_W;
    const maxWBound: number = isImgFile ? BOARD_MAX_IMAGE_W : BOARD_MAX_NODE_W;
    const wNum: number = (typeof r.w === 'number' && !isNaN(r.w) && r.w > 0)
      ? Math.max(minWBound, Math.min(maxWBound, roundBoardNum(r.w)))
      : fallbackW;
    const minAutoH: number = isImgFile
      ? BOARD_IMAGE_NODE_H
      : autoEstimateNodeHeight(textStr, wNum, kindStr, shapeStr);
    const minHBound: number = isImgFile ? BOARD_MIN_IMAGE_H : minAutoH;
    const maxHBound: number = isImgFile ? BOARD_MAX_IMAGE_H : BOARD_MAX_NODE_H;
    const hNum: number = (typeof r.h === 'number' && !isNaN(r.h) && r.h > 0)
      ? Math.max(minHBound, Math.min(maxHBound, roundBoardNum(r.h)))
      : minAutoH;
    const clean: MindBoardNode = {
      id: idStr,
      text: textStr,
      x: xNum,
      y: yNum,
      w: wNum,
      h: hNum
    };
    if (kindStr !== BOARD_NODE_KIND_TEXT) {
      clean.kind = kindStr;
    }
    const normColor: string = typeof r.color === 'string' ? normalizeHexColor(r.color) : '';
    if (normColor !== '') {
      clean.color = normColor;
    }
    if (shapeStr !== BOARD_NODE_SHAPE_CARD && kindStr === BOARD_NODE_KIND_TEXT) {
      clean.shape = shapeStr;
    }
    if (fileRef !== undefined) {
      clean.fileRef = fileRef;
    }
    if (excerpt !== undefined) {
      clean.excerpt = excerpt;
    }
    if (linkRef !== undefined) {
      clean.linkRef = linkRef;
    }
    if (mapRef !== undefined) {
      clean.mapRef = mapRef;
    }
    if (contactRef !== undefined) {
      clean.contactRef = contactRef;
    }
    out.push(clean);
    if (out.length >= BOARD_MAX_NODES) {
      break;
    }
  }
  return out;
}

export function normalizeBoardEdges(raw: Object[] | undefined, validNodes: MindBoardNode[]): MindBoardEdge[] {
  if (raw === undefined || !(raw instanceof Array) || validNodes.length === 0) {
    return [];
  }
  const nodeIds: string[] = [];
  for (const n of validNodes) {
    nodeIds.push(n.id);
  }
  const seenIds: string[] = [];
  const seenPairs: string[] = [];
  const out: MindBoardEdge[] = [];
  for (const item of raw) {
    if (item === undefined || item === null || typeof item !== 'object') {
      continue;
    }
    const r: RawBoardEdge = item as RawBoardEdge;
    const fromId: string = typeof r.from === 'string' ? r.from.trim() : '';
    const toId: string = typeof r.to === 'string' ? r.to.trim() : '';
    if (fromId === '' || toId === '' || fromId === toId) {
      continue;
    }
    if (nodeIds.indexOf(fromId) < 0 || nodeIds.indexOf(toId) < 0) {
      continue;
    }
    const pairKey: string = fromId + '->' + toId;
    if (seenPairs.indexOf(pairKey) >= 0) {
      continue;
    }
    seenPairs.push(pairKey);
    let edgeId: string = typeof r.id === 'string' && r.id.trim() !== ''
      ? r.id.trim()
      : ('ed_imp_' + String(out.length + 1));
    if (seenIds.indexOf(edgeId) >= 0) {
      edgeId = edgeId + '_' + String(out.length + 1);
    }
    seenIds.push(edgeId);
    const clean: MindBoardEdge = {
      id: edgeId,
      from: fromId,
      to: toId
    };
    const labelStr: string = typeof r.label === 'string' ? r.label.trim().slice(0, BOARD_MAX_EDGE_LABEL_CHARS) : '';
    if (labelStr !== '') {
      clean.label = labelStr;
    }
    const normColor: string = typeof r.color === 'string' ? normalizeHexColor(r.color) : '';
    if (normColor !== '') {
      clean.color = normColor;
    }
    const normStyle: string = normalizeBoardEdgeStyle(typeof r.style === 'string' ? r.style : undefined);
    if (normStyle !== BOARD_EDGE_STYLE_CURVE) {
      clean.style = normStyle;
    }
    out.push(clean);
  }
  return out;
}

export function extractBoardFromCanvasJson(canvasJson: string): MindBoardDocument {
  if (canvasJson.trim() === '') {
    return {
      nodes: [],
      edges: [],
      viewport: defaultBoardViewport()
    };
  }
  const container: CanvasDataContainer = parseCanvasContainer(canvasJson);
  const nodes: MindBoardNode[] = normalizeBoardNodes(container.nodes);
  const edges: MindBoardEdge[] = normalizeBoardEdges(container.edges, nodes);
  const viewport: MindBoardViewport = normalizeBoardViewport(container.viewport);
  return {
    nodes: nodes,
    edges: edges,
    viewport: viewport
  };
}

export function embedBoardInCanvasJson(
  existingCanvasJson: string,
  rawNodes: MindBoardNode[],
  rawEdges: MindBoardEdge[],
  rawViewport?: MindBoardViewport
): string {
  const container: CanvasDataContainer = parseCanvasContainer(existingCanvasJson);
  const next: CanvasDataContainer = {};
  if (container.richText !== undefined) {
    next.richText = container.richText;
  }
  if (container.todos !== undefined) {
    next.todos = container.todos;
  }
  if (container.attachments !== undefined) {
    next.attachments = container.attachments;
  }
  if (container.strokes !== undefined) {
    next.strokes = container.strokes;
  }
  if (container.sketchBg !== undefined) {
    next.sketchBg = container.sketchBg;
  }
  if (container.version !== undefined) {
    next.version = container.version;
  }
  const nodeObjs: Object[] = [];
  for (const rn of rawNodes) {
    nodeObjs.push(rn);
  }
  const cleanNodes: MindBoardNode[] = normalizeBoardNodes(nodeObjs);
  const edgeObjs: Object[] = [];
  for (const re of rawEdges) {
    edgeObjs.push(re);
  }
  const cleanEdges: MindBoardEdge[] = normalizeBoardEdges(edgeObjs, cleanNodes);
  if (cleanNodes.length > 0) {
    const outNodes: Object[] = [];
    for (const cn of cleanNodes) {
      outNodes.push(cn);
    }
    next.nodes = outNodes;
    if (cleanEdges.length > 0) {
      const outEdges: Object[] = [];
      for (const ce of cleanEdges) {
        outEdges.push(ce);
      }
      next.edges = outEdges;
    }
    const vp: MindBoardViewport = rawViewport !== undefined
      ? {
          tx: roundBoardNum(rawViewport.tx),
          ty: roundBoardNum(rawViewport.ty),
          scale: clampBoardScale(rawViewport.scale)
        }
      : normalizeBoardViewport(container.viewport);
    if (Math.abs(vp.tx) >= 0.5 || Math.abs(vp.ty) >= 0.5 || Math.abs(vp.scale - 1.0) >= 0.005) {
      next.viewport = vp;
    }
  }
  if (next.richText === undefined && next.todos === undefined && !hasExtraCanvasFields(next)) {
    return '';
  }
  return JSON.stringify(next);
}

export function countBoardNodes(canvasJson: string): number {
  return extractBoardFromCanvasJson(canvasJson).nodes.length;
}

export function countBoardEdges(canvasJson: string): number {
  return extractBoardFromCanvasJson(canvasJson).edges.length;
}

export function findBoardNodeById(nodes: MindBoardNode[], id: string): MindBoardNode | null {
  for (const n of nodes) {
    if (n.id === id) {
      return n;
    }
  }
  return null;
}

export function findNodesInRect(
  nodes: MindBoardNode[],
  x1: number,
  y1: number,
  x2: number,
  y2: number
): string[] {
  const minX: number = Math.min(x1, x2);
  const maxX: number = Math.max(x1, x2);
  const minY: number = Math.min(y1, y2);
  const maxY: number = Math.max(y1, y2);
  const ids: string[] = [];
  for (const n of nodes) {
    const overlaps: boolean = n.x < maxX && n.x + n.w > minX && n.y < maxY && n.y + n.h > minY;
    if (overlaps) {
      ids.push(n.id);
    }
  }
  return ids;
}

function mapLookup(table: IdMapEntry[], oldId: string): string {
  for (const entry of table) {
    if (entry.oldId === oldId) {
      return entry.newId;
    }
  }
  return '';
}

export function collectBoardFileRefs(nodes: MindBoardNode[]): MindBoardFileRef[] {
  const seen: string[] = [];
  const refs: MindBoardFileRef[] = [];
  for (const n of nodes) {
    if (n.fileRef !== undefined && n.fileRef.fileId !== '') {
      if (seen.indexOf(n.fileRef.fileId) < 0) {
        seen.push(n.fileRef.fileId);
        refs.push(cloneFileRef(n.fileRef));
      }
    }
    if (n.excerpt !== undefined && n.excerpt.sourceFileId !== '') {
      if (seen.indexOf(n.excerpt.sourceFileId) < 0) {
        seen.push(n.excerpt.sourceFileId);
        refs.push({
          fileId: n.excerpt.sourceFileId,
          name: n.excerpt.sourceName,
          mime: n.excerpt.sourceMime !== undefined ? n.excerpt.sourceMime : '',
          size: 0
        });
      }
    }
  }
  return refs;
}

/**
 * 打包当前框选子图（或整张画板）为可转发、可导入还原的 `.gnxboard.json` 便携包。
 */
export function buildBoardPack(
  title: string,
  nodes: MindBoardNode[],
  edges: MindBoardEdge[],
  selectedIds: string[] = []
): MindBoardPack {
  const subset: MindBoardNode[] = [];
  const keptIds: string[] = [];
  if (selectedIds.length > 0) {
    for (const n of nodes) {
      if (selectedIds.indexOf(n.id) >= 0) {
        subset.push(cloneBoardNode(n));
        keptIds.push(n.id);
      }
    }
  } else {
    for (const n of nodes) {
      subset.push(cloneBoardNode(n));
      keptIds.push(n.id);
    }
  }
  const subEdges: MindBoardEdge[] = [];
  for (const e of edges) {
    if (keptIds.indexOf(e.from) >= 0 && keptIds.indexOf(e.to) >= 0) {
      subEdges.push(cloneBoardEdge(e));
    }
  }
  return {
    format: BOARD_PACK_FORMAT,
    v: BOARD_PACK_VERSION,
    title: title.trim() !== '' ? title.trim().slice(0, 80) : '思维画板分享包',
    createdAt: new Date().toISOString(),
    nodes: subset,
    edges: subEdges,
    fileRefs: collectBoardFileRefs(subset)
  };
}

export function serializeBoardPack(pack: MindBoardPack): string {
  return JSON.stringify(pack, null, 2);
}

export function parseBoardPack(rawText: string): MindBoardPack | null {
  const trimmed: string = rawText.trim();
  if (trimmed === '') {
    return null;
  }
  try {
    const parsed: RawBoardPack = JSON.parse(trimmed) as RawBoardPack;
    if (parsed === undefined || parsed === null || typeof parsed !== 'object') {
      return null;
    }
    if (parsed.format !== BOARD_PACK_FORMAT) {
      return null;
    }
    const cleanNodes: MindBoardNode[] = normalizeBoardNodes(parsed.nodes);
    if (cleanNodes.length === 0) {
      return null;
    }
    const cleanEdges: MindBoardEdge[] = normalizeBoardEdges(parsed.edges, cleanNodes);
    const refs: MindBoardFileRef[] = collectBoardFileRefs(cleanNodes);
    const titleStr: string = typeof parsed.title === 'string' && parsed.title.trim() !== ''
      ? parsed.title.trim().slice(0, 80)
      : '导入的思维画板';
    const createdStr: string = typeof parsed.createdAt === 'string' ? parsed.createdAt : new Date().toISOString();
    return {
      format: BOARD_PACK_FORMAT,
      v: BOARD_PACK_VERSION,
      title: titleStr,
      createdAt: createdStr,
      nodes: cleanNodes,
      edges: cleanEdges,
      fileRefs: refs
    };
  } catch (_e) {
    return null;
  }
}

/**
 * 将子图或画板包安全合并到现有画板（重写全部节点/边 ID，避免 ID 冲突）。
 */
export function mergeSubgraphIntoDocument(
  existingNodes: MindBoardNode[],
  existingEdges: MindBoardEdge[],
  subNodes: MindBoardNode[],
  subEdges: MindBoardEdge[],
  offsetX: number,
  offsetY: number
): MergedSubgraphResult {
  const nextNodes: MindBoardNode[] = [];
  for (const n of existingNodes) {
    nextNodes.push(cloneBoardNode(n));
  }
  const nextEdges: MindBoardEdge[] = [];
  for (const e of existingEdges) {
    nextEdges.push(cloneBoardEdge(e));
  }
  const idMap: IdMapEntry[] = [];
  const addedNodeIds: string[] = [];
  const addedEdgeIds: string[] = [];
  for (const sn of subNodes) {
    if (nextNodes.length >= BOARD_MAX_NODES) {
      break;
    }
    boardNodeSeq += 1;
    const newId: string = 'nd_' + Date.now().toString(36) + '_' + boardNodeSeq.toString(36);
    idMap.push({ oldId: sn.id, newId: newId });
    const copy: MindBoardNode = cloneBoardNode(sn);
    copy.id = newId;
    copy.x = roundBoardNum(sn.x + offsetX);
    copy.y = roundBoardNum(sn.y + offsetY);
    nextNodes.push(copy);
    addedNodeIds.push(newId);
  }
  for (const se of subEdges) {
    const newFrom: string = mapLookup(idMap, se.from);
    const newTo: string = mapLookup(idMap, se.to);
    if (newFrom === '' || newTo === '' || newFrom === newTo) {
      continue;
    }
    boardEdgeSeq += 1;
    const edgeCopy: MindBoardEdge = cloneBoardEdge(se);
    edgeCopy.id = 'ed_' + Date.now().toString(36) + '_' + boardEdgeSeq.toString(36);
    edgeCopy.from = newFrom;
    edgeCopy.to = newTo;
    nextEdges.push(edgeCopy);
    addedEdgeIds.push(edgeCopy.id);
  }
  return {
    nodes: nextNodes,
    edges: nextEdges,
    addedNodeIds: addedNodeIds,
    addedEdgeIds: addedEdgeIds
  };
}

export function cloneSelectedSubgraph(
  nodes: MindBoardNode[],
  edges: MindBoardEdge[],
  selectedIds: string[],
  offsetX: number = 40,
  offsetY: number = 40
): MergedSubgraphResult {
  const pack: MindBoardPack = buildBoardPack('', nodes, edges, selectedIds);
  if (pack.nodes.length === 0) {
    return {
      nodes: nodes,
      edges: edges,
      addedNodeIds: [],
      addedEdgeIds: []
    };
  }
  return mergeSubgraphIntoDocument(nodes, edges, pack.nodes, pack.edges, offsetX, offsetY);
}

export function screenToWorld(sx: number, sy: number, vp: MindBoardViewport): BoardPoint {
  const s: number = clampBoardScale(vp.scale);
  return {
    x: (sx - vp.tx) / s,
    y: (sy - vp.ty) / s
  };
}

export function worldToScreen(wx: number, wy: number, vp: MindBoardViewport): BoardPoint {
  const s: number = clampBoardScale(vp.scale);
  return {
    x: wx * s + vp.tx,
    y: wy * s + vp.ty
  };
}

export function zoomViewportAroundPoint(
  vp: MindBoardViewport,
  nextScaleRaw: number,
  anchorScreenX: number,
  anchorScreenY: number
): MindBoardViewport {
  const oldScale: number = clampBoardScale(vp.scale);
  const newScale: number = clampBoardScale(nextScaleRaw);
  const worldX: number = (anchorScreenX - vp.tx) / oldScale;
  const worldY: number = (anchorScreenY - vp.ty) / oldScale;
  return {
    tx: roundBoardNum(anchorScreenX - worldX * newScale),
    ty: roundBoardNum(anchorScreenY - worldY * newScale),
    scale: newScale
  };
}

export function computeBoardBounds(nodes: MindBoardNode[]): BoardBounds | null {
  if (nodes.length === 0) {
    return null;
  }
  let minX: number = nodes[0].x;
  let minY: number = nodes[0].y;
  let maxX: number = nodes[0].x + nodes[0].w;
  let maxY: number = nodes[0].y + nodes[0].h;
  for (let i = 1; i < nodes.length; i++) {
    const n: MindBoardNode = nodes[i];
    if (n.x < minX) minX = n.x;
    if (n.y < minY) minY = n.y;
    if (n.x + n.w > maxX) maxX = n.x + n.w;
    if (n.y + n.h > maxY) maxY = n.y + n.h;
  }
  return {
    minX: minX,
    minY: minY,
    maxX: maxX,
    maxY: maxY,
    width: Math.max(1, maxX - minX),
    height: Math.max(1, maxY - minY)
  };
}

export function computeFitViewport(
  nodes: MindBoardNode[],
  viewW: number,
  viewH: number,
  padding: number = 48
): MindBoardViewport {
  if (viewW <= 0 || viewH <= 0) {
    return defaultBoardViewport();
  }
  const bounds: BoardBounds | null = computeBoardBounds(nodes);
  if (bounds === null) {
    return {
      tx: roundBoardNum(viewW / 2),
      ty: roundBoardNum(viewH / 2),
      scale: 1.0
    };
  }
  const availW: number = Math.max(40, viewW - padding * 2);
  const availH: number = Math.max(40, viewH - padding * 2);
  const rawScale: number = Math.min(availW / bounds.width, availH / bounds.height, 1.25);
  const scale: number = clampBoardScale(rawScale);
  const centerWX: number = bounds.minX + bounds.width / 2;
  const centerWY: number = bounds.minY + bounds.height / 2;
  return {
    tx: roundBoardNum(viewW / 2 - centerWX * scale),
    ty: roundBoardNum(viewH / 2 - centerWY * scale),
    scale: scale
  };
}

/**
 * 为父节点右侧智能分配不重叠的子节点坐标。
 */
export function createChildNodePlacement(
  parent: MindBoardNode,
  existingNodes: MindBoardNode[],
  existingEdges: MindBoardEdge[]
): BoardPoint {
  const gapX: number = 88;
  const gapY: number = 28;
  const targetX: number = roundBoardNum(parent.x + parent.w + gapX);
  let maxChildBottom: number = -1;
  let childCount: number = 0;
  for (const e of existingEdges) {
    if (e.from !== parent.id) {
      continue;
    }
    const child: MindBoardNode | null = findBoardNodeById(existingNodes, e.to);
    if (child !== null) {
      childCount += 1;
      const bottom: number = child.y + child.h;
      if (childCount === 1 || bottom > maxChildBottom) {
        maxChildBottom = bottom;
      }
    }
  }
  let targetY: number = childCount === 0
    ? parent.y
    : (maxChildBottom + gapY);
  for (let attempt = 0; attempt < 20; attempt++) {
    let collides: boolean = false;
    for (const n of existingNodes) {
      const overlapX: boolean = targetX < n.x + n.w + 16 && targetX + BOARD_DEFAULT_NODE_W + 16 > n.x;
      const overlapY: boolean = targetY < n.y + n.h + 16 && targetY + BOARD_DEFAULT_NODE_H + 16 > n.y;
      if (overlapX && overlapY) {
        collides = true;
        targetY = n.y + n.h + gapY;
        break;
      }
    }
    if (!collides) {
      break;
    }
  }
  return {
    x: targetX,
    y: roundBoardNum(targetY)
  };
}

/**
 * 根据两节点相对方位自动选择最佳连接锚点与三次贝塞尔控制点。
 */
export function computeEdgeGeometry(from: MindBoardNode, to: MindBoardNode): EdgeCurveGeometry {
  const fcx: number = from.x + from.w / 2;
  const fcy: number = from.y + from.h / 2;
  const tcx: number = to.x + to.w / 2;
  const tcy: number = to.y + to.h / 2;
  const dx: number = tcx - fcx;
  const dy: number = tcy - fcy;

  let sx: number = fcx;
  let sy: number = fcy;
  let ex: number = tcx;
  let ey: number = tcy;
  let c1x: number = fcx;
  let c1y: number = fcy;
  let c2x: number = tcx;
  let c2y: number = tcy;
  let isHorizontal: boolean = true;

  if (Math.abs(dx) * 1.15 >= Math.abs(dy)) {
    isHorizontal = true;
    if (dx >= 0) {
      sx = from.x + from.w;
      sy = fcy;
      ex = to.x;
      ey = tcy;
    } else {
      sx = from.x;
      sy = fcy;
      ex = to.x + to.w;
      ey = tcy;
    }
    const handle: number = Math.max(36, Math.min(180, Math.abs(ex - sx) * 0.48));
    const dir: number = dx >= 0 ? 1 : -1;
    c1x = sx + dir * handle;
    c1y = sy;
    c2x = ex - dir * handle;
    c2y = ey;
  } else {
    isHorizontal = false;
    if (dy >= 0) {
      sx = fcx;
      sy = from.y + from.h;
      ex = tcx;
      ey = to.y;
    } else {
      sx = fcx;
      sy = from.y;
      ex = tcx;
      ey = to.y + to.h;
    }
    const handle: number = Math.max(36, Math.min(160, Math.abs(ey - sy) * 0.48));
    const dir: number = dy >= 0 ? 1 : -1;
    c1x = sx;
    c1y = sy + dir * handle;
    c2x = ex;
    c2y = ey - dir * handle;
  }

  const mx: number = 0.125 * sx + 0.375 * c1x + 0.375 * c2x + 0.125 * ex;
  const my: number = 0.125 * sy + 0.375 * c1y + 0.375 * c2y + 0.125 * ey;
  return {
    sx: sx,
    sy: sy,
    ex: ex,
    ey: ey,
    c1x: c1x,
    c1y: c1y,
    c2x: c2x,
    c2y: c2y,
    mx: mx,
    my: my,
    dx: ex - c2x,
    dy: ey - c2y,
    isHorizontal: isHorizontal
  };
}

function evalCubicPoint(g: EdgeCurveGeometry, t: number): BoardPoint {
  const mt: number = 1 - t;
  const a: number = mt * mt * mt;
  const b: number = 3 * mt * mt * t;
  const c: number = 3 * mt * t * t;
  const d: number = t * t * t;
  return {
    x: a * g.sx + b * g.c1x + c * g.c2x + d * g.ex,
    y: a * g.sy + b * g.c1y + c * g.c2y + d * g.ey
  };
}

function distSqToSegment(px: number, py: number, ax: number, ay: number, bx: number, by: number): number {
  const dx: number = bx - ax;
  const dy: number = by - ay;
  const lenSq: number = dx * dx + dy * dy;
  if (lenSq <= 0.0001) {
    const ex: number = px - ax;
    const ey: number = py - ay;
    return ex * ex + ey * ey;
  }
  let t: number = ((px - ax) * dx + (py - ay) * dy) / lenSq;
  if (t < 0) t = 0;
  else if (t > 1) t = 1;
  const cx: number = ax + t * dx;
  const cy: number = ay + t * dy;
  const ex: number = px - cx;
  const ey: number = py - cy;
  return ex * ex + ey * ey;
}

export function hitTestBoardEdge(
  wx: number,
  wy: number,
  nodes: MindBoardNode[],
  edges: MindBoardEdge[],
  toleranceWorld: number = 10
): string {
  const tolSq: number = Math.max(4, toleranceWorld) * Math.max(4, toleranceWorld);
  let bestId: string = '';
  let bestDistSq: number = tolSq + 1;
  for (let i = edges.length - 1; i >= 0; i--) {
    const e: MindBoardEdge = edges[i];
    const from: MindBoardNode | null = findBoardNodeById(nodes, e.from);
    const to: MindBoardNode | null = findBoardNodeById(nodes, e.to);
    if (from === null || to === null) {
      continue;
    }
    const g: EdgeCurveGeometry = computeEdgeGeometry(from, to);
    const style: string = normalizeBoardEdgeStyle(e.style);
    if (style === BOARD_EDGE_STYLE_STRAIGHT) {
      const dSq: number = distSqToSegment(wx, wy, g.sx, g.sy, g.ex, g.ey);
      if (dSq <= tolSq && dSq < bestDistSq) {
        bestDistSq = dSq;
        bestId = e.id;
      }
      continue;
    }
    if (style === BOARD_EDGE_STYLE_STEP) {
      let dSq: number = tolSq + 1;
      if (g.isHorizontal) {
        const midX: number = (g.sx + g.ex) / 2;
        dSq = Math.min(
          distSqToSegment(wx, wy, g.sx, g.sy, midX, g.sy),
          Math.min(
            distSqToSegment(wx, wy, midX, g.sy, midX, g.ey),
            distSqToSegment(wx, wy, midX, g.ey, g.ex, g.ey)
          )
        );
      } else {
        const midY: number = (g.sy + g.ey) / 2;
        dSq = Math.min(
          distSqToSegment(wx, wy, g.sx, g.sy, g.sx, midY),
          Math.min(
            distSqToSegment(wx, wy, g.sx, midY, g.ex, midY),
            distSqToSegment(wx, wy, g.ex, midY, g.ex, g.ey)
          )
        );
      }
      if (dSq <= tolSq && dSq < bestDistSq) {
        bestDistSq = dSq;
        bestId = e.id;
      }
      continue;
    }
    const steps: number = 14;
    let prev: BoardPoint = evalCubicPoint(g, 0);
    for (let s = 1; s <= steps; s++) {
      const cur: BoardPoint = evalCubicPoint(g, s / steps);
      const dSq: number = distSqToSegment(wx, wy, prev.x, prev.y, cur.x, cur.y);
      if (dSq <= tolSq && dSq < bestDistSq) {
        bestDistSq = dSq;
        bestId = e.id;
      }
      prev = cur;
    }
  }
  return bestId;
}

function getChildrenOf(table: ChildListEntry[], parentId: string): string[] {
  for (const entry of table) {
    if (entry.parentId === parentId) {
      return entry.children;
    }
  }
  return [];
}

function getSubtreeHeight(table: LayoutSizeEntry[], id: string): number {
  for (const entry of table) {
    if (entry.id === id) {
      return entry.subtreeH;
    }
  }
  return BOARD_DEFAULT_NODE_H;
}

function setSubtreeHeight(table: LayoutSizeEntry[], id: string, h: number): void {
  for (const entry of table) {
    if (entry.id === id) {
      entry.subtreeH = h;
      return;
    }
  }
  table.push({ id: id, subtreeH: h });
}

function getPosEntry(table: LayoutPosEntry[], id: string): LayoutPosEntry | null {
  for (const entry of table) {
    if (entry.id === id) {
      return entry;
    }
  }
  return null;
}

export function autoLayoutMindTree(nodes: MindBoardNode[], edges: MindBoardEdge[]): MindBoardNode[] {
  if (nodes.length === 0) {
    return [];
  }
  const hGap: number = 96;
  const vGap: number = 28;
  const rootGap: number = 64;

  const incomingIds: string[] = [];
  const childTable: ChildListEntry[] = [];
  for (const n of nodes) {
    childTable.push({ parentId: n.id, children: [] });
  }
  for (const e of edges) {
    if (findBoardNodeById(nodes, e.from) === null || findBoardNodeById(nodes, e.to) === null) {
      continue;
    }
    if (e.from === e.to) {
      continue;
    }
    if (incomingIds.indexOf(e.to) < 0) {
      incomingIds.push(e.to);
    }
    const list: string[] = getChildrenOf(childTable, e.from);
    if (list.indexOf(e.to) < 0) {
      list.push(e.to);
    }
  }

  const roots: string[] = [];
  for (const n of nodes) {
    if (incomingIds.indexOf(n.id) < 0) {
      roots.push(n.id);
    }
  }
  if (roots.length === 0) {
    roots.push(nodes[0].id);
  }

  const visited: string[] = [];
  const treeChildren: ChildListEntry[] = [];
  for (const n of nodes) {
    treeChildren.push({ parentId: n.id, children: [] });
  }

  const buildTree = (nodeId: string): void => {
    const rawKids: string[] = getChildrenOf(childTable, nodeId);
    const outKids: string[] = getChildrenOf(treeChildren, nodeId);
    for (const cid of rawKids) {
      if (visited.indexOf(cid) >= 0) {
        continue;
      }
      visited.push(cid);
      outKids.push(cid);
      buildTree(cid);
    }
  };

  for (const rid of roots) {
    if (visited.indexOf(rid) >= 0) {
      continue;
    }
    visited.push(rid);
    buildTree(rid);
  }
  for (const n of nodes) {
    if (visited.indexOf(n.id) < 0) {
      roots.push(n.id);
      visited.push(n.id);
      buildTree(n.id);
    }
  }

  const sizeTable: LayoutSizeEntry[] = [];
  const computeHeight = (nodeId: string): number => {
    const node: MindBoardNode | null = findBoardNodeById(nodes, nodeId);
    const selfH: number = node !== null ? node.h : BOARD_DEFAULT_NODE_H;
    const kids: string[] = getChildrenOf(treeChildren, nodeId);
    if (kids.length === 0) {
      setSubtreeHeight(sizeTable, nodeId, selfH);
      return selfH;
    }
    let totalKidsH: number = 0;
    for (let i = 0; i < kids.length; i++) {
      if (i > 0) {
        totalKidsH += vGap;
      }
      totalKidsH += computeHeight(kids[i]);
    }
    const finalH: number = Math.max(selfH, totalKidsH);
    setSubtreeHeight(sizeTable, nodeId, finalH);
    return finalH;
  };

  for (const rid of roots) {
    computeHeight(rid);
  }

  const posTable: LayoutPosEntry[] = [];
  const assignPos = (nodeId: string, x: number, topY: number): void => {
    const node: MindBoardNode | null = findBoardNodeById(nodes, nodeId);
    const selfW: number = node !== null ? node.w : BOARD_DEFAULT_NODE_W;
    const selfH: number = node !== null ? node.h : BOARD_DEFAULT_NODE_H;
    const subH: number = getSubtreeHeight(sizeTable, nodeId);
    posTable.push({
      id: nodeId,
      x: roundBoardNum(x),
      y: roundBoardNum(topY + (subH - selfH) / 2)
    });
    const kids: string[] = getChildrenOf(treeChildren, nodeId);
    if (kids.length === 0) {
      return;
    }
    let sumKidsH: number = 0;
    for (let i = 0; i < kids.length; i++) {
      if (i > 0) {
        sumKidsH += vGap;
      }
      sumKidsH += getSubtreeHeight(sizeTable, kids[i]);
    }
    let curY: number = topY + (subH - sumKidsH) / 2;
    const childX: number = x + selfW + hGap;
    for (const cid of kids) {
      const ch: number = getSubtreeHeight(sizeTable, cid);
      assignPos(cid, childX, curY);
      curY += ch + vGap;
    }
  };

  let cursorY: number = 0;
  for (let i = 0; i < roots.length; i++) {
    const rid: string = roots[i];
    assignPos(rid, 0, cursorY);
    cursorY += getSubtreeHeight(sizeTable, rid) + rootGap;
  }

  const result: MindBoardNode[] = [];
  for (const n of nodes) {
    const cloned: MindBoardNode = cloneBoardNode(n);
    const p: LayoutPosEntry | null = getPosEntry(posTable, n.id);
    if (p !== null) {
      cloned.x = p.x;
      cloned.y = p.y;
    }
    result.push(cloned);
  }
  return result;
}

export function boardSearchText(canvasJson: string): string {
  const doc: MindBoardDocument = extractBoardFromCanvasJson(canvasJson);
  if (doc.nodes.length === 0) {
    return '';
  }
  const parts: string[] = [];
  for (const n of doc.nodes) {
    if (n.text.trim() !== '') {
      parts.push(n.text.trim());
    }
    if (n.fileRef !== undefined && n.fileRef.name.trim() !== '') {
      parts.push(n.fileRef.name.trim());
    }
    if (n.excerpt !== undefined && n.excerpt.sourceName.trim() !== '') {
      parts.push(n.excerpt.sourceName.trim());
    }
    if (n.linkRef !== undefined && n.linkRef.url.trim() !== '') {
      parts.push(n.linkRef.url.trim());
    }
    if (n.mapRef !== undefined && n.mapRef.address !== undefined && n.mapRef.address.trim() !== '') {
      parts.push(n.mapRef.address.trim());
    }
    if (n.contactRef !== undefined && n.contactRef.title !== undefined && n.contactRef.title.trim() !== '') {
      parts.push(n.contactRef.title.trim());
    }
  }
  for (const e of doc.edges) {
    if (e.label !== undefined && e.label.trim() !== '') {
      parts.push(e.label.trim());
    }
  }
  return parts.join('\n');
}

export function formatBoardAsMarkdown(doc: MindBoardDocument): string {
  if (doc.nodes.length === 0) {
    return '';
  }
  const incomingIds: string[] = [];
  const childTable: ChildListEntry[] = [];
  for (const n of doc.nodes) {
    childTable.push({ parentId: n.id, children: [] });
  }
  for (const e of doc.edges) {
    if (findBoardNodeById(doc.nodes, e.from) === null || findBoardNodeById(doc.nodes, e.to) === null) {
      continue;
    }
    if (incomingIds.indexOf(e.to) < 0) {
      incomingIds.push(e.to);
    }
    const list: string[] = getChildrenOf(childTable, e.from);
    if (list.indexOf(e.to) < 0) {
      list.push(e.to);
    }
  }
  const roots: string[] = [];
  for (const n of doc.nodes) {
    if (incomingIds.indexOf(n.id) < 0) {
      roots.push(n.id);
    }
  }
  if (roots.length === 0) {
    roots.push(doc.nodes[0].id);
  }

  const lines: string[] = [];
  const visited: string[] = [];
  const edgeLabelBetween = (fromId: string, toId: string): string => {
    for (const e of doc.edges) {
      if (e.from === fromId && e.to === toId && e.label !== undefined && e.label.trim() !== '') {
        return e.label.trim();
      }
    }
    return '';
  };
  const renderNode = (nodeId: string, depth: number, parentId: string): void => {
    const node: MindBoardNode | null = findBoardNodeById(doc.nodes, nodeId);
    if (node === null) {
      return;
    }
    let indent: string = '';
    for (let i = 0; i < depth; i++) {
      indent += '  ';
    }
    const label: string = parentId !== '' ? edgeLabelBetween(parentId, nodeId) : '';
    const kind: string = normalizeBoardNodeKind(node.kind);
    let body: string = node.text.trim() === '' ? '未命名节点' : node.text.trim().replace(/\n/g, ' / ');
    if (kind === BOARD_NODE_KIND_FILE && node.fileRef !== undefined) {
      body = '[文件] ' + node.fileRef.name;
    } else if (kind === BOARD_NODE_KIND_EXCERPT && node.excerpt !== undefined) {
      body = '> ' + body + '（节选自 ' + node.excerpt.sourceName + '）';
    } else if (kind === BOARD_NODE_KIND_LINK && node.linkRef !== undefined) {
      body = '[' + body + '](' + node.linkRef.url + ')';
    } else if (kind === BOARD_NODE_KIND_MAP && node.mapRef !== undefined) {
      body = '[地图] ' + node.mapRef.label + (node.mapRef.address !== undefined ? (' · ' + node.mapRef.address) : '');
    } else if (kind === BOARD_NODE_KIND_CONTACT && node.contactRef !== undefined) {
      body = '[联系人] ' + node.contactRef.name + (node.contactRef.title !== undefined ? (' · ' + node.contactRef.title) : '');
    }
    const prefix: string = label !== '' ? ('[' + label + '] ') : '';
    lines.push(indent + '- ' + prefix + body);
    if (visited.indexOf(nodeId) >= 0) {
      return;
    }
    visited.push(nodeId);
    const kids: string[] = getChildrenOf(childTable, nodeId);
    for (const cid of kids) {
      if (visited.indexOf(cid) >= 0) {
        continue;
      }
      renderNode(cid, depth + 1, nodeId);
    }
  };

  for (const rid of roots) {
    if (visited.indexOf(rid) < 0) {
      renderNode(rid, 0, '');
    }
  }
  for (const n of doc.nodes) {
    if (visited.indexOf(n.id) < 0) {
      renderNode(n.id, 0, '');
    }
  }
  return lines.join('\n');
}
