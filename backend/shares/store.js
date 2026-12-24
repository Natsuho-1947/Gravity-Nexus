/**
 * Ephemeral board share store (isolated from /files library).
 * 临时画板分享包存储（与用户文件库 /files 完全隔离）：
 * - 按 workspace 独立存放在 <metaDir>/shares/index.json 与 <metaDir>/shares/blobs/<shareId>/；
 * - 打包时从 fileStore 复制引用文件/图片/音频快照，销毁分享绝不删除文件库原文件；
 * - 密码使用 crypto.scryptSync + 随机 salt 存储，校验使用 timingSafeEqual；
 * - 支持 TTL 过期惰性清理与定时物理销毁（到期返回 410 SHARE_EXPIRED）。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const SHARE_ID_RE = /^[A-Za-z0-9_-]{6,64}$/;
const FILE_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const MAX_TTL_HOURS = 24 * 365;
const MAX_SHARES_PER_WORKSPACE = 500;
const MAX_TITLE_CHARS = 80;
const MAX_PACK_BYTES = 2 * 1024 * 1024;
const SCRYPT_KEY_LEN = 32;

class ShareError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function hashPassword(password, saltHex) {
  const salt = saltHex ? Buffer.from(saltHex, 'hex') : crypto.randomBytes(16);
  const derived = crypto.scryptSync(String(password), salt, SCRYPT_KEY_LEN);
  return {
    salt: salt.toString('hex'),
    hash: derived.toString('hex'),
  };
}

function verifyPassword(password, saltHex, hashHex) {
  if (!saltHex || !hashHex || typeof password !== 'string') {
    return false;
  }
  try {
    const derived = crypto.scryptSync(password, Buffer.from(saltHex, 'hex'), SCRYPT_KEY_LEN);
    const expected = Buffer.from(hashHex, 'hex');
    if (derived.length !== expected.length) {
      return false;
    }
    return crypto.timingSafeEqual(derived, expected);
  } catch (e) {
    return false;
  }
}

function writeJsonAtomic(filePath, data) {
  const dir = path.dirname(filePath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  const tmp = filePath + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(data, null, 2), 'utf8');
  fs.renameSync(tmp, filePath);
}

function readJsonSafe(filePath, fallback) {
  try {
    return JSON.parse(fs.readFileSync(filePath, 'utf8'));
  } catch (e) {
    return fallback;
  }
}

function sanitizeShareFileKey(raw) {
  const s = String(raw || '').trim();
  if (FILE_ID_RE.test(s)) {
    return s;
  }
  return '';
}

function removeDirSafe(dirPath) {
  try {
    if (fs.existsSync(dirPath)) {
      fs.rmSync(dirPath, { recursive: true, force: true });
    }
  } catch (e) {
    // ignore cleanup errors on already-removed dirs
  }
}

function collectPackFileRefs(pack) {
  const out = [];
  const seen = new Set();
  if (!pack || typeof pack !== 'object') {
    return out;
  }
  const addRef = (ref) => {
    if (!ref || typeof ref !== 'object') return;
    const fid = sanitizeShareFileKey(ref.fileId);
    if (!fid || seen.has(fid)) return;
    seen.add(fid);
    out.push({
      fileId: fid,
      name: typeof ref.name === 'string' ? ref.name.slice(0, 200) : fid,
      mime: typeof ref.mime === 'string' ? ref.mime.slice(0, 120) : 'application/octet-stream',
      size: typeof ref.size === 'number' && Number.isFinite(ref.size) && ref.size >= 0 ? ref.size : 0,
      sha256: typeof ref.sha256 === 'string' ? ref.sha256 : '',
    });
  };
  if (Array.isArray(pack.fileRefs)) {
    for (const r of pack.fileRefs) addRef(r);
  }
  if (Array.isArray(pack.nodes)) {
    for (const n of pack.nodes) {
      if (n && n.fileRef) addRef(n.fileRef);
    }
  }
  return out;
}

class ShareStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = path.join(opts.dataDir, 'shares');
    this.blobsDir = path.join(this.dataDir, 'blobs');
    this.indexPath = path.join(this.dataDir, 'index.json');
    this.nowFn = typeof opts.nowFn === 'function' ? opts.nowFn : () => Date.now();
    this.shares = [];
    this.expiredIds = new Set();
    this.load();
  }

  load() {
    const parsed = readJsonSafe(this.indexPath, null);
    this.shares = parsed && Array.isArray(parsed.shares) ? parsed.shares : [];
    const expired = parsed && Array.isArray(parsed.expiredIds) ? parsed.expiredIds : [];
    this.expiredIds = new Set(expired.filter((x) => typeof x === 'string' && SHARE_ID_RE.test(x)));
    this.purgeExpired();
  }

  save() {
    const expiredArr = Array.from(this.expiredIds).slice(-500);
    writeJsonAtomic(this.indexPath, {
      shares: this.shares,
      expiredIds: expiredArr,
    });
  }

  shareDir(shareId) {
    return path.join(this.blobsDir, shareId);
  }

  packPath(shareId) {
    return path.join(this.shareDir(shareId), 'pack.json');
  }

  blobPath(shareId, fileId) {
    return path.join(this.shareDir(shareId), 'file_' + fileId + '.bin');
  }

  isExpiredRecord(rec) {
    if (!rec || !rec.expiresAt) {
      return false;
    }
    const expMs = Date.parse(rec.expiresAt);
    if (!Number.isFinite(expMs)) {
      return false;
    }
    return this.nowFn() >= expMs;
  }

  purgeExpired() {
    let changed = false;
    const kept = [];
    for (const rec of this.shares) {
      if (this.isExpiredRecord(rec)) {
        removeDirSafe(this.shareDir(rec.id));
        this.expiredIds.add(rec.id);
        changed = true;
      } else {
        kept.push(rec);
      }
    }
    if (changed) {
      this.shares = kept;
      this.save();
    }
    return changed;
  }

  publicMeta(rec) {
    return {
      id: rec.id,
      title: rec.title,
      hasPassword: Boolean(rec.passwordHash),
      ttlHours: typeof rec.ttlHours === 'number' ? rec.ttlHours : 0,
      expiresAt: rec.expiresAt || null,
      recipientIds: Array.isArray(rec.recipientIds) ? rec.recipientIds.slice() : [],
      nodeCount: typeof rec.nodeCount === 'number' ? rec.nodeCount : 0,
      edgeCount: typeof rec.edgeCount === 'number' ? rec.edgeCount : 0,
      fileCount: Array.isArray(rec.bundledFiles) ? rec.bundledFiles.length : 0,
      bundledFiles: Array.isArray(rec.bundledFiles) ? rec.bundledFiles.slice() : [],
      missingFileIds: Array.isArray(rec.missingFileIds) ? rec.missingFileIds.slice() : [],
      createdAt: rec.createdAt,
    };
  }

  findOrThrow(shareId) {
    if (!SHARE_ID_RE.test(shareId)) {
      throw new ShareError(400, 'INVALID_SHARE_ID', 'Invalid share id.');
    }
    this.purgeExpired();
    const rec = this.shares.find((s) => s.id === shareId);
    if (!rec) {
      if (this.expiredIds.has(shareId)) {
        throw new ShareError(410, 'SHARE_EXPIRED', 'Share has expired and been destroyed.');
      }
      throw new ShareError(404, 'SHARE_NOT_FOUND', 'Share not found or already destroyed.');
    }
    return rec;
  }

  assertPassword(rec, password) {
    if (!rec.passwordHash) {
      return;
    }
    const provided = typeof password === 'string' ? password : '';
    if (provided === '' || !verifyPassword(provided, rec.passwordSalt, rec.passwordHash)) {
      throw new ShareError(403, 'INVALID_PASSWORD', 'Incorrect share password.');
    }
  }

  create(body, fileStore) {
    this.purgeExpired();
    if (!body || typeof body !== 'object') {
      throw new ShareError(400, 'INVALID_BODY', 'Request body must be a JSON object.');
    }
    const pack = body.pack;
    if (!pack || typeof pack !== 'object' || !Array.isArray(pack.nodes) || pack.nodes.length === 0) {
      throw new ShareError(400, 'INVALID_PACK', 'Board pack must include at least one node.');
    }
    const packJson = JSON.stringify(pack);
    if (Buffer.byteLength(packJson, 'utf8') > MAX_PACK_BYTES) {
      throw new ShareError(413, 'PACK_TOO_LARGE', 'Board pack JSON exceeds 2MB limit.');
    }

    const rawTitle = typeof body.title === 'string' ? body.title.trim() : '';
    const packTitle = typeof pack.title === 'string' ? pack.title.trim() : '';
    const title = (rawTitle || packTitle || '思维画板分享').slice(0, MAX_TITLE_CHARS);

    let ttlHours = 0;
    if (body.ttlHours !== undefined && body.ttlHours !== null && body.ttlHours !== '') {
      const parsedTtl = Number(body.ttlHours);
      if (!Number.isFinite(parsedTtl) || parsedTtl < 0 || parsedTtl > MAX_TTL_HOURS) {
        throw new ShareError(400, 'INVALID_TTL', 'ttlHours must be between 0 and ' + MAX_TTL_HOURS + '.');
      }
      ttlHours = parsedTtl;
    }

    const rawPassword = typeof body.password === 'string' ? body.password : '';
    if (rawPassword.length > 128) {
      throw new ShareError(400, 'INVALID_PASSWORD', 'Password must be at most 128 characters.');
    }
    const pwFields = rawPassword !== '' ? hashPassword(rawPassword) : { salt: '', hash: '' };

    const recipientIds = [];
    if (Array.isArray(body.recipientIds)) {
      for (const r of body.recipientIds) {
        if (typeof r === 'string' && r.trim() !== '') {
          const clean = r.trim().slice(0, 64);
          if (!recipientIds.includes(clean)) {
            recipientIds.push(clean);
          }
        }
        if (recipientIds.length >= 50) break;
      }
    }

    // Enforce max shares cap by pruning oldest if needed.
    if (this.shares.length >= MAX_SHARES_PER_WORKSPACE) {
      const oldest = this.shares.shift();
      if (oldest) {
        removeDirSafe(this.shareDir(oldest.id));
        this.expiredIds.add(oldest.id);
      }
    }

    const id = 'sh_' + crypto.randomBytes(12).toString('hex');
    const dir = this.shareDir(id);
    fs.mkdirSync(dir, { recursive: true });

    // Write pack payload atomically inside isolated share dir.
    const targetPackPath = this.packPath(id);
    const tmpPack = targetPackPath + '.tmp';
    fs.writeFileSync(tmpPack, packJson, 'utf8');
    fs.renameSync(tmpPack, targetPackPath);

    // Snapshot every referenced file/image/audio into the share dir so destroying
    // the share later never touches the user's original library files.
    const refs = collectPackFileRefs(pack);
    const bundledFiles = [];
    const missingFileIds = [];
    for (const ref of refs) {
      if (!fileStore) {
        missingFileIds.push(ref.fileId);
        continue;
      }
      try {
        const readOut = fileStore.read(ref.fileId);
        const dest = this.blobPath(id, ref.fileId);
        fs.writeFileSync(dest, readOut.buffer);
        bundledFiles.push({
          fileId: ref.fileId,
          name: readOut.meta.name || ref.name,
          mimeType: readOut.meta.mimeType || ref.mime || 'application/octet-stream',
          size: readOut.buffer.length,
          sha256: readOut.meta.sha256 || ref.sha256 || '',
        });
      } catch (e) {
        missingFileIds.push(ref.fileId);
      }
    }

    const nowMs = this.nowFn();
    const createdAt = new Date(nowMs).toISOString();
    const expiresAt = ttlHours > 0 ? new Date(nowMs + Math.round(ttlHours * 3600 * 1000)).toISOString() : null;
    const rec = {
      id,
      title,
      passwordSalt: pwFields.salt,
      passwordHash: pwFields.hash,
      ttlHours,
      expiresAt,
      recipientIds,
      nodeCount: pack.nodes.length,
      edgeCount: Array.isArray(pack.edges) ? pack.edges.length : 0,
      bundledFiles,
      missingFileIds,
      createdAt,
    };
    this.shares.push(rec);
    this.save();
    return this.publicMeta(rec);
  }

  list() {
    this.purgeExpired();
    return this.shares
      .slice()
      .sort((a, b) => (a.createdAt < b.createdAt ? 1 : -1))
      .map((rec) => this.publicMeta(rec));
  }

  getMeta(shareId) {
    return this.publicMeta(this.findOrThrow(shareId));
  }

  open(shareId, password) {
    const rec = this.findOrThrow(shareId);
    this.assertPassword(rec, password);
    const pack = readJsonSafe(this.packPath(shareId), null);
    if (!pack) {
      throw new ShareError(410, 'SHARE_EXPIRED', 'Share payload is no longer available.');
    }
    return {
      meta: this.publicMeta(rec),
      pack,
      files: rec.bundledFiles.slice(),
    };
  }

  readBundledFile(shareId, fileId, password) {
    const rec = this.findOrThrow(shareId);
    this.assertPassword(rec, password);
    const cleanFileId = sanitizeShareFileKey(fileId);
    if (!cleanFileId) {
      throw new ShareError(400, 'INVALID_FILE_ID', 'Invalid file id.');
    }
    const meta = rec.bundledFiles.find((f) => f.fileId === cleanFileId);
    if (!meta) {
      throw new ShareError(404, 'FILE_NOT_FOUND', 'Bundled file not found in share.');
    }
    const fp = this.blobPath(shareId, cleanFileId);
    if (!fs.existsSync(fp)) {
      throw new ShareError(404, 'FILE_NOT_FOUND', 'Bundled file snapshot missing.');
    }
    return {
      meta,
      buffer: fs.readFileSync(fp),
    };
  }

  restoreFilesToLibrary(shareId, password, fileStore) {
    const rec = this.findOrThrow(shareId);
    this.assertPassword(rec, password);
    const mapping = {};
    const restored = [];
    for (const f of rec.bundledFiles) {
      let existing = null;
      if (fileStore) {
        try {
          existing = fileStore.read(f.fileId).meta;
        } catch (e) {
          existing = null;
        }
      }
      if (existing) {
        mapping[f.fileId] = {
          fileId: existing.id,
          name: existing.name,
          mime: existing.mimeType,
          size: existing.size,
          sha256: existing.sha256,
        };
        continue;
      }
      const fp = this.blobPath(shareId, f.fileId);
      if (!fileStore || !fs.existsSync(fp)) {
        continue;
      }
      const buf = fs.readFileSync(fp);
      const created = fileStore.put({
        name: f.name,
        mimeType: f.mimeType,
        expectedSha256: f.sha256,
        buffer: buf,
      });
      restored.push(created);
      mapping[f.fileId] = {
        fileId: created.id,
        name: created.name,
        mime: created.mimeType,
        size: created.size,
        sha256: created.sha256,
      };
    }
    return { mapping, restoredCount: restored.length };
  }

  destroy(shareId) {
    if (!SHARE_ID_RE.test(shareId)) {
      throw new ShareError(400, 'INVALID_SHARE_ID', 'Invalid share id.');
    }
    this.purgeExpired();
    const idx = this.shares.findIndex((s) => s.id === shareId);
    if (idx < 0) {
      return { ok: true, alreadyGone: true, id: shareId };
    }
    this.shares.splice(idx, 1);
    this.expiredIds.add(shareId);
    removeDirSafe(this.shareDir(shareId));
    this.save();
    return { ok: true, alreadyGone: false, id: shareId };
  }
}

module.exports = {
  ShareStore,
  ShareError,
  SHARE_ID_RE,
};
