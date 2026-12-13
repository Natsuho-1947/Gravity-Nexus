/**
 * Storage Node prototype HTTP routes (mounted by server.js after Bearer auth).
 * Storage Node 原型路由（由 server.js 在 Bearer 鉴权之后挂载）。
 *
 * Contract / 契约（见 backend/API_CONTRACT.md §Storage）：
 *   GET    /files                    列表（元数据）
 *   POST   /files                    新建（raw bytes；头：X-File-Name / Content-Type / X-File-Sha256）
 *   PUT    /files/:id/content        更新内容（头：X-Base-Rev 必填 / X-File-Sha256 可选）
 *   GET    /files/:id/content        下载原始字节（响应头 Content-Length / X-File-Sha256 / X-File-Rev）
 *   DELETE /files/:id                删除
 */
'use strict';

const { StorageError, ID_RE } = require('./store');

const FILES_PATH = '/files';

// 读取原始请求体（带大小上限；超限立刻 413）
function readRawBody(req, res, maxBytes, onDone) {
  const chunks = [];
  let size = 0;
  let aborted = false;
  req.on('data', (chunk) => {
    if (aborted) {
      return;
    }
    size += chunk.length;
    if (size > maxBytes) {
      aborted = true;
      res.setHeader('Connection', 'close');
      onDone(new StorageError(413, 'BODY_TOO_LARGE', 'File exceeds the size limit.'), null);
      return;
    }
    chunks.push(chunk);
  });
  req.on('end', () => {
    if (!aborted) {
      onDone(null, Buffer.concat(chunks));
    }
  });
  req.on('error', (err) => {
    if (!aborted) {
      aborted = true;
      onDone(new StorageError(400, 'BAD_REQUEST', 'Failed to read request body.'), null);
    }
  });
}

function readJsonBody(req, res, onDone) {
  const chunks = [];
  let size = 0;
  let aborted = false;
  req.on('data', (chunk) => {
    if (aborted) {
      return;
    }
    size += chunk.length;
    if (size > 1024 * 1024) {
      aborted = true;
      onDone(new StorageError(413, 'BODY_TOO_LARGE', 'JSON body exceeds 1MB.'), null);
      return;
    }
    chunks.push(chunk);
  });
  req.on('end', () => {
    if (aborted) {
      return;
    }
    try {
      const text = Buffer.concat(chunks).toString('utf8');
      onDone(null, text === '' ? {} : JSON.parse(text));
    } catch (e) {
      onDone(new StorageError(400, 'BAD_REQUEST', 'Malformed JSON body.'), null);
    }
  });
  req.on('error', () => {
    if (!aborted) {
      aborted = true;
      onDone(new StorageError(400, 'BAD_REQUEST', 'Failed to read request body.'), null);
    }
  });
}

function headerString(req, name) {
  const v = req.headers[name.toLowerCase()];
  return typeof v === 'string' ? v : '';
}

function headerRev(req) {
  const raw = headerString(req, 'x-base-rev');
  const n = Number(raw);
  return raw !== '' && Number.isInteger(n) && n >= 0 ? n : null;
}

// 解析展示文件名：客户端可能以 URI 编码发送（X-File-Name-Encoding: uri），
// 非 ASCII 文件名因此不会在 HTTP 头里乱码；不带该头时保持原样（兼容 curl）。
function resolveFileName(req) {
  const raw = headerString(req, 'x-file-name');
  if (raw === '') {
    return '';
  }
  const encoding = headerString(req, 'x-file-name-encoding').toLowerCase();
  if (encoding !== 'uri') {
    return raw;
  }
  try {
    return decodeURIComponent(raw);
  } catch (e) {
    throw new StorageError(400, 'INVALID_NAME', 'X-File-Name is not valid URI-encoded text.');
  }
}

// 返回 true 表示已处理（调用方不再继续路由）
function handleStorageRoutes(req, res, url, deps) {
  const store = deps.store;
  const send = deps.send;
  const sendError = deps.sendError;
  const method = req.method;

  // ---------------- 分块上传会话 / chunked upload sessions ----------------
  if (url.pathname === '/files/uploads') {
    if (method === 'POST') {
      readJsonBody(req, res, (err, body) => {
        if (err) {
          return sendError(res, err.status, err.code, err.message);
        }
        try {
          return send(res, 201, store.createUpload(body));
        } catch (e) {
          const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
          return sendError(res, se.status, se.code, se.message);
        }
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.'), true;
  }

  const uploadMatch = url.pathname.match(/^\/files\/uploads\/([^/]+)$/);
  if (uploadMatch) {
    let uploadId;
    try {
      uploadId = decodeURIComponent(uploadMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_UPLOAD_ID', 'Invalid upload id.'), true;
    }
    if (method === 'GET') {
      try {
        return send(res, 200, store.getUpload(uploadId)), true;
      } catch (e) {
        const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
        return sendError(res, se.status, se.code, se.message), true;
      }
    }
    if (method === 'DELETE') {
      try {
        return send(res, 200, store.cancelUpload(uploadId)), true;
      } catch (e) {
        const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
        return sendError(res, se.status, se.code, se.message), true;
      }
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or DELETE.'), true;
  }

  const chunkMatch = url.pathname.match(/^\/files\/uploads\/([^/]+)\/chunks\/(\d+)$/);
  if (chunkMatch) {
    if (method !== 'PUT') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use PUT.'), true;
    }
    let uploadId;
    try {
      uploadId = decodeURIComponent(chunkMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_UPLOAD_ID', 'Invalid upload id.'), true;
    }
    const index = Number(chunkMatch[2]);
    readRawBody(req, res, 8 * 1024 * 1024, (err, buf) => {
      if (err) {
        return sendError(res, err.status, err.code, err.message);
      }
      try {
        return send(res, 200, store.putChunk(uploadId, index, buf, headerString(req, 'x-chunk-sha256')));
      } catch (e) {
        const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
        return sendError(res, se.status, se.code, se.message);
      }
    });
    return true;
  }

  const completeMatch = url.pathname.match(/^\/files\/uploads\/([^/]+)\/complete$/);
  if (completeMatch) {
    if (method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.'), true;
    }
    let uploadId;
    try {
      uploadId = decodeURIComponent(completeMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_UPLOAD_ID', 'Invalid upload id.'), true;
    }
    try {
      return send(res, 201, store.completeUpload(uploadId)), true;
    } catch (e) {
      const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
      return sendError(res, se.status, se.code, se.message), true;
    }
  }

  if (url.pathname === FILES_PATH) {
    if (method === 'GET') {
      return send(res, 200, { files: store.list() }), true;
    }
    if (method === 'POST') {
      readRawBody(req, res, store.maxBytes, (err, buf) => {
        if (err) {
          return sendError(res, err.status, err.code, err.message);
        }
        try {
          let newName = '';
          try {
            newName = resolveFileName(req);
          } catch (e) {
            const se = e instanceof StorageError ? e : new StorageError(400, 'INVALID_NAME', 'Invalid file name.');
            return sendError(res, se.status, se.code, se.message);
          }
          const newMime = headerString(req, 'content-type');
          const meta = store.put({
            name: newName === '' ? undefined : newName,
            mimeType: newMime === '' ? undefined : newMime,
            expectedSha256: headerString(req, 'x-file-sha256'),
            buffer: buf,
          });
          return send(res, 201, meta);
        } catch (e) {
          const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
          return sendError(res, se.status, se.code, se.message);
        }
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.'), true;
  }

  const contentMatch = url.pathname.match(/^\/files\/([^/]+)\/content$/);
  if (contentMatch) {
    let id;
    try {
      id = decodeURIComponent(contentMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (!ID_RE.test(id)) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (method === 'GET') {
      try {
        const out = store.read(id);
        const headers = {
          'Content-Type': out.meta.mimeType,
          'Content-Length': String(out.buffer.length),
          'X-File-Sha256': out.meta.sha256,
          'X-File-Rev': String(out.meta.rev),
          'X-File-Id': out.meta.id,
        };
        res.writeHead(200, headers);
        res.end(out.buffer);
        return true;
      } catch (e) {
        const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
        return sendError(res, se.status, se.code, se.message), true;
      }
    }
    if (method === 'PUT') {
      readRawBody(req, res, store.maxBytes, (err, buf) => {
        if (err) {
          return sendError(res, err.status, err.code, err.message);
        }
        const baseRev = headerRev(req);
        if (baseRev === null) {
          return sendError(res, 400, 'INVALID_BODY', 'X-Base-Rev header is required for updates.');
        }
        try {
          let name = '';
          try {
            name = resolveFileName(req);
          } catch (e) {
            const se = e instanceof StorageError ? e : new StorageError(400, 'INVALID_NAME', 'Invalid file name.');
            return sendError(res, se.status, se.code, se.message);
          }
          const mime = headerString(req, 'content-type');
          const meta = store.put({
            id: id,
            baseRev: baseRev,
            name: name === '' ? undefined : name,
            mimeType: mime === '' ? undefined : mime,
            expectedSha256: headerString(req, 'x-file-sha256'),
            buffer: buf,
          });
          return send(res, 200, meta);
        } catch (e) {
          const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
          return sendError(res, se.status, se.code, se.message);
        }
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or PUT.'), true;
  }

  const versionContentMatch = url.pathname.match(/^\/files\/([^/]+)\/versions\/(\d+)\/content$/);
  if (versionContentMatch) {
    if (method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.'), true;
    }
    let vid;
    try {
      vid = decodeURIComponent(versionContentMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (!ID_RE.test(vid)) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    try {
      const out = store.readVersion(vid, Number(versionContentMatch[2]));
      res.writeHead(200, {
        'Content-Type': out.meta.mimeType !== undefined ? out.meta.mimeType : 'application/octet-stream',
        'Content-Length': String(out.buffer.length),
        'X-File-Sha256': out.meta.sha256,
        'X-File-Rev': String(out.meta.rev),
        'X-File-Id': out.meta.id,
      });
      res.end(out.buffer);
      return true;
    } catch (e) {
      const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
      return sendError(res, se.status, se.code, se.message), true;
    }
  }

  const versionsMatch = url.pathname.match(/^\/files\/([^/]+)\/versions$/);
  if (versionsMatch) {
    if (method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.'), true;
    }
    let vid;
    try {
      vid = decodeURIComponent(versionsMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (!ID_RE.test(vid)) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    try {
      return send(res, 200, { versions: store.listVersions(vid) }), true;
    } catch (e) {
      const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
      return sendError(res, se.status, se.code, se.message), true;
    }
  }

  const itemMatch = url.pathname.match(/^\/files\/([^/]+)$/);
  if (itemMatch) {
    let id;
    try {
      id = decodeURIComponent(itemMatch[1]);
    } catch (e) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (!ID_RE.test(id)) {
      return sendError(res, 400, 'INVALID_ID', 'Invalid file id.'), true;
    }
    if (method === 'DELETE') {
      try {
        const meta = store.remove(id);
        return send(res, 200, { ok: true, id: meta.id }), true;
      } catch (e) {
        const se = e instanceof StorageError ? e : new StorageError(500, 'INTERNAL', 'Unexpected storage error.');
        return sendError(res, se.status, se.code, se.message), true;
      }
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use DELETE.'), true;
  }

  return false;
}

module.exports = { handleStorageRoutes, FILES_PATH };
