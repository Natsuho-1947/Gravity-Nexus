/**
 * 多端笔记同步 HTTP 客户端（复用 StorageClient.transportSend 与 StorageTransportHook）。
 *
 * - GET    /notes
 * - POST   /notes
 * - PUT    /notes/:id
 * - DELETE /notes/:id
 */
import { util } from '@kit.ArkTS';
import { StorageClient, StorageResponse } from './StorageClient';

export interface NoteRecord {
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
  canvasJson: string; // 序列化的 canvasData，未启用画板时为空串
  rev: number;
  deleted: boolean;
  createdAt: string;
  updatedAt: string;
  sha256: string;
}

export interface NoteListPayload {
  registryRev: number;
  notes: NoteRecord[];
}

export interface NoteMutationResult {
  ok: boolean;
  created: boolean;
  deduplicated: boolean;
  registryRev: number;
  note: NoteRecord;
  conflict: boolean;
  currentRecord: NoteRecord | null;
}

interface NoteWireObject {
  id?: string;
  title?: string;
  kind?: string;
  content?: string;
  tags?: string[];
  color?: string;
  pinned?: boolean;
  sourceApp?: string;
  sourceDevice?: string;
  externalId?: string;
  canvasData?: Object | null;
  rev?: number;
  deleted?: boolean;
  createdAt?: string;
  updatedAt?: string;
  sha256?: string;
}

interface RawNoteListPayload {
  registryRev?: number;
  notes?: NoteWireObject[];
}

interface RawNoteMutationPayload {
  ok?: boolean;
  created?: boolean;
  deduplicated?: boolean;
  registryRev?: number;
  note?: NoteWireObject;
}

interface RawNoteErrorDetail {
  code?: string;
  message?: string;
  currentRecord?: NoteWireObject;
}

interface RawNoteErrorBody {
  error?: RawNoteErrorDetail;
}

interface NoteUpsertWireBody {
  id?: string;
  title: string;
  kind: string;
  content: string;
  tags: string[];
  color: string;
  pinned: boolean;
  sourceApp: string;
  sourceDevice: string;
  externalId: string;
  baseRev?: number;
  canvasData?: Object | null;
}

function encodeUtf8(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

function normalizeWireNote(raw: NoteWireObject | undefined | null): NoteRecord {
  const src: NoteWireObject = raw !== undefined && raw !== null ? raw : {};
  const tagList: string[] = [];
  if (src.tags instanceof Array) {
    for (const t of src.tags) {
      if (typeof t === 'string' && t.trim() !== '') {
        tagList.push(t.trim());
      }
    }
  }
  let canvasJson = '';
  if (src.canvasData !== undefined && src.canvasData !== null) {
    try {
      canvasJson = JSON.stringify(src.canvasData);
    } catch (_e) {
      canvasJson = '';
    }
  }
  return {
    id: typeof src.id === 'string' ? src.id : '',
    title: typeof src.title === 'string' ? src.title : '',
    kind: typeof src.kind === 'string' && src.kind !== '' ? src.kind : 'markdown',
    content: typeof src.content === 'string' ? src.content : '',
    tags: tagList,
    color: typeof src.color === 'string' ? src.color : '',
    pinned: src.pinned === true,
    sourceApp: typeof src.sourceApp === 'string' ? src.sourceApp : 'gnx',
    sourceDevice: typeof src.sourceDevice === 'string' ? src.sourceDevice : '',
    externalId: typeof src.externalId === 'string' ? src.externalId : '',
    canvasJson: canvasJson,
    rev: typeof src.rev === 'number' ? src.rev : 0,
    deleted: src.deleted === true,
    createdAt: typeof src.createdAt === 'string' ? src.createdAt : '',
    updatedAt: typeof src.updatedAt === 'string' ? src.updatedAt : '',
    sha256: typeof src.sha256 === 'string' ? src.sha256 : ''
  };
}

export class NoteClient {
  static parseListJson(rawJson: string): NoteListPayload {
    const parsed: RawNoteListPayload = JSON.parse(rawJson) as RawNoteListPayload;
    const out: NoteRecord[] = [];
    if (parsed.notes instanceof Array) {
      for (const item of parsed.notes) {
        const rec: NoteRecord = normalizeWireNote(item);
        if (rec.id !== '') {
          out.push(rec);
        }
      }
    }
    return {
      registryRev: typeof parsed.registryRev === 'number' ? parsed.registryRev : 0,
      notes: out
    };
  }

  static parseNoteObjectJson(rawJson: string): NoteRecord {
    const parsed: NoteWireObject = JSON.parse(rawJson) as NoteWireObject;
    return normalizeWireNote(parsed);
  }

  static async fetchList(sinceRev: number = 0, includeDeleted: boolean = true): Promise<NoteListPayload> {
    let query = '?includeDeleted=' + (includeDeleted ? '1' : '0');
    if (sinceRev > 0) {
      query += '&sinceRev=' + String(Math.floor(sinceRev));
    }
    const resp: StorageResponse = await StorageClient.transportSend('GET', '/notes' + query, {});
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '读取云端笔记失败');
    }
    return NoteClient.parseListJson(resp.bodyText);
  }

  static async upsert(note: NoteRecord, baseRev?: number): Promise<NoteMutationResult> {
    const bodyObj: NoteUpsertWireBody = {
      title: note.title,
      kind: note.kind !== '' ? note.kind : 'markdown',
      content: note.content,
      tags: note.tags,
      color: note.color,
      pinned: note.pinned,
      sourceApp: note.sourceApp !== '' ? note.sourceApp : 'gnx',
      sourceDevice: note.sourceDevice,
      externalId: note.externalId
    };
    if (note.id !== '' && !note.id.startsWith('local_')) {
      bodyObj.id = note.id;
    }
    if (baseRev !== undefined && baseRev > 0) {
      bodyObj.baseRev = baseRev;
    }
    if (note.canvasJson !== '') {
      try {
        bodyObj.canvasData = JSON.parse(note.canvasJson) as Object;
      } catch (_e) {
        // ignore invalid canvas json
      }
    }

    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    const bytes: Uint8Array = encodeUtf8(JSON.stringify(bodyObj));
    const resp: StorageResponse = await StorageClient.transportSend('POST', '/notes', headers, bytes);
    if (resp.status === 409) {
      let current: NoteRecord | null = null;
      try {
        const errParsed: RawNoteErrorBody = JSON.parse(resp.bodyText) as RawNoteErrorBody;
        if (errParsed.error !== undefined && errParsed.error.currentRecord !== undefined) {
          current = normalizeWireNote(errParsed.error.currentRecord);
        }
      } catch (_e) {
        current = null;
      }
      return {
        ok: false,
        created: false,
        deduplicated: false,
        registryRev: current !== null ? current.rev : 0,
        note: note,
        conflict: true,
        currentRecord: current
      };
    }
    if (resp.status !== 200 && resp.status !== 201) {
      throw StorageClient.makeError(resp, '同步笔记失败');
    }
    const raw: RawNoteMutationPayload = JSON.parse(resp.bodyText) as RawNoteMutationPayload;
    const saved: NoteRecord = normalizeWireNote(raw.note);
    return {
      ok: raw.ok !== false,
      created: raw.created === true,
      deduplicated: raw.deduplicated === true,
      registryRev: typeof raw.registryRev === 'number' ? raw.registryRev : saved.rev,
      note: saved,
      conflict: false,
      currentRecord: null
    };
  }

  static async remove(id: string, baseRev?: number): Promise<NoteMutationResult> {
    const qs: string = baseRev !== undefined && baseRev > 0 ? '?baseRev=' + String(baseRev) : '';
    const resp: StorageResponse = await StorageClient.transportSend('DELETE', '/notes/' + encodeURIComponent(id) + qs, {});
    if (resp.status === 404) {
      const emptyNote: NoteRecord = normalizeWireNote({ id: id, deleted: true });
      return {
        ok: true,
        created: false,
        deduplicated: false,
        registryRev: 0,
        note: emptyNote,
        conflict: false,
        currentRecord: null
      };
    }
    if (resp.status === 409) {
      let current: NoteRecord | null = null;
      try {
        const errParsed: RawNoteErrorBody = JSON.parse(resp.bodyText) as RawNoteErrorBody;
        if (errParsed.error !== undefined && errParsed.error.currentRecord !== undefined) {
          current = normalizeWireNote(errParsed.error.currentRecord);
        }
      } catch (_e) {
        current = null;
      }
      return {
        ok: false,
        created: false,
        deduplicated: false,
        registryRev: current !== null ? current.rev : 0,
        note: normalizeWireNote({ id: id }),
        conflict: true,
        currentRecord: current
      };
    }
    if (resp.status !== 200) {
      throw StorageClient.makeError(resp, '删除云端笔记失败');
    }
    const raw: RawNoteMutationPayload = JSON.parse(resp.bodyText) as RawNoteMutationPayload;
    const saved: NoteRecord = normalizeWireNote(raw.note);
    return {
      ok: raw.ok !== false,
      created: false,
      deduplicated: false,
      registryRev: typeof raw.registryRev === 'number' ? raw.registryRev : saved.rev,
      note: saved,
      conflict: false,
      currentRecord: null
    };
  }
}
