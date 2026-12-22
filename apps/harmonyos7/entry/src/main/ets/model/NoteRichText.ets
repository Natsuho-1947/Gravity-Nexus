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

export interface CanvasDataContainer {
  richText?: RichTextPayload;
  todos?: NoteTodoItem[];
  strokes?: Object[];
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

function parseCanvasContainer(canvasJson: string): CanvasDataContainer {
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

function hasExtraCanvasFields(container: CanvasDataContainer): boolean {
  return container.strokes !== undefined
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
