/**
 * Cross-device clipboard sync HTTP routes (mounted by server.js after Bearer auth).
 * 跨端剪贴板同步 HTTP 路由：
 *   GET    /clipboard         读取当前最新剪贴板条目与历史列表（自动清理过期项）
 *   GET    /clipboard/events  SSE 事件流：推送 snapshot / clipboard / cleared，替代高频空轮询
 *   POST   /clipboard         推送文本到云端剪贴板（按 SHA-256 防回环去重）
 *   PUT    /clipboard         同 POST（幂等别名）
 *   DELETE /clipboard         清空云端剪贴板与历史
 */
'use strict';

const { ClipboardError } = require('./store');

const MAX_BODY_BYTES = 65536;
const MAX_SSE_SUBSCRIBERS = 64;
const DEFAULT_PING_MS = 40000;

const sseSubscribers = new Set();

function resolvePingMs() {
  const envVal = Number(process.env.GNX_CLIPBOARD_PING_MS);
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

function broadcastClipboardEvent(eventName, snapshot, workspaceId = 'default') {
  const frame = formatSseEvent(eventName, snapshot.rev, {
    rev: snapshot.rev,
    latest: snapshot.latest || null,
    history: Array.isArray(snapshot.history) ? snapshot.history : [],
  });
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

function closeAllClipboardStreams() {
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

function openClipboardEventsStream(req, res, store, workspaceId = 'default') {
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
    if (typeof req.setTimeout === 'function') {
      req.setTimeout(0);
    }
    if (typeof res.setTimeout === 'function') {
      res.setTimeout(0);
    }
  } catch (e) {
    // ignore socket option failures on non-TCP streams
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

  const snap = store.snapshot();
  res.write('retry: 3000\n\n' + formatSseEvent('snapshot', snap.rev, snap));

  const sub = { res: res, pingTimer: null, closed: false, workspaceId: workspaceId };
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

  const onDone = () => cleanupSubscriber(sub);
  req.on('close', onDone);
  res.on('close', onDone);
  res.on('error', onDone);
  return true;
}

function readJsonBody(req, maxBytes, onDone) {
  let data = '';
  let size = 0;
  let aborted = false;

  req.on('data', (chunk) => {
    if (aborted) {
      return;
    }
    size += chunk.length;
    if (size > maxBytes) {
      aborted = true;
      req.destroy();
      onDone(new ClipboardError(413, 'BODY_TOO_LARGE', 'Request body exceeds 64KB.'), null);
      return;
    }
    data += chunk;
  });

  req.on('end', () => {
    if (aborted) {
      return;
    }
    try {
      const parsed = data === '' ? {} : JSON.parse(data);
      onDone(null, parsed);
    } catch (e) {
      onDone(new ClipboardError(400, 'BAD_JSON', 'Invalid JSON body.'), null);
    }
  });

  req.on('error', () => {
    if (!aborted) {
      aborted = true;
      onDone(new ClipboardError(400, 'BAD_REQUEST', 'Failed to read request body.'), null);
    }
  });
}

function handleClipboardRoutes(req, res, url, deps) {
  const { store, send, sendError } = deps;
  const workspaceId = deps.workspaceId || 'default';

  if (url.pathname === '/clipboard/events') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
    }
    return openClipboardEventsStream(req, res, store, workspaceId);
  }

  if (url.pathname !== '/clipboard') {
    return false;
  }

  if (req.method === 'GET') {
    return send(res, 200, store.snapshot());
  }

  if (req.method === 'POST' || req.method === 'PUT') {
    readJsonBody(req, MAX_BODY_BYTES, (err, payload) => {
      if (err) {
        sendError(res, err.status || 400, err.code || 'BAD_REQUEST', err.message);
        return;
      }
      try {
        const result = store.pushText(payload);
        send(res, 200, result);
        if (!result.deduplicated) {
          broadcastClipboardEvent('clipboard', result, workspaceId);
        }
      } catch (pushErr) {
        if (pushErr instanceof ClipboardError) {
          sendError(res, pushErr.status, pushErr.code, pushErr.message);
        } else {
          sendError(res, 500, 'INTERNAL_ERROR', 'Failed to save clipboard item.');
        }
      }
    });
    return true;
  }

  if (req.method === 'DELETE') {
    const cleared = store.clear();
    send(res, 200, cleared);
    broadcastClipboardEvent('cleared', cleared, workspaceId);
    return true;
  }

  return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET, POST, PUT or DELETE.');
}

module.exports = {
  handleClipboardRoutes,
  closeAllClipboardStreams,
};
