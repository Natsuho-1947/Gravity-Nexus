/**
 * 笔记富文本编解码、canvasData 保留合并与 HSV 圆形色盘色彩换算测试。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import {
  EquationEvalResult,
  normalizeMathOcrText,
  tryEvaluateEquation
} from '../../../main/ets/model/HandwriteMath';
import {
  autoLayoutMindTree,
  BOARD_EDGE_STYLE_STEP,
  BOARD_EDGE_STYLE_STRAIGHT,
  BOARD_NODE_SHAPE_DIAMOND,
  BOARD_PACK_FORMAT,
  BoardPoint,
  boardSearchText,
  buildBoardPack,
  computeFitViewport,
  countBoardEdges,
  countBoardNodes,
  embedBoardInCanvasJson,
  extractBoardFromCanvasJson,
  findNodesInRect,
  formatBoardAsMarkdown,
  hitTestBoardEdge,
  isBoardImageName,
  MergedSubgraphResult,
  mergeSubgraphIntoDocument,
  MindBoardDocument,
  MindBoardEdge,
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
  normalizeBoardUrl,
  parseBoardPack,
  screenToWorld,
  serializeBoardPack,
  snapBoardCoord,
  worldToScreen,
  zoomViewportAroundPoint
} from '../../../main/ets/model/NoteBoardModel';
import {
  clampRichFontSize,
  compactRichSpans,
  computeSketchBounds,
  countAudioAttachments,
  countDoneTodos,
  countSketchStrokes,
  DEFAULT_RICH_FONT_SIZE,
  embedAttachmentsInCanvasJson,
  embedRichTextInCanvasJson,
  embedSketchInCanvasJson,
  embedTodosInCanvasJson,
  EraserSplitResult,
  extractAttachmentsFromCanvasJson,
  extractRichTextPayloadFromCanvasJson,
  extractSketchFromCanvasJson,
  extractTodosFromCanvasJson,
  formatAudioDuration,
  formatAudioSize,
  formatTodosAsMarkdown,
  guessAudioMime,
  hexToHsv,
  hexToRgb,
  HsvColor,
  hsvToHex,
  isPointNearStroke,
  isSupportedAudioName,
  newAudioAttachment,
  newSketchStroke,
  normalizeHexColor,
  normalizeTouchPressure,
  NoteAudioAttachment,
  NoteSketchStroke,
  NoteTodoItem,
  paragraphIndexAtOffset,
  plainTextFromSpans,
  RgbColor,
  rgbToHex,
  RichTextPayload,
  RichTextSpanData,
  shiftBulletLinesOnInsertNewline,
  shiftBulletLinesOnMergeParagraphs,
  SKETCH_PAPER_GRID,
  SKETCH_TOOL_BALLPOINT,
  SKETCH_TOOL_BRUSH,
  SKETCH_TOOL_HIGHLIGHTER,
  SKETCH_TOOL_PEN,
  SKETCH_TOOL_PENCIL,
  SketchBounds,
  SketchDocument,
  sketchStrokeWidthAt,
  sketchToolAlpha,
  sketchToolLabel,
  splitParagraphRanges,
  splitStrokeByEraser,
  stripZeroWidth,
  todoSearchText,
  utf8ByteLength,
  ZERO_WIDTH_PLACEHOLDER
} from '../../../main/ets/model/NoteRichText';
import { LocalNoteItem, NoteSyncEngine } from '../../../main/ets/model/NoteStore';
import { CUSTOM_COLOR_SLOT_COUNT, ThemeStore } from '../../../main/ets/model/ThemeStore';

export default function notesRichTextTest() {
  describe('NotesRichTextTest', () => {
    beforeEach(() => {
      ThemeStore.initDefaults();
      ThemeStore.setNotesSyncEnabled(false);
      NoteSyncEngine.resetForTest();
    });

    afterEach(() => {
      NoteSyncEngine.resetForTest();
    });

    it('normalizes hex and rgb colors and round-trips HSV <-> Hex', 0, () => {
      expect(normalizeHexColor('#f0a')).assertEqual('#FF00AA');
      expect(normalizeHexColor('#ff2563eb')).assertEqual('#2563EB');
      expect(normalizeHexColor('rgb(22, 163, 74)')).assertEqual('#16A34A');
      expect(normalizeHexColor('invalid')).assertEqual('');

      const hsv: HsvColor = hexToHsv('#E03E3E');
      expect(hsvToHex(hsv.h, hsv.s, hsv.v)).assertEqual('#E03E3E');
      expect(hsvToHex(0, 0, 1)).assertEqual('#FFFFFF');
      expect(hsvToHex(120, 1, 0)).assertEqual('#000000');
    });

    it('compacts adjacent identical spans and drops default values', 0, () => {
      const spans: RichTextSpanData[] = [
        { t: 'Hello ', b: false, sz: DEFAULT_RICH_FONT_SIZE, c: '' },
        { t: 'World', sz: 15 },
        { t: '!', b: true, c: '#ffE03E3E' },
        { t: '!', b: true, c: '#E03E3E' }
      ];
      const compacted: RichTextSpanData[] = compactRichSpans(spans);
      expect(compacted.length).assertEqual(2);
      expect(compacted[0].t).assertEqual('Hello World');
      expect(compacted[0].b).assertUndefined();
      expect(compacted[0].sz).assertUndefined();
      expect(compacted[1].t).assertEqual('!!');
      expect(compacted[1].b).assertTrue();
      expect(compacted[1].c).assertEqual('#E03E3E');
      expect(plainTextFromSpans(compacted)).assertEqual('Hello World!!');
    });

    it('embeds and extracts richText while preserving other canvasData fields', 0, () => {
      const existingCanvas: string = '{"version":2,"strokes":[{"id":"s1"}]}';
      const spans: RichTextSpanData[] = [
        { t: '重要', b: true, c: '#E03E3E' },
        { t: '事项', s: true }
      ];
      const embedded: string = embedRichTextInCanvasJson(existingCanvas, spans, [0, 2, 2]);
      expect(embedded.indexOf('"strokes"')).assertLarger(-1);
      expect(embedded.indexOf('"richText"')).assertLarger(-1);
      expect(embedded.indexOf('"bulletLines":[0,2]')).assertLarger(-1);

      const extracted: RichTextPayload | null = extractRichTextPayloadFromCanvasJson(embedded, '重要事项');
      expect(extracted !== null).assertTrue();
      if (extracted !== null) {
        expect(extracted.spans.length).assertEqual(2);
        expect(extracted.spans[0].b).assertTrue();
        expect(extracted.spans[0].c).assertEqual('#E03E3E');
        expect(extracted.spans[1].s).assertTrue();
        expect(extracted.bulletLines !== undefined && extracted.bulletLines.length === 2).assertTrue();
      }

      // 纯文本被其他端改写后，应安全返回 null 回退纯文本
      const mismatched: RichTextPayload | null = extractRichTextPayloadFromCanvasJson(embedded, 'Mac改过的新正文');
      expect(mismatched).assertNull();

      // 无样式的纯文本不产生冗余 richText JSON
      const plainOnly: string = embedRichTextInCanvasJson('', [{ t: '普通文字' }]);
      expect(plainOnly).assertEqual('');

      // 仅含非文本列表的纯文本也应保存 bulletLines 且剥离零宽占位符
      const bulletOnly: string = embedRichTextInCanvasJson('', [{ t: ZERO_WIDTH_PLACEHOLDER + '第一项\n第二项' }], [0, 1]);
      const bulletPayload: RichTextPayload | null = extractRichTextPayloadFromCanvasJson(bulletOnly, '第一项\n第二项');
      expect(bulletPayload !== null).assertTrue();
      expect(stripZeroWidth(ZERO_WIDTH_PLACEHOLDER + '测试')).assertEqual('测试');
      expect(splitParagraphRanges('第一行\n第二行').length).assertEqual(2);
      expect(paragraphIndexAtOffset('第一行\n第二行', 4)).assertEqual(1);
      expect(shiftBulletLinesOnInsertNewline([0, 2], 0, true).join(',')).assertEqual('0,1,3');
      expect(shiftBulletLinesOnMergeParagraphs([0, 1, 3], 1).join(',')).assertEqual('0,2');
    });

    it('persists optional canvasJson through NoteSyncEngine.saveLocalDraft', 0, () => {
      const canvasJson: string = embedRichTextInCanvasJson('', [
        { t: '加粗标题', b: true, sz: 18 }
      ]);
      const created: LocalNoteItem = NoteSyncEngine.saveLocalDraft(
        '',
        '富文本测试',
        '加粗标题',
        ['测试'],
        '',
        false,
        'markdown',
        canvasJson
      );
      expect(created.canvasJson).assertEqual(canvasJson);

      // 不传 canvasJson 的后续更新应保留原有富文本数据
      const updated: LocalNoteItem = NoteSyncEngine.saveLocalDraft(
        created.id,
        '富文本测试-改标题',
        '加粗标题',
        ['测试'],
        '',
        true,
        'markdown'
      );
      expect(updated.canvasJson).assertEqual(canvasJson);
    });

    it('clamps custom font sizes to 10-40fp range', 0, () => {
      expect(clampRichFontSize(6)).assertEqual(10);
      expect(clampRichFontSize(23.4)).assertEqual(23);
      expect(clampRichFontSize(99)).assertEqual(40);
      expect(clampRichFontSize(0)).assertEqual(DEFAULT_RICH_FONT_SIZE);
    });

    it('embeds and extracts native todos while preserving richText and formatting markdown', 0, () => {
      const baseRich: string = embedRichTextInCanvasJson('', [{ t: '说明', b: true }], [0]);
      const sampleTodos: NoteTodoItem[] = [
        { id: 't1', text: '买牛奶', done: false },
        { id: 't2', text: '发周报', done: true },
        { id: 't3', text: '   ', done: false }
      ];
      const merged: string = embedTodosInCanvasJson(baseRich, sampleTodos);
      expect(merged.indexOf('"richText"')).assertLarger(-1);
      expect(merged.indexOf('"todos"')).assertLarger(-1);

      const loaded: NoteTodoItem[] = extractTodosFromCanvasJson(merged);
      expect(loaded.length).assertEqual(2);
      expect(countDoneTodos(loaded)).assertEqual(1);
      expect(loaded[0].text).assertEqual('买牛奶');
      expect(loaded[1].done).assertTrue();
      expect(formatTodosAsMarkdown(loaded)).assertEqual('- [ ] 买牛奶\n- [x] 发周报');
      expect(todoSearchText(merged).indexOf('发周报')).assertLarger(-1);

      // 重新保存 richText 时应保留既有 todos
      const reSaved: string = embedRichTextInCanvasJson(merged, [{ t: '说明', b: true }], [0]);
      expect(extractTodosFromCanvasJson(reSaved).length).assertEqual(2);
    });

    it('embeds and extracts sketch strokes with coexistence, pressure, bounds, and eraser hit-test', 0, () => {
      // 压感兼容 [0, 1] 与 [0, 65535) 双量程
      expect(normalizeTouchPressure(undefined)).assertEqual(0.5);
      expect(normalizeTouchPressure(0.8)).assertEqual(0.8);
      expect(normalizeTouchPressure(32767) > 0.49 && normalizeTouchPressure(32767) < 0.51).assertTrue();
      expect(sketchStrokeWidthAt(4, SKETCH_TOOL_PEN, 1.0) > sketchStrokeWidthAt(4, SKETCH_TOOL_PEN, 0.2)).assertTrue();
      expect(sketchStrokeWidthAt(18, SKETCH_TOOL_HIGHLIGHTER, 0.1)).assertEqual(18);
      // 多种笔具动态压感、透明度与标签
      expect(sketchStrokeWidthAt(4, SKETCH_TOOL_BRUSH, 1.0) > sketchStrokeWidthAt(4, SKETCH_TOOL_PEN, 1.0)).assertTrue();
      expect(sketchStrokeWidthAt(4, SKETCH_TOOL_BALLPOINT, 1.0) - sketchStrokeWidthAt(4, SKETCH_TOOL_BALLPOINT, 0.2)
        < sketchStrokeWidthAt(4, SKETCH_TOOL_PEN, 1.0) - sketchStrokeWidthAt(4, SKETCH_TOOL_PEN, 0.2)).assertTrue();
      expect(sketchToolAlpha(SKETCH_TOOL_PENCIL) < 1.0).assertTrue();
      expect(sketchToolLabel(SKETCH_TOOL_BRUSH)).assertEqual('毛笔');

      const penStroke: NoteSketchStroke = newSketchStroke(SKETCH_TOOL_PEN, '#34D399', 4, 10, 20, 0.6);
      penStroke.pts.push(110);
      penStroke.pts.push(20);
      penStroke.pts.push(0.9);
      const hiStroke: NoteSketchStroke = newSketchStroke(SKETCH_TOOL_HIGHLIGHTER, '#FBBF24', 18, 10, 80, 0.5);
      hiStroke.pts.push(60);
      hiStroke.pts.push(80);
      hiStroke.pts.push(0.5);

      const baseRich: string = embedRichTextInCanvasJson('', [{ t: '草图说明', b: true }]);
      const baseWithTodo: string = embedTodosInCanvasJson(baseRich, [{ id: 't1', text: '复核方案', done: false }]);
      const merged: string = embedSketchInCanvasJson(baseWithTodo, [penStroke, hiStroke], SKETCH_PAPER_GRID);

      expect(merged.indexOf('"richText"')).assertLarger(-1);
      expect(merged.indexOf('"todos"')).assertLarger(-1);
      expect(merged.indexOf('"strokes"')).assertLarger(-1);
      expect(merged.indexOf('"sketchBg":"grid"')).assertLarger(-1);
      expect(countSketchStrokes(merged)).assertEqual(2);

      const doc: SketchDocument = extractSketchFromCanvasJson(merged);
      expect(doc.paper).assertEqual(SKETCH_PAPER_GRID);
      expect(doc.strokes.length).assertEqual(2);
      expect(doc.strokes[0].tool).assertEqual(SKETCH_TOOL_PEN);
      expect(doc.strokes[1].tool).assertEqual(SKETCH_TOOL_HIGHLIGHTER);

      const bounds: SketchBounds | null = computeSketchBounds(doc.strokes);
      expect(bounds !== null).assertTrue();
      if (bounds !== null) {
        expect(bounds.width > 90).assertTrue();
        expect(bounds.height > 50).assertTrue();
      }

      // 橡皮命中检测
      expect(isPointNearStroke(60, 22, doc.strokes[0], 10)).assertTrue();
      expect(isPointNearStroke(60, 200, doc.strokes[0], 10)).assertFalse();

      // 精确区间橡皮擦：擦长线中间应切成两段（保留两端 + 插值压感），未命中原样返回
      const splitMid: EraserSplitResult = splitStrokeByEraser(doc.strokes[0], 60, 20, 15);
      expect(splitMid.changed).assertTrue();
      expect(splitMid.strokes.length).assertEqual(2);
      expect(splitMid.strokes[0].pts[0]).assertEqual(10);
      expect(Math.abs(splitMid.strokes[0].pts[3] - 45) < 0.5).assertTrue();
      expect(Math.abs(splitMid.strokes[1].pts[0] - 75) < 0.5).assertTrue();
      expect(splitMid.strokes[1].pts[3]).assertEqual(110);
      const splitMiss: EraserSplitResult = splitStrokeByEraser(doc.strokes[0], 60, 120, 10);
      expect(splitMiss.changed).assertFalse();
      expect(splitMiss.strokes.length).assertEqual(1);
      // 擦除端点只截断该端
      const splitEnd: EraserSplitResult = splitStrokeByEraser(doc.strokes[0], 10, 20, 20);
      expect(splitEnd.changed).assertTrue();
      expect(splitEnd.strokes.length).assertEqual(1);
      expect(Math.abs(splitEnd.strokes[0].pts[0] - 30) < 0.5).assertTrue();
      // 全覆盖删除整条
      const splitAll: EraserSplitResult = splitStrokeByEraser(doc.strokes[0], 60, 20, 100);
      expect(splitAll.changed).assertTrue();
      expect(splitAll.strokes.length).assertEqual(0);

      // UTF-8 字节计算（中文占 3 字节）
      expect(utf8ByteLength('abc')).assertEqual(3);
      expect(utf8ByteLength('中')).assertEqual(3);

      // 反向保存 richText 与 todos 不丢 strokes/sketchBg
      const afterRich: string = embedRichTextInCanvasJson(merged, [{ t: '草图说明', b: true }]);
      expect(countSketchStrokes(afterRich)).assertEqual(2);
      expect(extractSketchFromCanvasJson(afterRich).paper).assertEqual(SKETCH_PAPER_GRID);
      const afterTodo: string = embedTodosInCanvasJson(afterRich, [{ id: 't1', text: '复核方案', done: true }]);
      expect(countSketchStrokes(afterTodo)).assertEqual(2);
    });

    it('persists 16 custom color slots and round-trips RGB <-> Hex', 0, () => {
      const rgb: RgbColor = hexToRgb('#34D399');
      expect(rgb.r).assertEqual(52);
      expect(rgb.g).assertEqual(211);
      expect(rgb.b).assertEqual(153);
      expect(rgbToHex(rgb.r, rgb.g, rgb.b)).assertEqual('#34D399');

      const emptySlots: string[] = ThemeStore.parseCustomColorSlots('');
      expect(emptySlots.length).assertEqual(CUSTOM_COLOR_SLOT_COUNT);
      expect(emptySlots[0]).assertEqual('');

      const badSlots: string[] = ThemeStore.parseCustomColorSlots('not-json');
      expect(badSlots.length).assertEqual(CUSTOM_COLOR_SLOT_COUNT);

      const slots: string[] = ThemeStore.parseCustomColorSlots('');
      slots[0] = '#34D399';
      slots[15] = '#2563EB';
      ThemeStore.setCustomColorSlots(slots);
      const reloaded: string[] = ThemeStore.customColorSlots();
      expect(reloaded.length).assertEqual(CUSTOM_COLOR_SLOT_COUNT);
      expect(reloaded[0]).assertEqual('#34D399');
      expect(reloaded[15]).assertEqual('#2563EB');
    });

    it('embeds and extracts audio attachments while preserving richText, todos, and strokes', 0, () => {
      expect(isSupportedAudioName('meeting.m4a')).assertTrue();
      expect(isSupportedAudioName('voice.MP3')).assertTrue();
      expect(isSupportedAudioName('doc.pdf')).assertFalse();
      expect(guessAudioMime('a.wav')).assertEqual('audio/wav');
      expect(guessAudioMime('a.mp3')).assertEqual('audio/mpeg');
      expect(formatAudioDuration(125)).assertEqual('02:05');
      expect(formatAudioSize(2048)).assertEqual('2.0 KB');
      expect(formatAudioSize(5 * 1024 * 1024)).assertEqual('5.0 MB');

      const att: NoteAudioAttachment = newAudioAttachment('aud_1', '周会录音.m4a', 1536000, 95, '/data/note_audio/aud_1.m4a');
      att.remoteFileId = 'file_abc';
      att.status = 'synced';
      att.transcript = '下周三评审';

      const baseRich: string = embedRichTextInCanvasJson('', [{ t: '会议纪要', b: true }]);
      const withTodo: string = embedTodosInCanvasJson(baseRich, [{ id: 't1', text: '跟进评审', done: false }]);
      const s1: NoteSketchStroke = newSketchStroke(SKETCH_TOOL_PEN, '#34D399', 3, 10, 10, 0.5);
      s1.pts.push(40);
      s1.pts.push(40);
      s1.pts.push(0.7);
      const withSketch: string = embedSketchInCanvasJson(withTodo, [s1], SKETCH_PAPER_GRID);
      const merged: string = embedAttachmentsInCanvasJson(withSketch, [att]);

      expect(merged.indexOf('"attachments"')).assertLarger(-1);
      expect(merged.indexOf('"richText"')).assertLarger(-1);
      expect(merged.indexOf('"todos"')).assertLarger(-1);
      expect(merged.indexOf('"strokes"')).assertLarger(-1);
      expect(countAudioAttachments(merged)).assertEqual(1);

      const loaded: NoteAudioAttachment[] = extractAttachmentsFromCanvasJson(merged);
      expect(loaded.length).assertEqual(1);
      expect(loaded[0].remoteFileId).assertEqual('file_abc');
      expect(loaded[0].status).assertEqual('synced');
      expect(loaded[0].transcript).assertEqual('下周三评审');

      // 反向保存其他字段不丢 attachments
      const afterRich: string = embedRichTextInCanvasJson(merged, [{ t: '会议纪要', b: true }]);
      expect(countAudioAttachments(afterRich)).assertEqual(1);
      const afterTodo: string = embedTodosInCanvasJson(afterRich, [{ id: 't1', text: '跟进评审', done: true }]);
      expect(countAudioAttachments(afterTodo)).assertEqual(1);
      const afterSketch: string = embedSketchInCanvasJson(afterTodo, [s1], SKETCH_PAPER_GRID);
      expect(countAudioAttachments(afterSketch)).assertEqual(1);
    });

    it('embeds mind-map board with 6-way coexistence, layout, marquee pack, and markdown export', 0, () => {
      const root: MindBoardNode = newBoardNode('中心主题', 0, 0, '#34D399');
      const childA: MindBoardNode = newBoardNode('判断分支', 280, 0, '#60A5FA', BOARD_NODE_SHAPE_DIAMOND);
      const fileNode: MindBoardNode = newFileBoardNode(
        { fileId: 'file_spec', name: '方案.md', mime: 'text/markdown', size: 4096 },
        280,
        140
      );
      const excerptNode: MindBoardNode = newExcerptBoardNode(
        { sourceFileId: 'file_spec', sourceName: '方案.md', sourceMime: 'text/markdown', text: '关键结论：先做精简 V1' },
        580,
        140
      );
      const e1: MindBoardEdge = newBoardEdge(root.id, childA.id, '路线', '', BOARD_EDGE_STYLE_STRAIGHT);
      const e2: MindBoardEdge = newBoardEdge(root.id, fileNode.id, '', '', BOARD_EDGE_STYLE_STEP);
      const e3: MindBoardEdge = newBoardEdge(fileNode.id, excerptNode.id, '节选');
      const vp: MindBoardViewport = { tx: 120, ty: 80, scale: 1.25 };

      const baseRich: string = embedRichTextInCanvasJson('', [{ t: '画板备注', b: true }]);
      const withTodo: string = embedTodosInCanvasJson(baseRich, [{ id: 't1', text: '验证画板', done: false }]);
      const s1: NoteSketchStroke = newSketchStroke(SKETCH_TOOL_PEN, '#34D399', 3, 10, 10, 0.5);
      s1.pts.push(40);
      s1.pts.push(40);
      s1.pts.push(0.7);
      const withSketch: string = embedSketchInCanvasJson(withTodo, [s1], SKETCH_PAPER_GRID);
      const att: NoteAudioAttachment = newAudioAttachment('aud_b', '讨论.m4a', 1024, 12, '/data/aud_b.m4a');
      const withAudio: string = embedAttachmentsInCanvasJson(withSketch, [att]);
      const merged: string = embedBoardInCanvasJson(withAudio, [root, childA, fileNode, excerptNode], [e1, e2, e3], vp);

      expect(countBoardNodes(merged)).assertEqual(4);
      expect(countBoardEdges(merged)).assertEqual(3);
      expect(countSketchStrokes(merged)).assertEqual(1);
      expect(countAudioAttachments(merged)).assertEqual(1);

      // 反向保存其他 4 类数据不丢 board
      const afterRich: string = embedRichTextInCanvasJson(merged, [{ t: '画板备注', b: true }]);
      expect(countBoardNodes(afterRich)).assertEqual(4);
      const afterTodo: string = embedTodosInCanvasJson(afterRich, [{ id: 't1', text: '验证画板', done: true }]);
      expect(countBoardNodes(afterTodo)).assertEqual(4);
      const afterSketch: string = embedSketchInCanvasJson(afterTodo, [s1], SKETCH_PAPER_GRID);
      expect(countBoardNodes(afterSketch)).assertEqual(4);
      const afterAudio: string = embedAttachmentsInCanvasJson(afterSketch, [att]);
      expect(countBoardNodes(afterAudio)).assertEqual(4);
      expect(countBoardEdges(afterAudio)).assertEqual(3);

      // 搜索索引与 Markdown 大纲
      const searchStr: string = boardSearchText(merged);
      expect(searchStr.indexOf('中心主题')).assertLarger(-1);
      expect(searchStr.indexOf('方案.md')).assertLarger(-1);
      expect(searchStr.indexOf('先做精简 V1')).assertLarger(-1);
      expect(searchStr.indexOf('路线')).assertLarger(-1);

      const loaded: MindBoardDocument = extractBoardFromCanvasJson(merged);
      const md: string = formatBoardAsMarkdown(loaded);
      expect(md.indexOf('- 中心主题')).assertLarger(-1);
      expect(md.indexOf('[文件] 方案.md')).assertLarger(-1);
      expect(md.indexOf('节选自 方案.md')).assertLarger(-1);

      // 框选 + 子图打包 + 解析导入 ID 重映射
      const pickedIds: string[] = findNodesInRect(loaded.nodes, 250, 120, 850, 260);
      expect(pickedIds.length).assertEqual(2);
      const pack: MindBoardPack = buildBoardPack('我的分享', loaded.nodes, loaded.edges, pickedIds);
      expect(pack.format).assertEqual(BOARD_PACK_FORMAT);
      expect(pack.nodes.length).assertEqual(2);
      expect(pack.edges.length).assertEqual(1); // 仅保留内部边 fileNode -> excerptNode
      expect(pack.fileRefs.length).assertEqual(1); // 按 fileId 去重
      const parsedPack: MindBoardPack | null = parseBoardPack(serializeBoardPack(pack));
      expect(parsedPack !== null).assertTrue();
      if (parsedPack !== null) {
        const imported: MergedSubgraphResult = mergeSubgraphIntoDocument(
          loaded.nodes,
          loaded.edges,
          parsedPack.nodes,
          parsedPack.edges,
          60,
          60
        );
        expect(imported.nodes.length).assertEqual(6);
        expect(imported.edges.length).assertEqual(4);
        expect(imported.addedNodeIds.length).assertEqual(2);
      }

      // 坐标换算、缩放中心锚点、吸附与适配
      const worldPt: BoardPoint = screenToWorld(220, 180, vp);
      const roundTrip: BoardPoint = worldToScreen(worldPt.x, worldPt.y, vp);
      expect(Math.abs(roundTrip.x - 220) < 0.5).assertTrue();
      expect(Math.abs(roundTrip.y - 180) < 0.5).assertTrue();
      const zoomed: MindBoardViewport = zoomViewportAroundPoint(vp, 2.0, 300, 200);
      const beforeZoomWorld: BoardPoint = screenToWorld(300, 200, vp);
      const afterZoomWorld: BoardPoint = screenToWorld(300, 200, zoomed);
      expect(Math.abs(beforeZoomWorld.x - afterZoomWorld.x) < 1).assertTrue();
      expect(snapBoardCoord(31, true)).assertEqual(40);
      expect(computeFitViewport(loaded.nodes, 800, 600).scale > 0.25).assertTrue();

      // 树形自动整理与连线命中检测
      const laidOut: MindBoardNode[] = autoLayoutMindTree(loaded.nodes, loaded.edges);
      expect(laidOut.length).assertEqual(4);
      const straightHit: string = hitTestBoardEdge(254, 40, loaded.nodes, loaded.edges, 6);
      expect(straightHit).assertEqual(e1.id);

      // 删除所有节点后应清空 board 字段且保留其他数据
      const cleared: string = embedBoardInCanvasJson(merged, [], []);
      expect(countBoardNodes(cleared)).assertEqual(0);
      expect(cleared.indexOf('"viewport"')).assertEqual(-1);
      expect(countAudioAttachments(cleared)).assertEqual(1);

      // 网页超链接 / 地图导航标 / 联系人关系人 / 图片缩略图尺寸
      expect(isBoardImageName('demo.PNG', '')).assertTrue();
      expect(isBoardImageName('note.md', 'text/markdown')).assertFalse();
      expect(normalizeBoardUrl('example.com')).assertEqual('https://example.com');
      const imgNode: MindBoardNode = newFileBoardNode(
        { fileId: 'img_1', name: '白板.jpg', mime: 'image/jpeg', size: 20480 },
        0,
        0
      );
      expect(imgNode.h > 100).assertTrue();
      const linkNode: MindBoardNode = newLinkBoardNode({ url: 'gravity.local', title: '文档' }, 10, 20);
      const mapNode: MindBoardNode = newMapBoardNode({ label: '公司', address: '深圳湾科技生态园' }, 40, 60);
      const contactNode: MindBoardNode = newContactBoardNode({ contactId: 'c1', name: '王总', title: '负责人' }, 80, 100);
      const extJson: string = embedBoardInCanvasJson('', [imgNode, linkNode, mapNode, contactNode], []);
      const extMd: string = formatBoardAsMarkdown(extractBoardFromCanvasJson(extJson));
      expect(extMd.indexOf('https://gravity.local')).assertLarger(-1);
      expect(extMd.indexOf('[地图] 公司')).assertLarger(-1);
      expect(extMd.indexOf('[联系人] 王总')).assertLarger(-1);
      expect(boardSearchText(extJson).indexOf('深圳湾科技生态园')).assertLarger(-1);
    });

    it('normalizes and safely evaluates handwritten math equations', 0, () => {
      expect(normalizeMathOcrText('12 × 4 ＝')).assertEqual('12*4=');
      expect(normalizeMathOcrText('20 ÷ 5 =')).assertEqual('20/5=');
      expect(normalizeMathOcrText('3x4=')).assertEqual('3*4=');
      expect(normalizeMathOcrText('next')).assertEqual('next');

      const r1: EquationEvalResult | null = tryEvaluateEquation('1+1=');
      expect(r1 !== null && r1.resultText === '2' && r1.fullText === '1+1=2').assertTrue();

      const r2: EquationEvalResult | null = tryEvaluateEquation('12.5 × 4 ＝');
      expect(r2 !== null && r2.resultText === '50').assertTrue();

      const r3: EquationEvalResult | null = tryEvaluateEquation('(3+5)/2=');
      expect(r3 !== null && r3.resultText === '4').assertTrue();

      const r4: EquationEvalResult | null = tryEvaluateEquation('0.1+0.2=');
      expect(r4 !== null && r4.resultText === '0.3').assertTrue();

      const r5: EquationEvalResult | null = tryEvaluateEquation('2^3+1=');
      expect(r5 !== null && r5.resultText === '9').assertTrue();

      // 非法或普通文本不应误触发
      expect(tryEvaluateEquation('1/0=')).assertNull();
      expect(tryEvaluateEquation('你好世界')).assertNull();
      expect(tryEvaluateEquation('42=')).assertNull();
      expect(tryEvaluateEquation('1+1')).assertNull();
    });
  });
}
