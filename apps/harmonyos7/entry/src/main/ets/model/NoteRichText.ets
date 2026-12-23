/**
 * 笔记富文本样式数据模型、canvasData 编解码与 HSV 圆形色盘色彩换算工具。
 *
 * 设计约束：
 * - 纯文本正文始终保存在 `note.content`（兼容搜索、瀑布流摘要、Mac `.md` 导出与 SHA-256 防回环）；
 * - 样式片段保存在 `canvasData.richText`（与后续手写画板 `strokes`、无限画板 `nodes` 共存不冲突）；
 * - 严格兼容 ArkTS（无 any、无 indexed signatures、无 untyped object literals）。
 */

export const DEFAULT_RICH_FONT_SIZE: number = 15;
export const MIN_RICH_FONT_SIZE: number = 10;
export const MAX_RICH_FONT_SIZE: number = 40;
export const RICH_FONT_SIZE_PRESETS: number[] = [12, 14, 15, 16, 18, 20, 22, 24, 28, 32, 36];

export function clampRichFontSize(rawSize: number): number {
  if (isNaN(rawSize) || rawSize <= 0) {
    return DEFAULT_RICH_FONT_SIZE;
  }
  return Math.max(MIN_RICH_FONT_SIZE, Math.min(MAX_RICH_FONT_SIZE, Math.round(rawSize)));
}

export const RICH_TEXT_PRESET_COLORS: string[] = [
  '',
  '#E03E3E',
  '#EA580C',
  '#D97706',
  '#16A34A',
  '#0891B2',
  '#2563EB',
  '#7C3AED',
  '#DB2777'
];

export interface RichTextSpanData {
  t: string;
  b?: boolean;
  i?: boolean;
  u?: boolean;
  s?: boolean;
  sz?: number;
  c?: string;
}

export const ZERO_WIDTH_PLACEHOLDER: string = '\u200B';

export interface ParagraphRangeInfo {
  index: number;
  start: number;
  end: number;
  text: string;
}

export interface RichTextPayload {
  v: number;
  spans: RichTextSpanData[];
  bulletLines?: number[];
}

export function stripZeroWidth(text: string): string {
  if (text.indexOf(ZERO_WIDTH_PLACEHOLDER) < 0) {
    return text;
  }
  let out: string = '';
  for (let i = 0; i < text.length; i++) {
    const ch: string = text.charAt(i);
    if (ch !== ZERO_WIDTH_PLACEHOLDER) {
      out += ch;
    }
  }
  return out;
}

export function normalizeBulletLines(raw: number[] | undefined): number[] {
  if (raw === undefined || !(raw instanceof Array)) {
    return [];
  }
  const unique: number[] = [];
  for (const item of raw) {
    if (typeof item === 'number' && !isNaN(item) && item >= 0) {
      const idx: number = Math.floor(item);
      if (unique.indexOf(idx) < 0) {
        unique.push(idx);
      }
    }
  }
  unique.sort((a: number, b: number) => a - b);
  return unique;
}

export function splitParagraphRanges(fullText: string): ParagraphRangeInfo[] {
  const out: ParagraphRangeInfo[] = [];
  let start: number = 0;
  let idx: number = 0;
  for (let i = 0; i < fullText.length; i++) {
    if (fullText.charAt(i) === '\n') {
      out.push({
        index: idx,
        start: start,
        end: i,
        text: fullText.substring(start, i)
      });
      start = i + 1;
      idx += 1;
    }
  }
  out.push({
    index: idx,
    start: start,
    end: fullText.length,
    text: fullText.substring(start)
  });
  return out;
}

export function paragraphIndexAtOffset(fullText: string, rawOffset: number): number {
  const clamped: number = Math.max(0, Math.min(fullText.length, rawOffset));
  let idx: number = 0;
  for (let i = 0; i < clamped; i++) {
    if (fullText.charAt(i) === '\n') {
      idx += 1;
    }
  }
  return idx;
}

export function shiftBulletLinesOnInsertNewline(lines: number[], paraIndex: number, keepNewLineBulleted: boolean): number[] {
  const next: number[] = [];
  for (const idx of lines) {
    if (idx <= paraIndex) {
      next.push(idx);
    } else {
      next.push(idx + 1);
    }
  }
  if (keepNewLineBulleted && next.indexOf(paraIndex + 1) < 0) {
    next.push(paraIndex + 1);
  }
  return normalizeBulletLines(next);
}

export function shiftBulletLinesOnMergeParagraphs(lines: number[], removedParaIndex: number): number[] {
  const next: number[] = [];
  for (const idx of lines) {
    if (idx < removedParaIndex) {
      next.push(idx);
    } else if (idx > removedParaIndex) {
      next.push(idx - 1);
    }
  }
  return normalizeBulletLines(next);
}

export interface NoteTodoItem {
  id: string;
  text: string;
  done: boolean;
}

export const AUDIO_MAX_BYTES: number = 64 * 1024 * 1024;
export const AUDIO_SUPPORTED_EXTS: string[] = ['.m4a', '.mp3', '.wav', '.aac', '.ogg', '.flac', '.amr'];

export interface NoteAudioAttachment {
  id: string;
  name: string;
  mime: string;
  size: number;
  durationSec: number;
  remoteFileId?: string;
  localPath?: string;
  status?: string; // 'local' | 'uploading' | 'synced' | 'error'
  transcript?: string; // 预留后续 Agent / Whisper 转文字结果
}

export const SKETCH_PAPER_BLANK: string = 'blank';
export const SKETCH_PAPER_LINED: string = 'lined';
export const SKETCH_PAPER_GRID: string = 'grid';
export const SKETCH_PAPER_DOTS: string = 'dots';
export const SKETCH_TOOL_PEN: string = 'pen';
export const SKETCH_TOOL_BALLPOINT: string = 'ballpoint';
export const SKETCH_TOOL_PENCIL: string = 'pencil';
export const SKETCH_TOOL_BRUSH: string = 'brush';
export const SKETCH_TOOL_HIGHLIGHTER: string = 'highlighter';
export const SKETCH_TOOL_ERASER: string = 'eraser';

export function normalizeSketchStrokeTool(raw: string | undefined): string {
  if (raw === SKETCH_TOOL_BALLPOINT
    || raw === SKETCH_TOOL_PENCIL
    || raw === SKETCH_TOOL_BRUSH
    || raw === SKETCH_TOOL_HIGHLIGHTER) {
    return raw;
  }
  return SKETCH_TOOL_PEN;
}

export function isPenFamilyTool(tool: string): boolean {
  return tool === SKETCH_TOOL_PEN
    || tool === SKETCH_TOOL_BALLPOINT
    || tool === SKETCH_TOOL_PENCIL
    || tool === SKETCH_TOOL_BRUSH;
}

export function sketchToolLabel(tool: string): string {
  if (tool === SKETCH_TOOL_BALLPOINT) return '圆珠笔';
  if (tool === SKETCH_TOOL_PENCIL) return '铅笔';
  if (tool === SKETCH_TOOL_BRUSH) return '毛笔';
  if (tool === SKETCH_TOOL_HIGHLIGHTER) return '荧光';
  if (tool === SKETCH_TOOL_ERASER) return '橡皮';
  return '钢笔';
}

export function sketchToolAlpha(tool: string): number {
  if (tool === SKETCH_TOOL_HIGHLIGHTER) return 0.30;
  if (tool === SKETCH_TOOL_PENCIL) return 0.70;
  return 1.0;
}
export const SKETCH_MAX_CANVAS_BYTES: number = 480 * 1024;
export const SKETCH_PRESET_COLORS_DARK: string[] = [
  '#F5F5F7',
  '#34D399',
  '#60A5FA',
  '#FBBF24',
  '#F87171',
  '#C084FC',
  '#F472B6'
];
export const SKETCH_PRESET_COLORS_LIGHT: string[] = [
  '#1D1D1F',
  '#16A34A',
  '#2563EB',
  '#D97706',
  '#E03E3E',
  '#7C3AED',
  '#DB2777'
];

export interface NoteSketchStroke {
  id: string;
  tool: string; // 'pen' | 'highlighter'
  color: string; // '#RRGGBB'
  width: number; // 基础线宽 vp (1..40)
  pts: number[]; // 扁平交错 [x0, y0, p0, x1, y1, p1, ...]（节省同步 JSON 体积）
}

export interface SketchBounds {
  minX: number;
  minY: number;
  maxX: number;
  maxY: number;
  width: number;
  height: number;
}

export interface SketchDocument {
  strokes: NoteSketchStroke[];
  paper: string; // 'blank' | 'lined' | 'grid' | 'dots'
}

export interface CanvasDataContainer {
  richText?: RichTextPayload;
  todos?: NoteTodoItem[];
  attachments?: NoteAudioAttachment[];
  strokes?: Object[];
  sketchBg?: string;
  nodes?: Object[];
  edges?: Object[];
  viewport?: Object;
  version?: number;
}

export interface HsvColor {
  h: number; // 0..360
  s: number; // 0..1
  v: number; // 0..1
}

export interface RgbColor {
  r: number; // 0..255
  g: number; // 0..255
  b: number; // 0..255
}

export function normalizeHexColor(raw: string): string {
  const s: string = raw.trim();
  if (s === '') {
    return '';
  }
  const lower: string = s.toLowerCase();
  if (lower.startsWith('rgba(') || lower.startsWith('rgb(')) {
    const startIdx: number = s.indexOf('(');
    const endIdx: number = s.indexOf(')');
    if (startIdx >= 0 && endIdx > startIdx) {
      const parts: string[] = s.substring(startIdx + 1, endIdx).split(',');
      if (parts.length >= 3) {
        const r: number = clampByte(parseFloat(parts[0]));
        const g: number = clampByte(parseFloat(parts[1]));
        const b: number = clampByte(parseFloat(parts[2]));
        return rgbToHex(r, g, b);
      }
    }
    return '';
  }
  if (!s.startsWith('#')) {
    return '';
  }
  const hex: string = s.substring(1).toUpperCase();
  if (!isHexString(hex)) {
    return '';
  }
  if (hex.length === 3) {
    return '#' + hex.charAt(0) + hex.charAt(0)
      + hex.charAt(1) + hex.charAt(1)
      + hex.charAt(2) + hex.charAt(2);
  }
  if (hex.length === 6) {
    return '#' + hex;
  }
  if (hex.length === 8) {
    // HarmonyOS ResourceColor 常见格式为 #AARRGGBB
    return '#' + hex.substring(2, 8);
  }
  return '';
}

function isHexString(s: string): boolean {
  if (s.length === 0) {
    return false;
  }
  for (let i = 0; i < s.length; i++) {
    const code: number = s.charCodeAt(i);
    const isNum: boolean = code >= 48 && code <= 57;
    const isUpper: boolean = code >= 65 && code <= 70;
    if (!isNum && !isUpper) {
      return false;
    }
  }
  return true;
}

function clampByte(n: number): number {
  if (isNaN(n)) {
    return 0;
  }
  return Math.max(0, Math.min(255, Math.round(n)));
}

function byteToHex(n: number): string {
  const clamped: number = clampByte(n);
  const str: string = clamped.toString(16).toUpperCase();
  return str.length < 2 ? '0' + str : str;
}

export function rgbToHex(r: number, g: number, b: number): string {
  return '#' + byteToHex(r) + byteToHex(g) + byteToHex(b);
}

export function hexToRgb(hexInput: string): RgbColor {
  const norm: string = normalizeHexColor(hexInput);
  if (norm === '') {
    return { r: 0, g: 0, b: 0 };
  }
  const r: number = parseInt(norm.substring(1, 3), 16);
  const g: number = parseInt(norm.substring(3, 5), 16);
  const b: number = parseInt(norm.substring(5, 7), 16);
  return { r: r, g: g, b: b };
}

export function hsvToRgb(hInput: number, sInput: number, vInput: number): RgbColor {
  let h: number = hInput % 360;
  if (h < 0) {
    h += 360;
  }
  const s: number = Math.max(0, Math.min(1, sInput));
  const v: number = Math.max(0, Math.min(1, vInput));
  const c: number = v * s;
  const x: number = c * (1 - Math.abs(((h / 60) % 2) - 1));
  const m: number = v - c;
  let r1: number = 0;
  let g1: number = 0;
  let b1: number = 0;
  if (h < 60) {
    r1 = c;
    g1 = x;
  } else if (h < 120) {
    r1 = x;
    g1 = c;
  } else if (h < 180) {
    g1 = c;
    b1 = x;
  } else if (h < 240) {
    g1 = x;
    b1 = c;
  } else if (h < 300) {
    r1 = x;
    b1 = c;
  } else {
    r1 = c;
    b1 = x;
  }
  return {
    r: clampByte((r1 + m) * 255),
    g: clampByte((g1 + m) * 255),
    b: clampByte((b1 + m) * 255)
  };
}

export function hsvToHex(h: number, s: number, v: number): string {
  const rgb: RgbColor = hsvToRgb(h, s, v);
  return rgbToHex(rgb.r, rgb.g, rgb.b);
}

export function hexToHsv(hexInput: string): HsvColor {
  const norm: string = normalizeHexColor(hexInput);
  if (norm === '') {
    return { h: 210, s: 0.75, v: 0.92 };
  }
  const rgb: RgbColor = hexToRgb(norm);
  const r: number = rgb.r / 255;
  const g: number = rgb.g / 255;
  const b: number = rgb.b / 255;
  const maxC: number = Math.max(r, g, b);
  const minC: number = Math.min(r, g, b);
  const delta: number = maxC - minC;
  let h: number = 0;
  if (delta > 0.00001) {
    if (maxC === r) {
      h = 60 * (((g - b) / delta) % 6);
    } else if (maxC === g) {
      h = 60 * (((b - r) / delta) + 2);
    } else {
      h = 60 * (((r - g) / delta) + 4);
    }
    if (h < 0) {
      h += 360;
    }
  }
  const s: number = maxC <= 0.00001 ? 0 : (delta / maxC);
  return { h: h, s: s, v: maxC };
}

export function normalizeRichSpan(raw: RichTextSpanData): RichTextSpanData {
  const out: RichTextSpanData = {
    t: raw.t
  };
  if (raw.b === true) {
    out.b = true;
  }
  if (raw.i === true) {
    out.i = true;
  }
  if (raw.u === true) {
    out.u = true;
  }
  if (raw.s === true) {
    out.s = true;
  }
  if (raw.sz !== undefined && !isNaN(raw.sz) && raw.sz > 0) {
    const clamped: number = clampRichFontSize(raw.sz);
    if (clamped !== DEFAULT_RICH_FONT_SIZE) {
      out.sz = clamped;
    }
  }
  if (raw.c !== undefined && raw.c !== '') {
    const col: string = normalizeHexColor(raw.c);
    if (col !== '') {
      out.c = col;
    }
  }
  return out;
}

export function sameRichStyle(a: RichTextSpanData, b: RichTextSpanData): boolean {
  const aBold: boolean = a.b === true;
  const bBold: boolean = b.b === true;
  const aItalic: boolean = a.i === true;
  const bItalic: boolean = b.i === true;
  const aUnderline: boolean = a.u === true;
  const bUnderline: boolean = b.u === true;
  const aStrike: boolean = a.s === true;
  const bStrike: boolean = b.s === true;
  const aSize: number = a.sz !== undefined ? Math.round(a.sz) : DEFAULT_RICH_FONT_SIZE;
  const bSize: number = b.sz !== undefined ? Math.round(b.sz) : DEFAULT_RICH_FONT_SIZE;
  const aColor: string = a.c !== undefined ? normalizeHexColor(a.c) : '';
  const bColor: string = b.c !== undefined ? normalizeHexColor(b.c) : '';
  return aBold === bBold
    && aItalic === bItalic
    && aUnderline === bUnderline
    && aStrike === bStrike
    && aSize === bSize
    && aColor === bColor;
}

export function compactRichSpans(rawSpans: RichTextSpanData[]): RichTextSpanData[] {
  const out: RichTextSpanData[] = [];
  for (const raw of rawSpans) {
    const cleanText: string = stripZeroWidth(raw.t);
    if (cleanText === '') {
      continue;
    }
    const cleaned: RichTextSpanData = {
      t: cleanText,
      b: raw.b,
      i: raw.i,
      u: raw.u,
      s: raw.s,
      sz: raw.sz,
      c: raw.c
    };
    const norm: RichTextSpanData = normalizeRichSpan(cleaned);
    if (out.length > 0 && sameRichStyle(out[out.length - 1], norm)) {
      out[out.length - 1].t = out[out.length - 1].t + norm.t;
    } else {
      out.push(norm);
    }
  }
  return out;
}

export function plainTextFromSpans(spans: RichTextSpanData[]): string {
  let out: string = '';
  for (const sp of spans) {
    out += stripZeroWidth(sp.t);
  }
  return out;
}

export function hasAnyRichFormatting(spans: RichTextSpanData[], bulletLines?: number[]): boolean {
  if (bulletLines !== undefined && bulletLines.length > 0) {
    return true;
  }
  for (const sp of spans) {
    if (sp.b === true || sp.i === true || sp.u === true || sp.s === true) {
      return true;
    }
    if (sp.sz !== undefined && Math.round(sp.sz) !== DEFAULT_RICH_FONT_SIZE) {
      return true;
    }
    if (sp.c !== undefined && normalizeHexColor(sp.c) !== '') {
      return true;
    }
  }
  return false;
}

export function parseCanvasContainer(canvasJson: string): CanvasDataContainer {
  if (canvasJson.trim() === '') {
    return {};
  }
  try {
    const parsed: CanvasDataContainer = JSON.parse(canvasJson) as CanvasDataContainer;
    if (parsed !== undefined && parsed !== null && typeof parsed === 'object') {
      return parsed;
    }
  } catch (_e) {
    // ignore malformed canvasJson
  }
  return {};
}

export function hasExtraCanvasFields(container: CanvasDataContainer): boolean {
  return container.strokes !== undefined
    || container.sketchBg !== undefined
    || container.attachments !== undefined
    || container.nodes !== undefined
    || container.edges !== undefined
    || container.viewport !== undefined
    || container.version !== undefined;
}

export function embedRichTextInCanvasJson(
  existingCanvasJson: string,
  rawSpans: RichTextSpanData[],
  rawBulletLines?: number[]
): string {
  const container: CanvasDataContainer = parseCanvasContainer(existingCanvasJson);
  const compacted: RichTextSpanData[] = compactRichSpans(rawSpans);
  const bullets: number[] = normalizeBulletLines(rawBulletLines);
  const next: CanvasDataContainer = {};
  if (container.todos !== undefined) {
    const cleanTodos: NoteTodoItem[] = normalizeNoteTodos(container.todos);
    if (cleanTodos.length > 0) {
      next.todos = cleanTodos;
    }
  }
  if (container.strokes !== undefined) {
    next.strokes = container.strokes;
  }
  if (container.sketchBg !== undefined) {
    next.sketchBg = container.sketchBg;
  }
  if (container.attachments !== undefined) {
    next.attachments = container.attachments;
  }
  if (container.nodes !== undefined) {
    next.nodes = container.nodes;
  }
  if (container.edges !== undefined) {
    next.edges = container.edges;
  }
  if (container.viewport !== undefined) {
    next.viewport = container.viewport;
  }
  if (container.version !== undefined) {
    next.version = container.version;
  }
  if (hasAnyRichFormatting(compacted, bullets) && (compacted.length > 0 || bullets.length > 0)) {
    const payload: RichTextPayload = {
      v: 1,
      spans: compacted
    };
    if (bullets.length > 0) {
      payload.bulletLines = bullets;
    }
    next.richText = payload;
  }
  if (next.richText === undefined && next.todos === undefined && !hasExtraCanvasFields(next)) {
    return '';
  }
  return JSON.stringify(next);
}

let todoSeqCounter: number = 0;

export function newNoteTodoItem(text: string = '', done: boolean = false): NoteTodoItem {
  todoSeqCounter += 1;
  return {
    id: 'td_' + Date.now().toString(36) + '_' + todoSeqCounter.toString(36),
    text: text,
    done: done
  };
}

export function normalizeNoteTodos(raw: NoteTodoItem[] | undefined): NoteTodoItem[] {
  if (raw === undefined || !(raw instanceof Array)) {
    return [];
  }
  const out: NoteTodoItem[] = [];
  for (const item of raw) {
    if (item === undefined || item === null) {
      continue;
    }
    const idStr: string = typeof item.id === 'string' && item.id.trim() !== ''
      ? item.id.trim()
      : newNoteTodoItem('', false).id;
    const textStr: string = typeof item.text === 'string' ? item.text : '';
    const isDone: boolean = item.done === true;
    out.push({
      id: idStr,
      text: textStr,
      done: isDone
    });
  }
  return out;
}

export function countDoneTodos(todos: NoteTodoItem[]): number {
  let doneCount: number = 0;
  for (const item of todos) {
    if (item.done) {
      doneCount += 1;
    }
  }
  return doneCount;
}

export function embedTodosInCanvasJson(existingCanvasJson: string, rawTodos: NoteTodoItem[]): string {
  const container: CanvasDataContainer = parseCanvasContainer(existingCanvasJson);
  const next: CanvasDataContainer = {};
  if (container.richText !== undefined) {
    next.richText = container.richText;
  }
  if (container.strokes !== undefined) {
    next.strokes = container.strokes;
  }
  if (container.sketchBg !== undefined) {
    next.sketchBg = container.sketchBg;
  }
  if (container.attachments !== undefined) {
    next.attachments = container.attachments;
  }
  if (container.nodes !== undefined) {
    next.nodes = container.nodes;
  }
  if (container.edges !== undefined) {
    next.edges = container.edges;
  }
  if (container.viewport !== undefined) {
    next.viewport = container.viewport;
  }
  if (container.version !== undefined) {
    next.version = container.version;
  }
  // 持久化前过滤纯空白草稿行（全空的待办行不写进云端数据）
  const cleaned: NoteTodoItem[] = [];
  for (const t of normalizeNoteTodos(rawTodos)) {
    if (t.text.trim() !== '') {
      cleaned.push({
        id: t.id,
        text: t.text,
        done: t.done
      });
    }
  }
  if (cleaned.length > 0) {
    next.todos = cleaned;
  }
  if (next.richText === undefined && next.todos === undefined && !hasExtraCanvasFields(next)) {
    return '';
  }
  return JSON.stringify(next);
}

export function extractTodosFromCanvasJson(canvasJson: string): NoteTodoItem[] {
  if (canvasJson.trim() === '') {
    return [];
  }
  const container: CanvasDataContainer = parseCanvasContainer(canvasJson);
  return normalizeNoteTodos(container.todos);
}

export function formatTodosAsMarkdown(todos: NoteTodoItem[]): string {
  const lines: string[] = [];
  for (const t of todos) {
    if (t.text.trim() === '') {
      continue;
    }
    lines.push((t.done ? '- [x] ' : '- [ ] ') + t.text.trim());
  }
  return lines.join('\n');
}

export function todoSearchText(canvasJson: string): string {
  const todos: NoteTodoItem[] = extractTodosFromCanvasJson(canvasJson);
  if (todos.length === 0) {
    return '';
  }
  const parts: string[] = [];
  for (const t of todos) {
    if (t.text.trim() !== '') {
      parts.push(t.text);
    }
  }
  return parts.join('\n');
}

/**
 * 从 canvasJson 提取完整富文本载荷（spans + 非文本列表段落索引 bulletLines）。
 * 若无样式、解析失败，或与最新纯文本 `plainContent` 不一致（例如 Mac 端改过 `.md`），
 * 则安全返回 null，由编辑器回退渲染纯文本 `plainContent`。
 */
export function extractRichTextPayloadFromCanvasJson(canvasJson: string, plainContent: string): RichTextPayload | null {
  if (canvasJson.trim() === '') {
    return null;
  }
  const container: CanvasDataContainer = parseCanvasContainer(canvasJson);
  const rt: RichTextPayload | undefined = container.richText;
  if (rt === undefined || rt === null || !(rt.spans instanceof Array)) {
    return null;
  }
  const validated: RichTextSpanData[] = [];
  for (const item of rt.spans) {
    if (item !== undefined && item !== null && typeof item.t === 'string') {
      validated.push(normalizeRichSpan(item));
    }
  }
  const compacted: RichTextSpanData[] = compactRichSpans(validated);
  const bullets: number[] = normalizeBulletLines(rt.bulletLines);
  const cleanPlain: string = stripZeroWidth(plainContent);
  if (plainTextFromSpans(compacted) !== cleanPlain) {
    return null;
  }
  if (compacted.length === 0 && bullets.length === 0) {
    return null;
  }
  const result: RichTextPayload = {
    v: 1,
    spans: compacted
  };
  if (bullets.length > 0) {
    result.bulletLines = bullets;
  }
  return result;
}

export function extractRichTextFromCanvasJson(canvasJson: string, plainContent: string): RichTextSpanData[] | null {
  const payload: RichTextPayload | null = extractRichTextPayloadFromCanvasJson(canvasJson, plainContent);
  if (payload === null || payload.spans.length === 0) {
    return null;
  }
  return payload.spans;
}

let sketchSeqCounter: number = 0;

export function normalizeSketchPaper(raw: string | undefined): string {
  if (raw === SKETCH_PAPER_LINED || raw === SKETCH_PAPER_GRID || raw === SKETCH_PAPER_DOTS) {
    return raw;
  }
  return SKETCH_PAPER_BLANK;
}

export function normalizeTouchPressure(rawPressure: number | undefined): number {
  if (rawPressure === undefined || isNaN(rawPressure) || rawPressure <= 0) {
    return 0.5;
  }
  // 部分 HarmonyOS 设备/API 版本上 TouchObject.pressure 返回 [0, 65535)，另一些返回 [0, 1]
  const normalized: number = rawPressure > 1.5 ? (rawPressure / 65535.0) : rawPressure;
  return Math.max(0.12, Math.min(1.0, normalized));
}

export function roundSketchCoord(v: number): number {
  if (isNaN(v)) {
    return 0;
  }
  return Math.round(v * 10) / 10;
}

export function roundSketchPressure(p: number): number {
  return Math.round(normalizeTouchPressure(p) * 100) / 100;
}

export function clampSketchWidth(width: number, tool: string): number {
  let fallback: number = 3.5;
  if (tool === SKETCH_TOOL_HIGHLIGHTER) {
    fallback = 18;
  } else if (tool === SKETCH_TOOL_BRUSH) {
    fallback = 6;
  } else if (tool === SKETCH_TOOL_BALLPOINT) {
    fallback = 2.5;
  } else if (tool === SKETCH_TOOL_PENCIL) {
    fallback = 2.5;
  }
  if (isNaN(width) || width <= 0) {
    return fallback;
  }
  if (tool === SKETCH_TOOL_HIGHLIGHTER) {
    return Math.max(8, Math.min(40, Math.round(width * 10) / 10));
  }
  return Math.max(1, Math.min(24, Math.round(width * 10) / 10));
}

export function newSketchStroke(
  tool: string,
  color: string,
  width: number,
  startX: number,
  startY: number,
  startPressure: number
): NoteSketchStroke {
  sketchSeqCounter += 1;
  const safeTool: string = normalizeSketchStrokeTool(tool);
  const safeColor: string = normalizeHexColor(color) !== '' ? normalizeHexColor(color) : '#34D399';
  return {
    id: 'sk_' + Date.now().toString(36) + '_' + sketchSeqCounter.toString(36),
    tool: safeTool,
    color: safeColor,
    width: clampSketchWidth(width, safeTool),
    pts: [
      roundSketchCoord(startX),
      roundSketchCoord(startY),
      roundSketchPressure(startPressure)
    ]
  };
}

export function cloneSketchStroke(src: NoteSketchStroke): NoteSketchStroke {
  return {
    id: src.id,
    tool: src.tool,
    color: src.color,
    width: src.width,
    pts: src.pts.slice()
  };
}

export function cloneSketchStrokes(src: NoteSketchStroke[]): NoteSketchStroke[] {
  const out: NoteSketchStroke[] = [];
  for (const s of src) {
    out.push(cloneSketchStroke(s));
  }
  return out;
}

export function normalizeNoteStrokes(raw: Object[] | undefined): NoteSketchStroke[] {
  if (raw === undefined || !(raw instanceof Array)) {
    return [];
  }
  const out: NoteSketchStroke[] = [];
  for (const item of raw) {
    if (item === undefined || item === null || typeof item !== 'object') {
      continue;
    }
    const s: NoteSketchStroke = item as NoteSketchStroke;
    if (!(s.pts instanceof Array) || s.pts.length < 3) {
      continue;
    }
    const cleanPts: number[] = [];
    const usableLen: number = Math.floor(s.pts.length / 3) * 3;
    for (let i = 0; i < usableLen; i += 3) {
      const px: number = Number(s.pts[i]);
      const py: number = Number(s.pts[i + 1]);
      const pp: number = Number(s.pts[i + 2]);
      if (isNaN(px) || isNaN(py)) {
        continue;
      }
      cleanPts.push(roundSketchCoord(px));
      cleanPts.push(roundSketchCoord(py));
      cleanPts.push(roundSketchPressure(pp));
    }
    if (cleanPts.length < 3) {
      continue;
    }
    const safeTool: string = normalizeSketchStrokeTool(typeof s.tool === 'string' ? s.tool : undefined);
    const normColor: string = typeof s.color === 'string' ? normalizeHexColor(s.color) : '';
    const idStr: string = typeof s.id === 'string' && s.id.trim() !== ''
      ? s.id.trim()
      : ('sk_imp_' + String(out.length + 1));
    out.push({
      id: idStr,
      tool: safeTool,
      color: normColor !== '' ? normColor : '#34D399',
      width: clampSketchWidth(typeof s.width === 'number' ? s.width : 0, safeTool),
      pts: cleanPts
    });
  }
  return out;
}

export function sketchStrokeWidthAt(baseWidth: number, tool: string, pressure: number): number {
  const safeW: number = clampSketchWidth(baseWidth, tool);
  if (tool === SKETCH_TOOL_HIGHLIGHTER) {
    return safeW;
  }
  const p: number = normalizeTouchPressure(pressure);
  if (tool === SKETCH_TOOL_BALLPOINT) {
    // 圆珠笔：线宽均匀顺滑，仅轻微压感反馈
    return Math.max(0.8, safeW * (0.82 + p * 0.30));
  }
  if (tool === SKETCH_TOOL_PENCIL) {
    // 铅笔：细腻柔和，适合草稿与线框
    return Math.max(0.7, safeW * (0.55 + p * 0.70));
  }
  if (tool === SKETCH_TOOL_BRUSH) {
    // 毛笔：大动态压感，适合圈重点与标题批注
    return Math.max(0.8, safeW * (0.22 + p * 1.93));
  }
  // 钢笔：轻触收锋至 0.42× 基础粗细，重压展开至 1.55× 基础粗细，对齐 M-Pencil 自然钢笔阻尼
  return Math.max(0.8, safeW * (0.42 + p * 1.13));
}

export function computeSketchBounds(strokes: NoteSketchStroke[]): SketchBounds | null {
  let minX: number = 0;
  let minY: number = 0;
  let maxX: number = 0;
  let maxY: number = 0;
  let hasPoint: boolean = false;
  for (const s of strokes) {
    const pad: number = s.width * 0.6;
    for (let i = 0; i + 2 < s.pts.length; i += 3) {
      const x: number = s.pts[i];
      const y: number = s.pts[i + 1];
      if (!hasPoint) {
        minX = x - pad;
        maxX = x + pad;
        minY = y - pad;
        maxY = y + pad;
        hasPoint = true;
      } else {
        if (x - pad < minX) minX = x - pad;
        if (x + pad > maxX) maxX = x + pad;
        if (y - pad < minY) minY = y - pad;
        if (y + pad > maxY) maxY = y + pad;
      }
    }
  }
  if (!hasPoint) {
    return null;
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

export function isPointNearStroke(x: number, y: number, stroke: NoteSketchStroke, eraserRadius: number): boolean {
  const threshold: number = Math.max(4, eraserRadius + stroke.width * 0.55);
  const thresholdSq: number = threshold * threshold;
  const pts: number[] = stroke.pts;
  if (pts.length < 3) {
    return false;
  }
  if (pts.length < 6) {
    return distSqToSegment(x, y, pts[0], pts[1], pts[0], pts[1]) <= thresholdSq;
  }
  for (let i = 3; i + 2 < pts.length; i += 3) {
    if (distSqToSegment(x, y, pts[i - 3], pts[i - 2], pts[i], pts[i + 1]) <= thresholdSq) {
      return true;
    }
  }
  return false;
}

export interface EraserSplitResult {
  changed: boolean;
  strokes: NoteSketchStroke[];
}

function appendSplitPoint(pts: number[], x: number, y: number, p: number): void {
  const rx: number = roundSketchCoord(x);
  const ry: number = roundSketchCoord(y);
  const rp: number = roundSketchPressure(p);
  if (pts.length >= 3) {
    const lx: number = pts[pts.length - 3];
    const ly: number = pts[pts.length - 2];
    if (Math.abs(rx - lx) < 0.05 && Math.abs(ry - ly) < 0.05) {
      return;
    }
  }
  pts.push(rx);
  pts.push(ry);
  pts.push(rp);
}

/**
 * 精确区间橡皮擦（擦到哪没到哪）：
 * 计算每条线段与橡皮圆 `(ex, ey, r)` 的解析交点，仅剔除落入圆内的子段，
 * 保留圆外子段并线性插值端点压感；未命中的笔迹原样返回（changed = false）。
 */
export function splitStrokeByEraser(
  stroke: NoteSketchStroke,
  ex: number,
  ey: number,
  eraserRadius: number
): EraserSplitResult {
  const pts: number[] = stroke.pts;
  const r: number = Math.max(4, eraserRadius);
  const rSq: number = r * r;
  const count: number = Math.floor(pts.length / 3);
  if (count <= 0) {
    return { changed: false, strokes: [] };
  }
  // 单点笔迹
  if (count === 1) {
    const dx0: number = pts[0] - ex;
    const dy0: number = pts[1] - ey;
    if (dx0 * dx0 + dy0 * dy0 <= rSq) {
      return { changed: true, strokes: [] };
    }
    return { changed: false, strokes: [stroke] };
  }

  // 快速包围盒过滤
  let bbMinX: number = pts[0];
  let bbMaxX: number = pts[0];
  let bbMinY: number = pts[1];
  let bbMaxY: number = pts[1];
  for (let i = 3; i + 2 < pts.length; i += 3) {
    const px: number = pts[i];
    const py: number = pts[i + 1];
    if (px < bbMinX) bbMinX = px;
    if (px > bbMaxX) bbMaxX = px;
    if (py < bbMinY) bbMinY = py;
    if (py > bbMaxY) bbMaxY = py;
  }
  if (ex + r < bbMinX || ex - r > bbMaxX || ey + r < bbMinY || ey - r > bbMaxY) {
    return { changed: false, strokes: [stroke] };
  }

  let anyErased: boolean = false;
  const pieces: number[][] = [];
  let current: number[] = [];

  for (let i = 1; i < count; i++) {
    const ax: number = pts[(i - 1) * 3];
    const ay: number = pts[(i - 1) * 3 + 1];
    const ap: number = pts[(i - 1) * 3 + 2];
    const bx: number = pts[i * 3];
    const by: number = pts[i * 3 + 1];
    const bp: number = pts[i * 3 + 2];

    const dx: number = bx - ax;
    const dy: number = by - ay;
    const fx: number = ax - ex;
    const fy: number = ay - ey;
    const a: number = dx * dx + dy * dy;
    const c: number = fx * fx + fy * fy - rSq;

    if (a <= 0.0001) {
      if (c <= 0) {
        anyErased = true;
        if (current.length > 0) {
          pieces.push(current);
          current = [];
        }
      } else {
        appendSplitPoint(current, ax, ay, ap);
      }
      continue;
    }

    const bCoeff: number = 2 * (fx * dx + fy * dy);
    const disc: number = bCoeff * bCoeff - 4 * a * c;

    // 整段与橡皮圆无交点
    if (disc <= 0) {
      if (c <= 0) {
        anyErased = true;
        if (current.length > 0) {
          pieces.push(current);
          current = [];
        }
      } else {
        appendSplitPoint(current, ax, ay, ap);
        appendSplitPoint(current, bx, by, bp);
      }
      continue;
    }

    const sqrtDisc: number = Math.sqrt(disc);
    const tEnter: number = (-bCoeff - sqrtDisc) / (2 * a);
    const tExit: number = (-bCoeff + sqrtDisc) / (2 * a);

    // 交点全部在线段外
    if (tExit <= 0 || tEnter >= 1) {
      appendSplitPoint(current, ax, ay, ap);
      appendSplitPoint(current, bx, by, bp);
      continue;
    }

    anyErased = true;
    // 线段完全落入圆内
    if (tEnter <= 0 && tExit >= 1) {
      if (current.length > 0) {
        pieces.push(current);
        current = [];
      }
      continue;
    }

    // 前半段 [0, tEnter] 在圆外
    if (tEnter > 0) {
      appendSplitPoint(current, ax, ay, ap);
      appendSplitPoint(current, ax + dx * tEnter, ay + dy * tEnter, ap + (bp - ap) * tEnter);
      pieces.push(current);
      current = [];
    } else if (current.length > 0) {
      pieces.push(current);
      current = [];
    }

    // 后半段 [tExit, 1] 在圆外
    if (tExit < 1) {
      appendSplitPoint(current, ax + dx * tExit, ay + dy * tExit, ap + (bp - ap) * tExit);
      appendSplitPoint(current, bx, by, bp);
    }
  }

  if (current.length > 0) {
    pieces.push(current);
  }
  if (!anyErased) {
    return { changed: false, strokes: [stroke] };
  }

  const out: NoteSketchStroke[] = [];
  for (let pIdx = 0; pIdx < pieces.length; pIdx++) {
    const segPts: number[] = pieces[pIdx];
    if (segPts.length < 3) {
      continue;
    }
    // 跳过只有一个退化微点且原本为多点线条的残屑（保留 >= 2 个点的可见片段）
    if (segPts.length < 6) {
      continue;
    }
    sketchSeqCounter += 1;
    out.push({
      id: pIdx === 0 ? stroke.id : ('sk_' + Date.now().toString(36) + '_' + sketchSeqCounter.toString(36)),
      tool: stroke.tool,
      color: stroke.color,
      width: stroke.width,
      pts: segPts
    });
  }
  return { changed: true, strokes: out };
}

export function utf8ByteLength(str: string): number {
  let bytes: number = 0;
  for (let i = 0; i < str.length; i++) {
    const code: number = str.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < str.length) {
      bytes += 4;
      i += 1;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

export function embedSketchInCanvasJson(
  existingCanvasJson: string,
  rawStrokes: NoteSketchStroke[],
  rawPaper?: string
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
  if (container.nodes !== undefined) {
    next.nodes = container.nodes;
  }
  if (container.edges !== undefined) {
    next.edges = container.edges;
  }
  if (container.viewport !== undefined) {
    next.viewport = container.viewport;
  }
  if (container.version !== undefined) {
    next.version = container.version;
  }
  const rawObjs: Object[] = [];
  for (const rs of rawStrokes) {
    rawObjs.push(rs);
  }
  const cleanStrokes: NoteSketchStroke[] = normalizeNoteStrokes(rawObjs);
  if (cleanStrokes.length > 0) {
    const outObjs: Object[] = [];
    for (const cs of cleanStrokes) {
      outObjs.push(cs);
    }
    next.strokes = outObjs;
  }
  const paper: string = normalizeSketchPaper(rawPaper !== undefined ? rawPaper : container.sketchBg);
  if (paper !== SKETCH_PAPER_BLANK) {
    next.sketchBg = paper;
  }
  if (next.richText === undefined && next.todos === undefined && !hasExtraCanvasFields(next)) {
    return '';
  }
  return JSON.stringify(next);
}

export function extractSketchFromCanvasJson(canvasJson: string): SketchDocument {
  if (canvasJson.trim() === '') {
    return { strokes: [], paper: SKETCH_PAPER_BLANK };
  }
  const container: CanvasDataContainer = parseCanvasContainer(canvasJson);
  return {
    strokes: normalizeNoteStrokes(container.strokes),
    paper: normalizeSketchPaper(container.sketchBg)
  };
}

export function countSketchStrokes(canvasJson: string): number {
  return extractSketchFromCanvasJson(canvasJson).strokes.length;
}

let audioSeqCounter: number = 0;

export function audioFileExt(name: string): string {
  const clean: string = name.trim().toLowerCase();
  const dot: number = clean.lastIndexOf('.');
  if (dot < 0 || dot >= clean.length - 1) {
    return '';
  }
  return clean.substring(dot);
}

export function isSupportedAudioName(name: string): boolean {
  const ext: string = audioFileExt(name);
  return AUDIO_SUPPORTED_EXTS.indexOf(ext) >= 0;
}

export function guessAudioMime(name: string): string {
  const ext: string = audioFileExt(name);
  if (ext === '.mp3') return 'audio/mpeg';
  if (ext === '.wav') return 'audio/wav';
  if (ext === '.ogg') return 'audio/ogg';
  if (ext === '.flac') return 'audio/flac';
  if (ext === '.amr') return 'audio/amr';
  if (ext === '.aac') return 'audio/aac';
  return 'audio/mp4';
}

export function formatAudioDuration(seconds: number): string {
  const safe: number = (isNaN(seconds) || seconds < 0) ? 0 : Math.floor(seconds);
  const mins: number = Math.floor(safe / 60);
  const secs: number = safe % 60;
  const mm: string = mins < 10 ? ('0' + String(mins)) : String(mins);
  const ss: string = secs < 10 ? ('0' + String(secs)) : String(secs);
  return mm + ':' + ss;
}

export function formatAudioSize(bytes: number): string {
  if (isNaN(bytes) || bytes <= 0) {
    return '0 KB';
  }
  if (bytes < 1024) {
    return String(Math.round(bytes)) + ' B';
  }
  if (bytes < 1024 * 1024) {
    return (bytes / 1024).toFixed(bytes < 10240 ? 1 : 0) + ' KB';
  }
  return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
}

export function newAudioAttachmentId(): string {
  audioSeqCounter += 1;
  return 'aud_' + Date.now().toString(36) + '_' + audioSeqCounter.toString(36);
}

export function newAudioAttachment(
  id: string,
  name: string,
  size: number,
  durationSec: number,
  localPath: string
): NoteAudioAttachment {
  const safeName: string = name.trim() === '' ? '录音.m4a' : name.trim();
  return {
    id: id.trim() === '' ? newAudioAttachmentId() : id.trim(),
    name: safeName,
    mime: guessAudioMime(safeName),
    size: Math.max(0, Math.round(size)),
    durationSec: Math.max(0, Math.round(durationSec)),
    localPath: localPath,
    status: 'local'
  };
}

export function normalizeNoteAttachments(raw: NoteAudioAttachment[] | undefined): NoteAudioAttachment[] {
  if (raw === undefined || !(raw instanceof Array)) {
    return [];
  }
  const out: NoteAudioAttachment[] = [];
  for (const item of raw) {
    if (item === undefined || item === null || typeof item !== 'object') {
      continue;
    }
    const idStr: string = typeof item.id === 'string' && item.id.trim() !== ''
      ? item.id.trim()
      : newAudioAttachmentId();
    const nameStr: string = typeof item.name === 'string' && item.name.trim() !== ''
      ? item.name.trim()
      : '录音.m4a';
    const mimeStr: string = typeof item.mime === 'string' && item.mime.trim() !== ''
      ? item.mime.trim()
      : guessAudioMime(nameStr);
    const sizeNum: number = (typeof item.size === 'number' && !isNaN(item.size) && item.size >= 0)
      ? Math.round(item.size)
      : 0;
    const durNum: number = (typeof item.durationSec === 'number' && !isNaN(item.durationSec) && item.durationSec >= 0)
      ? Math.round(item.durationSec)
      : 0;
    const clean: NoteAudioAttachment = {
      id: idStr,
      name: nameStr,
      mime: mimeStr,
      size: sizeNum,
      durationSec: durNum
    };
    if (typeof item.remoteFileId === 'string' && item.remoteFileId.trim() !== '') {
      clean.remoteFileId = item.remoteFileId.trim();
    }
    if (typeof item.localPath === 'string' && item.localPath.trim() !== '') {
      clean.localPath = item.localPath.trim();
    }
    if (typeof item.status === 'string' && item.status.trim() !== '') {
      clean.status = item.status.trim();
    } else if (clean.remoteFileId !== undefined) {
      clean.status = 'synced';
    } else {
      clean.status = 'local';
    }
    if (typeof item.transcript === 'string' && item.transcript.trim() !== '') {
      clean.transcript = item.transcript;
    }
    out.push(clean);
  }
  return out;
}

export function embedAttachmentsInCanvasJson(
  existingCanvasJson: string,
  rawAttachments: NoteAudioAttachment[]
): string {
  const container: CanvasDataContainer = parseCanvasContainer(existingCanvasJson);
  const next: CanvasDataContainer = {};
  if (container.richText !== undefined) {
    next.richText = container.richText;
  }
  if (container.todos !== undefined) {
    next.todos = container.todos;
  }
  if (container.strokes !== undefined) {
    next.strokes = container.strokes;
  }
  if (container.sketchBg !== undefined) {
    next.sketchBg = container.sketchBg;
  }
  if (container.nodes !== undefined) {
    next.nodes = container.nodes;
  }
  if (container.edges !== undefined) {
    next.edges = container.edges;
  }
  if (container.viewport !== undefined) {
    next.viewport = container.viewport;
  }
  if (container.version !== undefined) {
    next.version = container.version;
  }
  const cleanList: NoteAudioAttachment[] = normalizeNoteAttachments(rawAttachments);
  if (cleanList.length > 0) {
    next.attachments = cleanList;
  }
  if (next.richText === undefined && next.todos === undefined && !hasExtraCanvasFields(next)) {
    return '';
  }
  return JSON.stringify(next);
}

export function extractAttachmentsFromCanvasJson(canvasJson: string): NoteAudioAttachment[] {
  if (canvasJson.trim() === '') {
    return [];
  }
  const container: CanvasDataContainer = parseCanvasContainer(canvasJson);
  return normalizeNoteAttachments(container.attachments);
}

export function countAudioAttachments(canvasJson: string): number {
  return extractAttachmentsFromCanvasJson(canvasJson).length;
}
