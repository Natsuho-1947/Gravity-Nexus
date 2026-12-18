/**
 * Multi-device Notes HTTP routes + workspace-scoped SSE stream (/notes, /notes/events).
 * 笔记同步 HTTP + SSE 路由：
 *   GET    /notes         查询笔记列表（支持 sinceRev / includeDeleted / kind / q）
 *   GET    /notes/events  SSE 实时推送（snapshot / note.upsert / note.delete + : ping）
 *   GET    /notes/:id     读取单条笔记
 *   POST   /notes         新建或按 id upsert 笔记（含 SHA-256 防回环与乐观锁校验）
 *   PUT    /notes/:id     更新指定笔记（409 REV_CONFLICT 返回 currentRecord）
 *   DELETE /notes/:id     软删除并生成墓碑记录（供多端同步收敛）
 */
'use strict';

const { NoteError } = require('./store');

const MAX_BODY_BYTES = 1024 * 1024; // 1MB to accommodate rich Markdown + vector strokes / board JSON
const MAX_SSE_SUBSCRIBERS = 64;
const DEFAULT_PING_MS = 40000;
const NOTES_ITEM_RE = /^\/notes\/([^/]+)$/;

const sseSubscribers = new Set();

function resolvePingMs() {
  const envVal = Number(process.env.GNX_NOTES_PING_MS || process.env.GNX_CLIPBOARD_PING_MS);
  if (Number.isFinite(envVal) && envVal >= 50) {
    return Math.round(envVal);
  }
  return DEFAULT_PING_MS;
}

function formatSseEvent(eventName, id, payload) {
  return 'event: ' + eventName + '\nid: ' + String(id) + '\ndata: ' + JSON.stringify(payload) + '\n\n';
}

function cleanupSubscriber(sub) {
  if (!sub || sub.closed) {
    return;
  }
  sub.closed = true;
  if (sub.pingTimer) {
    clearInterval(sub.pingTimer);
    sub.pingTimer = null;
  }
  sseSubscribers.delete(sub);
}

function broadcastNoteEvent(eventName, payload, workspaceId = 'default') {
  const eventId = payload && payload.registryRev ? payload.registryRev : 0;
  const frame = formatSseEvent(eventName, eventId, payload);
  for (const sub of Array.from(sseSubscribers)) {
    if (sub.workspaceId !== workspaceId) {
      continue;
    }
    if (sub.closed || !sub.res || sub.res.destroyed || sub.res.writableEnded) {
      cleanupSubscriber(sub);
      continue;
    }
    try {
      sub.res.write(frame);
    } catch (e) {
      cleanupSubscriber(sub);
    }
  }
}

function closeAllNoteStreams() {
  for (const sub of Array.from(sseSubscribers)) {
    const res = sub.res;
    cleanupSubscriber(sub);
    try {
      if (res && !res.destroyed && !res.writableEnded) {
        res.end();
      }
    } catch (e) {
      // ignore closed socket on shutdown
    }
  }
}

function openNotesEventsStream(req, res, store, workspaceId = 'default') {
  if (sseSubscribers.size >= MAX_SSE_SUBSCRIBERS) {
    const oldest = sseSubscribers.values().next().value;
    if (oldest) {
      const oldRes = oldest.res;
      cleanupSubscriber(oldest);
      try {
        if (oldRes && !oldRes.destroyed && !oldRes.writableEnded) {
          oldRes.end();
        }
      } catch (e) {
        // ignore
      }
    }
  }

  try {
    if (req.socket && typeof req.socket.setNoDelay === 'function') {
      req.socket.setNoDelay(true);
    }
    if (typeof req.setTimeout === 'function') req.setTimeout(0);
    if (typeof res.setTimeout === 'function') res.setTimeout(0);
  } catch (e) {
    // ignore
  }

  res.writeHead(200, {
    'Content-Type': 'text/event-stream; charset=utf-8',
    'Cache-Control': 'no-cache, no-transform',
    'Connection': 'keep-alive',
    'X-Accel-Buffering': 'no',
  });
  if (typeof res.flushHeaders === 'function') {
    res.flushHeaders();
  }

  const snap = store.snapshot({ includeDeleted: false });
  res.write(formatSseEvent('snapshot', snap.registryRev, snap));

  const sub = {
    res,
    workspaceId,
    closed: false,
    pingTimer: null,
  };
  sseSubscribers.add(sub);

  sub.pingTimer = setInterval(() => {
    if (sub.closed || res.destroyed || res.writableEnded) {
      cleanupSubscriber(sub);
      return;
    }
    try {
      res.write(': ping\n\n');
    } catch (e) {
      cleanupSubscriber(sub);
    }
  }, resolvePingMs());
  if (sub.pingTimer.unref) {
    sub.pingTimer.unref();
  }

  req.on('close', () => cleanupSubscriber(sub));
  res.on('close', () => cleanupSubscriber(sub));
  res.on('error', () => cleanupSubscriber(sub));
}

function readJsonBody(req, callback) {
  let size = 0;
  let aborted = false;
  const chunks = [];
  req.on('data', (c) => {
    if (aborted) return;
    size += c.length;
    if (size > MAX_BODY_BYTES) {
      aborted = true;
      req.destroy();
      callback(new NoteError(413, 'NOTE_TOO_LARGE', 'Request body exceeds 1MB limit.'), null);
      return;
    }
    chunks.push(c);
  });
  req.on('end', () => {
    if (aborted) return;
    const raw = Buffer.concat(chunks).toString('utf8');
    if (raw.trim() === '') {
      callback(null, {});
      return;
    }
    try {
      callback(null, JSON.parse(raw));
    } catch (e) {
      callback(new NoteError(400, 'BAD_JSON', 'Request body must be valid JSON.'), null);
    }
  });
  req.on('error', (err) => {
    if (!aborted) {
      aborted = true;
      callback(new NoteError(400, 'BAD_REQUEST', err.message), null);
    }
  });
}

function sendNoteError(res, err, sendError) {
  if (err instanceof NoteError) {
    if (err.currentRecord) {
      const body = JSON.stringify({
        error: {
          code: err.code,
          message: err.message,
          currentRecord: err.currentRecord,
        },
      });
      res.writeHead(err.status, {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': Buffer.byteLength(body, 'utf8'),
      });
      res.end(body);
      return;
    }
    return sendError(res, err.status, err.code, err.message);
  }
  return sendError(res, 500, 'INTERNAL_ERROR', err && err.message ? err.message : 'Unexpected note error');
}

function handleNotesRoutes(req, res, url, deps) {
  const { store, workspaceId = 'default', send, sendError } = deps;

  if (url.pathname === '/notes/events') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET for /notes/events.');
    }
    openNotesEventsStream(req, res, store, workspaceId);
    return true;
  }

  if (url.pathname === '/notes') {
    if (req.method === 'GET') {
      const sinceRaw = url.searchParams.get('sinceRev');
      const sinceRev = sinceRaw !== null ? Number(sinceRaw) : 0;
      const includeDeleted = url.searchParams.get('includeDeleted') === '1' ||
        url.searchParams.get('includeDeleted') === 'true';
      const kind = url.searchParams.get('kind') || '';
      const query = url.searchParams.get('q') || '';
      return send(res, 200, store.snapshot({
        sinceRev: Number.isFinite(sinceRev) ? sinceRev : 0,
        includeDeleted,
        kind,
        query,
      }));
    }

    if (req.method === 'POST') {
      readJsonBody(req, (err, payload) => {
        if (err) {
          return sendNoteError(res, err, sendError);
        }
        try {
          const result = store.upsert(payload, { requireExisting: false });
          if (!result.deduplicated) {
            broadcastNoteEvent('note.upsert', {
              registryRev: result.registryRev,
              note: result.note,
            }, workspaceId);
          }
          return send(res, result.created ? 201 : 200, {
            ok: true,
            created: result.created,
            deduplicated: result.deduplicated,
            registryRev: result.registryRev,
            note: result.note,
          });
        } catch (upErr) {
          return sendNoteError(res, upErr, sendError);
        }
      });
      return true;
    }

    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST on /notes.');
  }

  const m = url.pathname.match(NOTES_ITEM_RE);
  if (m) {
    let noteId = '';
    try {
      noteId = decodeURIComponent(m[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Malformed note id encoding.');
    }

    if (req.method === 'GET') {
      try {
        return send(res, 200, { note: store.get(noteId) });
      } catch (err) {
        return sendNoteError(res, err, sendError);
      }
    }

    if (req.method === 'PUT') {
      readJsonBody(req, (err, payload) => {
        if (err) {
          return sendNoteError(res, err, sendError);
        }
        try {
          const nextInput = Object.assign({}, payload, { id: noteId });
          const result = store.upsert(nextInput, { requireExisting: true });
          if (!result.deduplicated) {
            broadcastNoteEvent('note.upsert', {
              registryRev: result.registryRev,
              note: result.note,
            }, workspaceId);
          }
          return send(res, 200, {
            ok: true,
            created: false,
            deduplicated: result.deduplicated,
            registryRev: result.registryRev,
            note: result.note,
          });
        } catch (upErr) {
          return sendNoteError(res, upErr, sendError);
        }
      });
      return true;
    }

    if (req.method === 'DELETE') {
      const baseRevParam = url.searchParams.get('baseRev');
      const baseRev = baseRevParam !== null && baseRevParam !== '' ? Number(baseRevParam) : undefined;
      try {
        const result = store.remove(noteId, {
          baseRev: typeof baseRev === 'number' && Number.isFinite(baseRev) ? baseRev : undefined,
        });
        broadcastNoteEvent('note.delete', {
          registryRev: result.registryRev,
          note: result.note,
        }, workspaceId);
        return send(res, 200, {
          ok: true,
          registryRev: result.registryRev,
          note: result.note,
        });
      } catch (delErr) {
        return sendNoteError(res, delErr, sendError);
      }
    }

    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET, PUT, or DELETE on /notes/:id.');
  }

  return false;
}

module.exports = {
  handleNotesRoutes,
  closeAllNoteStreams,
};
