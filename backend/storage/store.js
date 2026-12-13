/**
 * Phase 4 Slice 1: Storage Node prototype (single-file REST + SHA-256).
 * Phase 4 Slice 1：Storage Node 原型（单文件 REST + SHA-256）。
 *
 * Deliberately decoupled from the task registry (server.js handles only mounting),
 * so this module can later move to a standalone Storage Node unchanged.
 * 刻意与任务登记表解耦（server.js 仅负责挂载），后续可整体拆出为独立 Storage Node。
 *
 * Layout / 存储布局：
 *   <dataDir>/files-index.json      metadata index (atomic rewrite) / 元数据索引（原子重写）
 *   <dataDir>/files/<id>.bin        raw bytes (temp file + atomic rename) / 原始字节（临时文件 + 原子改名）
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const DEFAULT_MAX_BYTES = 16 * 1024 * 1024;

class StorageError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function safeMime(mime) {
  const m = typeof mime === 'string' ? mime.trim() : '';
  return m === '' ? 'application/octet-stream' : m.slice(0, 200);
}

function safeDisplayName(name) {
  const n = typeof name === 'string' ? name.trim() : '';
  if (n === '' || n.length > 255 || n.indexOf('\u0000') >= 0) {
    throw new StorageError(400, 'INVALID_NAME', 'File name is empty or too long.');
  }
  // 仅用于展示的元数据；落盘路径只使用服务端生成的 id，天然免疫路径穿越
  return n;
}

class FileStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.maxBytes = opts.maxBytes > 0 ? opts.maxBytes : DEFAULT_MAX_BYTES;
    this.blobDir = path.join(this.dataDir, 'files');
    this.indexPath = path.join(this.dataDir, 'files-index.json');
    fs.mkdirSync(this.blobDir, { recursive: true });
    this.items = this.loadIndex();
  }

  loadIndex() {
    try {
      const text = fs.readFileSync(this.indexPath, 'utf8');
      const parsed = JSON.parse(text);
      if (Array.isArray(parsed)) {
        return parsed.filter((it) => it && typeof it.id === 'string' && ID_RE.test(it.id));
      }
    } catch (e) {
      // missing/corrupt index: start empty (blobs without metadata are ignored)
    }
    return [];
  }

  persistIndex() {
    const tmp = this.indexPath + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify(this.items));
    fs.renameSync(tmp, this.indexPath);
  }

  blobPath(id) {
    if (!ID_RE.test(id)) {
      throw new StorageError(400, 'INVALID_ID', 'Invalid file id.');
    }
    return path.join(this.blobDir, id + '.bin');
  }

  list() {
    return this.items
      .slice()
      .sort((a, b) => (a.updatedAt < b.updatedAt ? 1 : -1))
      .map((it) => Object.assign({}, it));
  }

  find(id) {
    for (const it of this.items) {
      if (it.id === id) {
        return it;
      }
    }
    return null;
  }

  // 新建（无 id）或按 baseRev 更新（有 id）；任何校验失败都不落盘
  put(input) {
    const buf = input.buffer;
    if (!Buffer.isBuffer(buf)) {
      throw new StorageError(400, 'INVALID_BODY', 'Body must be raw bytes.');
    }
    if (buf.length > this.maxBytes) {
      throw new StorageError(413, 'BODY_TOO_LARGE', 'File exceeds the size limit.');
    }
    const actual = sha256(buf);
    if (typeof input.expectedSha256 === 'string' && input.expectedSha256 !== ''
      && input.expectedSha256.toLowerCase() !== actual) {
      throw new StorageError(400, 'HASH_MISMATCH', 'SHA-256 mismatch; file rejected.');
    }
    const now = new Date().toISOString();
    let existing = null;
    let id = '';
    if (typeof input.id === 'string' && input.id !== '') {
      if (!ID_RE.test(input.id)) {
        throw new StorageError(400, 'INVALID_ID', 'Invalid file id.');
      }
      existing = this.find(input.id);
      if (existing === null) {
        throw new StorageError(404, 'NOT_FOUND', 'File not found.');
      }
      const baseRev = Number.isInteger(input.baseRev) ? input.baseRev : -1;
      if (baseRev !== existing.rev) {
        throw new StorageError(409, 'REV_CONFLICT', 'baseRev does not match current revision.');
      }
      id = input.id;
    } else {
      id = crypto.randomBytes(12).toString('hex');
    }
    const meta = {
      id: id,
      name: input.name !== undefined ? safeDisplayName(input.name) : (existing ? existing.name : id),
      size: buf.length,
      mimeType: safeMime(input.mimeType !== undefined ? input.mimeType : (existing ? existing.mimeType : '')),
      sha256: actual,
      rev: existing === null ? 1 : existing.rev + 1,
      createdAt: existing === null ? now : existing.createdAt,
      updatedAt: now,
    };
    const target = this.blobPath(id);
    const tmp = target + '.tmp';
    fs.writeFileSync(tmp, buf);
    fs.renameSync(tmp, target);
    if (existing === null) {
      this.items.push(meta);
    } else {
      const idx = this.items.indexOf(existing);
      this.items[idx] = meta;
    }
    this.persistIndex();
    return Object.assign({}, meta);
  }

  read(id) {
    const meta = this.find(id);
    if (meta === null) {
      throw new StorageError(404, 'NOT_FOUND', 'File not found.');
    }
    let buf;
    try {
      buf = fs.readFileSync(this.blobPath(id));
    } catch (e) {
      throw new StorageError(404, 'NOT_FOUND', 'File content missing.');
    }
    return { meta: Object.assign({}, meta), buffer: buf };
  }

  remove(id) {
    const meta = this.find(id);
    if (meta === null) {
      throw new StorageError(404, 'NOT_FOUND', 'File not found.');
    }
    try {
      fs.unlinkSync(this.blobPath(id));
    } catch (e) {
      // 内容已不存在也视为清理成功
    }
    this.items = this.items.filter((it) => it.id !== id);
    this.persistIndex();
    return Object.assign({}, meta);
  }
}

module.exports = { FileStore, StorageError, sha256, ID_RE, DEFAULT_MAX_BYTES };
