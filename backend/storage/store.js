/**
 * Phase 4 Storage Node prototype.
 * Phase 4 Storage Node 原型。
 *
 * Slice 1: single-file REST (raw bytes + SHA-256, atomic writes, baseRev).
 * Slice 2: chunked upload sessions with resume, version history (archive on update).
 * Slice 1：单文件 REST（原始字节 + SHA-256、原子落盘、baseRev）。
 * Slice 2：分块上传会话与断点续传、更新归档的版本历史。
 *
 * 与任务登记表完全解耦，可整体拆出为独立 Storage Node。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const DEFAULT_MAX_BYTES = 16 * 1024 * 1024;
const DEFAULT_UPLOAD_MAX_BYTES = 64 * 1024 * 1024;
const MAX_VERSIONS = 10;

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
  return n;
}

function writeFileAtomic(filePath, buf) {
  const tmp = filePath + '.tmp';
  fs.writeFileSync(tmp, buf);
  fs.renameSync(tmp, filePath);
}

class FileStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.maxBytes = opts.maxBytes > 0 ? opts.maxBytes : DEFAULT_MAX_BYTES;
    this.uploadMaxBytes = opts.uploadMaxBytes > 0 ? opts.uploadMaxBytes : DEFAULT_UPLOAD_MAX_BYTES;
    this.quotaBytes = typeof opts.quotaBytes === 'number' && opts.quotaBytes >= 0 ? opts.quotaBytes : 0; // 0 = unlimited
    this.maxVersions = typeof opts.maxVersions === 'number' && opts.maxVersions > 0 ? opts.maxVersions : MAX_VERSIONS;
    this.blobDir = path.join(this.dataDir, 'files');
    this.uploadDir = path.join(this.dataDir, 'uploads');
    this.versionsDir = path.join(this.dataDir, 'versions');
    this.indexPath = path.join(this.dataDir, 'files-index.json');
    fs.mkdirSync(this.blobDir, { recursive: true });
    fs.mkdirSync(this.uploadDir, { recursive: true });
    fs.mkdirSync(this.versionsDir, { recursive: true });
    this.items = this.loadIndex();
  }

  stats() {
    let totalBytes = 0;
    let versionCount = 0;
    for (const it of this.items) {
      totalBytes += Number(it.size) || 0;
      if (Array.isArray(it.versions)) {
        versionCount += it.versions.length;
        for (const v of it.versions) {
          totalBytes += Number(v.size) || 0;
        }
      }
    }
    return {
      fileCount: this.items.length,
      versionCount,
      totalBytes,
    };
  }

  enforceQuota(incomingBytes) {
    if (!(this.quotaBytes > 0)) {
      return;
    }
    const used = this.stats().totalBytes;
    if (used + incomingBytes > this.quotaBytes) {
      throw new StorageError(
        402,
        'QUOTA_EXCEEDED',
        'Workspace storage quota exceeded (' + used + ' + ' + incomingBytes + ' > ' + this.quotaBytes + ').'
      );
    }
  }

  loadIndex() {
    try {
      const text = fs.readFileSync(this.indexPath, 'utf8');
      const parsed = JSON.parse(text);
      if (Array.isArray(parsed)) {
        return parsed.filter((it) => it && typeof it.id === 'string' && ID_RE.test(it.id));
      }
    } catch (e) {
      // missing/corrupt index: start empty
    }
    return [];
  }

  persistIndex() {
    writeFileAtomic(this.indexPath, JSON.stringify(this.items));
  }

  blobPath(id) {
    if (!ID_RE.test(id)) {
      throw new StorageError(400, 'INVALID_ID', 'Invalid file id.');
    }
    return path.join(this.blobDir, id + '.bin');
  }

  versionsOf(id) {
    if (!ID_RE.test(id)) {
      throw new StorageError(400, 'INVALID_ID', 'Invalid file id.');
    }
    return path.join(this.versionsDir, id);
  }

  list() {
    return this.items
      .slice()
      .sort((a, b) => (a.updatedAt < b.updatedAt ? 1 : -1))
      .map((it) => this.publicMeta(it));
  }

  publicMeta(it) {
    return {
      id: it.id,
      name: it.name,
      size: it.size,
      mimeType: it.mimeType,
      sha256: it.sha256,
      rev: it.rev,
      createdAt: it.createdAt,
      updatedAt: it.updatedAt,
    };
  }

  find(id) {
    for (const it of this.items) {
      if (it.id === id) {
        return it;
      }
    }
    return null;
  }

  // 归档旧版本字节（保留最近 MAX_VERSIONS 个）
  archiveVersion(existing) {
    if (!existing) {
      return;
    }
    const dir = this.versionsOf(existing.id);
    fs.mkdirSync(dir, { recursive: true });
    const src = this.blobPath(existing.id);
    if (!fs.existsSync(src)) {
      return;
    }
    const dst = path.join(dir, 'v' + existing.rev + '.bin');
    fs.copyFileSync(src, dst);
    const versions = Array.isArray(existing.versions) ? existing.versions : [];
    versions.push({
      rev: existing.rev,
      size: existing.size,
      sha256: existing.sha256,
      updatedAt: existing.updatedAt,
    });
    while (versions.length > this.maxVersions) {
      const dropped = versions.shift();
      try {
        fs.unlinkSync(path.join(dir, 'v' + dropped.rev + '.bin'));
      } catch (e) {
        // 已不存在
      }
    }
    existing.versions = versions;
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
    return this.commitBytes({
      id: input.id,
      baseRev: input.baseRev,
      name: input.name,
      mimeType: input.mimeType,
      buffer: buf,
      sha256: actual,
    });
  }

  // 统一落库路径（单文件与分块完成共用）：归档旧版本 → 写新字节 → 更新索引
  commitBytes(input) {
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
    const buf = input.buffer;
    this.enforceQuota(buf.length);
    if (existing !== null) {
      this.archiveVersion(existing);
    }
    const meta = {
      id: id,
      name: input.name !== undefined ? safeDisplayName(input.name) : (existing ? existing.name : id),
      size: buf.length,
      mimeType: safeMime(input.mimeType !== undefined ? input.mimeType : (existing ? existing.mimeType : '')),
      sha256: input.sha256 !== undefined ? input.sha256 : sha256(buf),
      rev: existing === null ? 1 : existing.rev + 1,
      createdAt: existing === null ? now : existing.createdAt,
      updatedAt: now,
      versions: existing !== null && Array.isArray(existing.versions) ? existing.versions : [],
    };
    writeFileAtomic(this.blobPath(id), buf);
    if (existing === null) {
      this.items.push(meta);
    } else {
      const idx = this.items.indexOf(existing);
      this.items[idx] = meta;
    }
    this.persistIndex();
    return this.publicMeta(meta);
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
    return { meta: this.publicMeta(meta), buffer: buf };
  }

  listVersions(id) {
    const meta = this.find(id);
    if (meta === null) {
      throw new StorageError(404, 'NOT_FOUND', 'File not found.');
    }
    const versions = Array.isArray(meta.versions) ? meta.versions : [];
    return versions.slice().sort((a, b) => b.rev - a.rev);
  }

  readVersion(id, rev) {
    const meta = this.find(id);
    if (meta === null) {
      throw new StorageError(404, 'NOT_FOUND', 'File not found.');
    }
    const versions = Array.isArray(meta.versions) ? meta.versions : [];
    let entry = null;
    for (const v of versions) {
      if (v.rev === rev) {
        entry = v;
      }
    }
    if (entry === null) {
      throw new StorageError(404, 'NOT_FOUND', 'Version not found.');
    }
    let buf;
    try {
      buf = fs.readFileSync(path.join(this.versionsOf(id), 'v' + rev + '.bin'));
    } catch (e) {
      throw new StorageError(404, 'NOT_FOUND', 'Version content missing.');
    }
    return { meta: Object.assign({ id: id, name: meta.name }, entry), buffer: buf };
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
    try {
      fs.rmSync(this.versionsOf(id), { recursive: true, force: true });
    } catch (e) {
      // 清理失败不影响元数据删除
    }
    this.items = this.items.filter((it) => it.id !== id);
    this.persistIndex();
    return this.publicMeta(meta);
  }

  // ---------------- 分块上传会话 ----------------

  uploadPath(uploadId) {
    if (!ID_RE.test(uploadId)) {
      throw new StorageError(400, 'INVALID_UPLOAD_ID', 'Invalid upload id.');
    }
    return path.join(this.uploadDir, uploadId);
  }

  sessionFile(uploadId) {
    return path.join(this.uploadPath(uploadId), 'session.json');
  }

  loadSession(uploadId) {
    const file = this.sessionFile(uploadId);
    if (!fs.existsSync(file)) {
      throw new StorageError(404, 'UPLOAD_NOT_FOUND', 'Upload session not found.');
    }
    try {
      return JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch (e) {
      throw new StorageError(404, 'UPLOAD_NOT_FOUND', 'Upload session unreadable.');
    }
  }

  saveSession(session) {
    writeFileAtomic(this.sessionFile(session.uploadId), JSON.stringify(session));
  }

  uploadedIndices(uploadId, session) {
    const dir = this.uploadPath(uploadId);
    const out = [];
    for (let i = 0; i < session.totalChunks; i++) {
      if (fs.existsSync(path.join(dir, 'chunk-' + i + '.part'))) {
        out.push(i);
      }
    }
    return out;
  }

  createUpload(input) {
    const totalSize = Number(input.totalSize);
    const chunkSize = Number(input.chunkSize);
    if (!Number.isInteger(totalSize) || totalSize < 0 || totalSize > this.uploadMaxBytes) {
      throw new StorageError(413, 'BODY_TOO_LARGE', 'totalSize exceeds the upload limit.');
    }
    this.enforceQuota(totalSize);
    if (!Number.isInteger(chunkSize) || chunkSize <= 0 || chunkSize > 8 * 1024 * 1024) {
      throw new StorageError(400, 'INVALID_BODY', 'chunkSize must be between 1 and 8MB.');
    }
    let name = input.name;
    let mimeType = input.mimeType;
    let fileId = typeof input.fileId === 'string' && input.fileId !== '' ? input.fileId : '';
    let baseRev = Number.isInteger(input.baseRev) ? input.baseRev : null;
    if (fileId !== '') {
      const existing = this.find(fileId);
      if (existing === null) {
        throw new StorageError(404, 'NOT_FOUND', 'File not found.');
      }
      // baseRev 的最终校验在 complete（提交阶段）进行，避免会话初始化即拒绝，
      // 也便于客户端在冲突时选择覆盖/放弃
      if (name === undefined) {
        name = existing.name;
      }
      if (mimeType === undefined) {
        mimeType = existing.mimeType;
      }
    }
    const totalChunks = Math.max(1, Math.ceil(totalSize / chunkSize));
    const uploadId = crypto.randomBytes(12).toString('hex');
    fs.mkdirSync(this.uploadPath(uploadId), { recursive: true });
    const session = {
      uploadId: uploadId,
      name: name !== undefined ? safeDisplayName(name) : '',
      mimeType: safeMime(mimeType),
      totalSize: totalSize,
      chunkSize: chunkSize,
      totalChunks: totalChunks,
      expectedSha256: typeof input.expectedSha256 === 'string' ? input.expectedSha256.toLowerCase() : '',
      fileId: fileId,
      baseRev: baseRev,
      createdAt: new Date().toISOString(),
    };
    this.saveSession(session);
    return {
      uploadId: uploadId,
      chunkSize: chunkSize,
      totalChunks: totalChunks,
      uploadedIndices: [],
    };
  }

  getUpload(uploadId) {
    const session = this.loadSession(uploadId);
    return {
      uploadId: uploadId,
      chunkSize: session.chunkSize,
      totalChunks: session.totalChunks,
      uploadedIndices: this.uploadedIndices(uploadId, session),
      totalSize: session.totalSize,
    };
  }

  putChunk(uploadId, index, buffer, expectedChunkSha) {
    const session = this.loadSession(uploadId);
    if (!Number.isInteger(index) || index < 0 || index >= session.totalChunks) {
      throw new StorageError(400, 'INVALID_CHUNK', 'Chunk index out of range.');
    }
    if (!Buffer.isBuffer(buffer) || buffer.length === 0) {
      throw new StorageError(400, 'INVALID_BODY', 'Chunk body must be non-empty raw bytes.');
    }
    if (buffer.length > session.chunkSize) {
      throw new StorageError(413, 'BODY_TOO_LARGE', 'Chunk exceeds chunkSize.');
    }
    const expectedLen = index === session.totalChunks - 1
      ? session.totalSize - index * session.chunkSize
      : session.chunkSize;
    if (buffer.length !== expectedLen) {
      throw new StorageError(400, 'INVALID_CHUNK', 'Chunk length does not match session.');
    }
    if (typeof expectedChunkSha === 'string' && expectedChunkSha !== ''
      && sha256(buffer) !== expectedChunkSha.toLowerCase()) {
      throw new StorageError(400, 'HASH_MISMATCH', 'Chunk SHA-256 mismatch.');
    }
    const target = path.join(this.uploadPath(uploadId), 'chunk-' + index + '.part');
    writeFileAtomic(target, buffer);
    return { uploadedIndices: this.uploadedIndices(uploadId, session) };
  }

  completeUpload(uploadId) {
    const session = this.loadSession(uploadId);
    const uploaded = this.uploadedIndices(uploadId, session);
    if (uploaded.length !== session.totalChunks) {
      throw new StorageError(400, 'INCOMPLETE_UPLOAD', 'Not all chunks have been uploaded.');
    }
    const dir = this.uploadPath(uploadId);
    const assembled = path.join(dir, 'assembled.bin');
    const hash = crypto.createHash('sha256');
    const out = fs.openSync(assembled, 'w');
    let total = 0;
    try {
      for (let i = 0; i < session.totalChunks; i++) {
        const chunk = fs.readFileSync(path.join(dir, 'chunk-' + i + '.part'));
        hash.update(chunk);
        fs.writeSync(out, chunk);
        total += chunk.length;
      }
    } finally {
      fs.closeSync(out);
    }
    if (total !== session.totalSize) {
      throw new StorageError(400, 'INVALID_CHUNK', 'Assembled size does not match totalSize.');
    }
    const actual = hash.digest('hex');
    if (session.expectedSha256 !== '' && session.expectedSha256 !== actual) {
      try {
        fs.unlinkSync(assembled);
      } catch (e) {
        // 清理失败不影响错误返回
      }
      throw new StorageError(400, 'HASH_MISMATCH', 'SHA-256 mismatch; upload rejected.');
    }
    const buffer = fs.readFileSync(assembled);
    let meta;
    try {
      meta = this.commitBytes({
        id: session.fileId,
        baseRev: session.baseRev === null ? undefined : session.baseRev,
        name: session.name,
        mimeType: session.mimeType,
        buffer: buffer,
        sha256: actual,
      });
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
    return meta;
  }

  cancelUpload(uploadId) {
    const dir = this.uploadPath(uploadId);
    if (!fs.existsSync(dir)) {
      throw new StorageError(404, 'UPLOAD_NOT_FOUND', 'Upload session not found.');
    }
    fs.rmSync(dir, { recursive: true, force: true });
    return { ok: true, uploadId: uploadId };
  }
}

module.exports = { FileStore, StorageError, sha256, ID_RE, DEFAULT_MAX_BYTES, DEFAULT_UPLOAD_MAX_BYTES, MAX_VERSIONS };
