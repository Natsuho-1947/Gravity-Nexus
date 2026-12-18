/**
 * Structured multi-device Notes store (persisted atomically per workspace to notes.json).
 * 支持文字 Markdown、以及为下一阶段手写画板（sketch）与无限思维画板（board）预留的 canvasData，
 * 带单调 registryRev、单条 rev 乐观并发冲突检测、SHA-256 防回环去重与删除墓碑（tombstone）。
 */
'use strict';

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const NOTE_ID_RE = /^[A-Za-z0-9._-]{1,64}$/;
const VALID_KINDS = ['markdown', 'sketch', 'board'];
const MAX_TITLE_CHARS = 200;
const MAX_CONTENT_CHARS = 256 * 1024;
const MAX_TAGS = 24;
const MAX_CANVAS_JSON_BYTES = 512 * 1024;

class NoteError extends Error {
  constructor(status, code, message, extra) {
    super(message);
    this.status = status;
    this.code = code;
    if (extra && typeof extra === 'object') {
      Object.assign(this, extra);
    }
  }
}

function sha256Hex(text) {
  return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
}

function newNoteId() {
  return 'note_' + Date.now().toString(36) + '_' + crypto.randomBytes(4).toString('hex');
}

function normalizeTags(raw) {
  if (!Array.isArray(raw)) {
    return [];
  }
  const seen = new Set();
  const out = [];
  for (const item of raw) {
    if (typeof item !== 'string') continue;
    const t = item.trim().slice(0, 32);
    if (!t || seen.has(t)) continue;
    seen.add(t);
    out.push(t);
    if (out.length >= MAX_TAGS) break;
  }
  return out;
}

function normalizeCanvasData(raw) {
  if (raw === null || raw === undefined) {
    return null;
  }
  if (typeof raw !== 'object' || Array.isArray(raw)) {
    throw new NoteError(400, 'INVALID_CANVAS', 'canvasData must be a JSON object or null.');
  }
  const serialized = JSON.stringify(raw);
  if (Buffer.byteLength(serialized, 'utf8') > MAX_CANVAS_JSON_BYTES) {
    throw new NoteError(413, 'NOTE_TOO_LARGE', 'canvasData exceeds 512KB limit.');
  }
  return JSON.parse(serialized);
}

function computeContentHash(note) {
  return sha256Hex(JSON.stringify({
    title: note.title,
    kind: note.kind,
    content: note.content,
    tags: note.tags,
    color: note.color,
    pinned: note.pinned,
    canvasData: note.canvasData,
    deleted: note.deleted,
  }));
}

function cloneNote(n) {
  return JSON.parse(JSON.stringify(n));
}

function ensureDir(dirPath) {
  if (!fs.existsSync(dirPath)) {
    fs.mkdirSync(dirPath, { recursive: true });
  }
}

function writeJsonAtomic(filePath, obj) {
  ensureDir(path.dirname(filePath));
  const tmpPath = filePath + '.tmp';
  const fd = fs.openSync(tmpPath, 'w');
  try {
    fs.writeSync(fd, JSON.stringify(obj, null, 2), null, 'utf8');
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  fs.renameSync(tmpPath, filePath);
}

class NoteStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.filePath = path.join(this.dataDir, 'notes.json');
    this.registryRev = 0;
    this.notes = new Map();
    this.load();
  }

  load() {
    this.registryRev = 0;
    this.notes.clear();
    if (!fs.existsSync(this.filePath)) {
      return;
    }
    try {
      const parsed = JSON.parse(fs.readFileSync(this.filePath, 'utf8'));
      if (parsed && typeof parsed.registryRev === 'number' && Number.isFinite(parsed.registryRev)) {
        this.registryRev = Math.max(0, Math.floor(parsed.registryRev));
      }
      const list = parsed && Array.isArray(parsed.notes) ? parsed.notes : [];
      for (const raw of list) {
        if (!raw || typeof raw.id !== 'string' || !NOTE_ID_RE.test(raw.id)) continue;
        this.notes.set(raw.id, raw);
        if (typeof raw.rev === 'number' && raw.rev > this.registryRev) {
          this.registryRev = raw.rev;
        }
      }
    } catch (e) {
      // Corrupt state falls back cleanly
    }
  }

  save() {
    writeJsonAtomic(this.filePath, {
      registryRev: this.registryRev,
      notes: Array.from(this.notes.values()),
    });
  }

  snapshot(options = {}) {
    const includeDeleted = Boolean(options.includeDeleted);
    const sinceRev = typeof options.sinceRev === 'number' && Number.isFinite(options.sinceRev)
      ? Math.max(0, Math.floor(options.sinceRev))
      : 0;
    const kind = typeof options.kind === 'string' && VALID_KINDS.includes(options.kind)
      ? options.kind
      : '';
    const q = typeof options.query === 'string' ? options.query.trim().toLowerCase() : '';

    const out = [];
    for (const note of this.notes.values()) {
      if (!includeDeleted && note.deleted) continue;
      if (sinceRev > 0 && note.rev <= sinceRev) continue;
      if (kind && note.kind !== kind) continue;
      if (q) {
        const haystack = (note.title + '\n' + note.content + '\n' + (note.tags || []).join(' ')).toLowerCase();
        if (!haystack.includes(q)) continue;
      }
      out.push(cloneNote(note));
    }

    out.sort((a, b) => {
      if (Boolean(a.pinned) !== Boolean(b.pinned)) {
        return a.pinned ? -1 : 1;
      }
      if (a.updatedAt !== b.updatedAt) {
        return a.updatedAt < b.updatedAt ? 1 : -1;
      }
      return b.rev - a.rev;
    });

    return {
      registryRev: this.registryRev,
      notes: out,
    };
  }

  get(id) {
    if (typeof id !== 'string' || !NOTE_ID_RE.test(id)) {
      throw new NoteError(400, 'INVALID_ID', 'Invalid note ID.');
    }
    const found = this.notes.get(id);
    if (!found) {
      throw new NoteError(404, 'NOTE_NOT_FOUND', 'Note not found: ' + id);
    }
    return cloneNote(found);
  }

  upsert(input, options = {}) {
    if (!input || typeof input !== 'object') {
      throw new NoteError(400, 'INVALID_NOTE', 'Note payload must be an object.');
    }
    const isUpdateOnly = Boolean(options.requireExisting);
    let id = typeof input.id === 'string' ? input.id.trim() : '';
    if (id !== '' && !NOTE_ID_RE.test(id)) {
      throw new NoteError(400, 'INVALID_ID', 'Invalid note ID format.');
    }

    const existing = id ? this.notes.get(id) : null;
    if (isUpdateOnly && (!existing || existing.deleted)) {
      throw new NoteError(404, 'NOTE_NOT_FOUND', 'Note not found: ' + id);
    }

    if (existing && !input.force && typeof input.baseRev === 'number' && existing.rev !== input.baseRev) {
      throw new NoteError(409, 'REV_CONFLICT', 'Note revision conflict.', {
        currentRecord: cloneNote(existing),
      });
    }

    if (!id) {
      id = newNoteId();
    }

    const kindRaw = input.kind !== undefined ? input.kind : (existing ? existing.kind : 'markdown');
    if (typeof kindRaw !== 'string' || !VALID_KINDS.includes(kindRaw)) {
      throw new NoteError(400, 'INVALID_KIND', 'Unsupported note kind: ' + String(kindRaw));
    }

    const titleRaw = input.title !== undefined
      ? String(input.title)
      : (existing ? existing.title : '');
    const title = titleRaw.trim().slice(0, MAX_TITLE_CHARS);

    const contentRaw = input.content !== undefined
      ? String(input.content)
      : (existing ? existing.content : '');
    if (contentRaw.length > MAX_CONTENT_CHARS) {
      throw new NoteError(413, 'NOTE_TOO_LARGE', 'Note content exceeds size limit.');
    }

    const tags = input.tags !== undefined
      ? normalizeTags(input.tags)
      : (existing ? existing.tags.slice() : []);

    const color = input.color !== undefined
      ? String(input.color || '').trim().slice(0, 24)
      : (existing ? existing.color : '');

    const pinned = input.pinned !== undefined
      ? Boolean(input.pinned)
      : (existing ? Boolean(existing.pinned) : false);

    const canvasData = input.canvasData !== undefined
      ? normalizeCanvasData(input.canvasData)
      : (existing ? existing.canvasData : null);

    if (title === '' && contentRaw.trim() === '' && canvasData === null) {
      throw new NoteError(400, 'EMPTY_NOTE', 'Note title, content, or canvasData cannot all be empty.');
    }

    const nowIso = new Date().toISOString();
    const candidate = {
      id,
      title: title || '无标题笔记',
      kind: kindRaw,
      content: contentRaw,
      tags,
      color,
      pinned,
      sourceApp: typeof input.sourceApp === 'string' && input.sourceApp.trim()
        ? input.sourceApp.trim().slice(0, 32)
        : (existing ? existing.sourceApp : 'gnx'),
      sourceDevice: typeof input.sourceDevice === 'string' && input.sourceDevice.trim()
        ? input.sourceDevice.trim().slice(0, 64)
        : (existing ? existing.sourceDevice : ''),
      externalId: typeof input.externalId === 'string'
        ? input.externalId.trim().slice(0, 128)
        : (existing ? (existing.externalId || '') : ''),
      canvasData,
      rev: existing ? existing.rev : 1,
      deleted: false,
      createdAt: existing ? existing.createdAt : nowIso,
      updatedAt: existing ? existing.updatedAt : nowIso,
      sha256: '',
    };
    candidate.sha256 = computeContentHash(candidate);

    if (existing && !existing.deleted && existing.sha256 === candidate.sha256) {
      // Allow externalId metadata attachment cleanly without bumping content rev unless changed
      return {
        created: false,
        deduplicated: true,
        registryRev: this.registryRev,
        note: cloneNote(existing),
      };
    }

    this.registryRev += 1;
    candidate.rev = this.registryRev;
    candidate.updatedAt = nowIso;
    this.notes.set(id, candidate);
    this.save();

    return {
      created: !existing,
      deduplicated: false,
      registryRev: this.registryRev,
      note: cloneNote(candidate),
    };
  }

  remove(id, options = {}) {
    if (typeof id !== 'string' || !NOTE_ID_RE.test(id)) {
      throw new NoteError(400, 'INVALID_ID', 'Invalid note ID.');
    }
    const existing = this.notes.get(id);
    if (!existing) {
      throw new NoteError(404, 'NOTE_NOT_FOUND', 'Note not found: ' + id);
    }
    if (!options.force && typeof options.baseRev === 'number' && existing.rev !== options.baseRev) {
      throw new NoteError(409, 'REV_CONFLICT', 'Note revision conflict on delete.', {
        currentRecord: cloneNote(existing),
      });
    }
    if (existing.deleted) {
      return {
        registryRev: this.registryRev,
        note: cloneNote(existing),
      };
    }

    const nowIso = new Date().toISOString();
    this.registryRev += 1;
    const tombstone = {
      id: existing.id,
      title: existing.title,
      kind: existing.kind,
      content: '',
      tags: [],
      color: '',
      pinned: false,
      sourceApp: existing.sourceApp || 'gnx',
      sourceDevice: options.sourceDevice || existing.sourceDevice || '',
      externalId: existing.externalId || '',
      canvasData: null,
      rev: this.registryRev,
      deleted: true,
      createdAt: existing.createdAt,
      updatedAt: nowIso,
      sha256: '',
    };
    tombstone.sha256 = computeContentHash(tombstone);
    this.notes.set(id, tombstone);
    this.save();

    return {
      registryRev: this.registryRev,
      note: cloneNote(tombstone),
    };
  }
}

module.exports = {
  NoteStore,
  NoteError,
  VALID_KINDS,
};
