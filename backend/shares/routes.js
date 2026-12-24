/**
 * Ephemeral board share HTTP routes (mounted by server.js after Bearer auth).
 *
 *   POST   /shares                           创建临时画板分享包（快照引用文件/图片/音频 + 可选密码 + TTL）
 *   GET    /shares                           列出有效分享摘要
 *   GET    /shares/:id/meta                  查询分享元数据（不含载荷/密码哈希）
 *   POST   /shares/:id/open                  校验密码并读取完整画板包与随包文件清单
 *   GET    /shares/:id/files/:fileId/content 下载随包文件快照（Header: X-Share-Password）
 *   POST   /shares/:id/restore-files         将随包快照补回文件库（供「保存到我的笔记」使用）
 *   DELETE /shares/:id                       立即销毁分享包及其快照目录
 */
'use strict';

const { ShareError } = require('./store');

const MAX_JSON_BODY_BYTES = 2 * 1024 * 1024;

function readJsonBody(req, callback) {
  let size = 0;
  let aborted = false;
  const chunks = [];
  req.on('data', (c) => {
    if (aborted) return;
    size += c.length;
    if (size > MAX_JSON_BODY_BYTES) {
      aborted = true;
      req.destroy();
      callback(new ShareError(413, 'BODY_TOO_LARGE', 'Request body exceeds 2MB limit.'), null);
      return;
    }
    chunks.push(c);
  });
  req.on('end', () => {
    if (aborted) return;
    try {
      const text = Buffer.concat(chunks).toString('utf8');
      callback(null, text === '' ? {} : JSON.parse(text));
    } catch (e) {
      callback(new ShareError(400, 'BAD_REQUEST', 'Malformed JSON body.'), null);
    }
  });
  req.on('error', () => {
    if (!aborted) {
      aborted = true;
      callback(new ShareError(400, 'BAD_REQUEST', 'Failed to read request body.'), null);
    }
  });
}

function readPasswordHeader(req) {
  const raw = req.headers['x-share-password'];
  if (typeof raw !== 'string' || raw === '') {
    return '';
  }
  const enc = typeof req.headers['x-share-password-encoding'] === 'string'
    ? req.headers['x-share-password-encoding'].toLowerCase()
    : '';
  if (enc === 'uri') {
    try {
      return decodeURIComponent(raw);
    } catch (e) {
      return '';
    }
  }
  return raw;
}

function handleShareError(res, sendError, err) {
  if (err instanceof ShareError) {
    return sendError(res, err.status, err.code, err.message);
  }
  return sendError(res, 500, 'INTERNAL', 'Unexpected share error.');
}

function handleShareRoutes(req, res, url, deps) {
  const store = deps.store;
  const fileStore = deps.fileStore;
  const send = deps.send;
  const sendError = deps.sendError;
  const method = req.method;

  if (url.pathname === '/shares') {
    if (method === 'GET') {
      try {
        return send(res, 200, { shares: store.list() }), true;
      } catch (e) {
        return handleShareError(res, sendError, e), true;
      }
    }
    if (method === 'POST') {
      readJsonBody(req, (err, body) => {
        if (err) {
          return handleShareError(res, sendError, err);
        }
        try {
          const meta = store.create(body, fileStore);
          return send(res, 201, meta);
        } catch (e) {
          return handleShareError(res, sendError, e);
        }
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.'), true;
  }

  const metaMatch = url.pathname.match(/^\/shares\/([^/]+)\/meta$/);
  if (metaMatch) {
    if (method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.'), true;
    }
    let id;
    try {
      id = decodeURIComponent(metaMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_SHARE_ID', 'Invalid share id.'), true;
    }
    try {
      return send(res, 200, store.getMeta(id)), true;
    } catch (e) {
      return handleShareError(res, sendError, e), true;
    }
  }

  const openMatch = url.pathname.match(/^\/shares\/([^/]+)\/open$/);
  if (openMatch) {
    if (method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.'), true;
    }
    let id;
    try {
      id = decodeURIComponent(openMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_SHARE_ID', 'Invalid share id.'), true;
    }
    readJsonBody(req, (err, body) => {
      if (err) {
        return handleShareError(res, sendError, err);
      }
      try {
        const pw = body && typeof body.password === 'string' ? body.password : '';
        return send(res, 200, store.open(id, pw));
      } catch (e) {
        return handleShareError(res, sendError, e);
      }
    });
    return true;
  }

  const restoreMatch = url.pathname.match(/^\/shares\/([^/]+)\/restore-files$/);
  if (restoreMatch) {
    if (method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.'), true;
    }
    let id;
    try {
      id = decodeURIComponent(restoreMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_SHARE_ID', 'Invalid share id.'), true;
    }
    readJsonBody(req, (err, body) => {
      if (err) {
        return handleShareError(res, sendError, err);
      }
      try {
        const pw = body && typeof body.password === 'string' ? body.password : '';
        return send(res, 200, store.restoreFilesToLibrary(id, pw, fileStore));
      } catch (e) {
        return handleShareError(res, sendError, e);
      }
    });
    return true;
  }

  const fileMatch = url.pathname.match(/^\/shares\/([^/]+)\/files\/([^/]+)\/content$/);
  if (fileMatch) {
    if (method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.'), true;
    }
    let id;
    let fileId;
    try {
      id = decodeURIComponent(fileMatch[1]);
      fileId = decodeURIComponent(fileMatch[2]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid share or file id.'), true;
    }
    try {
      const pw = readPasswordHeader(req);
      const out = store.readBundledFile(id, fileId, pw);
      res.writeHead(200, {
        'Content-Type': out.meta.mimeType || 'application/octet-stream',
        'Content-Length': String(out.buffer.length),
        'X-File-Sha256': out.meta.sha256 || '',
        'X-File-Id': out.meta.fileId,
      });
      res.end(out.buffer);
      return true;
    } catch (e) {
      return handleShareError(res, sendError, e), true;
    }
  }

  const itemMatch = url.pathname.match(/^\/shares\/([^/]+)$/);
  if (itemMatch) {
    let id;
    try {
      id = decodeURIComponent(itemMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_SHARE_ID', 'Invalid share id.'), true;
    }
    if (method === 'DELETE') {
      try {
        return send(res, 200, store.destroy(id)), true;
      } catch (e) {
        return handleShareError(res, sendError, e), true;
      }
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use DELETE.'), true;
  }

  return false;
}

module.exports = { handleShareRoutes };
