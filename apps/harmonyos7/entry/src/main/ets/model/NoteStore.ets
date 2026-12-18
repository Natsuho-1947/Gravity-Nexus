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
  lastSyncAt: string;
  statusMsg: string;
  statusIsError: boolean;
}

function defaultState(): PersistedNotesState {
  return {
    registryRev: 0,
    notes: [],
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
        const hay: string = (n.title + '\n' + n.content + '\n' + n.tags.join(' ')).toLowerCase();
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
    for (const n of state.notes) {
      if (n.id === id && !n.deleted && !n.pendingDelete) {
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
    kind: string = 'markdown'
  ): LocalNoteItem {
    const state: PersistedNotesState = NoteSyncEngine.loadState();
    const nowIso: string = new Date().toISOString();
    const cleanTitle: string = title.trim() === '' ? '无标题笔记' : title.trim();
    const cleanTags: string[] = [];
    for (const t of tags) {
      const c: string = t.trim();
      if (c !== '' && cleanTags.indexOf(c) < 0) {
        cleanTags.push(c);
      }
    }

    let idx: number = -1;
    if (existingId !== '') {
      for (let i = 0; i < state.notes.length; i++) {
        if (state.notes[i].id === existingId) {
          idx = i;
          break;
        }
      }
    }

    let saved: LocalNoteItem;
    if (idx >= 0) {
      const prev: LocalNoteItem = state.notes[idx];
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
        canvasJson: prev.canvasJson,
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
      const localId: string = 'local_' + Date.now().toString(36) + '_' + Math.floor(Math.random() * 9999);
      saved = {
        id: localId,
        title: cleanTitle,
        kind: kind !== '' ? kind : 'markdown',
        content: content,
        tags: cleanTags,
        color: color,
        pinned: pinned,
        sourceApp: 'gnx',
        sourceDevice: deviceLabel(),
        externalId: '',
        canvasJson: '',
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
    for (let i = 0; i < state.notes.length; i++) {
      if (state.notes[i].id === id && !state.notes[i].deleted) {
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
    const remaining: LocalNoteItem[] = [];
    for (const n of state.notes) {
      if (n.id === id) {
        if (n.id.startsWith('local_') && n.rev === 0) {
          // 从未同步上云的纯本地草稿直接删除即可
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
    const fullText: string = (header + note.content).trim();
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
      seenIds[local.id] = true;
      if (local.pendingDelete || local.localDirty) {
        next.push(local);
        continue;
      }
      const rem: NoteRecord | undefined = remoteById[local.id];
      if (rem !== undefined && !rem.deleted) {
        next.push(fromRemoteRecord(rem));
      }
      // 未修改且服务端已消失/已删除则随服务端清理
    }

    for (const r of remoteNotes) {
      if (!r.deleted && seenIds[r.id] !== true) {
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
      await NoteSyncEngine.runSyncOnce();
    } finally {
      NoteSyncEngine.syncInFlight = false;
      if (NoteSyncEngine.pendingResync) {
        NoteSyncEngine.pendingResync = false;
        NoteSyncEngine.syncNow().catch(() => {});
      }
    }
  }

  private static async runSyncOnce(): Promise<void> {
    let state: PersistedNotesState = NoteSyncEngine.loadState();
    const conflictCopies: LocalNoteItem[] = [];

    try {
      for (let i = 0; i < state.notes.length; i++) {
        const item: LocalNoteItem = state.notes[i];
        if (item.pendingDelete) {
          const delRes: NoteMutationResult = await NoteClient.remove(item.id, item.rev > 0 ? item.rev : undefined);
          if (delRes.conflict && delRes.currentRecord !== null && !delRes.currentRecord.deleted) {
            // 远端在本地删除期间更新了笔记：恢复远端版本避免误丢改动
            state.notes[i] = fromRemoteRecord(delRes.currentRecord);
          } else {
            item.pendingDelete = false;
            item.deleted = true;
          }
          continue;
        }

        if (item.localDirty) {
          const baseRev: number | undefined = (!item.id.startsWith('local_') && item.rev > 0) ? item.rev : undefined;
          const upRes: NoteMutationResult = await NoteClient.upsert(toRemoteRecord(item), baseRev);
          if (upRes.conflict && upRes.currentRecord !== null) {
            // 保留冲突副本并采纳远端权威版本
            const copyId: string = 'local_conflict_' + Date.now().toString(36) + '_' + i;
            conflictCopies.push({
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
            });
            state.notes[i] = fromRemoteRecord(upRes.currentRecord);
          } else {
            state.notes[i] = fromRemoteRecord(upRes.note);
          }
        }
      }

      if (conflictCopies.length > 0) {
        for (const c of conflictCopies) {
          state.notes.unshift(c);
        }
        NoteSyncEngine.saveState(state);
        // 立刻把冲突副本也同步到云端
        for (let i = 0; i < state.notes.length; i++) {
          if (state.notes[i].localDirty && state.notes[i].id.startsWith('local_conflict_')) {
            const cRes: NoteMutationResult = await NoteClient.upsert(toRemoteRecord(state.notes[i]));
            if (!cRes.conflict) {
              state.notes[i] = fromRemoteRecord(cRes.note);
            }
          }
        }
      }

      // 清理已完成删除同步的本地墓碑
      const activeOnly: LocalNoteItem[] = [];
      for (const n of state.notes) {
        if (!n.deleted || n.pendingDelete) {
          activeOnly.push(n);
        }
      }
      state.notes = activeOnly;
      NoteSyncEngine.saveState(state);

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
