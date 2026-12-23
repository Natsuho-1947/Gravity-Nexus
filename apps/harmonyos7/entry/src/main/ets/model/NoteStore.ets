/**
 * 跨端笔记离线优先状态中心与同步引擎（HarmonyOS ↔ Backend ↔ Mac）：
 *
 * - 所有本地增删改即时落盘（ReliableStore `gnx_notes_state`），离线完全可用；
 * - 联网且开启同步开关时自动推送本地变更、订阅 SSE `/notes/events` 并合并增量；
 * - 409 版本冲突时自动把本地改稿另存为「冲突副本」，保证绝不静默丢字；
 * - 诚实能力边界：受鸿蒙沙箱限制不支持静默读写系统「华为备忘录」，
 *   提供 `exportNoteToPasteboard` 一键导出文本供手动粘贴或分享。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';
import {
  DEFAULT_PROFILE_DEVICE_LABEL,
  KEY_NOTES_STATE,
  KEY_PROFILE_DEVICE_LABEL,
  ThemeStore
} from './ThemeStore';
import { NoteClient, NoteMutationResult, NoteRecord } from '../net/NoteClient';
import { NoteSseEvent, NoteSseManager } from '../net/NoteSseClient';
import { extractTodosFromCanvasJson, formatTodosAsMarkdown, todoSearchText } from './NoteRichText';
import { boardSearchText, extractBoardFromCanvasJson, formatBoardAsMarkdown } from './NoteBoardModel';

const DOMAIN = 0x0011;
const TAG = 'GNX';

export const KEY_NOTES_TICK = 'gnx_notes_tick';

export const NOTE_ACCENT_COLORS: string[] = [
  '', '#B8860B', '#007AFF', '#34C759', '#FF9500', '#AF52DE', '#FF3B30'
];

export interface LocalNoteItem {
  id: string;
  title: string;
  kind: string; // 'markdown' | 'sketch' | 'board'
  content: string;
  tags: string[];
  color: string;
  pinned: boolean;
  sourceApp: string;
  sourceDevice: string;
  externalId: string;
  canvasJson: string;
  rev: number;
  deleted: boolean;
  createdAt: string;
  updatedAt: string;
  sha256: string;
  localDirty: boolean;
  pendingDelete: boolean;
}

export interface PersistedNotesState {
  registryRev: number;
  notes: LocalNoteItem[];
  idAliases: Record<string, string>;
  lastSyncAt: string;
  statusMsg: string;
  statusIsError: boolean;
}

function defaultState(): PersistedNotesState {
  return {
    registryRev: 0,
    notes: [],
    idAliases: {},
    lastSyncAt: '',
    statusMsg: '',
    statusIsError: false
  };
}

function deviceLabel(): string {
  const raw: string | undefined = AppStorage.get<string>(KEY_PROFILE_DEVICE_LABEL);
  const clean: string = raw !== undefined ? raw.trim() : '';
  return clean === '' ? DEFAULT_PROFILE_DEVICE_LABEL : clean;
}

function cloneLocalNote(n: LocalNoteItem): LocalNoteItem {
  const tagsCopy: string[] = [];
  for (const t of n.tags) {
    tagsCopy.push(t);
  }
  return {
    id: n.id,
    title: n.title,
    kind: n.kind,
    content: n.content,
    tags: tagsCopy,
    color: n.color,
    pinned: n.pinned,
    sourceApp: n.sourceApp,
    sourceDevice: n.sourceDevice,
    externalId: n.externalId,
    canvasJson: n.canvasJson,
    rev: n.rev,
    deleted: n.deleted,
    createdAt: n.createdAt,
    updatedAt: n.updatedAt,
    sha256: n.sha256,
    localDirty: n.localDirty,
    pendingDelete: n.pendingDelete
  };
}

function fromRemoteRecord(r: NoteRecord): LocalNoteItem {
  const tagsCopy: string[] = [];
  for (const t of r.tags) {
    tagsCopy.push(t);
  }
  return {
    id: r.id,
    title: r.title,
    kind: r.kind,
    content: r.content,
    tags: tagsCopy,
    color: r.color,
    pinned: r.pinned,
    sourceApp: r.sourceApp,
    sourceDevice: r.sourceDevice,
    externalId: r.externalId,
    canvasJson: r.canvasJson,
    rev: r.rev,
    deleted: r.deleted,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    sha256: r.sha256,
    localDirty: false,
    pendingDelete: false
  };
}

function toRemoteRecord(n: LocalNoteItem): NoteRecord {
  return {
    id: n.id,
    title: n.title,
    kind: n.kind,
    content: n.content,
    tags: n.tags,
    color: n.color,
    pinned: n.pinned,
    sourceApp: n.sourceApp,
    sourceDevice: n.sourceDevice,
    externalId: n.externalId,
    canvasJson: n.canvasJson,
    rev: n.rev,
    deleted: n.deleted,
    createdAt: n.createdAt,
    updatedAt: n.updatedAt,
    sha256: n.sha256
  };
}

export class NoteSyncEngine {
  private static syncInFlight: boolean = false;
  private static pendingResync: boolean = false;
  private static localIdSeq: number = 0;

  private static nextStableLocalNoteId(): string {
    NoteSyncEngine.localIdSeq += 1;
    return 'note_hm_' + Date.now().toString(36) + '_' + NoteSyncEngine.localIdSeq.toString(36) + '_' + Math.floor(Math.random() * 9999).toString(36);
  }

  private static cloneAliases(raw?: Record<string, string>): Record<string, string> {
    const out: Record<string, string> = {};
    if (raw === undefined || raw === null || typeof raw !== 'object') {
      return out;
    }
    const keys: string[] = Object.keys(raw);
    for (const k of keys) {
      const v: string = raw[k];
      if (typeof v === 'string' && v !== '' && k !== '' && k !== v) {
        out[k] = v;
      }
    }
    return out;
  }

  private static resolveIdInState(state: PersistedNotesState, rawId: string): string {
    let cur: string = rawId.trim();
    if (cur === '') {
      return '';
    }
    for (let hop = 0; hop < 8; hop++) {
      const next: string | undefined = state.idAliases[cur];
      if (next === undefined || next === '' || next === cur) {
        break;
      }
      cur = next;
    }
    return cur;
  }

  private static recordAliasInState(state: PersistedNotesState, fromId: string, toId: string): void {
    if (fromId === '' || toId === '' || fromId === toId) {
      return;
    }
    state.idAliases[fromId] = toId;
  }

  static resetForTest(): void {
    NoteSyncEngine.syncInFlight = false;
    NoteSyncEngine.pendingResync = false;
    NoteSyncEngine.localIdSeq = 0;
    NoteSyncEngine.saveState(defaultState());
  }

  static resolveNoteId(id: string): string {
    if (id.trim() === '') {
      return '';
    }
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    return NoteSyncEngine.resolveIdInState(state, id);
  }

  static loadState(): PersistedNotesState {
    const raw: string | undefined = AppStorage.get<string>(KEY_NOTES_STATE);
    if (raw === undefined || raw.trim() === '') {
      return defaultState();
    }
    try {
      const parsed: PersistedNotesState = JSON.parse(raw) as PersistedNotesState;
      const list: LocalNoteItem[] = [];
      if (parsed.notes instanceof Array) {
        for (const item of parsed.notes) {
          if (item !== undefined && item !== null && typeof item.id === 'string' && item.id !== '') {
            list.push(cloneLocalNote(item));
          }
        }
      }
      return {
        registryRev: typeof parsed.registryRev === 'number' ? parsed.registryRev : 0,
        notes: list,
        idAliases: NoteSyncEngine.cloneAliases(parsed.idAliases),
        lastSyncAt: typeof parsed.lastSyncAt === 'string' ? parsed.lastSyncAt : '',
        statusMsg: typeof parsed.statusMsg === 'string' ? parsed.statusMsg : '',
        statusIsError: parsed.statusIsError === true
      };
    } catch (_e) {
      return defaultState();
    }
  }

  static saveState(state: PersistedNotesState): void {
    ReliableStore.setString(KEY_NOTES_STATE, JSON.stringify(state));
    AppStorage.setOrCreate<number>(KEY_NOTES_TICK, Date.now());
  }

  static listVisibleNotes(filterKind: string = '', searchQuery: string = ''): LocalNoteItem[] {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const q: string = searchQuery.trim().toLowerCase();
    const out: LocalNoteItem[] = [];
    for (const n of state.notes) {
      if (n.deleted || n.pendingDelete) {
        continue;
      }
      if (filterKind !== '' && filterKind !== 'all' && n.kind !== filterKind) {
        continue;
      }
      if (q !== '') {
        const todoText: string = todoSearchText(n.canvasJson);
        const boardText: string = boardSearchText(n.canvasJson);
        const hay: string = (n.title + '\n' + n.content + '\n' + todoText + '\n' + boardText + '\n' + n.tags.join(' ')).toLowerCase();
        if (hay.indexOf(q) < 0) {
          continue;
        }
      }
      out.push(cloneLocalNote(n));
    }
    out.sort((a: LocalNoteItem, b: LocalNoteItem) => {
      if (a.pinned !== b.pinned) {
        return a.pinned ? -1 : 1;
      }
      if (a.updatedAt !== b.updatedAt) {
        return a.updatedAt < b.updatedAt ? 1 : -1;
      }
      return b.rev - a.rev;
    });
    return out;
  }

  static getNoteById(id: string): LocalNoteItem | null {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const resolvedId: string = NoteSyncEngine.resolveIdInState(state, id);
    for (const n of state.notes) {
      if ((n.id === resolvedId || n.id === id) && !n.deleted && !n.pendingDelete) {
        return cloneLocalNote(n);
      }
    }
    return null;
  }

  static saveLocalDraft(
    existingId: string,
    title: string,
    content: string,
    tags: string[],
    color: string,
    pinned: boolean,
    kind: string = 'markdown',
    canvasJson?: string
  ): LocalNoteItem {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const resolvedId: string = NoteSyncEngine.resolveIdInState(state, existingId);
    let nowMs: number = Date.now();
    const cleanTitle: string = title.trim() === '' ? '无标题笔记' : title.trim();
    const cleanTags: string[] = [];
    for (const t of tags) {
      const c: string = t.trim();
      if (c !== '' && cleanTags.indexOf(c) < 0) {
        cleanTags.push(c);
      }
    }

    let idx: number = -1;
    if (resolvedId !== '') {
      for (let i = 0; i < state.notes.length; i++) {
        if (state.notes[i].id === resolvedId || state.notes[i].id === existingId) {
          idx = i;
          break;
        }
      }
    }

    let saved: LocalNoteItem;
    if (idx >= 0) {
      const prev: LocalNoteItem = state.notes[idx];
      const prevMs: number = Date.parse(prev.updatedAt);
      if (!isNaN(prevMs) && nowMs <= prevMs) {
        nowMs = prevMs + 1;
      }
      const nowIso: string = new Date(nowMs).toISOString();
      saved = {
        id: prev.id,
        title: cleanTitle,
        kind: kind !== '' ? kind : prev.kind,
        content: content,
        tags: cleanTags,
        color: color,
        pinned: pinned,
        sourceApp: 'gnx',
        sourceDevice: deviceLabel(),
        externalId: prev.externalId,
        canvasJson: canvasJson !== undefined ? canvasJson : prev.canvasJson,
        rev: prev.rev,
        deleted: false,
        createdAt: prev.createdAt,
        updatedAt: nowIso,
        sha256: prev.sha256,
        localDirty: true,
        pendingDelete: false
      };
      state.notes[idx] = saved;
    } else {
      const nowIso: string = new Date(nowMs).toISOString();
      const stableId: string = NoteSyncEngine.nextStableLocalNoteId();
      if (existingId.trim() !== '') {
        NoteSyncEngine.recordAliasInState(state, existingId.trim(), stableId);
      }
      saved = {
        id: stableId,
        title: cleanTitle,
        kind: kind !== '' ? kind : 'markdown',
        content: content,
        tags: cleanTags,
        color: color,
        pinned: pinned,
        sourceApp: 'gnx',
        sourceDevice: deviceLabel(),
        externalId: '',
        canvasJson: canvasJson !== undefined ? canvasJson : '',
        rev: 0,
        deleted: false,
        createdAt: nowIso,
        updatedAt: nowIso,
        sha256: '',
        localDirty: true,
        pendingDelete: false
      };
      state.notes.unshift(saved);
    }

    NoteSyncEngine.saveState(state);
    if (ThemeStore.notesSyncEnabled()) {
      NoteSyncEngine.syncNow().catch(() => {});
    }
    return cloneLocalNote(saved);
  }

  static togglePinLocal(id: string): void {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const resolvedId: string = NoteSyncEngine.resolveIdInState(state, id);
    for (let i = 0; i < state.notes.length; i++) {
      if ((state.notes[i].id === resolvedId || state.notes[i].id === id) && !state.notes[i].deleted) {
        state.notes[i].pinned = !state.notes[i].pinned;
        state.notes[i].updatedAt = new Date().toISOString();
        state.notes[i].localDirty = true;
        NoteSyncEngine.saveState(state);
        if (ThemeStore.notesSyncEnabled()) {
          NoteSyncEngine.syncNow().catch(() => {});
        }
        return;
      }
    }
  }

  static deleteLocal(id: string): void {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const resolvedId: string = NoteSyncEngine.resolveIdInState(state, id);
    const remaining: LocalNoteItem[] = [];
    for (const n of state.notes) {
      if (n.id === resolvedId || n.id === id) {
        if (n.rev === 0 && !NoteSyncEngine.syncInFlight) {
          // 未同步且无在途上传的纯本地草稿直接删除即可
          continue;
        }
        n.pendingDelete = true;
        n.deleted = true;
        n.localDirty = false;
        n.updatedAt = new Date().toISOString();
        remaining.push(n);
      } else {
        remaining.push(n);
      }
    }
    state.notes = remaining;
    NoteSyncEngine.saveState(state);
    if (ThemeStore.notesSyncEnabled()) {
      NoteSyncEngine.syncNow().catch(() => {});
    }
  }

  static async exportNoteToPasteboard(note: LocalNoteItem): Promise<void> {
    const header: string = note.title.trim() !== '' ? '# ' + note.title.trim() + '\n\n' : '';
    const todoMd: string = formatTodosAsMarkdown(extractTodosFromCanvasJson(note.canvasJson));
    const boardMd: string = formatBoardAsMarkdown(extractBoardFromCanvasJson(note.canvasJson));
    const bodyParts: string[] = [];
    if (note.content.trim() !== '') {
      bodyParts.push(note.content.trim());
    }
    if (todoMd !== '') {
      bodyParts.push(todoMd);
    }
    if (boardMd !== '') {
      bodyParts.push(boardMd);
    }
    const fullText: string = (header + bodyParts.join('\n\n')).trim();
    const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    const data: pasteboard.PasteData = pasteboard.createData(
      pasteboard.MIMETYPE_TEXT_PLAIN,
      fullText === '' ? note.title : fullText
    );
    await board.setData(data);
  }

  static onAppForeground(): void {
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    NoteSyncEngine.startRealtimeSync();
    NoteSyncEngine.syncNow().catch(() => {});
  }

  static startRealtimeSync(): void {
    if (!ThemeStore.notesSyncEnabled()) {
      NoteSseManager.stop();
      return;
    }
    NoteSseManager.start((ev: NoteSseEvent) => {
      NoteSyncEngine.handleSseEvent(ev);
    });
  }

  static stopRealtimeSync(): void {
    NoteSseManager.stop();
  }

  static restartSseSync(): void {
    NoteSseManager.restart();
  }

  static handleSseEvent(ev: NoteSseEvent): void {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    if (ev.event === 'snapshot' && ev.snapshot !== null) {
      NoteSyncEngine.mergeRemoteList(state, ev.snapshot.notes, ev.snapshot.registryRev);
      NoteSyncEngine.saveState(state);
      return;
    }
    if ((ev.event === 'note.upsert' || ev.event === 'note.delete') && ev.note !== null) {
      NoteSyncEngine.applySingleRemoteNote(state, ev.note);
      if (ev.registryRev > state.registryRev) {
        state.registryRev = ev.registryRev;
      }
      state.lastSyncAt = new Date().toISOString();
      NoteSyncEngine.saveState(state);
    }
  }

  private static applySingleRemoteNote(state: PersistedNotesState, remote: NoteRecord): void {
    let idx: number = -1;
    for (let i = 0; i < state.notes.length; i++) {
      if (state.notes[i].id === remote.id) {
        idx = i;
        break;
      }
    }
    if (remote.deleted) {
      if (idx >= 0 && !state.notes[idx].localDirty) {
        state.notes.splice(idx, 1);
      }
      return;
    }
    if (idx >= 0) {
      const local: LocalNoteItem = state.notes[idx];
      if (local.localDirty || local.pendingDelete) {
        return;
      }
      state.notes[idx] = fromRemoteRecord(remote);
    } else {
      state.notes.unshift(fromRemoteRecord(remote));
    }
  }

  private static mergeRemoteList(state: PersistedNotesState, remoteNotes: NoteRecord[], registryRev: number): void {
    const remoteById: Record<string, NoteRecord> = {};
    for (const r of remoteNotes) {
      remoteById[r.id] = r;
    }
    const next: LocalNoteItem[] = [];
    const seenIds: Record<string, boolean> = {};

    for (const local of state.notes) {
      if (seenIds[local.id] === true) {
        continue;
      }
      seenIds[local.id] = true;
      const resolvedId: string = NoteSyncEngine.resolveIdInState(state, local.id);
      if (resolvedId !== '' && resolvedId !== local.id) {
        seenIds[resolvedId] = true;
      }
      if (local.pendingDelete || local.localDirty) {
        next.push(local);
        continue;
      }
      const rem: NoteRecord | undefined = remoteById[resolvedId !== '' ? resolvedId : local.id];
      if (rem !== undefined && !rem.deleted) {
        next.push(fromRemoteRecord(rem));
      }
      // 未修改且服务端已消失/已删除则随服务端清理
    }

    for (const r of remoteNotes) {
      if (!r.deleted && seenIds[r.id] !== true) {
        seenIds[r.id] = true;
        next.push(fromRemoteRecord(r));
      }
    }

    state.notes = next;
    if (registryRev > state.registryRev) {
      state.registryRev = registryRev;
    }
    state.lastSyncAt = new Date().toISOString();
    state.statusMsg = '笔记已同步';
    state.statusIsError = false;
  }

  static async syncNow(): Promise<void> {
    if (!ThemeStore.notesSyncEnabled()) {
      return;
    }
    if (NoteSyncEngine.syncInFlight) {
      NoteSyncEngine.pendingResync = true;
      return;
    }
    NoteSyncEngine.syncInFlight = true;
    try {
      let rounds: number = 0;
      do {
        NoteSyncEngine.pendingResync = false;
        await NoteSyncEngine.runSyncOnce();
        rounds += 1;
      } while (NoteSyncEngine.pendingResync && ThemeStore.notesSyncEnabled() && rounds < 5);
    } finally {
      NoteSyncEngine.syncInFlight = false;
      NoteSyncEngine.pendingResync = false;
    }
  }

  private static findNoteIndex(notes: LocalNoteItem[], targetId: string): number {
    for (let i = 0; i < notes.length; i++) {
      if (notes[i].id === targetId) {
        return i;
      }
    }
    return -1;
  }

  private static removeDuplicateById(notes: LocalNoteItem[], keepIdx: number, targetId: string): number {
    let adjustedIdx: number = keepIdx;
    for (let i = notes.length - 1; i >= 0; i--) {
      if (i !== adjustedIdx && notes[i].id === targetId) {
        notes.splice(i, 1);
        if (i < adjustedIdx) {
          adjustedIdx -= 1;
        }
      }
    }
    return adjustedIdx;
  }

  private static async runSyncOnce(): Promise<void> {
    let state: PersistedNotesState = NoteSyncEngine.loadState();
    const pendingSnapshot: LocalNoteItem[] = [];
    for (const item of state.notes) {
      if (item.pendingDelete || item.localDirty) {
        pendingSnapshot.push(cloneLocalNote(item));
      }
    }

    try {
      for (let i = 0; i < pendingSnapshot.length; i++) {
        const item: LocalNoteItem = pendingSnapshot[i];
        if (item.pendingDelete) {
          if (item.rev === 0) {
            const freshLocalOnly: PersistedNotesState = NoteSyncEngine.loadState();
            const lIdx: number = NoteSyncEngine.findNoteIndex(freshLocalOnly.notes, item.id);
            if (lIdx >= 0 && freshLocalOnly.notes[lIdx].pendingDelete && freshLocalOnly.notes[lIdx].rev === 0) {
              freshLocalOnly.notes.splice(lIdx, 1);
              NoteSyncEngine.saveState(freshLocalOnly);
            }
            continue;
          }
          const delRes: NoteMutationResult = await NoteClient.remove(item.id, item.rev > 0 ? item.rev : undefined);
          const freshDel: PersistedNotesState = NoteSyncEngine.loadState();
          const dIdx: number = NoteSyncEngine.findNoteIndex(freshDel.notes, item.id);
          if (delRes.conflict && delRes.currentRecord !== null && !delRes.currentRecord.deleted) {
            // 远端在本地删除期间更新了笔记：恢复远端版本避免误丢改动
            if (dIdx >= 0) {
              freshDel.notes[dIdx] = fromRemoteRecord(delRes.currentRecord);
            } else {
              freshDel.notes.unshift(fromRemoteRecord(delRes.currentRecord));
            }
          } else if (dIdx >= 0) {
            freshDel.notes.splice(dIdx, 1);
          }
          NoteSyncEngine.saveState(freshDel);
          continue;
        }

        if (item.localDirty) {
          const baseRev: number | undefined = (!item.id.startsWith('local_') && item.rev > 0) ? item.rev : undefined;
          const upRes: NoteMutationResult = await NoteClient.upsert(toRemoteRecord(item), baseRev);
          const fresh: PersistedNotesState = NoteSyncEngine.loadState();
          let idx: number = NoteSyncEngine.findNoteIndex(fresh.notes, item.id);

          if (upRes.conflict && upRes.currentRecord !== null) {
            // 保留冲突副本并采纳远端权威版本
            const copyId: string = NoteSyncEngine.nextStableLocalNoteId();
            const conflictCopy: LocalNoteItem = {
              id: copyId,
              title: item.title + ' (冲突副本)',
              kind: item.kind,
              content: item.content,
              tags: item.tags.slice(),
              color: item.color,
              pinned: item.pinned,
              sourceApp: 'gnx',
              sourceDevice: deviceLabel(),
              externalId: '',
              canvasJson: item.canvasJson,
              rev: 0,
              deleted: false,
              createdAt: new Date().toISOString(),
              updatedAt: new Date().toISOString(),
              sha256: '',
              localDirty: true,
              pendingDelete: false
            };
            NoteSyncEngine.recordAliasInState(fresh, item.id, upRes.currentRecord.id);
            if (idx >= 0) {
              idx = NoteSyncEngine.removeDuplicateById(fresh.notes, idx, upRes.currentRecord.id);
              fresh.notes[idx] = fromRemoteRecord(upRes.currentRecord);
            } else {
              const dup: number = NoteSyncEngine.findNoteIndex(fresh.notes, upRes.currentRecord.id);
              if (dup >= 0) {
                fresh.notes[dup] = fromRemoteRecord(upRes.currentRecord);
              } else {
                fresh.notes.unshift(fromRemoteRecord(upRes.currentRecord));
              }
            }
            fresh.notes.unshift(conflictCopy);
            NoteSyncEngine.saveState(fresh);

            const copyRes: NoteMutationResult = await NoteClient.upsert(toRemoteRecord(conflictCopy));
            if (!copyRes.conflict) {
              const freshAfterCopy: PersistedNotesState = NoteSyncEngine.loadState();
              NoteSyncEngine.recordAliasInState(freshAfterCopy, copyId, copyRes.note.id);
              const cIdx: number = NoteSyncEngine.findNoteIndex(freshAfterCopy.notes, copyId);
              if (cIdx >= 0) {
                const cleanIdx: number = NoteSyncEngine.removeDuplicateById(freshAfterCopy.notes, cIdx, copyRes.note.id);
                freshAfterCopy.notes[cleanIdx] = fromRemoteRecord(copyRes.note);
              }
              NoteSyncEngine.saveState(freshAfterCopy);
            }
          } else {
            const synced: LocalNoteItem = fromRemoteRecord(upRes.note);
            NoteSyncEngine.recordAliasInState(fresh, item.id, synced.id);
            if (idx >= 0) {
              idx = NoteSyncEngine.removeDuplicateById(fresh.notes, idx, synced.id);
              const cur: LocalNoteItem = fresh.notes[idx];
              if (cur.pendingDelete) {
                cur.id = synced.id;
                cur.rev = synced.rev;
              } else if (cur.updatedAt !== item.updatedAt) {
                // 请求在途期间本地又被用户再次编辑：保留本地新版内容并继承服务端 ID/rev，交由下次同步推送
                cur.id = synced.id;
                cur.rev = synced.rev;
                cur.localDirty = true;
              } else {
                fresh.notes[idx] = synced;
              }
            } else {
              const dup: number = NoteSyncEngine.findNoteIndex(fresh.notes, synced.id);
              if (dup >= 0) {
                fresh.notes[dup] = synced;
              } else {
                fresh.notes.unshift(synced);
              }
            }
            NoteSyncEngine.saveState(fresh);
          }
        }
      }

      // 清理已完成删除同步的本地墓碑（保留未同步删除与较新未删除条目）
      const preClean: PersistedNotesState = NoteSyncEngine.loadState();
      const activeOnly: LocalNoteItem[] = [];
      for (const n of preClean.notes) {
        if (!n.deleted || n.pendingDelete) {
          activeOnly.push(n);
        }
      }
      preClean.notes = activeOnly;
      NoteSyncEngine.saveState(preClean);

      // 全量校准最新远端列表
      const remoteSnap = await NoteClient.fetchList(0, false);
      state = NoteSyncEngine.loadState();
      NoteSyncEngine.mergeRemoteList(state, remoteSnap.notes, remoteSnap.registryRev);
      NoteSyncEngine.saveState(state);
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      hilog.warn(DOMAIN, TAG, 'NoteSyncEngine sync failed: %{public}s', msg);
      const cur: PersistedNotesState = NoteSyncEngine.loadState();
      cur.statusMsg = '同步失败（本地已保留）';
      cur.statusIsError = true;
      NoteSyncEngine.saveState(cur);
    }
  }
}
