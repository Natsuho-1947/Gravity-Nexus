/**
 * Cross-device clipboard sync store (Backend prototype).
 * 跨端剪贴板同步存储（原型）：原子落盘到 DATA_DIR/clipboard.json，支持 SHA-256 防回环去重与保留期自动清理。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const DEFAULT_MAX_TEXT_BYTES = 48 * 1024;
const MAX_HISTORY = 20;
const DEFAULT_RETENTION_MINUTES = 60;

class ClipboardError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function sha256Text(text) {
  return crypto.createHash('sha256').update(Buffer.from(text, 'utf8')).digest('hex');
}

function clampRetention(minutes) {
  if (typeof minutes !== 'number' || !Number.isFinite(minutes)) {
    return DEFAULT_RETENTION_MINUTES;
  }
  return Math.max(5, Math.min(1440, Math.round(minutes)));
}

function cleanLabel(value, fallback, maxLen) {
  if (typeof value !== 'string') {
    return fallback;
  }
  const trimmed = value.trim();
  if (trimmed === '') {
    return fallback;
  }
  return trimmed.slice(0, maxLen);
}

function writeFileAtomic(filePath, content) {
  const dir = path.dirname(filePath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  const tmp = filePath + '.tmp';
  fs.writeFileSync(tmp, content, 'utf8');
  fs.renameSync(tmp, filePath);
}

class ClipboardStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.filePath = path.join(this.dataDir, 'clipboard.json');
    this.maxTextBytes = opts.maxTextBytes > 0 ? opts.maxTextBytes : DEFAULT_MAX_TEXT_BYTES;
    this.maxHistory = opts.maxHistory > 0 ? opts.maxHistory : MAX_HISTORY;
    this.rev = 0;
    this.entries = [];
    this.load();
  }

  load() {
    try {
      const raw = fs.readFileSync(this.filePath, 'utf8');
      const parsed = JSON.parse(raw);
      this.rev = typeof parsed.rev === 'number' && parsed.rev >= 0 ? parsed.rev : 0;
      if (Array.isArray(parsed.entries)) {
        this.entries = parsed.entries.filter((e) => e && typeof e.text === 'string' && typeof e.sha256 === 'string');
      }
    } catch (e) {
      this.rev = 0;
      this.entries = [];
    }
  }

  persist() {
    writeFileAtomic(
      this.filePath,
      JSON.stringify({
        rev: this.rev,
        entries: this.entries,
      })
    );
  }

  pruneExpired(nowMs) {
    const beforeLen = this.entries.length;
    this.entries = this.entries.filter((entry) => {
      const exp = Date.parse(entry.expiresAt);
      return Number.isFinite(exp) && exp > nowMs;
    });
    if (this.entries.length !== beforeLen) {
      this.persist();
    }
  }

  snapshot(nowMs = Date.now()) {
    this.pruneExpired(nowMs);
    return {
      rev: this.rev,
      latest: this.entries.length > 0 ? this.entries[0] : null,
      history: this.entries.slice(),
    };
  }

  pushText(input, nowMs = Date.now()) {
    const payload = input || {};
    if (typeof payload.text !== 'string' || payload.text.length === 0) {
      throw new ClipboardError(400, 'EMPTY_TEXT', 'Clipboard text must be a non-empty string.');
    }
    const byteLen = Buffer.byteLength(payload.text, 'utf8');
    if (byteLen > this.maxTextBytes) {
      throw new ClipboardError(
        413,
        'TEXT_TOO_LARGE',
        'Clipboard text exceeds limit (' + this.maxTextBytes + ' bytes).'
      );
    }

    this.pruneExpired(nowMs);
    const sha = sha256Text(payload.text);

    // Anti-echo deduplication: identical latest content does not bump rev.
    if (this.entries.length > 0 && this.entries[0].sha256 === sha) {
      return {
        ok: true,
        deduplicated: true,
        rev: this.rev,
        latest: this.entries[0],
        history: this.entries.slice(),
      };
    }

    const retention = clampRetention(payload.retentionMinutes);
    this.rev += 1;
    const entry = {
      id: 'clip_' + nowMs.toString(36) + '_' + crypto.randomBytes(4).toString('hex'),
      rev: this.rev,
      kind: 'text',
      text: payload.text,
      sha256: sha,
      sourceDevice: cleanLabel(payload.sourceDevice, 'Unknown Device', 64),
      sourcePlatform: cleanLabel(payload.sourcePlatform, 'unknown', 24),
      createdAt: new Date(nowMs).toISOString(),
      expiresAt: new Date(nowMs + retention * 60 * 1000).toISOString(),
    };

    const rest = this.entries.filter((item) => item.sha256 !== sha);
    this.entries = [entry].concat(rest).slice(0, this.maxHistory);
    this.persist();

    return {
      ok: true,
      deduplicated: false,
      rev: this.rev,
      latest: entry,
      history: this.entries.slice(),
    };
  }

  clear() {
    this.rev += 1;
    this.entries = [];
    this.persist();
    return {
      ok: true,
      rev: this.rev,
      latest: null,
      history: [],
    };
  }
}

module.exports = {
  ClipboardError,
  ClipboardStore,
};
