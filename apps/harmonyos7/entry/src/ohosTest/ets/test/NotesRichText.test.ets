/**
 * 笔记富文本编解码、canvasData 保留合并与 HSV 圆形色盘色彩换算测试。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import {
  clampRichFontSize,
  compactRichSpans,
  DEFAULT_RICH_FONT_SIZE,
  embedRichTextInCanvasJson,
  extractRichTextFromCanvasJson,
  hexToHsv,
  HsvColor,
  hsvToHex,
  isTodoBoxGlyph,
  normalizeHexColor,
  plainTextFromSpans,
  RichTextSpanData,
  splitRichSpansForTodoBoxes,
  TODO_CHECKED,
  TODO_UNCHECKED
} from '../../../main/ets/model/NoteRichText';
import { LocalNoteItem, NoteSyncEngine } from '../../../main/ets/model/NoteStore';
import { ThemeStore } from '../../../main/ets/model/ThemeStore';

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
      const existingCanvas: string = JSON.stringify({
        version: 2,
        strokes: [{ id: 's1' }]
      });
      const spans: RichTextSpanData[] = [
        { t: '重要', b: true, c: '#E03E3E' },
        { t: '事项', s: true }
      ];
      const embedded: string = embedRichTextInCanvasJson(existingCanvas, spans);
      expect(embedded.indexOf('"strokes"')).assertLarger(-1);
      expect(embedded.indexOf('"richText"')).assertLarger(-1);

      const extracted: RichTextSpanData[] | null = extractRichTextFromCanvasJson(embedded, '重要事项');
      expect(extracted !== null).assertTrue();
      if (extracted !== null) {
        expect(extracted.length).assertEqual(2);
        expect(extracted[0].b).assertTrue();
        expect(extracted[0].c).assertEqual('#E03E3E');
        expect(extracted[1].s).assertTrue();
      }

      // 纯文本被其他端改写后，应安全返回 null 回退纯文本
      const mismatched: RichTextSpanData[] | null = extractRichTextFromCanvasJson(embedded, 'Mac改过的新正文');
      expect(mismatched).assertNull();

      // 无样式的纯文本不产生冗余 richText JSON
      const plainOnly: string = embedRichTextInCanvasJson('', [{ t: '普通文字' }]);
      expect(plainOnly).assertEqual('');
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

    it('clamps custom font sizes and splits todo boxes into standalone spans', 0, () => {
      expect(clampRichFontSize(6)).assertEqual(10);
      expect(clampRichFontSize(23.4)).assertEqual(23);
      expect(clampRichFontSize(99)).assertEqual(40);
      expect(clampRichFontSize(0)).assertEqual(DEFAULT_RICH_FONT_SIZE);

      expect(isTodoBoxGlyph(TODO_UNCHECKED)).assertTrue();
      expect(isTodoBoxGlyph(TODO_CHECKED)).assertTrue();
      expect(isTodoBoxGlyph('•')).assertFalse();

      const split: RichTextSpanData[] = splitRichSpansForTodoBoxes([
        { t: '清单\n' + TODO_UNCHECKED + ' 买牛奶\n' + TODO_CHECKED + ' 写周报', sz: 19 }
      ]);
      expect(split.length).assertEqual(5);
      expect(split[0].t).assertEqual('清单\n');
      expect(split[1].t).assertEqual(TODO_UNCHECKED);
      expect(split[1].sz).assertEqual(19);
      expect(split[2].t).assertEqual(' 买牛奶\n');
      expect(split[3].t).assertEqual(TODO_CHECKED);
      expect(split[4].t).assertEqual(' 写周报');
      expect(plainTextFromSpans(split)).assertEqual('清单\n' + TODO_UNCHECKED + ' 买牛奶\n' + TODO_CHECKED + ' 写周报');
    });
  });
}
