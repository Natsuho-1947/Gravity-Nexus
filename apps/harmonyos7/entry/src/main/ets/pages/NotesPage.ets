import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { GlassCard } from '../components/GlassCard';
import { MacFloat } from '../components/MacFloat';
import { ColorWheelPicker } from '../components/ColorWheelPicker';
import { RainbowColorButton } from '../components/RainbowColorButton';
import { SketchCanvasView, SketchThumbnail } from '../components/SketchCanvasView';
import { MindBoardThumbnail, MindBoardView } from '../components/MindBoardView';
import { countBoardNodes } from '../model/NoteBoardModel';
import { NoteAudioSection } from '../components/NoteAudioSection';
import { HandwriteOverlay } from '../components/HandwriteOverlay';
import { GNX_ANIM_FAST_MS } from '../components/Motion';
import {
  clampRichFontSize,
  countAudioAttachments,
  countDoneTodos,
  countSketchStrokes,
  DEFAULT_RICH_FONT_SIZE,
  embedAttachmentsInCanvasJson,
  embedRichTextInCanvasJson,
  embedTodosInCanvasJson,
  extractAttachmentsFromCanvasJson,
  extractRichTextPayloadFromCanvasJson,
  extractTodosFromCanvasJson,
  MAX_RICH_FONT_SIZE,
  MIN_RICH_FONT_SIZE,
  newNoteTodoItem,
  normalizeBulletLines,
  normalizeHexColor,
  NoteAudioAttachment,
  NoteTodoItem,
  paragraphIndexAtOffset,
  ParagraphRangeInfo,
  plainTextFromSpans,
  RICH_FONT_SIZE_PRESETS,
  RichTextPayload,
  RichTextSpanData,
  shiftBulletLinesOnInsertNewline,
  shiftBulletLinesOnMergeParagraphs,
  splitParagraphRanges,
  stripZeroWidth,
  ZERO_WIDTH_PLACEHOLDER
} from '../model/NoteRichText';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_REDUCE_MOTION,
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_NOTES_STATE,
  KEY_NOTES_SYNC_ENABLED,
  KEY_REDUCE_MOTION,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import {
  KEY_NOTES_TICK,
  LocalNoteItem,
  NOTE_ACCENT_COLORS,
  NoteSyncEngine
} from '../model/NoteStore';
import {
  AudioPlayerListener,
  NoteAudioPlayer,
  NoteAudioRecorder,
  NoteAudioService
} from '../model/NoteAudioService';
import { KEY_NOTES_SSE_CONNECTED } from '../net/NoteSseClient';

@Component
struct NoteEditorSheet {
  @Prop hostPaneWidth: number = 0;
  @Prop hostPaneHeight: number = 0;
  @Prop initialNoteId: string = '';
  @Prop initialMode: string = 'markdown';
  @Prop initialTitle: string = '';
  @Prop initialContent: string = '';
  @Prop initialCanvasJson: string = '';
  @Prop initialTagsJson: string = '[]';
  @Prop initialColor: string = '';
  @Prop initialPinned: boolean = false;
  @Prop @Watch('onInitialPropsSync') editorSessionKey: number = 0;
  onClose: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_NOTES_TICK) @Watch('onStoreSyncTick') private notesTick: number = 0;

  @State private editingId: string = '';
  @State private editorMode: string = 'markdown';
  @State private titleSeed: string = '';
  @State private draftTags: string[] = [];
  @State private draftTagInput: string = '';
  @State private draftColor: string = '';
  @State private draftPinned: boolean = false;
  @State private draftDirty: boolean = false;
  @State private confirmDelete: boolean = false;
  @State private editorHint: string = '';
  @State private measuredSelfW: number = 0;
  @State private measuredSelfH: number = 0;
  @State private headerHeightVp: number = 0;

  // 富文本工具栏当前激活态（跟随选区回显与输入态同步）
  @State private activeBold: boolean = false;
  @State private activeItalic: boolean = false;
  @State private activeUnderline: boolean = false;
  @State private activeStrike: boolean = false;
  @State private activeBullet: boolean = false;
  @State private activeFontSize: number = DEFAULT_RICH_FONT_SIZE;
  @State private activeTextColor: string = ''; // '' 表示跟随当前主题默认文字色
  @State private showColorPicker: boolean = false;
  @State private colorPickerKey: number = 0;
  @State private showFontSizePicker: boolean = false;
  @State private todoItems: NoteTodoItem[] = [];
  @State private audioAttachments: NoteAudioAttachment[] = [];
  @State private showAudioPanel: boolean = false;
  @State private handwriteMode: boolean = false;
  @State private audioImporting: boolean = false;
  @State private audioStatusHint: string = '';
  @State private recordingState: string = 'idle'; // 'idle' | 'recording' | 'paused'
  @State private recordingSec: number = 0;
  @State private playingAudioId: string = '';
  @State private playingAudioState: string = 'idle'; // 'idle' | 'loading' | 'playing' | 'paused'
  @State private playCurrentMs: number = 0;
  @State private playDurationMs: number = 0;

  // 输入中实时文本不回绑为 @State，避免每次按键触发组件重绘导致布局重算/坍缩
  private draftTitle: string = '';
  private draftContent: string = '';
  private draftCanvasJson: string = '';
  private lastSessionKey: number = -1;
  private audioPlayer: NoteAudioPlayer = new NoteAudioPlayer();
  private audioRecorder: NoteAudioRecorder = new NoteAudioRecorder();
  private recordingTickTimer: number = -1;
  private audioStatusTimer: number = -1;

  private bodyController: RichEditorController = new RichEditorController();
  private richEditorReady: boolean = false;
  private suppressDirtyTimer: number = -1;
  private suppressDirtyFlag: boolean = false;
  private pendingBulletTimer: number = -1;
  private pendingFocusTodoTimer: number = -1;
  private todoTextMap: Map<string, string> = new Map<string, string>();
  private bulletLines: number[] = [];
  private bulletPixelMapCache: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private lastSelectionStart: number = -1;
  private lastSelectionEnd: number = -1;
  private colorTargetStart: number = -1;
  private colorTargetEnd: number = -1;
  private sizeTargetStart: number = -1;
  private sizeTargetEnd: number = -1;

  aboutToAppear(): void {
    this.setupAudioPlayerListener();
    this.syncFromInitialProps();
  }

  aboutToDisappear(): void {
    if (this.suppressDirtyTimer >= 0) {
      clearTimeout(this.suppressDirtyTimer);
      this.suppressDirtyTimer = -1;
    }
    if (this.pendingBulletTimer >= 0) {
      clearTimeout(this.pendingBulletTimer);
      this.pendingBulletTimer = -1;
    }
    if (this.pendingFocusTodoTimer >= 0) {
      clearTimeout(this.pendingFocusTodoTimer);
      this.pendingFocusTodoTimer = -1;
    }
    this.stopRecordingTimer();
    if (this.audioStatusTimer >= 0) {
      clearTimeout(this.audioStatusTimer);
      this.audioStatusTimer = -1;
    }
    this.audioPlayer.setListener(null);
    this.audioPlayer.stopAndRelease().catch(() => {});
    if (this.audioRecorder.state() !== 'idle') {
      this.audioRecorder.cancel().catch(() => {});
    }
  }

  private onInitialPropsSync(): void {
    if (this.editorSessionKey !== this.lastSessionKey) {
      this.syncFromInitialProps();
    }
  }

  private syncFromInitialProps(): void {
    this.lastSessionKey = this.editorSessionKey;
    this.editingId = NoteSyncEngine.resolveNoteId(this.initialNoteId);
    this.editorMode = this.initialMode === '' ? 'markdown' : this.initialMode;
    this.draftTitle = this.initialTitle;
    this.draftContent = this.initialContent;
    this.draftCanvasJson = this.initialCanvasJson;
    this.titleSeed = this.initialTitle;
    this.draftTags = this.parseInitialTags(this.initialTagsJson);
    this.draftTagInput = '';
    this.draftColor = this.initialColor;
    this.draftPinned = this.initialPinned;
    this.draftDirty = false;
    this.confirmDelete = false;
    this.editorHint = '';
    this.showColorPicker = false;
    this.showFontSizePicker = false;
    this.colorTargetStart = -1;
    this.colorTargetEnd = -1;
    this.sizeTargetStart = -1;
    this.sizeTargetEnd = -1;
    this.lastSelectionStart = -1;
    this.lastSelectionEnd = -1;
    this.bulletLines = [];
    this.loadTodosFromCanvasJson(this.initialCanvasJson);
    this.loadAudioFromCanvasJson(this.initialCanvasJson);
    this.resetToolbarFormatState();
    if (this.editorMode === 'markdown' && this.richEditorReady) {
      this.populateRichEditorFromDraft();
    }
  }

  private setupAudioPlayerListener(): void {
    const listener: AudioPlayerListener = {
      onStateChange: (attachmentId: string, state: string): void => {
        if (this.playingAudioId !== attachmentId && attachmentId !== '') {
          return;
        }
        if (state === 'playing') {
          this.playingAudioState = 'playing';
        } else if (state === 'paused') {
          this.playingAudioState = 'paused';
        } else if (state === 'completed') {
          this.playingAudioState = 'paused';
          this.playCurrentMs = 0;
        } else if (state === 'error') {
          this.playingAudioState = 'idle';
        }
      },
      onProgress: (attachmentId: string, currentMs: number, durationMs: number): void => {
        if (this.playingAudioId !== attachmentId) {
          return;
        }
        this.playCurrentMs = currentMs;
        if (durationMs > 0) {
          this.playDurationMs = durationMs;
          const durSec: number = Math.max(1, Math.round(durationMs / 1000));
          this.updateAudioDurationIfNeeded(attachmentId, durSec);
        }
      },
      onError: (_attachmentId: string, message: string): void => {
        this.playingAudioState = 'idle';
        this.showAudioStatus('播放失败：' + message);
      }
    };
    this.audioPlayer.setListener(listener);
  }

  private loadAudioFromCanvasJson(canvasJson: string): void {
    this.audioPlayer.stopAndRelease().catch(() => {});
    this.playingAudioId = '';
    this.playingAudioState = 'idle';
    this.playCurrentMs = 0;
    this.playDurationMs = 0;
    this.stopRecordingTimer();
    this.recordingState = 'idle';
    this.recordingSec = 0;
    this.audioStatusHint = '';
    this.audioAttachments = extractAttachmentsFromCanvasJson(canvasJson);
    this.showAudioPanel = this.audioAttachments.length > 0;
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (_e) {
      return undefined;
    }
  }

  private showAudioStatus(msg: string): void {
    this.audioStatusHint = msg;
    if (this.audioStatusTimer >= 0) {
      clearTimeout(this.audioStatusTimer);
    }
    if (msg !== '') {
      this.audioStatusTimer = setTimeout(() => {
        this.audioStatusTimer = -1;
        this.audioStatusHint = '';
      }, 3600);
    }
  }

  private startRecordingTimer(): void {
    this.stopRecordingTimer();
    this.recordingTickTimer = setInterval(() => {
      this.recordingSec = this.audioRecorder.elapsedSeconds();
    }, 250);
  }

  private stopRecordingTimer(): void {
    if (this.recordingTickTimer >= 0) {
      clearInterval(this.recordingTickTimer);
      this.recordingTickTimer = -1;
    }
  }

  private updateAudioDurationIfNeeded(attId: string, durSec: number): void {
    let changed: boolean = false;
    const next: NoteAudioAttachment[] = [];
    for (const item of this.audioAttachments) {
      if (item.id === attId && item.durationSec !== durSec) {
        changed = true;
        const copy: NoteAudioAttachment = {
          id: item.id,
          name: item.name,
          mime: item.mime,
          size: item.size,
          durationSec: durSec,
          remoteFileId: item.remoteFileId,
          localPath: item.localPath,
          status: item.status,
          transcript: item.transcript
        };
        next.push(copy);
      } else {
        next.push(item);
      }
    }
    if (changed) {
      this.audioAttachments = next;
      this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, next);
      this.draftDirty = true;
    }
  }

  private patchAudioAttachmentStatus(attId: string, status: string, remoteFileId?: string): void {
    const next: NoteAudioAttachment[] = [];
    for (const item of this.audioAttachments) {
      if (item.id === attId) {
        const updated: NoteAudioAttachment = {
          id: item.id,
          name: item.name,
          mime: item.mime,
          size: item.size,
          durationSec: item.durationSec,
          remoteFileId: remoteFileId !== undefined ? remoteFileId : item.remoteFileId,
          localPath: item.localPath,
          status: status,
          transcript: item.transcript
        };
        next.push(updated);
      } else {
        next.push(item);
      }
    }
    this.audioAttachments = next;
    this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, next);
    this.draftDirty = true;
  }

  private appendAndUploadAudio(att: NoteAudioAttachment): void {
    const next: NoteAudioAttachment[] = this.audioAttachments.slice();
    next.push(att);
    this.audioAttachments = next;
    this.showAudioPanel = true;
    this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, next);
    this.draftDirty = true;
    this.editorHint = '';
    this.startAudioUpload(att);
  }

  private startAudioUpload(att: NoteAudioAttachment): void {
    this.patchAudioAttachmentStatus(att.id, 'uploading');
    NoteAudioService.uploadAttachmentToServer(att)
      .then((meta) => {
        this.patchAudioAttachmentStatus(att.id, 'synced', meta.id);
        this.showAudioStatus('音频已同步至文件库');
      })
      .catch((err: Error) => {
        this.patchAudioAttachmentStatus(att.id, 'error');
        this.showAudioStatus('已存本地，上传失败：' + (err.message !== '' ? err.message : '网络异常'));
      });
  }

  private handleImportAudioClick(): void {
    if (this.audioImporting) {
      return;
    }
    this.showAudioPanel = true;
    this.audioImporting = true;
    NoteAudioService.importAudioFile(this.hostContext())
      .then((att: NoteAudioAttachment | null) => {
        if (att !== null) {
          this.appendAndUploadAudio(att);
        } else if (this.audioAttachments.length === 0 && this.recordingState === 'idle') {
          this.showAudioPanel = false;
        }
      })
      .catch((err: Error) => {
        this.showAudioStatus(err.message !== '' ? err.message : '导入音频失败');
      })
      .finally(() => {
        this.audioImporting = false;
      });
  }

  private handleStartRecordClick(): void {
    if (this.recordingState !== 'idle') {
      return;
    }
    this.showAudioPanel = true;
    this.audioPlayer.stopAndRelease().catch(() => {});
    this.playingAudioId = '';
    this.playingAudioState = 'idle';
    this.audioRecorder.start(this.hostContext())
      .then(() => {
        this.recordingState = 'recording';
        this.recordingSec = 0;
        this.startRecordingTimer();
      })
      .catch((err: Error) => {
        this.showAudioStatus(err.message !== '' ? err.message : '启动录音失败');
      });
  }

  private handlePauseRecord(): void {
    this.audioRecorder.pause()
      .then(() => {
        this.recordingState = 'paused';
      })
      .catch(() => {
        this.showAudioStatus('暂停录音失败');
      });
  }

  private handleResumeRecord(): void {
    this.audioRecorder.resume()
      .then(() => {
        this.recordingState = 'recording';
      })
      .catch(() => {
        this.showAudioStatus('继续录音失败');
      });
  }

  private handleStopRecord(): void {
    this.stopRecordingTimer();
    this.audioRecorder.stopAndSave()
      .then((att: NoteAudioAttachment | null) => {
        this.recordingState = 'idle';
        this.recordingSec = 0;
        if (att !== null) {
          this.appendAndUploadAudio(att);
        }
      })
      .catch((err: Error) => {
        this.recordingState = 'idle';
        this.recordingSec = 0;
        this.showAudioStatus(err.message !== '' ? err.message : '保存录音失败');
      });
  }

  private handleCancelRecord(): void {
    this.stopRecordingTimer();
    this.audioRecorder.cancel()
      .then(() => {
        this.recordingState = 'idle';
        this.recordingSec = 0;
        if (this.audioAttachments.length === 0) {
          this.showAudioPanel = false;
        }
      })
      .catch(() => {
        this.recordingState = 'idle';
        this.recordingSec = 0;
      });
  }

  private handleToggleAudioPlay(att: NoteAudioAttachment): void {
    if (this.playingAudioId === att.id && this.playingAudioState === 'playing') {
      this.audioPlayer.pause();
      return;
    }
    if (this.playingAudioId === att.id && this.playingAudioState === 'paused') {
      this.audioPlayer.resume();
      return;
    }
    if (this.recordingState !== 'idle') {
      this.showAudioStatus('录音进行中，请先停止保存后再播放');
      return;
    }
    this.playingAudioId = att.id;
    this.playingAudioState = 'loading';
    this.playCurrentMs = 0;
    this.playDurationMs = att.durationSec * 1000;
    NoteAudioService.ensureLocalAudioPath(this.hostContext(), att)
      .then((localPath: string) => {
        if (att.localPath !== localPath) {
          const updatedList: NoteAudioAttachment[] = [];
          for (const item of this.audioAttachments) {
            if (item.id === att.id) {
              updatedList.push({
                id: item.id,
                name: item.name,
                mime: item.mime,
                size: item.size,
                durationSec: item.durationSec,
                remoteFileId: item.remoteFileId,
                localPath: localPath,
                status: item.status,
                transcript: item.transcript
              });
            } else {
              updatedList.push(item);
            }
          }
          this.audioAttachments = updatedList;
          this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, updatedList);
        }
        return this.audioPlayer.playLocalFile(att.id, localPath);
      })
      .catch((err: Error) => {
        this.playingAudioState = 'idle';
        this.showAudioStatus('无法播放：' + (err.message !== '' ? err.message : '音频文件不可用'));
      });
  }

  private handleRemoveAudioAttachment(attId: string): void {
    if (this.playingAudioId === attId) {
      this.audioPlayer.stopAndRelease().catch(() => {});
      this.playingAudioId = '';
      this.playingAudioState = 'idle';
      this.playCurrentMs = 0;
      this.playDurationMs = 0;
    }
    const next: NoteAudioAttachment[] = [];
    for (const item of this.audioAttachments) {
      if (item.id === attId) {
        NoteAudioService.removeLocalCache(item.localPath);
      } else {
        next.push(item);
      }
    }
    this.audioAttachments = next;
    this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, next);
    this.draftDirty = true;
    if (next.length === 0 && this.recordingState === 'idle') {
      this.showAudioPanel = false;
    }
  }

  private loadTodosFromCanvasJson(canvasJson: string): void {
    const loaded: NoteTodoItem[] = extractTodosFromCanvasJson(canvasJson);
    this.todoTextMap.clear();
    const list: NoteTodoItem[] = [];
    for (const item of loaded) {
      this.todoTextMap.set(item.id, item.text);
      list.push({ id: item.id, text: item.text, done: item.done });
    }
    this.todoItems = list;
  }

  private flushTodoTextsIntoItems(): NoteTodoItem[] {
    const out: NoteTodoItem[] = [];
    for (const item of this.todoItems) {
      const liveText: string | undefined = this.todoTextMap.get(item.id);
      out.push({
        id: item.id,
        text: liveText !== undefined ? liveText : item.text,
        done: item.done
      });
    }
    return out;
  }

  private scheduleFocusTodo(todoId: string): void {
    if (this.pendingFocusTodoTimer >= 0) {
      clearTimeout(this.pendingFocusTodoTimer);
    }
    this.pendingFocusTodoTimer = setTimeout(() => {
      this.pendingFocusTodoTimer = -1;
      try {
        focusControl.requestFocus('note_todo_input_' + todoId);
      } catch (_e) {
        // ignore if element unmounted
      }
    }, 56);
  }

  private addTodoItemAfter(afterId: string): void {
    const current: NoteTodoItem[] = this.flushTodoTextsIntoItems();
    const nextItem: NoteTodoItem = newNoteTodoItem('', false);
    this.todoTextMap.set(nextItem.id, '');
    let insertIdx: number = current.length;
    if (afterId !== '') {
      for (let i = 0; i < current.length; i++) {
        if (current[i].id === afterId) {
          insertIdx = i + 1;
          break;
        }
      }
    }
    current.splice(insertIdx, 0, nextItem);
    this.todoItems = current;
    this.markDraftDirty();
    this.scheduleFocusTodo(nextItem.id);
  }

  private toggleTodoItemDone(id: string): void {
    const current: NoteTodoItem[] = this.flushTodoTextsIntoItems();
    const next: NoteTodoItem[] = [];
    for (const item of current) {
      if (item.id === id) {
        next.push({ id: item.id, text: item.text, done: !item.done });
      } else {
        next.push(item);
      }
    }
    this.todoItems = next;
    this.markDraftDirty();
  }

  private removeTodoItem(id: string): void {
    const current: NoteTodoItem[] = this.flushTodoTextsIntoItems();
    const next: NoteTodoItem[] = [];
    for (const item of current) {
      if (item.id !== id) {
        next.push(item);
      }
    }
    this.todoTextMap.delete(id);
    this.todoItems = next;
    this.markDraftDirty();
  }

  private clearCompletedTodos(): void {
    const current: NoteTodoItem[] = this.flushTodoTextsIntoItems();
    const next: NoteTodoItem[] = [];
    for (const item of current) {
      if (!item.done) {
        next.push(item);
      } else {
        this.todoTextMap.delete(item.id);
      }
    }
    this.todoItems = next;
    this.markDraftDirty();
  }

  private hasNonEmptyTodo(): boolean {
    for (const item of this.todoItems) {
      const liveText: string | undefined = this.todoTextMap.get(item.id);
      const t: string = liveText !== undefined ? liveText : item.text;
      if (t.trim() !== '') {
        return true;
      }
    }
    return false;
  }

  private doneTodoCount(): number {
    return countDoneTodos(this.todoItems);
  }

  private resetToolbarFormatState(): void {
    this.activeBold = false;
    this.activeItalic = false;
    this.activeUnderline = false;
    this.activeStrike = false;
    this.activeBullet = false;
    this.activeFontSize = DEFAULT_RICH_FONT_SIZE;
    this.activeTextColor = '';
  }

  private parseInitialTags(rawJson: string): string[] {
    try {
      const parsed: string[] = JSON.parse(rawJson) as string[];
      if (parsed instanceof Array) {
        const out: string[] = [];
        for (const item of parsed) {
          if (typeof item === 'string' && item !== '') {
            out.push(item);
          }
        }
        return out;
      }
    } catch (_e) {
      // ignore invalid initial tags JSON
    }
    return [];
  }

  private onStoreSyncTick(): void {
    if (this.editingId !== '') {
      const resolvedId: string = NoteSyncEngine.resolveNoteId(this.editingId);
      if (resolvedId !== '' && resolvedId !== this.editingId) {
        this.editingId = resolvedId;
      }
    }
  }

  private defaultThemeTextColorHex(): string {
    return this.textLight !== '0' ? '#FFFFFF' : '#1C1C1E';
  }

  private resolvedTextColorFor(customHex: string): ResourceColor {
    const norm: string = normalizeHexColor(customHex);
    if (norm !== '') {
      return norm;
    }
    return ThemeStore.textPrimary(this.textLight);
  }

  private resolvedDecorationType(): TextDecorationType {
    if (this.activeUnderline) {
      return TextDecorationType.Underline;
    }
    if (this.activeStrike) {
      return TextDecorationType.LineThrough;
    }
    return TextDecorationType.None;
  }

  private currentTypingTextStyle(): RichEditorTextStyle {
    return {
      fontSize: this.activeFontSize,
      fontWeight: this.activeBold ? FontWeight.Bold : FontWeight.Normal,
      fontStyle: this.activeItalic ? FontStyle.Italic : FontStyle.Normal,
      fontColor: this.resolvedTextColorFor(this.activeTextColor),
      decoration: {
        type: this.resolvedDecorationType(),
        color: this.resolvedTextColorFor(this.activeTextColor)
      }
    };
  }

  private defaultRichTextStyle(): RichEditorTextStyle {
    return {
      fontSize: DEFAULT_RICH_FONT_SIZE,
      fontWeight: FontWeight.Normal,
      fontStyle: FontStyle.Normal,
      fontColor: ThemeStore.textPrimary(this.textLight),
      decoration: {
        type: TextDecorationType.None,
        color: ThemeStore.textPrimary(this.textLight)
      }
    };
  }

  private toRichTextStyle(sp: RichTextSpanData): RichEditorTextStyle {
    const customColor: string = sp.c !== undefined ? normalizeHexColor(sp.c) : '';
    const resolvedColor: ResourceColor = this.resolvedTextColorFor(customColor);
    let decoType: TextDecorationType = TextDecorationType.None;
    if (sp.u === true) {
      decoType = TextDecorationType.Underline;
    } else if (sp.s === true) {
      decoType = TextDecorationType.LineThrough;
    }
    return {
      fontSize: sp.sz !== undefined && sp.sz > 0 ? sp.sz : DEFAULT_RICH_FONT_SIZE,
      fontWeight: sp.b === true ? FontWeight.Bold : FontWeight.Normal,
      fontStyle: sp.i === true ? FontStyle.Italic : FontStyle.Normal,
      fontColor: resolvedColor,
      decoration: {
        type: decoType,
        color: resolvedColor
      }
    };
  }

  private applyTypingStyle(): void {
    if (!this.richEditorReady) {
      return;
    }
    try {
      this.bodyController.setTypingStyle(this.currentTypingTextStyle());
    } catch (_e) {
      // ignore if controller not yet attached
    }
  }

  private armSuppressDirtyWindow(): void {
    this.suppressDirtyFlag = true;
    if (this.suppressDirtyTimer >= 0) {
      clearTimeout(this.suppressDirtyTimer);
    }
    this.suppressDirtyTimer = setTimeout(() => {
      this.suppressDirtyTimer = -1;
      this.suppressDirtyFlag = false;
    }, 64);
  }

  private getParagraphMaxFontSize(paraStart: number, paraEnd: number): number {
    if (!this.richEditorReady) {
      return clampRichFontSize(this.activeFontSize);
    }
    let maxSz: number = 0;
    try {
      const rawList: Array<RichEditorTextSpanResult | RichEditorImageSpanResult> = this.bodyController.getSpans();
      let cursor: number = 0;
      for (const item of rawList) {
        if (!this.isTextSpanResult(item)) {
          cursor += 1;
          continue;
        }
        const ts: RichEditorTextSpanResult = item as RichEditorTextSpanResult;
        const spanStart: number = cursor;
        const spanEnd: number = cursor + ts.value.length;
        cursor = spanEnd;
        const overlaps: boolean = paraEnd > paraStart
          ? (spanEnd > paraStart && spanStart < paraEnd)
          : (spanEnd >= paraStart && spanStart <= paraStart);
        if (overlaps && ts.textStyle !== undefined && typeof ts.textStyle.fontSize === 'number' && !isNaN(ts.textStyle.fontSize)) {
          const sz: number = clampRichFontSize(ts.textStyle.fontSize);
          if (sz > maxSz) {
            maxSz = sz;
          }
        }
      }
    } catch (_e) {
      maxSz = 0;
    }
    return maxSz > 0 ? maxSz : clampRichFontSize(this.activeFontSize);
  }

  private bulletHeightVpForFontSize(fontSizeFp: number): number {
    const clamped: number = clampRichFontSize(fontSizeFp);
    return Math.max(14, Math.round(clamped * 1.28));
  }

  private ensureBulletPixelMap(fontSizeFp: number): image.PixelMap | undefined {
    const isLightText: boolean = this.textLight !== '0';
    const clampedSz: number = clampRichFontSize(fontSizeFp);
    const wVp: number = 20;
    const hVp: number = this.bulletHeightVpForFontSize(clampedSz);
    const cacheKey: string = (isLightText ? 'L_' : 'D_') + String(hVp) + '_' + String(clampedSz);
    const cached: image.PixelMap | undefined = this.bulletPixelMapCache.get(cacheKey);
    if (cached !== undefined) {
      return cached;
    }
    try {
      // 保持 PixelMap 宽高比与 LeadingMarginPlaceholder 完全一致（2:1），确保任意字号下圆点均为正圆且严格垂直居中
      const pxW: number = wVp * 2;
      const pxH: number = hVp * 2;
      const byteLen: number = pxW * pxH * 4;
      const buf: ArrayBuffer = new ArrayBuffer(byteLen);
      const px: Uint8Array = new Uint8Array(buf);
      const baseR: number = isLightText ? 229 : 58;
      const baseG: number = isLightText ? 229 : 58;
      const baseB: number = isLightText ? 234 : 60;
      const cx: number = 15.0;
      const cy: number = pxH / 2.0;
      const radius: number = Math.max(5.0, Math.min(9.0, 4.8 + clampedSz * 0.08));
      const feather: number = 1.0;

      for (let y = 0; y < pxH; y++) {
        for (let x = 0; x < pxW; x++) {
          const dx: number = (x + 0.5) - cx;
          const dy: number = (y + 0.5) - cy;
          const dist: number = Math.sqrt(dx * dx + dy * dy);
          let alphaF: number = 0;
          if (dist <= radius - feather) {
            alphaF = 1;
          } else if (dist < radius + feather) {
            alphaF = (radius + feather - dist) / (2 * feather);
          }
          if (alphaF > 0) {
            const idx: number = (y * pxW + x) * 4;
            const alphaByte: number = Math.max(0, Math.min(255, Math.round(alphaF * 255)));
            px[idx] = Math.round(baseR * alphaF);
            px[idx + 1] = Math.round(baseG * alphaF);
            px[idx + 2] = Math.round(baseB * alphaF);
            px[idx + 3] = alphaByte;
          }
        }
      }

      const opts: image.InitializationOptions = {
        size: { width: pxW, height: pxH },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        alphaType: image.AlphaType.PREMUL,
        editable: true
      };
      const pm: image.PixelMap = image.createPixelMapSync(buf, opts);
      this.bulletPixelMapCache.set(cacheKey, pm);
      hilog.info(0x0011, 'GNXNotes', 'Created bullet PixelMap %{public}dx%{public}d key=%{public}s',
        pxW, pxH, cacheKey);
      return pm;
    } catch (err) {
      hilog.warn(0x0011, 'GNXNotes', 'Failed to create bullet PixelMap: %{public}s', String(err));
      return undefined;
    }
  }

  private readCurrentRawText(): string {
    if (!this.richEditorReady) {
      return '';
    }
    try {
      const rawList: Array<RichEditorTextSpanResult | RichEditorImageSpanResult> = this.bodyController.getSpans();
      let full: string = '';
      for (const item of rawList) {
        if (this.isTextSpanResult(item)) {
          const ts: RichEditorTextSpanResult = item as RichEditorTextSpanResult;
          full += ts.value;
        } else {
          full += ' ';
        }
      }
      return full;
    } catch (_e) {
      return '';
    }
  }

  private isBulletParagraphIndex(paraIdx: number): boolean {
    return this.bulletLines.indexOf(paraIdx) >= 0;
  }

  private addBulletLineIndex(paraIdx: number): void {
    if (paraIdx < 0) {
      return;
    }
    if (this.bulletLines.indexOf(paraIdx) < 0) {
      const next: number[] = this.bulletLines.slice();
      next.push(paraIdx);
      this.bulletLines = normalizeBulletLines(next);
    }
  }

  private removeBulletLineIndex(paraIdx: number): void {
    const next: number[] = [];
    for (const idx of this.bulletLines) {
      if (idx !== paraIdx) {
        next.push(idx);
      }
    }
    this.bulletLines = normalizeBulletLines(next);
  }

  private applyBulletParagraphMargin(start: number, end: number, enabled: boolean, hintFontSize?: number): void {
    if (!this.richEditorReady) {
      return;
    }
    const safeStart: number = Math.max(0, start);
    const safeEnd: number = Math.max(safeStart, end);
    try {
      if (enabled) {
        const fontSizeFp: number = hintFontSize !== undefined && hintFontSize > 0
          ? clampRichFontSize(hintFontSize)
          : this.getParagraphMaxFontSize(safeStart, safeEnd);
        const hVp: number = this.bulletHeightVpForFontSize(fontSizeFp);
        const pm: image.PixelMap | undefined = this.ensureBulletPixelMap(fontSizeFp);
        if (pm !== undefined) {
          this.bodyController.updateParagraphStyle({
            start: safeStart,
            end: safeEnd,
            style: {
              textAlign: TextAlign.Start,
              leadingMargin: {
                pixelMap: pm,
                size: ['20vp', String(hVp) + 'vp'] as [Dimension, Dimension]
              }
            }
          });
          hilog.info(0x0011, 'GNXNotes', 'Applied bullet margin [%{public}d, %{public}d] font=%{public}d hVp=%{public}d',
            safeStart, safeEnd, fontSizeFp, hVp);
        } else {
          hilog.warn(0x0011, 'GNXNotes', 'Bullet PixelMap unavailable, fallback indent [%{public}d, %{public}d]',
            safeStart, safeEnd);
          this.bodyController.updateParagraphStyle({
            start: safeStart,
            end: safeEnd,
            style: {
              textAlign: TextAlign.Start,
              leadingMargin: 20
            }
          });
        }
      } else {
        this.bodyController.updateParagraphStyle({
          start: safeStart,
          end: safeEnd,
          style: {
            textAlign: TextAlign.Start,
            leadingMargin: 0
          }
        });
        hilog.info(0x0011, 'GNXNotes', 'Cleared bullet margin [%{public}d, %{public}d]', safeStart, safeEnd);
      }
    } catch (err) {
      hilog.warn(0x0011, 'GNXNotes', 'updateParagraphStyle failed [%{public}d, %{public}d]: %{public}s',
        safeStart, safeEnd, String(err));
    }
  }

  private refreshBulletMarginsForRange(start: number, end: number): void {
    if (!this.richEditorReady || this.bulletLines.length === 0) {
      return;
    }
    const fullText: string = this.readCurrentRawText();
    const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
    const safeStart: number = Math.max(0, start);
    const safeEnd: number = Math.max(safeStart, end);
    const firstIdx: number = paragraphIndexAtOffset(fullText, safeStart);
    const lastIdx: number = paragraphIndexAtOffset(fullText, safeEnd);
    for (let i = firstIdx; i <= lastIdx && i < ranges.length; i++) {
      if (this.isBulletParagraphIndex(i)) {
        const p: ParagraphRangeInfo = ranges[i];
        this.applyBulletParagraphMargin(p.start, p.end, true);
      }
    }
  }

  private ensureEmptyParagraphPlaceholder(para: ParagraphRangeInfo): ParagraphRangeInfo {
    if (para.text !== '') {
      return para;
    }
    try {
      this.bodyController.addTextSpan(ZERO_WIDTH_PLACEHOLDER, {
        offset: para.start,
        style: this.currentTypingTextStyle()
      });
      this.bodyController.setCaretOffset(para.start + 1);
      return {
        index: para.index,
        start: para.start,
        end: para.start + 1,
        text: ZERO_WIDTH_PLACEHOLDER
      };
    } catch (_e) {
      return para;
    }
  }

  private removePlaceholderInParagraph(para: ParagraphRangeInfo): void {
    if (stripZeroWidth(para.text) !== '' || para.text === '') {
      return;
    }
    try {
      this.bodyController.deleteSpans({ start: para.start, end: para.end });
    } catch (_e) {
      // ignore
    }
  }

  private reapplyAllBulletStyles(): void {
    if (!this.richEditorReady) {
      return;
    }
    const fullText: string = this.readCurrentRawText();
    const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
    const valid: number[] = [];
    for (const idx of this.bulletLines) {
      if (idx >= 0 && idx < ranges.length) {
        valid.push(idx);
      }
    }
    this.bulletLines = normalizeBulletLines(valid);
    for (let i = 0; i < ranges.length; i++) {
      const p: ParagraphRangeInfo = ranges[i];
      if (this.isBulletParagraphIndex(i)) {
        const ensured: ParagraphRangeInfo = p.text === '' ? this.ensureEmptyParagraphPlaceholder(p) : p;
        this.applyBulletParagraphMargin(ensured.start, ensured.end, true);
      }
    }
  }

  private scheduleBulletStyleSync(focusParaIdx: number, ensurePlaceholder: boolean): void {
    if (this.pendingBulletTimer >= 0) {
      clearTimeout(this.pendingBulletTimer);
    }
    this.pendingBulletTimer = setTimeout(() => {
      this.pendingBulletTimer = -1;
      if (!this.richEditorReady) {
        return;
      }
      const fullText: string = this.readCurrentRawText();
      const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
      if (focusParaIdx >= 0 && focusParaIdx < ranges.length && this.isBulletParagraphIndex(focusParaIdx)) {
        let target: ParagraphRangeInfo = ranges[focusParaIdx];
        if (ensurePlaceholder && target.text === '') {
          target = this.ensureEmptyParagraphPlaceholder(target);
        }
        this.applyBulletParagraphMargin(target.start, target.end, true);
        if (!this.activeBullet) {
          this.activeBullet = true;
        }
      }
      // 同步后续受回车/合并影响的列表段落样式
      const refreshed: ParagraphRangeInfo[] = splitParagraphRanges(this.readCurrentRawText());
      for (const idx of this.bulletLines) {
        if (idx >= 0 && idx < refreshed.length && idx !== focusParaIdx) {
          const p: ParagraphRangeInfo = refreshed[idx];
          this.applyBulletParagraphMargin(p.start, p.end, true);
        }
      }
    }, 16);
  }

  private toggleBulletList(): void {
    if (!this.richEditorReady) {
      return;
    }
    const range: RichEditorRange = this.getCurrentSelectionRange();
    const fullText: string = this.readCurrentRawText();
    const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
    if (ranges.length === 0) {
      return;
    }
    const selStart: number = range.start !== undefined && range.start >= 0 ? range.start : 0;
    const selEnd: number = range.end !== undefined && range.end >= selStart ? range.end : selStart;
    const firstIdx: number = paragraphIndexAtOffset(fullText, selStart);
    const lastIdx: number = paragraphIndexAtOffset(fullText, selEnd);

    let allBulleted: boolean = true;
    for (let i = firstIdx; i <= lastIdx; i++) {
      if (!this.isBulletParagraphIndex(i)) {
        allBulleted = false;
        break;
      }
    }

    if (allBulleted) {
      // 从后往前清理，避免删除占位符影响前面段落的偏移量
      for (let i = lastIdx; i >= firstIdx; i--) {
        this.removeBulletLineIndex(i);
        const curText: string = this.readCurrentRawText();
        const curRanges: ParagraphRangeInfo[] = splitParagraphRanges(curText);
        if (i < curRanges.length) {
          const p: ParagraphRangeInfo = curRanges[i];
          this.applyBulletParagraphMargin(p.start, p.end, false);
          this.removePlaceholderInParagraph(p);
        }
      }
      this.activeBullet = false;
    } else {
      // 从后往前处理，防止插入零宽占位符影响前面的偏移量
      for (let i = lastIdx; i >= firstIdx; i--) {
        this.addBulletLineIndex(i);
        const curText: string = this.readCurrentRawText();
        const curRanges: ParagraphRangeInfo[] = splitParagraphRanges(curText);
        if (i < curRanges.length) {
          const p: ParagraphRangeInfo = this.ensureEmptyParagraphPlaceholder(curRanges[i]);
          this.applyBulletParagraphMargin(p.start, p.end, true);
        }
      }
      this.activeBullet = true;
    }
    this.markDraftDirty();
  }

  private handleAboutToIMEInput(value: RichEditorInsertValue): boolean {
    if (!this.richEditorReady) {
      return true;
    }
    const ins: string = value.insertValue;
    if (ins === '') {
      return true;
    }
    if (ins === '\n') {
      const fullText: string = this.readCurrentRawText();
      const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
      const paraIdx: number = paragraphIndexAtOffset(fullText, value.insertOffset);
      if (this.isBulletParagraphIndex(paraIdx) && paraIdx < ranges.length) {
        const curPara: ParagraphRangeInfo = ranges[paraIdx];
        if (stripZeroWidth(curPara.text).trim() === '') {
          // 空列表行按回车：拦截换行并自动退出列表
          this.removeBulletLineIndex(paraIdx);
          this.applyBulletParagraphMargin(curPara.start, curPara.end, false);
          this.removePlaceholderInParagraph(curPara);
          this.activeBullet = false;
          this.markDraftDirty();
          return false;
        }
        // 非空列表行按回车：放行换行，并在下一帧自动给新段落补上非文本列表圆点
        this.bulletLines = shiftBulletLinesOnInsertNewline(this.bulletLines, paraIdx, true);
        this.scheduleBulletStyleSync(paraIdx + 1, true);
        return true;
      }
      // 普通段落回车：仅平移后面的列表段落索引
      this.bulletLines = shiftBulletLinesOnInsertNewline(this.bulletLines, paraIdx, false);
      if (this.bulletLines.length > 0) {
        this.scheduleBulletStyleSync(-1, false);
      }
      return true;
    }

    // 处理粘贴包含换行的文本：按新增行数平移后续列表段落索引
    if (ins.indexOf('\n') >= 0) {
      const fullText: string = this.readCurrentRawText();
      const paraIdx: number = paragraphIndexAtOffset(fullText, value.insertOffset);
      let nlCount: number = 0;
      for (let i = 0; i < ins.length; i++) {
        if (ins.charAt(i) === '\n') {
          nlCount += 1;
        }
      }
      for (let k = 0; k < nlCount; k++) {
        this.bulletLines = shiftBulletLinesOnInsertNewline(this.bulletLines, paraIdx + k, false);
      }
    }
    return true;
  }

  private handleAboutToDelete(value: RichEditorDeleteValue): boolean {
    if (!this.richEditorReady) {
      return true;
    }
    if (value.length <= 0) {
      return true;
    }
    const fullText: string = this.readCurrentRawText();
    const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
    if (value.length === 1) {
      const paraIdx: number = paragraphIndexAtOffset(fullText, value.offset);
      if (this.isBulletParagraphIndex(paraIdx) && paraIdx < ranges.length) {
        const curPara: ParagraphRangeInfo = ranges[paraIdx];
        // 在空列表行退格删除占位零宽空格时：改为退出列表而非直接删回上一行
        if (stripZeroWidth(curPara.text) === '' && value.offset === curPara.start) {
          this.removeBulletLineIndex(paraIdx);
          this.applyBulletParagraphMargin(curPara.start, curPara.end, false);
          this.removePlaceholderInParagraph(curPara);
          this.activeBullet = false;
          this.markDraftDirty();
          return false;
        }
      }
      // 跨段落删除换行符 '\n'：合并段落并更新后续列表索引
      if (value.offset >= 0 && value.offset < fullText.length && fullText.charAt(value.offset) === '\n') {
        const removedIdx: number = paragraphIndexAtOffset(fullText, value.offset) + 1;
        this.bulletLines = shiftBulletLinesOnMergeParagraphs(this.bulletLines, removedIdx);
        if (this.bulletLines.length > 0) {
          this.scheduleBulletStyleSync(removedIdx - 1, false);
        }
      }
    } else if (value.offset >= 0) {
      // 批量删选区若包含换行，重新按剩余行数裁剪索引
      const deletedSeg: string = fullText.substring(value.offset, Math.min(fullText.length, value.offset + value.length));
      if (deletedSeg.indexOf('\n') >= 0) {
        const firstPara: number = paragraphIndexAtOffset(fullText, value.offset);
        let nlCount: number = 0;
        for (let i = 0; i < deletedSeg.length; i++) {
          if (deletedSeg.charAt(i) === '\n') {
            nlCount += 1;
          }
        }
        for (let k = 0; k < nlCount; k++) {
          this.bulletLines = shiftBulletLinesOnMergeParagraphs(this.bulletLines, firstPara + 1);
        }
      }
    }
    return true;
  }

  private populateRichEditorFromDraft(): void {
    if (!this.richEditorReady) {
      return;
    }
    this.armSuppressDirtyWindow();
    try {
      this.bodyController.deleteSpans();
    } catch (_e) {
      // ignore when empty
    }
    const payload: RichTextPayload | null = extractRichTextPayloadFromCanvasJson(this.draftCanvasJson, this.draftContent);
    this.bulletLines = payload !== null && payload.bulletLines !== undefined
      ? normalizeBulletLines(payload.bulletLines)
      : [];
    if (payload !== null && payload.spans.length > 0) {
      for (const sp of payload.spans) {
        if (sp.t !== '') {
          try {
            this.bodyController.addTextSpan(sp.t, { style: this.toRichTextStyle(sp) });
          } catch (_e) {
            // ignore span insertion failure
          }
        }
      }
    } else if (this.draftContent !== '') {
      try {
        this.bodyController.addTextSpan(this.draftContent, { style: this.defaultRichTextStyle() });
      } catch (_e) {
        // ignore span insertion failure
      }
    }
    if (this.bulletLines.length > 0) {
      this.reapplyAllBulletStyles();
    }
    this.resetToolbarFormatState();
    this.applyTypingStyle();
  }

  private isTextSpanResult(item: RichEditorTextSpanResult | RichEditorImageSpanResult): boolean {
    const candidate: RichEditorTextSpanResult = item as RichEditorTextSpanResult;
    return typeof candidate.value === 'string';
  }

  private isBoldFontWeight(w: FontWeight | number | string | undefined): boolean {
    if (w === undefined) {
      return false;
    }
    if (w === FontWeight.Bold || w === FontWeight.Bolder) {
      return true;
    }
    if (typeof w === 'number') {
      return w >= 600;
    }
    if (typeof w === 'string') {
      const lower: string = w.toLowerCase();
      return lower === 'bold' || lower === 'bolder' || lower === '700' || lower === '800' || lower === '900';
    }
    return false;
  }

  private extractCustomColorFromResult(rawColor: ResourceColor | undefined): string {
    if (rawColor === undefined || typeof rawColor !== 'string') {
      return '';
    }
    const norm: string = normalizeHexColor(rawColor);
    if (norm === '') {
      return '';
    }
    const defaultHex: string = this.defaultThemeTextColorHex();
    if (norm === defaultHex) {
      return '';
    }
    return norm;
  }

  private captureEditorSnapshot(): void {
    if (!this.richEditorReady || this.editorMode !== 'markdown') {
      return;
    }
    try {
      const rawList: Array<RichEditorTextSpanResult | RichEditorImageSpanResult> = this.bodyController.getSpans();
      const collected: RichTextSpanData[] = [];
      for (const item of rawList) {
        if (!this.isTextSpanResult(item)) {
          continue;
        }
        const ts: RichEditorTextSpanResult = item as RichEditorTextSpanResult;
        if (ts.value === '') {
          continue;
        }
        const st: RichEditorTextStyleResult | undefined = ts.textStyle;
        const spanData: RichTextSpanData = {
          t: ts.value
        };
        if (st !== undefined) {
          if (this.isBoldFontWeight(st.fontWeight)) {
            spanData.b = true;
          }
          if (st.fontStyle === FontStyle.Italic) {
            spanData.i = true;
          }
          if (st.decoration !== undefined) {
            if (st.decoration.type === TextDecorationType.Underline) {
              spanData.u = true;
            } else if (st.decoration.type === TextDecorationType.LineThrough) {
              spanData.s = true;
            }
          }
          if (typeof st.fontSize === 'number' && !isNaN(st.fontSize) && Math.round(st.fontSize) !== DEFAULT_RICH_FONT_SIZE) {
            spanData.sz = Math.round(st.fontSize);
          }
          const customHex: string = this.extractCustomColorFromResult(st.fontColor);
          if (customHex !== '') {
            spanData.c = customHex;
          }
        }
        collected.push(spanData);
      }
      const rawText: string = plainTextFromSpans(collected);
      const paraCount: number = splitParagraphRanges(rawText).length;
      const validBullets: number[] = [];
      for (const idx of this.bulletLines) {
        if (idx >= 0 && idx < paraCount) {
          validBullets.push(idx);
        }
      }
      this.bulletLines = normalizeBulletLines(validBullets);
      this.draftContent = rawText;
      this.draftCanvasJson = embedRichTextInCanvasJson(this.draftCanvasJson, collected, this.bulletLines);
    } catch (_e) {
      // keep existing draftContent/draftCanvasJson if spans cannot be read
    }
    this.draftCanvasJson = embedTodosInCanvasJson(this.draftCanvasJson, this.flushTodoTextsIntoItems());
    this.draftCanvasJson = embedAttachmentsInCanvasJson(this.draftCanvasJson, this.audioAttachments);
  }

  private syncToolbarFromSelection(range: RichEditorRange): void {
    if (this.showColorPicker || this.showFontSizePicker || !this.richEditorReady) {
      return;
    }
    const start: number = range.start !== undefined ? range.start : -1;
    const end: number = range.end !== undefined ? range.end : -1;
    this.lastSelectionStart = start;
    this.lastSelectionEnd = end;

    // 同步当前段落是否处于非文本列表态
    if (start >= 0) {
      const fullText: string = this.readCurrentRawText();
      const paraIdx: number = paragraphIndexAtOffset(fullText, start);
      const nextBullet: boolean = this.isBulletParagraphIndex(paraIdx);
      if (this.activeBullet !== nextBullet) {
        this.activeBullet = nextBullet;
      }
    }

    let sampleSpan: RichEditorTextSpanResult | null = null;
    try {
      if (start >= 0 && end > start) {
        const selSpans: Array<RichEditorTextSpanResult | RichEditorImageSpanResult> = this.bodyController.getSpans({
          start: start,
          end: end
        });
        for (const item of selSpans) {
          if (this.isTextSpanResult(item)) {
            sampleSpan = item as RichEditorTextSpanResult;
            break;
          }
        }
      } else if (start > 0) {
        const caretSpans: Array<RichEditorTextSpanResult | RichEditorImageSpanResult> = this.bodyController.getSpans({
          start: start - 1,
          end: start
        });
        for (const item of caretSpans) {
          if (this.isTextSpanResult(item)) {
            sampleSpan = item as RichEditorTextSpanResult;
            break;
          }
        }
      }
    } catch (_e) {
      sampleSpan = null;
    }

    if (sampleSpan === null || sampleSpan.textStyle === undefined) {
      return;
    }
    const st: RichEditorTextStyleResult = sampleSpan.textStyle;
    const nextBold: boolean = this.isBoldFontWeight(st.fontWeight);
    const nextItalic: boolean = st.fontStyle === FontStyle.Italic;
    const nextUnderline: boolean = st.decoration !== undefined && st.decoration.type === TextDecorationType.Underline;
    const nextStrike: boolean = st.decoration !== undefined && st.decoration.type === TextDecorationType.LineThrough;
    let nextSize: number = DEFAULT_RICH_FONT_SIZE;
    if (typeof st.fontSize === 'number' && !isNaN(st.fontSize)) {
      nextSize = clampRichFontSize(st.fontSize);
    }
    const nextColor: string = this.extractCustomColorFromResult(st.fontColor);

    if (this.activeBold !== nextBold) {
      this.activeBold = nextBold;
    }
    if (this.activeItalic !== nextItalic) {
      this.activeItalic = nextItalic;
    }
    if (this.activeUnderline !== nextUnderline) {
      this.activeUnderline = nextUnderline;
    }
    if (this.activeStrike !== nextStrike) {
      this.activeStrike = nextStrike;
    }
    if (this.activeFontSize !== nextSize) {
      this.activeFontSize = nextSize;
    }
    if (this.activeTextColor !== nextColor) {
      this.activeTextColor = nextColor;
    }
  }

  private getCurrentSelectionRange(): RichEditorRange {
    if (this.richEditorReady) {
      try {
        const sel: RichEditorSelection = this.bodyController.getSelection();
        if (sel.selection.length >= 2) {
          return { start: sel.selection[0], end: sel.selection[1] };
        }
      } catch (_e) {
        // fallback to last recorded selection
      }
    }
    return { start: this.lastSelectionStart, end: this.lastSelectionEnd };
  }

  private applyStyleToSelection(style: RichEditorTextStyle): void {
    if (!this.richEditorReady) {
      return;
    }
    const range: RichEditorRange = this.getCurrentSelectionRange();
    const start: number = range.start !== undefined ? range.start : -1;
    const end: number = range.end !== undefined ? range.end : -1;
    if (start >= 0 && end > start) {
      const opts: RichEditorUpdateTextSpanStyleOptions = {
        start: start,
        end: end,
        textStyle: style
      };
      try {
        this.bodyController.updateSpanStyle(opts);
        this.markDraftDirty();
      } catch (_e) {
        // ignore invalid range
      }
    }
    this.applyTypingStyle();
  }

  private markDraftDirty(): void {
    if (!this.draftDirty) {
      this.draftDirty = true;
    }
    if (this.editorHint !== '') {
      this.editorHint = '';
    }
  }

  private toggleBold(): void {
    this.activeBold = !this.activeBold;
    this.applyStyleToSelection({
      fontWeight: this.activeBold ? FontWeight.Bold : FontWeight.Normal
    });
  }

  private toggleItalic(): void {
    this.activeItalic = !this.activeItalic;
    this.applyStyleToSelection({
      fontStyle: this.activeItalic ? FontStyle.Italic : FontStyle.Normal
    });
  }

  private toggleUnderline(): void {
    this.activeUnderline = !this.activeUnderline;
    if (this.activeUnderline) {
      this.activeStrike = false;
    }
    this.applyStyleToSelection({
      decoration: {
        type: this.resolvedDecorationType(),
        color: this.resolvedTextColorFor(this.activeTextColor)
      }
    });
  }

  private toggleStrike(): void {
    this.activeStrike = !this.activeStrike;
    if (this.activeStrike) {
      this.activeUnderline = false;
    }
    this.applyStyleToSelection({
      decoration: {
        type: this.resolvedDecorationType(),
        color: this.resolvedTextColorFor(this.activeTextColor)
      }
    });
  }

  private applyFontSize(sizeFp: number): void {
    const clamped: number = clampRichFontSize(sizeFp);
    this.activeFontSize = clamped;
    const range: RichEditorRange = this.getCurrentSelectionRange();
    const start: number = range.start !== undefined ? range.start : -1;
    const end: number = range.end !== undefined ? range.end : -1;
    this.applyStyleToSelection({
      fontSize: clamped
    });
    if (start >= 0 && end >= start) {
      this.refreshBulletMarginsForRange(start, end);
    }
  }

  private stepFontSize(delta: number): void {
    this.applyFontSize(this.activeFontSize + delta);
  }

  private toggleFontSizePickerPopover(): void {
    if (this.showFontSizePicker) {
      this.showFontSizePicker = false;
      this.sizeTargetStart = -1;
      this.sizeTargetEnd = -1;
      return;
    }
    this.showColorPicker = false;
    this.colorTargetStart = -1;
    this.colorTargetEnd = -1;
    const range: RichEditorRange = this.getCurrentSelectionRange();
    const start: number = range.start !== undefined ? range.start : -1;
    const end: number = range.end !== undefined ? range.end : -1;
    if (start >= 0 && end > start) {
      this.sizeTargetStart = start;
      this.sizeTargetEnd = end;
    } else {
      this.sizeTargetStart = -1;
      this.sizeTargetEnd = -1;
    }
    this.showFontSizePicker = true;
  }

  private handlePickedFontSize(sizeFp: number): void {
    const clamped: number = clampRichFontSize(sizeFp);
    this.activeFontSize = clamped;
    if (this.richEditorReady && this.sizeTargetStart >= 0 && this.sizeTargetEnd > this.sizeTargetStart) {
      try {
        const opts: RichEditorUpdateTextSpanStyleOptions = {
          start: this.sizeTargetStart,
          end: this.sizeTargetEnd,
          textStyle: {
            fontSize: clamped
          }
        };
        this.bodyController.updateSpanStyle(opts);
        this.refreshBulletMarginsForRange(this.sizeTargetStart, this.sizeTargetEnd);
        this.markDraftDirty();
      } catch (_e) {
        // ignore invalid range
      }
    } else if (this.richEditorReady) {
      const range: RichEditorRange = this.getCurrentSelectionRange();
      const start: number = range.start !== undefined ? range.start : -1;
      if (start >= 0) {
        const fullText: string = this.readCurrentRawText();
        const ranges: ParagraphRangeInfo[] = splitParagraphRanges(fullText);
        const paraIdx: number = paragraphIndexAtOffset(fullText, start);
        if (this.isBulletParagraphIndex(paraIdx) && paraIdx < ranges.length) {
          const p: ParagraphRangeInfo = ranges[paraIdx];
          const maxSz: number = Math.max(clamped, this.getParagraphMaxFontSize(p.start, p.end));
          this.applyBulletParagraphMargin(p.start, p.end, true, maxSz);
        }
      }
    }
    this.applyTypingStyle();
  }

  private clearFormatting(): void {
    if (this.richEditorReady) {
      const range: RichEditorRange = this.getCurrentSelectionRange();
      const fullText: string = this.readCurrentRawText();
      const selStart: number = range.start !== undefined && range.start >= 0 ? range.start : 0;
      const selEnd: number = range.end !== undefined && range.end >= selStart ? range.end : selStart;
      const firstIdx: number = paragraphIndexAtOffset(fullText, selStart);
      const lastIdx: number = paragraphIndexAtOffset(fullText, selEnd);
      for (let i = lastIdx; i >= firstIdx; i--) {
        if (this.isBulletParagraphIndex(i)) {
          this.removeBulletLineIndex(i);
          const curRanges: ParagraphRangeInfo[] = splitParagraphRanges(this.readCurrentRawText());
          if (i < curRanges.length) {
            const p: ParagraphRangeInfo = curRanges[i];
            this.applyBulletParagraphMargin(p.start, p.end, false);
            this.removePlaceholderInParagraph(p);
          }
        }
      }
    }
    this.resetToolbarFormatState();
    this.applyStyleToSelection(this.defaultRichTextStyle());
  }

  private toggleColorPickerPopover(): void {
    if (this.showColorPicker) {
      this.showColorPicker = false;
      this.colorTargetStart = -1;
      this.colorTargetEnd = -1;
      return;
    }
    this.showFontSizePicker = false;
    this.sizeTargetStart = -1;
    this.sizeTargetEnd = -1;
    const range: RichEditorRange = this.getCurrentSelectionRange();
    const start: number = range.start !== undefined ? range.start : -1;
    const end: number = range.end !== undefined ? range.end : -1;
    if (start >= 0 && end > start) {
      this.colorTargetStart = start;
      this.colorTargetEnd = end;
    } else {
      this.colorTargetStart = -1;
      this.colorTargetEnd = -1;
    }
    this.colorPickerKey += 1;
    this.showColorPicker = true;
  }

  private handlePickedTextColor(hexColor: string): void {
    const norm: string = normalizeHexColor(hexColor);
    this.activeTextColor = norm;
    const resolved: ResourceColor = this.resolvedTextColorFor(norm);
    if (this.richEditorReady && this.colorTargetStart >= 0 && this.colorTargetEnd > this.colorTargetStart) {
      try {
        const opts: RichEditorUpdateTextSpanStyleOptions = {
          start: this.colorTargetStart,
          end: this.colorTargetEnd,
          textStyle: {
            fontColor: resolved,
            decoration: {
              type: this.resolvedDecorationType(),
              color: resolved
            }
          }
        };
        this.bodyController.updateSpanStyle(opts);
        this.markDraftDirty();
      } catch (_e) {
        // ignore invalid range
      }
    }
    this.applyTypingStyle();
  }

  private activePaneWidth(): number {
    if (this.hostPaneWidth > 0) {
      return this.hostPaneWidth;
    }
    if (this.measuredSelfW > 0) {
      return this.measuredSelfW;
    }
    return 0;
  }

  private activePaneHeight(): number {
    if (this.hostPaneHeight > 0) {
      return this.hostPaneHeight;
    }
    if (this.measuredSelfH > 0) {
      return this.measuredSelfH;
    }
    return 0;
  }

  private outerWidthAttr(): Length {
    const w: number = this.activePaneWidth();
    return w > 0 ? w : '100%';
  }

  private outerHeightAttr(): Length {
    const h: number = this.activePaneHeight();
    return h > 0 ? h : '100%';
  }

  private bodyAreaHeightVp(): number {
    const totalH: number = this.activePaneHeight();
    if (totalH <= 0) {
      return 0;
    }
    const topH: number = this.headerHeightVp > 0 ? this.headerHeightVp : 210;
    return Math.max(120, totalH - topH);
  }

  private bodyAreaHeightAttr(): Length {
    const bh: number = this.bodyAreaHeightVp();
    return bh > 0 ? bh : '100%';
  }

  private contentWidthAttr(): Length {
    const w: number = this.activePaneWidth();
    return w > 64 ? (w - 48) : '100%';
  }

  private textAreaMinHeightAttr(): number {
    const bh: number = this.bodyAreaHeightVp();
    return bh > 60 ? (bh - 38) : 320;
  }

  private hasMeaningfulDraft(): boolean {
    return this.draftTitle.trim() !== ''
      || this.draftContent.trim() !== ''
      || this.draftCanvasJson !== ''
      || this.hasNonEmptyTodo()
      || this.audioAttachments.length > 0
      || this.draftTags.length > 0
      || this.draftColor !== ''
      || this.draftPinned;
  }

  private statusTextLabel(): string {
    if (this.editorHint !== '') {
      return this.editorHint;
    }
    if (this.draftDirty) {
      return '未保存修改（返回将自动保存）';
    }
    return '';
  }

  private saveAndCloseEditor(): void {
    this.showColorPicker = false;
    this.showFontSizePicker = false;
    this.captureEditorSnapshot();
    const canonicalId: string = NoteSyncEngine.resolveNoteId(this.editingId);
    if (this.draftDirty && (this.hasMeaningfulDraft() || canonicalId !== '')) {
      const saved: LocalNoteItem = NoteSyncEngine.saveLocalDraft(
        canonicalId,
        this.draftTitle,
        this.draftContent,
        this.draftTags,
        this.draftColor,
        this.draftPinned,
        this.editorMode,
        this.draftCanvasJson
      );
      this.editingId = saved.id;
    }
    this.draftDirty = false;
    this.confirmDelete = false;
    this.onClose();
  }

  private saveWithoutClosing(): void {
    this.captureEditorSnapshot();
    const canonicalId: string = NoteSyncEngine.resolveNoteId(this.editingId);
    if (!this.hasMeaningfulDraft() && canonicalId === '') {
      this.editorHint = '请先输入标题或正文';
      return;
    }
    if (!this.draftDirty && canonicalId !== '') {
      this.editingId = canonicalId;
      this.editorHint = '已保存（无未保存修改）';
      return;
    }
    const saved: LocalNoteItem = NoteSyncEngine.saveLocalDraft(
      canonicalId,
      this.draftTitle,
      this.draftContent,
      this.draftTags,
      this.draftColor,
      this.draftPinned,
      this.editorMode,
      this.draftCanvasJson
    );
    this.editingId = saved.id;
    this.draftDirty = false;
    this.editorHint = '已保存' + (ThemeStore.notesSyncEnabled() ? '并加入同步队列' : '（仅本地）');
  }

  private addDraftTag(): void {
    const t: string = this.draftTagInput.trim();
    if (t === '') {
      return;
    }
    if (this.draftTags.indexOf(t) < 0) {
      const next: string[] = this.draftTags.slice();
      next.push(t);
      this.draftTags = next;
      this.draftDirty = true;
      this.editorHint = '';
    }
    this.draftTagInput = '';
  }

  private removeDraftTag(tag: string): void {
    const next: string[] = [];
    let removed: boolean = false;
    for (const t of this.draftTags) {
      if (t !== tag) {
        next.push(t);
      } else {
        removed = true;
      }
    }
    if (removed) {
      this.draftTags = next;
      this.draftDirty = true;
      this.editorHint = '';
    }
  }

  private deleteEditingNote(): void {
    const canonicalId: string = NoteSyncEngine.resolveNoteId(this.editingId);
    if (canonicalId !== '') {
      NoteSyncEngine.deleteLocal(canonicalId);
    }
    this.draftDirty = false;
    this.confirmDelete = false;
    this.showColorPicker = false;
    this.showFontSizePicker = false;
    this.onClose();
  }

  private exportCurrentNote(): void {
    this.captureEditorSnapshot();
    const temp: LocalNoteItem = {
      id: this.editingId,
      title: this.draftTitle,
      kind: this.editorMode,
      content: this.draftContent,
      tags: this.draftTags,
      color: this.draftColor,
      pinned: this.draftPinned,
      sourceApp: 'gnx',
      sourceDevice: '',
      externalId: '',
      canvasJson: this.draftCanvasJson,
      rev: 0,
      deleted: false,
      createdAt: '',
      updatedAt: '',
      sha256: '',
      localDirty: false,
      pendingDelete: false
    };
    NoteSyncEngine.exportNoteToPasteboard(temp)
      .then(() => {
        this.editorHint = '已复制纯文本到剪贴板，可前往系统备忘录或 Agent 粘贴';
      })
      .catch(() => {
        this.editorHint = '复制失败，请稍后重试';
      });
  }

  private switchEditorMode(modeKey: string): void {
    if (this.editorMode === modeKey) {
      return;
    }
    if (this.editorMode === 'markdown') {
      this.captureEditorSnapshot();
      this.audioPlayer.stopAndRelease().catch(() => {});
      this.playingAudioId = '';
      this.playingAudioState = 'idle';
      this.stopRecordingTimer();
      if (this.audioRecorder.state() !== 'idle') {
        this.audioRecorder.stopAndSave()
          .then((att: NoteAudioAttachment | null) => {
            this.recordingState = 'idle';
            this.recordingSec = 0;
            if (att !== null) {
              this.appendAndUploadAudio(att);
            }
          })
          .catch(() => {
            this.recordingState = 'idle';
            this.recordingSec = 0;
          });
      }
      this.richEditorReady = false;
      this.showColorPicker = false;
      this.showFontSizePicker = false;
      this.handwriteMode = false;
    }
    this.titleSeed = this.draftTitle;
    this.editorMode = modeKey;
    if (this.editingId !== '' || this.hasMeaningfulDraft()) {
      this.draftDirty = true;
      this.editorHint = '';
    }
  }

  @Builder
  modeChip(label: string, modeKey: string) {
    MacFloat({ radius: 9 }) {
      Text(label)
        .fontSize(11)
        .fontWeight(this.editorMode === modeKey ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.editorMode === modeKey
          ? ThemeStore.onAccent(this.themeId)
          : ThemeStore.textSecondary(this.textLight))
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(9)
        .backgroundColor(this.editorMode === modeKey
          ? ThemeStore.accent(this.themeId)
          : ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.switchEditorMode(modeKey);
        })
    }
  }

  private handleFormatAction(actionKey: string): void {
    if (actionKey === 'bold') {
      this.toggleBold();
    } else if (actionKey === 'italic') {
      this.toggleItalic();
    } else if (actionKey === 'underline') {
      this.toggleUnderline();
    } else if (actionKey === 'strike') {
      this.toggleStrike();
    } else if (actionKey === 'bullet') {
      this.toggleBulletList();
    } else if (actionKey === 'todo') {
      this.addTodoItemAfter('');
    } else if (actionKey === 'clear') {
      this.clearFormatting();
    }
  }

  @Builder
  formatChip(
    label: string,
    active: boolean,
    bold: boolean,
    italic: boolean,
    deco: TextDecorationType,
    actionKey: string
  ) {
    MacFloat({ radius: 8 }) {
      Row() {
        Text(label)
          .fontSize(12)
          .lineHeight(14)
          .fontWeight(bold ? FontWeight.Bold : FontWeight.Medium)
          .fontStyle(italic ? FontStyle.Italic : FontStyle.Normal)
          .decoration({ type: deco, color: active ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight) })
          .fontColor(active ? ThemeStore.onAccent(this.themeId) : ThemeStore.textPrimary(this.textLight))
      }
      .height(28)
      .constraintSize({ minWidth: 28 })
      .padding({ left: 9, right: 9 })
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .borderRadius(8)
      .backgroundColor(active ? ThemeStore.accent(this.themeId) : ThemeStore.navBg(this.themeId))
      .onClick(() => {
        this.handleFormatAction(actionKey);
      })
    }
  }

  @Builder
  fontSizePickerPopover() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('字号大小')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .layoutWeight(1)

        Text(String(this.activeFontSize) + ' fp')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeStore.accent(this.themeId))

        MacFloat({ radius: 8 }) {
          Text('默认')
            .fontSize(11)
            .fontColor(this.activeFontSize === DEFAULT_RICH_FONT_SIZE
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.textSecondary(this.textLight))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.handlePickedFontSize(DEFAULT_RICH_FONT_SIZE);
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(String(MIN_RICH_FONT_SIZE))
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
        Slider({
          value: this.activeFontSize,
          min: MIN_RICH_FONT_SIZE,
          max: MAX_RICH_FONT_SIZE,
          step: 1,
          style: SliderStyle.OutSet
        })
          .layoutWeight(1)
          .selectedColor(ThemeStore.accent(this.themeId))
          .onChange((val: number, _mode: SliderChangeMode) => {
            this.handlePickedFontSize(val);
          })
        Text(String(MAX_RICH_FONT_SIZE))
          .fontSize(10)
          .fontColor(ThemeStore.textTertiary(this.textLight))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        ForEach(RICH_FONT_SIZE_PRESETS, (sz: number) => {
          Row() {
            MacFloat({ radius: 8 }) {
              Text(String(sz))
                .fontSize(12)
                .lineHeight(14)
                .fontWeight(this.activeFontSize === sz ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.activeFontSize === sz
                  ? ThemeStore.onAccent(this.themeId)
                  : ThemeStore.textPrimary(this.textLight))
                .textAlign(TextAlign.Center)
                .width(38)
                .height(28)
                .borderRadius(8)
                .backgroundColor(this.activeFontSize === sz
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.handlePickedFontSize(sz);
                })
            }
          }
          .margin({ right: 6, bottom: 6 })
        }, (sz: number) => 'fs_' + String(sz))
      }
      .width('100%')

      MacFloat({ radius: 9 }) {
        Text('完成')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.onAccent(this.themeId))
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding({ top: 7, bottom: 7 })
          .borderRadius(9)
          .backgroundColor(ThemeStore.accent(this.themeId))
          .onClick(() => {
            this.showFontSizePicker = false;
            this.sizeTargetStart = -1;
            this.sizeTargetEnd = -1;
          })
      }
    }
    .width(244)
    .padding(14)
    .borderRadius(16)
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .border({ width: 1, color: $r('app.color.gnx_glass_border') })
    .shadow({ radius: 18, color: 'rgba(0, 0, 0, 0.22)', offsetY: 6 })
  }

  @Builder
  richFormatToolbar() {
    Scroll() {
      Row({ space: 6 }) {
        // 自由字号步进器（- / 当前字号弹窗 / +，范围 10~40 fp）
        Row({ space: 0 }) {
          MacFloat({ radius: 7 }) {
            Row() {
              Text('-')
                .fontSize(14)
                .lineHeight(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.activeFontSize <= MIN_RICH_FONT_SIZE
                  ? ThemeStore.textTertiary(this.textLight)
                  : ThemeStore.textPrimary(this.textLight))
            }
            .width(26)
            .height(28)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .borderRadius(7)
            .onClick(() => {
              this.stepFontSize(-1);
            })
          }

          MacFloat({ radius: 7 }) {
            Row() {
              Text(String(this.activeFontSize))
                .fontSize(12)
                .lineHeight(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.showFontSizePicker
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.textPrimary(this.textLight))
            }
            .constraintSize({ minWidth: 32 })
            .height(28)
            .padding({ left: 4, right: 4 })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .borderRadius(7)
            .onClick(() => {
              this.toggleFontSizePickerPopover();
            })
          }

          MacFloat({ radius: 7 }) {
            Row() {
              Text('+')
                .fontSize(14)
                .lineHeight(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.activeFontSize >= MAX_RICH_FONT_SIZE
                  ? ThemeStore.textTertiary(this.textLight)
                  : ThemeStore.textPrimary(this.textLight))
            }
            .width(26)
            .height(28)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .borderRadius(7)
            .onClick(() => {
              this.stepFontSize(1);
            })
          }
        }
        .height(28)
        .alignItems(VerticalAlign.Center)
        .borderRadius(8)
        .border(this.showFontSizePicker
          ? { width: 1.5, color: ThemeStore.accent(this.themeId) }
          : { width: 0, color: Color.Transparent })
        .backgroundColor(ThemeStore.navBg(this.themeId))

        Row()
          .width(1)
          .height(16)
          .backgroundColor($r('app.color.gnx_separator'))
          .margin({ left: 2, right: 2 })

        // 加粗 / 斜体 / 下划线 / 删除线
        this.formatChip('B', this.activeBold, true, false, TextDecorationType.None, 'bold')
        this.formatChip('I', this.activeItalic, false, true, TextDecorationType.None, 'italic')
        this.formatChip('U', this.activeUnderline, false, false, TextDecorationType.Underline, 'underline')
        this.formatChip('S', this.activeStrike, false, false, TextDecorationType.LineThrough, 'strike')

        // 字体颜色按钮（点击打开圆形色盘浮层）
        MacFloat({ radius: 8 }) {
          Column({ space: 1 }) {
            Text('A')
              .fontSize(12)
              .lineHeight(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.activeTextColor !== ''
                ? this.activeTextColor
                : ThemeStore.textPrimary(this.textLight))
            Row()
              .width(14)
              .height(3)
              .borderRadius(2)
              .backgroundColor(this.activeTextColor !== ''
                ? this.activeTextColor
                : ThemeStore.accent(this.themeId))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .borderRadius(8)
          .border(this.showColorPicker
            ? { width: 1.5, color: ThemeStore.accent(this.themeId) }
            : { width: 0, color: Color.Transparent })
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.toggleColorPickerPopover();
          })
        }

        Row()
          .width(1)
          .height(16)
          .backgroundColor($r('app.color.gnx_separator'))
          .margin({ left: 2, right: 2 })

        // 列表 / 待办 / 清除格式（纯中文 + 原生矢量图标，文字严格处于同一水平线）
        MacFloat({ radius: 8 }) {
          Row({ space: 5 }) {
            Circle({ width: 5, height: 5 })
              .fill(this.activeBullet
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textPrimary(this.textLight))
            Text('列表')
              .fontSize(12)
              .lineHeight(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.activeBullet
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textPrimary(this.textLight))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(this.activeBullet
            ? ThemeStore.accent(this.themeId)
            : ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.handleFormatAction('bullet');
          })
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 5 }) {
            Circle({ width: 11, height: 11 })
              .fill(Color.Transparent)
              .stroke(ThemeStore.textPrimary(this.textLight))
              .strokeWidth(1.4)
            Text('待办')
              .fontSize(12)
              .lineHeight(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.handleFormatAction('todo');
          })
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 5 }) {
            Circle({ width: 7, height: 7 })
              .fill($r('app.color.gnx_error'))
            Text('录音')
              .fontSize(12)
              .lineHeight(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.handleStartRecordClick();
          })
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.music_fill'))
              .fontSize(12)
              .fontColor([ThemeStore.textPrimary(this.textLight)])
            Text('音频')
              .fontSize(12)
              .lineHeight(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.handleImportAudioClick();
          })
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.square_and_pencil'))
              .fontSize(12)
              .fontColor([this.handwriteMode
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textPrimary(this.textLight)])
            Text('手写转字')
              .fontSize(12)
              .lineHeight(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.handwriteMode
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textPrimary(this.textLight))
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(this.handwriteMode
            ? ThemeStore.accent(this.themeId)
            : ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.handwriteMode = !this.handwriteMode;
            this.showColorPicker = false;
            this.showFontSizePicker = false;
          })
        }

        this.formatChip('清除格式', false, false, false, TextDecorationType.None, 'clear')
      }
      .alignItems(VerticalAlign.Center)
      .padding({ left: 24, right: 24, top: 6, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .align(Alignment.Start)
  }

  private insertHandwrittenText(rawText: string): void {
    const clean: string = rawText.trim();
    if (clean === '') {
      return;
    }
    if (this.richEditorReady) {
      let caret: number = -1;
      try {
        caret = this.bodyController.getCaretOffset();
      } catch (_e) {
        caret = -1;
      }
      try {
        if (caret >= 0) {
          this.bodyController.addTextSpan(clean, {
            offset: caret,
            style: this.currentTypingTextStyle()
          });
          this.bodyController.setCaretOffset(caret + clean.length);
        } else {
          this.bodyController.addTextSpan(clean, {
            style: this.currentTypingTextStyle()
          });
        }
      } catch (_e) {
        // fallback append
        try {
          this.bodyController.addTextSpan(clean, {
            style: this.currentTypingTextStyle()
          });
        } catch (_e2) {
          // ignore
        }
      }
    } else {
      this.draftContent = this.draftContent === '' ? clean : (this.draftContent + clean);
    }
    this.markDraftDirty();
  }

  @Builder
  todoChecklistSection() {
    Column({ space: 10 }) {
      Divider()
        .color($r('app.color.gnx_separator'))
        .width('100%')

      // 顶部状态行：待办进度 + 迷你进度条 + 添加 / 清理已完成
      Row({ space: 8 }) {
        Text('待办清单 ' + String(this.doneTodoCount()) + '/' + String(this.todoItems.length))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textSecondary(this.textLight))

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width(56)
            .height(4)
            .borderRadius(2)
            .backgroundColor(ThemeStore.navBg(this.themeId))
          Row()
            .width(this.todoItems.length > 0
              ? Math.round(56 * this.doneTodoCount() / this.todoItems.length)
              : 0)
            .height(4)
            .borderRadius(2)
            .backgroundColor(ThemeStore.accent(this.themeId))
        }
        .width(56)
        .height(4)

        Blank()

        if (this.doneTodoCount() > 0) {
          MacFloat({ radius: 8 }) {
            Text('清理已完成')
              .fontSize(11)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.clearCompletedTodos();
              })
          }
        }

        MacFloat({ radius: 8 }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(12)
              .fontColor([ThemeStore.accent(this.themeId)])
            Text('添加')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.accent(this.themeId))
          }
          .padding({ left: 8, right: 9, top: 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)
          .borderRadius(8)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.addTodoItemAfter('');
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 原生块级圆形勾选行
      Column({ space: 6 }) {
        ForEach(this.todoItems, (item: NoteTodoItem) => {
          Row({ space: 10 }) {
            MacFloat({ lift: -1, radius: 11, showShadow: false }) {
              Stack({ alignContent: Alignment.Center }) {
                if (item.done) {
                  Circle({ width: 20, height: 20 })
                    .fill(ThemeStore.accent(this.themeId))
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor([ThemeStore.onAccent(this.themeId)])
                } else {
                  Circle({ width: 20, height: 20 })
                    .fill(Color.Transparent)
                    .stroke(ThemeStore.textTertiary(this.textLight))
                    .strokeWidth(1.5)
                }
              }
              .width(24)
              .height(24)
              .borderRadius(12)
              .margin({ top: 2 })
              .onClick(() => {
                this.toggleTodoItemDone(item.id);
              })
            }

            TextArea({ placeholder: '输入待办事项（回车新建下一条）...', text: item.text })
              .id('note_todo_input_' + item.id)
              .fontSize(15)
              .lineHeight(21)
              .fontColor(item.done
                ? ThemeStore.textTertiary(this.textLight)
                : ThemeStore.textPrimary(this.textLight))
              .placeholderColor(ThemeStore.textTertiary(this.textLight))
              .placeholderFont({ size: 14 })
              .decoration({
                type: item.done ? TextDecorationType.LineThrough : TextDecorationType.None,
                color: ThemeStore.textTertiary(this.textLight)
              })
              .backgroundColor(Color.Transparent)
              .barState(BarState.Off)
              .enterKeyType(EnterKeyType.Next)
              .padding({ left: 0, right: 0, top: 4, bottom: 4 })
              .constraintSize({ minHeight: 29 })
              .layoutWeight(1)
              .onChange((v: string) => {
                if (v.indexOf('\n') >= 0) {
                  const clean: string = v.replace(/\r?\n/g, '');
                  this.todoTextMap.set(item.id, clean);
                  this.addTodoItemAfter(item.id);
                  return;
                }
                const prev: string | undefined = this.todoTextMap.get(item.id);
                if (prev !== v) {
                  this.todoTextMap.set(item.id, v);
                  this.markDraftDirty();
                }
              })
              .onSubmit(() => {
                this.addTodoItemAfter(item.id);
              })

            MacFloat({ lift: -1, radius: 8, showShadow: false }) {
              Column() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(12)
                  .fontColor([ThemeStore.textTertiary(this.textLight)])
              }
              .width(24)
              .height(24)
              .borderRadius(8)
              .margin({ top: 2 })
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .onClick(() => {
                this.removeTodoItem(item.id);
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding({ left: 4, right: 4, top: 2, bottom: 2 })
        }, (item: NoteTodoItem) => item.id + '_' + (item.done ? '1' : '0'))
      }
      .width('100%')
    }
    .width(this.contentWidthAttr())
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 14, bottom: 8 })
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column({ space: 0 }) {
        // 顶部固定区（工具栏 + 色标/状态/标题/标签 + 富文本格式栏 + 分割线）
        Column({ space: 0 }) {
          Row({ space: 8 }) {
            MacFloat({ radius: 10 }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.chevron_left'))
                  .fontSize(15)
                  .fontColor([ThemeStore.textPrimary(this.textLight)])
                Text('返回')
                  .fontSize(13)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
              }
              .height(34)
              .padding({ left: 10, right: 12 })
              .borderRadius(10)
              .backgroundColor(ThemeStore.navBg(this.themeId))
              .onClick(() => {
                this.saveAndCloseEditor();
              })
            }

            Row({ space: 4 }) {
              this.modeChip('文字备忘', 'markdown')
              this.modeChip('手写画板', 'sketch')
              this.modeChip('无限画板', 'board')
            }
            .layoutWeight(1)

            Column() {
              SymbolGlyph(this.draftPinned ? $r('sys.symbol.arrow_up_circle_fill') : $r('sys.symbol.arrow_up_circle'))
                .fontSize(15)
                .fontColor([this.draftPinned ? ThemeStore.accent(this.themeId) : ThemeStore.textSecondary(this.textLight)])
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(10)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.draftPinned = !this.draftPinned;
              this.draftDirty = true;
              this.editorHint = '';
            })

            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.doc_plaintext'))
                .fontSize(14)
                .fontColor([ThemeStore.accent(this.themeId)])
              Text('导出')
                .fontSize(12)
                .fontColor(ThemeStore.accent(this.themeId))
            }
            .height(34)
            .padding({ left: 10, right: 10 })
            .borderRadius(10)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.exportCurrentNote();
            })

            if (this.editingId !== '') {
              if (this.confirmDelete) {
                Text('确认删除')
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor($r('app.color.gnx_error'))
                  .onClick(() => {
                    this.deleteEditingNote();
                  })
              } else {
                Column() {
                  SymbolGlyph($r('sys.symbol.trash'))
                    .fontSize(15)
                    .fontColor([$r('app.color.gnx_error')])
                }
                .width(34)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(10)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.confirmDelete = true;
                })
              }
            }

            MacFloat({ radius: 10 }) {
              Text('保存')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.onAccent(this.themeId))
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(10)
                .backgroundColor(ThemeStore.accent(this.themeId))
                .onClick(() => {
                  this.saveWithoutClosing();
                })
            }
          }
          .width('100%')
          .padding({ left: 20, right: 20, top: 18, bottom: 10 })

          Column({ space: 8 }) {
            Row({ space: 2 }) {
              Text('色标：')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
                .margin({ right: 2 })
              ForEach(NOTE_ACCENT_COLORS, (col: string) => {
                MacFloat({ lift: -1, radius: 13, showShadow: false }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Circle({ width: 16, height: 16 })
                      .fill(col === '' ? ThemeStore.navBg(this.themeId) : col)
                      .stroke(this.draftColor === col
                        ? ThemeStore.accent(this.themeId)
                        : $r('app.color.gnx_glass_border'))
                      .strokeWidth(this.draftColor === col ? 2 : 1)
                  }
                  .width(26)
                  .height(26)
                  .borderRadius(13)
                  .backgroundColor(Color.Transparent)
                  .hoverEffect(HoverEffect.None)
                  .responseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
                  .onClick(() => {
                    if (this.draftColor !== col) {
                      this.draftColor = col;
                      this.draftDirty = true;
                      this.editorHint = '';
                    }
                  })
                }
              }, (col: string) => 'col_' + col)

              RainbowColorButton({
                currentColor: this.draftColor,
                presetColors: NOTE_ACCENT_COLORS,
                dotSize: 16,
                hitSize: 26,
                allowDefault: true,
                defaultLabel: '无色标',
                onColorPicked: (hexColor: string): void => {
                  if (this.draftColor !== hexColor) {
                    this.draftColor = hexColor;
                    this.draftDirty = true;
                    this.editorHint = '';
                  }
                }
              })

              Blank()

              Text(this.statusTextLabel())
                .fontSize(11)
                .fontColor(this.editorHint !== ''
                  ? ThemeStore.accent(this.themeId)
                  : ThemeStore.textTertiary(this.textLight))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: '56%' })
            }
            .width('100%')

            TextInput({ placeholder: '输入笔记标题...', text: this.titleSeed })
              .id('notes_editor_title')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .placeholderFont({ size: 20 })
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .placeholderColor(ThemeStore.textTertiary(this.textLight))
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0, top: 4, bottom: 4 })
              .width(this.contentWidthAttr())
              .onChange((v: string) => {
                if (v !== this.draftTitle) {
                  this.draftTitle = v;
                  this.markDraftDirty();
                }
              })

            Row({ space: 6 }) {
              ForEach(this.draftTags, (tag: string) => {
                Row({ space: 4 }) {
                  Text('#' + tag)
                    .fontSize(11)
                    .fontColor(ThemeStore.accent(this.themeId))
                  Text('×')
                    .fontSize(11)
                    .fontColor(ThemeStore.textTertiary(this.textLight))
                }
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.removeDraftTag(tag);
                })
              }, (tag: string) => tag)

              TextInput({ placeholder: '+ 标签', text: this.draftTagInput })
                .fontSize(11)
                .placeholderFont({ size: 11 })
                .fontColor(ThemeStore.textPrimary(this.textLight))
                .placeholderColor(ThemeStore.textTertiary(this.textLight))
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .borderRadius(8)
                .width(88)
                .height(26)
                .padding({ left: 8, right: 8 })
                .onChange((v: string) => {
                  this.draftTagInput = v;
                })
                .onSubmit(() => {
                  this.addDraftTag();
                })

              if (this.draftTagInput.trim() !== '') {
                Text('添加')
                  .fontSize(11)
                  .fontColor(ThemeStore.accent(this.themeId))
                  .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                  .onClick(() => {
                    this.addDraftTag();
                  })
              }
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 24, right: 24, bottom: 8 })

          if (this.editorMode === 'markdown') {
            this.richFormatToolbar()
          }

          Column() {
            Divider()
              .color($r('app.color.gnx_separator'))
              .width('100%')
          }
          .width('100%')
          .padding({ left: 24, right: 24 })
        }
        .width(this.outerWidthAttr())
        .alignItems(HorizontalAlign.Start)
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          const h: number = Number(newArea.height);
          if (!isNaN(h) && h > 0 && Math.abs(h - this.headerHeightVp) >= 1) {
            this.headerHeightVp = h;
          }
        })

        // 正文富文本编辑区：Scroll + 显式宽高，避开 Column.layoutWeight(1) 输入态坍缩
        if (this.editorMode === 'markdown') {
          Stack({ alignContent: Alignment.TopStart }) {
            Scroll() {
            Column() {
              RichEditor({ controller: this.bodyController })
                .id('notes_editor_body')
                .placeholder('开始记录灵感、会议纪要或选中文字设置加粗、划线与颜色...', {
                  fontColor: ThemeStore.textTertiary(this.textLight),
                  font: {
                    size: DEFAULT_RICH_FONT_SIZE,
                    weight: FontWeight.Normal,
                    style: FontStyle.Normal
                  }
                })
                .width(this.contentWidthAttr())
                .constraintSize({
                  minWidth: this.contentWidthAttr(),
                  minHeight: (this.todoItems.length > 0 || this.showAudioPanel) ? 120 : this.textAreaMinHeightAttr()
                })
                .padding({ left: 0, right: 0, top: 0, bottom: 0 })
                .backgroundColor(Color.Transparent)
                .onReady(() => {
                  this.richEditorReady = true;
                  this.populateRichEditorFromDraft();
                })
                .onSelectionChange((range: RichEditorRange) => {
                  this.syncToolbarFromSelection(range);
                })
                .aboutToIMEInput((value: RichEditorInsertValue): boolean => {
                  return this.handleAboutToIMEInput(value);
                })
                .aboutToDelete((value: RichEditorDeleteValue): boolean => {
                  return this.handleAboutToDelete(value);
                })
                .onDidChange((_before: TextRange, _after: TextRange) => {
                  if (!this.suppressDirtyFlag) {
                    this.markDraftDirty();
                  }
                })

              if (this.showAudioPanel || this.audioAttachments.length > 0 || this.recordingState !== 'idle') {
                NoteAudioSection({
                  attachments: this.audioAttachments,
                  recordingState: this.recordingState,
                  recordingSec: this.recordingSec,
                  playingId: this.playingAudioId,
                  playingState: this.playingAudioState,
                  playCurrentMs: this.playCurrentMs,
                  playDurationMs: this.playDurationMs,
                  importing: this.audioImporting,
                  statusHint: this.audioStatusHint,
                  onImportAudio: (): void => {
                    this.handleImportAudioClick();
                  },
                  onStartRecord: (): void => {
                    this.handleStartRecordClick();
                  },
                  onPauseRecord: (): void => {
                    this.handlePauseRecord();
                  },
                  onResumeRecord: (): void => {
                    this.handleResumeRecord();
                  },
                  onStopRecord: (): void => {
                    this.handleStopRecord();
                  },
                  onCancelRecord: (): void => {
                    this.handleCancelRecord();
                  },
                  onTogglePlay: (att: NoteAudioAttachment): void => {
                    this.handleToggleAudioPlay(att);
                  },
                  onSeek: (_attId: string, targetMs: number): void => {
                    this.audioPlayer.seekToMs(targetMs);
                  },
                  onRetryUpload: (att: NoteAudioAttachment): void => {
                    this.startAudioUpload(att);
                  },
                  onRemoveAttachment: (attId: string): void => {
                    this.handleRemoveAudioAttachment(attId);
                  },
                  onTranscribePlaceholder: (_att: NoteAudioAttachment): void => {
                    this.showAudioStatus('转写功能将在 Agent 接入后开放，音频已就绪');
                  }
                })
              }

              if (this.todoItems.length > 0) {
                this.todoChecklistSection()
              }
            }
            .width(this.outerWidthAttr())
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 24, right: 24, top: 14, bottom: 24 })
          }
          .width(this.outerWidthAttr())
          .height(this.bodyAreaHeightAttr())
          .align(Alignment.TopStart)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)

          if (this.handwriteMode) {
            HandwriteOverlay({
              onCommitText: (text: string): void => {
                this.insertHandwrittenText(text);
              },
              onClose: (): void => {
                this.handwriteMode = false;
              }
            })
          }
          }
          .width(this.outerWidthAttr())
          .height(this.bodyAreaHeightAttr())
        } else if (this.editorMode === 'sketch') {
          SketchCanvasView({
            sessionKey: String(this.editorSessionKey),
            initialCanvasJson: this.draftCanvasJson,
            viewWidth: this.activePaneWidth(),
            viewHeight: this.bodyAreaHeightVp(),
            onCanvasJsonChange: (nextJson: string): void => {
              this.draftCanvasJson = nextJson;
              this.draftDirty = true;
              this.editorHint = '';
            }
          })
        } else {
          MindBoardView({
            sessionKey: String(this.editorSessionKey),
            initialCanvasJson: this.draftCanvasJson,
            noteTitle: this.draftTitle,
            viewWidth: this.activePaneWidth(),
            viewHeight: this.bodyAreaHeightVp(),
            onCanvasJsonChange: (nextJson: string): void => {
              this.draftCanvasJson = nextJson;
              this.draftDirty = true;
              this.editorHint = '';
            }
          })
        }
      }
      .width(this.outerWidthAttr())
      .height(this.outerHeightAttr())
      .alignItems(HorizontalAlign.Start)

      // 字号滑杆与圆形色盘浮层（打开时点击空白处关闭，拖动时不丢失已锁定选区）
      if (this.showColorPicker || this.showFontSizePicker) {
        Column()
          .width(this.outerWidthAttr())
          .height(this.outerHeightAttr())
          .backgroundColor('rgba(0, 0, 0, 0.04)')
          .onClick(() => {
            this.showColorPicker = false;
            this.showFontSizePicker = false;
            this.colorTargetStart = -1;
            this.colorTargetEnd = -1;
            this.sizeTargetStart = -1;
            this.sizeTargetEnd = -1;
          })

        if (this.showColorPicker) {
          Column() {
            ColorWheelPicker({
              initialColor: this.activeTextColor,
              pickerKey: this.colorPickerKey,
              onColorChange: (hex: string): void => {
                this.handlePickedTextColor(hex);
              },
              onDone: (): void => {
                this.showColorPicker = false;
                this.colorTargetStart = -1;
                this.colorTargetEnd = -1;
              }
            })
          }
          .margin({
            top: Math.max(88, (this.headerHeightVp > 0 ? this.headerHeightVp : 206) + 4),
            right: 24
          })
        } else if (this.showFontSizePicker) {
          Column() {
            this.fontSizePickerPopover()
          }
          .margin({
            top: Math.max(88, (this.headerHeightVp > 0 ? this.headerHeightVp : 206) + 4),
            right: 24
          })
        }
      }
    }
    .width(this.outerWidthAttr())
    .height(this.outerHeightAttr())
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w: number = Number(newArea.width);
      const h: number = Number(newArea.height);
      if (!isNaN(w) && w > 0 && Math.abs(w - this.measuredSelfW) >= 1) {
        this.measuredSelfW = w;
      }
      if (!isNaN(h) && h > 0 && Math.abs(h - this.measuredSelfH) >= 1) {
        this.measuredSelfH = h;
      }
    })
    .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
    .backgroundEffect(ThemeStore.buildGlassEffect(
      this.themeId,
      this.glassStyle,
      this.glassBlur,
      this.glassOpacity,
      this.wallpaperUri,
      this.wallpaperLumaDark
    ))
  }
}

@Component
export struct NotesPage {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_REDUCE_MOTION) private reduceMotion: string = DEFAULT_REDUCE_MOTION;
  @StorageLink(KEY_NOTES_SYNC_ENABLED) private notesSyncRaw: string = '1';
  @StorageLink(KEY_NOTES_STATE) @Watch('onStoreTick') private notesStateJson: string = '';
  @StorageLink(KEY_NOTES_TICK) @Watch('onStoreTick') private notesTick: number = 0;
  @StorageLink(KEY_NOTES_SSE_CONNECTED) private notesSseConnected: boolean = false;
  @StorageLink('gnx_pending_note_id') @Watch('onPendingNoteId') private pendingNoteId: string = '';

  @State private visibleNotes: LocalNoteItem[] = [];
  @State private leftColumnNotes: LocalNoteItem[] = [];
  @State private rightColumnNotes: LocalNoteItem[] = [];
  @State private isWideLayout: boolean = true;
  @State private paneWidth: number = 0;
  @State private paneHeight: number = 0;
  @State private searchQuery: string = '';
  @State private filterKind: string = 'all'; // 'all' | 'markdown' | 'sketch' | 'board'
  @State private isSyncing: boolean = false;
  @State private hintMsg: string = '';
  @State private showCapabilityBanner: boolean = false;
  @State private activeMenuNoteId: string = '';
  @State private confirmDeleteNoteId: string = '';
  @State private confirmDeleteNoteTitle: string = '';
  private lastMenuOpenAt: number = 0;

  // 独立全屏编辑器入参（交由 NoteEditorSheet 隔离状态与布局）
  @State private editorOpen: boolean = false;
  @State private editorSessionKey: number = 0;
  @State private editorInitId: string = '';
  @State private editorInitMode: string = 'markdown';
  @State private editorInitTitle: string = '';
  @State private editorInitContent: string = '';
  @State private editorInitCanvasJson: string = '';
  @State private editorInitTagsJson: string = '[]';
  @State private editorInitColor: string = '';
  @State private editorInitPinned: boolean = false;

  aboutToAppear(): void {
    this.reloadNotes();
    if (ThemeStore.notesSyncEnabled()) {
      NoteSyncEngine.syncNow().catch(() => {});
    }
    this.consumePendingNote();
  }

  private onStoreTick(): void {
    this.reloadNotes();
  }

  private onPendingNoteId(): void {
    this.consumePendingNote();
  }

  private consumePendingNote(): void {
    if (this.pendingNoteId === '') {
      return;
    }
    const targetId: string = this.pendingNoteId;
    AppStorage.setOrCreate<string>('gnx_pending_note_id', '');
    const found: LocalNoteItem | null = NoteSyncEngine.getNoteById(targetId);
    if (found !== null) {
      this.openEditorFor(found);
    }
  }

  private reloadNotes(): void {
    const items: LocalNoteItem[] = NoteSyncEngine.listVisibleNotes(
      this.filterKind === 'all' ? '' : this.filterKind,
      this.searchQuery
    );
    this.visibleNotes = items;
    const left: LocalNoteItem[] = [];
    const right: LocalNoteItem[] = [];
    let leftWeight: number = 0;
    let rightWeight: number = 0;

    for (const item of items) {
      const estLines: number = 2 + Math.min(6, Math.ceil(item.content.length / 26)) + (item.tags.length > 0 ? 1 : 0);
      if (leftWeight <= rightWeight) {
        left.push(item);
        leftWeight += estLines;
      } else {
        right.push(item);
        rightWeight += estLines;
      }
    }
    this.leftColumnNotes = left;
    this.rightColumnNotes = right;
  }

  private openNewNote(): void {
    this.editorSessionKey += 1;
    this.editorInitId = '';
    this.editorInitMode = 'markdown';
    this.editorInitTitle = '';
    this.editorInitContent = '';
    this.editorInitCanvasJson = '';
    this.editorInitTagsJson = '[]';
    this.editorInitColor = '';
    this.editorInitPinned = false;
    this.editorOpen = true;
  }

  private openEditorFor(note: LocalNoteItem): void {
    this.editorSessionKey += 1;
    this.editorInitId = NoteSyncEngine.resolveNoteId(note.id);
    this.editorInitMode = note.kind === '' ? 'markdown' : note.kind;
    this.editorInitTitle = note.title;
    this.editorInitContent = note.content;
    this.editorInitCanvasJson = note.canvasJson;
    this.editorInitTagsJson = JSON.stringify(note.tags);
    this.editorInitColor = note.color;
    this.editorInitPinned = note.pinned;
    this.editorOpen = true;
  }

  private triggerManualSync(): void {
    if (this.isSyncing) {
      return;
    }
    this.isSyncing = true;
    NoteSyncEngine.syncNow()
      .then(() => {
        this.hintMsg = '笔记同步完成';
      })
      .catch(() => {
        this.hintMsg = '同步受阻，已保存本地版本';
      })
      .finally(() => {
        this.isSyncing = false;
      });
  }

  private formatShortTime(iso: string): string {
    if (iso === '' || iso.length < 16) {
      return '刚刚';
    }
    return iso.substring(5, 10).replace('-', '/') + ' ' + iso.substring(11, 16);
  }

  private kindLabel(kind: string): string {
    if (kind === 'sketch') return '手写画板';
    if (kind === 'board') return '思维画板';
    return '文字笔记';
  }

  private syncBadgeText(): string {
    if (this.notesSyncRaw === '0') {
      return '仅本地';
    }
    if (this.isSyncing) {
      return '同步中...';
    }
    return this.notesSseConnected ? '多端实时' : '自动同步';
  }

  @Builder
  headerBar() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Row({ space: 8 }) {
            Text('笔记')
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor(ThemeStore.textPrimary(this.textLight))

            Text(String(this.visibleNotes.length) + ' 条')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
          }
          Text('跨端实时同步Markdown')
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // 实时同步状态角标（点按可查看系统备忘录边界说明）
        Row({ space: 5 }) {
          Circle({ width: 6, height: 6 })
            .fill(this.notesSyncRaw !== '0'
              ? (this.notesSseConnected ? ThemeStore.accent(this.themeId) : '#FF9F0A')
              : '#8E8E93')
          Text(this.syncBadgeText())
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
        }
        .padding({ left: 9, right: 9, top: 5, bottom: 5 })
        .borderRadius(12)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .onClick(() => {
          this.showCapabilityBanner = !this.showCapabilityBanner;
        })

        // 立即同步按钮
        MacFloat({ radius: 10 }) {
          Column() {
            SymbolGlyph($r('sys.symbol.arrow_2_circlepath'))
              .fontSize(16)
              .fontColor([ThemeStore.accent(this.themeId)])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .onClick(() => {
            this.triggerManualSync();
          })
        }

        // 新建笔记按钮
        MacFloat({ radius: 12 }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(14)
              .fontColor([ThemeStore.onAccent(this.themeId)])
            Text('新建')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.onAccent(this.themeId))
          }
          .height(34)
          .padding({ left: 12, right: 14 })
          .borderRadius(12)
          .backgroundColor(ThemeStore.accent(this.themeId))
          .onClick(() => {
            this.openNewNote();
          })
        }
      }
      .width('100%')

      if (this.showCapabilityBanner) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize(14)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('系统备忘录说明：HarmonyOS 沙箱不允许三方后台直读「华为备忘录」，GNX 内置笔记与 Mac `.md` / Apple 备忘录同步；编辑器内可一键复制导出到系统备忘录。')
            .fontSize(11)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
      }

      Row({ space: 8 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(13)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
          TextInput({ placeholder: '搜索标题、正文或标签...', text: this.searchQuery })
            .fontSize(13)
            .placeholderFont({ size: 13 })
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(34)
            .layoutWeight(1)
            .onChange((val: string) => {
              this.searchQuery = val;
              this.reloadNotes();
            })
        }
        .layoutWeight(1)
        .height(34)
        .padding({ left: 10, right: 10 })
        .borderRadius(10)
        .backgroundColor(ThemeStore.navBg(this.themeId))
        .border(ThemeStore.rowBorder(this.themeId, this.glassStyle, this.wallpaperUri, this.wallpaperLumaDark))

        Row({ space: 6 }) {
          this.filterPill('全部', 'all')
          this.filterPill('文字', 'markdown')
          this.filterPill('手写', 'sketch')
          this.filterPill('画板', 'board')
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 24, bottom: 4 })
  }

  @Builder
  filterPill(label: string, key: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.filterKind === key ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.filterKind === key
        ? ThemeStore.onAccent(this.themeId)
        : ThemeStore.textSecondary(this.textLight))
      .padding({ left: 11, right: 11, top: 7, bottom: 7 })
      .borderRadius(10)
      .backgroundColor(this.filterKind === key
        ? ThemeStore.accent(this.themeId)
        : ThemeStore.navBg(this.themeId))
      .onClick(() => {
        this.filterKind = key;
        this.reloadNotes();
      })
  }

  private todosOf(note: LocalNoteItem): NoteTodoItem[] {
    return extractTodosFromCanvasJson(note.canvasJson);
  }

  private openNoteCardMenu(note: LocalNoteItem): void {
    this.lastMenuOpenAt = Date.now();
    this.activeMenuNoteId = note.id;
  }

  private requestDeleteNote(note: LocalNoteItem): void {
    this.activeMenuNoteId = '';
    this.confirmDeleteNoteId = note.id;
    this.confirmDeleteNoteTitle = note.title === '' ? '无标题笔记' : note.title;
  }

  private executeConfirmedDelete(): void {
    const id: string = this.confirmDeleteNoteId;
    this.confirmDeleteNoteId = '';
    this.confirmDeleteNoteTitle = '';
    if (id !== '') {
      NoteSyncEngine.deleteLocal(id);
      this.hintMsg = '已删除笔记';
    }
  }

  @Builder
  noteCardMenu(note: LocalNoteItem) {
    Menu() {
      MenuItem({ content: '打开编辑' })
        .onClick(() => {
          this.activeMenuNoteId = '';
          this.openEditorFor(note);
        })
      MenuItem({ content: note.pinned ? '取消置顶' : '置顶' })
        .onClick(() => {
          this.activeMenuNoteId = '';
          NoteSyncEngine.togglePinLocal(note.id);
        })
      MenuItem({ content: '复制导出' })
        .onClick(() => {
          this.activeMenuNoteId = '';
          NoteSyncEngine.exportNoteToPasteboard(note)
            .then(() => {
              this.hintMsg = '已复制纯文本到剪贴板';
            })
            .catch(() => {
              this.hintMsg = '复制失败，请稍后重试';
            });
        })
      MenuItem({ content: '删除' })
        .contentFontColor($r('app.color.gnx_error'))
        .onClick(() => {
          this.requestDeleteNote(note);
        })
    }
  }

  @Builder
  noteWaterfallCard(note: LocalNoteItem) {
    this.noteWaterfallCardWithTodos(
      note,
      this.todosOf(note),
      countSketchStrokes(note.canvasJson),
      countAudioAttachments(note.canvasJson),
      countBoardNodes(note.canvasJson)
    )
  }

  @Builder
  noteWaterfallCardWithTodos(note: LocalNoteItem, todos: NoteTodoItem[], sketchCount: number, audioCount: number, boardCount: number) {
    MacFloat({ lift: -1.5, radius: 16 }) {
      GlassCard({ interactive: true }) {
        Column({ space: 8 }) {
          if (note.color !== '') {
            Row()
              .width('100%')
              .height(3)
              .borderRadius(2)
              .backgroundColor(note.color)
          }

          Row({ space: 6 }) {
            if (note.pinned) {
              SymbolGlyph($r('sys.symbol.arrow_up_circle_fill'))
                .fontSize(12)
                .fontColor([ThemeStore.accent(this.themeId)])
            }
            Text(note.title === '' ? '无标题笔记' : note.title)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(ThemeStore.textPrimary(this.textLight))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (audioCount > 0) {
              Text('♪ ' + String(audioCount))
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }

            if (boardCount > 0) {
              Text(String(boardCount) + ' 节点')
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }

            if (sketchCount > 0) {
              Text(String(sketchCount) + ' 笔')
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }

            if (todos.length > 0) {
              Text(String(countDoneTodos(todos)) + '/' + String(todos.length))
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.accent(this.themeId))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(ThemeStore.navBg(this.themeId))
            }

            if (note.localDirty) {
              Circle({ width: 6, height: 6 })
                .fill('#FF9F0A')
            }
          }
          .width('100%')

          if (sketchCount > 0) {
            SketchThumbnail({
              canvasJson: note.canvasJson,
              thumbHeight: 96
            })
          }

          if (boardCount > 0) {
            MindBoardThumbnail({
              canvasJson: note.canvasJson,
              thumbHeight: 96
            })
          }

          if (note.content.trim() !== '') {
            Text(note.content)
              .fontSize(13)
              .lineHeight(19)
              .fontColor(ThemeStore.textSecondary(this.textLight))
              .maxLines((todos.length > 0 || sketchCount > 0 || boardCount > 0) ? 3 : 7)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          } else if (todos.length === 0 && sketchCount === 0 && audioCount === 0 && boardCount === 0) {
            Text('（' + this.kindLabel(note.kind) + '，点击打开编辑）')
              .fontSize(12)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .width('100%')
          }

          if (todos.length > 0) {
            Column({ space: 4 }) {
              ForEach(todos.slice(0, 3), (td: NoteTodoItem) => {
                Row({ space: 6 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (td.done) {
                      Circle({ width: 12, height: 12 })
                        .fill(ThemeStore.accent(this.themeId))
                      SymbolGlyph($r('sys.symbol.checkmark'))
                        .fontSize(7)
                        .fontWeight(FontWeight.Bold)
                        .fontColor([ThemeStore.onAccent(this.themeId)])
                    } else {
                      Circle({ width: 12, height: 12 })
                        .fill(Color.Transparent)
                        .stroke(ThemeStore.textTertiary(this.textLight))
                        .strokeWidth(1.2)
                    }
                  }
                  .width(12)
                  .height(12)

                  Text(td.text)
                    .fontSize(12)
                    .fontColor(td.done
                      ? ThemeStore.textTertiary(this.textLight)
                      : ThemeStore.textSecondary(this.textLight))
                    .decoration({
                      type: td.done ? TextDecorationType.LineThrough : TextDecorationType.None,
                      color: ThemeStore.textTertiary(this.textLight)
                    })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }, (td: NoteTodoItem) => td.id + '_' + (td.done ? '1' : '0') + '_' + td.text)

              if (todos.length > 3) {
                Text('+' + String(todos.length - 3) + ' 项待办')
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (note.tags.length > 0) {
            Row({ space: 5 }) {
              ForEach(note.tags.slice(0, 3), (tag: string) => {
                Text('#' + tag)
                  .fontSize(10)
                  .fontColor(ThemeStore.accent(this.themeId))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(8)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
              }, (tag: string) => tag)
              if (note.tags.length > 3) {
                Text('+' + String(note.tags.length - 3))
                  .fontSize(10)
                  .fontColor(ThemeStore.textTertiary(this.textLight))
              }
            }
            .width('100%')
          }

          Row({ space: 8 }) {
            Text(this.formatShortTime(note.updatedAt))
              .fontSize(10)
              .fontColor(ThemeStore.textTertiary(this.textLight))
              .layoutWeight(1)

            if (note.sourceApp !== '' && note.sourceApp !== 'gnx') {
              Text(note.sourceApp === 'apple_notes' ? 'Apple 备忘录' : 'Mac .md')
                .fontSize(10)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }

            SymbolGlyph(note.pinned ? $r('sys.symbol.arrow_up_circle_fill') : $r('sys.symbol.arrow_up_circle'))
              .fontSize(13)
              .fontColor([note.pinned ? ThemeStore.accent(this.themeId) : ThemeStore.textTertiary(this.textLight)])
              .onClick(() => {
                NoteSyncEngine.togglePinLocal(note.id);
              })
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .onClick(() => {
          if (Date.now() - this.lastMenuOpenAt < 450 || this.activeMenuNoteId === note.id) {
            return;
          }
          this.openEditorFor(note);
        })
        .onMouse((ev: MouseEvent) => {
          if (ev.button === MouseButton.Right && ev.action === MouseAction.Release) {
            this.openNoteCardMenu(note);
          }
        })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          this.openNoteCardMenu(note);
        }))
        .bindContextMenu(this.activeMenuNoteId === note.id, this.noteCardMenu(note), {
          onDisappear: () => {
            if (this.activeMenuNoteId === note.id) {
              this.activeMenuNoteId = '';
            }
          }
        })
      }
    }
  }

  @Builder
  emptyNotesState() {
    GlassCard() {
      Column({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(32)
          .fontColor([ThemeStore.accent(this.themeId)])
        Text(this.searchQuery.trim() !== '' ? '没有匹配的笔记' : '还没有 GNX 笔记')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeStore.textPrimary(this.textLight))
        Text('点击右上角「新建」记一条文字笔记，支持 Fold S 全屏书写 / M-Pencil 随手写，并自动与 Mac 同步。')
          .fontSize(12)
          .fontColor(ThemeStore.textSecondary(this.textLight))
          .textAlign(TextAlign.Center)
          .padding({ left: 16, right: 16 })
      }
      .width('100%')
      .padding({ top: 28, bottom: 28 })
      .alignItems(HorizontalAlign.Center)
    }
  }

  build() {
    Stack() {
      Column({ space: 0 }) {
        this.headerBar()

        if (this.hintMsg !== '') {
          Text(this.hintMsg)
            .fontSize(11)
            .fontColor(ThemeStore.accent(this.themeId))
            .padding({ left: 24, right: 24, bottom: 6 })
            .width('100%')
        }

        Scroll() {
          Column({ space: 12 }) {
            if (this.visibleNotes.length === 0) {
              this.emptyNotesState()
            } else if (this.isWideLayout) {
              Row({ space: 12 }) {
                Column({ space: 12 }) {
                  ForEach(this.leftColumnNotes, (note: LocalNoteItem) => {
                    this.noteWaterfallCard(note)
                  }, (n: LocalNoteItem) => n.id + '_' + String(n.rev) + '_' + n.updatedAt + '_' + String(n.pinned) + '_' + n.color + '_' + String(n.localDirty) + '_' + String(n.content.length) + '_' + String(n.canvasJson.length))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column({ space: 12 }) {
                  ForEach(this.rightColumnNotes, (note: LocalNoteItem) => {
                    this.noteWaterfallCard(note)
                  }, (n: LocalNoteItem) => n.id + '_' + String(n.rev) + '_' + n.updatedAt + '_' + String(n.pinned) + '_' + n.color + '_' + String(n.localDirty) + '_' + String(n.content.length) + '_' + String(n.canvasJson.length))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            } else {
              Column({ space: 12 }) {
                ForEach(this.visibleNotes, (note: LocalNoteItem) => {
                  this.noteWaterfallCard(note)
                }, (n: LocalNoteItem) => n.id + '_' + String(n.rev) + '_' + n.updatedAt + '_' + String(n.pinned) + '_' + n.color + '_' + String(n.localDirty) + '_' + String(n.content.length) + '_' + String(n.canvasJson.length))
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 12, bottom: 28 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')

      if (this.confirmDeleteNoteId !== '') {
        // 居中卡片二次确认弹窗（scrim 与卡片为兄弟节点，点击空白处关闭，零系统模态崩溃风险）
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0, 0, 0, 0.36)')
          .backdropBlur(10)
          .onClick(() => {
            this.confirmDeleteNoteId = '';
            this.confirmDeleteNoteTitle = '';
          })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle({ width: 34, height: 34 })
                .fill('rgba(217, 48, 37, 0.14)')
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(16)
                .fontColor([$r('app.color.gnx_error')])
            }
            .width(34)
            .height(34)

            Column({ space: 2 }) {
              Text('删除笔记')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeStore.textPrimary(this.textLight))
              Text('删除后将同步到各设备')
                .fontSize(11)
                .fontColor(ThemeStore.textTertiary(this.textLight))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          Text('确定要删除「' + this.confirmDeleteNoteTitle + '」吗？此操作无法撤销。')
            .fontSize(13)
            .lineHeight(20)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .width('100%')

          Row({ space: 10 }) {
            Column() {
              MacFloat({ radius: 10 }) {
                Text('取消')
                  .fontSize(13)
                  .fontColor(ThemeStore.textPrimary(this.textLight))
                  .textAlign(TextAlign.Center)
                  .width('100%')
                  .padding({ top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor(ThemeStore.navBg(this.themeId))
                  .onClick(() => {
                    this.confirmDeleteNoteId = '';
                    this.confirmDeleteNoteTitle = '';
                  })
              }
            }
            .layoutWeight(1)

            Column() {
              MacFloat({ radius: 10 }) {
                Text('确认删除')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .textAlign(TextAlign.Center)
                  .width('100%')
                  .padding({ top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor($r('app.color.gnx_error'))
                  .onClick(() => {
                    this.executeConfirmedDelete();
                  })
              }
            }
            .layoutWeight(1)
          }
          .width('100%')
        }
        .width(320)
        .padding(20)
        .borderRadius(18)
        .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
        .border(ThemeStore.glassBorder(this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
        .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 10 })
        .onClick(() => {
          // 阻止卡片内点击穿透至背景 scrim
        })
      }

      if (this.editorOpen) {
        NoteEditorSheet({
          hostPaneWidth: this.paneWidth,
          hostPaneHeight: this.paneHeight,
          initialNoteId: this.editorInitId,
          initialMode: this.editorInitMode,
          initialTitle: this.editorInitTitle,
          initialContent: this.editorInitContent,
          initialCanvasJson: this.editorInitCanvasJson,
          initialTagsJson: this.editorInitTagsJson,
          initialColor: this.editorInitColor,
          initialPinned: this.editorInitPinned,
          editorSessionKey: this.editorSessionKey,
          onClose: (): void => {
            this.editorOpen = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w: number = Number(newArea.width);
      const h: number = Number(newArea.height);
      if (!isNaN(w) && w > 0) {
        this.isWideLayout = w >= 560;
        if (Math.abs(w - this.paneWidth) >= 1) {
          this.paneWidth = w;
        }
      }
      if (!isNaN(h) && h > 0 && Math.abs(h - this.paneHeight) >= 1) {
        this.paneHeight = h;
      }
    })
  }
}
