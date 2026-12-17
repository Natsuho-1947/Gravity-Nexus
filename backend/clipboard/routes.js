/**
 * Cross-device clipboard sync HTTP routes (mounted by server.js after Bearer auth).
 * 跨端剪贴板同步 HTTP 路由：
 *   GET    /clipboard   读取当前最新剪贴板条目与历史列表（自动清理过期项）
 *   POST   /clipboard   推送文本到云端剪贴板（按 SHA-256 防回环去重）
 *   PUT    /clipboard   同 POST（幂等别名）
 *   DELETE /clipboard   清空云端剪贴板与历史
 */
'use strict';

const { ClipboardError } = require('./store');

const MAX_BODY_BYTES = 65536;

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
  if (url.pathname !== '/clipboard') {
    return false;
  }

  const { store, send, sendError } = deps;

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
    return send(res, 200, store.clear());
  }

  return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET, POST, PUT or DELETE.');
}

module.exports = {
  handleClipboardRoutes,
};
