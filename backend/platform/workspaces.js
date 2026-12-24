/**
 * Multi-workspace storage/clipboard/device isolation registry.
 * 多工作空间隔离注册表（初期云端服务底座）：
 * - 'default' 工作空间原地复用 DATA_DIR/files-root 与 DATA_DIR/clipboard.json，兼容已有单机数据；
 * - 独立租户按 DATA_DIR/workspaces/<workspaceId>/ 隔离文件、剪贴板与活跃设备（后续接云中继）。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { FileStore } = require('../storage/store');
const { ClipboardStore } = require('../clipboard/store');
const { NoteStore } = require('../notes/store');
const { ShareStore } = require('../shares/store');
const { EntitlementError, normalizeWorkspaceId } = require('./entitlements');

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

class DeviceRegistry {
  constructor(filePath) {
    this.filePath = filePath;
    this.devices = [];
    this.load();
  }

  load() {
    const parsed = readJsonSafe(this.filePath, null);
    this.devices = parsed && Array.isArray(parsed.devices) ? parsed.devices : [];
  }

  save() {
    writeJsonAtomic(this.filePath, { devices: this.devices });
  }

  list() {
    return this.devices.slice().sort((a, b) => (a.lastSeenAt < b.lastSeenAt ? 1 : -1));
  }

  touchAndCheck(req, maxDevices) {
    const h = req && req.headers ? req.headers : {};
    const rawId = typeof h['x-gnx-device-id'] === 'string' ? h['x-gnx-device-id'].trim().slice(0, 64) : '';
    if (!rawId) {
      return null;
    }
    const name = typeof h['x-gnx-device-name'] === 'string'
      ? h['x-gnx-device-name'].trim().slice(0, 64) : 'Unknown Device';
    const platform = typeof h['x-gnx-client-platform'] === 'string'
      ? h['x-gnx-client-platform'].trim().slice(0, 32) : 'unknown';

    const now = new Date().toISOString();
    let found = null;
    for (const d of this.devices) {
      if (d.deviceId === rawId) {
        found = d;
        break;
      }
    }

    if (found) {
      found.deviceName = name || found.deviceName;
      found.platform = platform || found.platform;
      found.lastSeenAt = now;
      this.save();
      return found;
    }

    if (maxDevices > 0 && this.devices.length >= maxDevices) {
      throw new EntitlementError(
        403,
        'DEVICE_LIMIT_REACHED',
        'Active device limit (' + maxDevices + ') reached for current plan.'
      );
    }

    const entry = {
      deviceId: rawId,
      deviceName: name || 'Unknown Device',
      platform: platform || 'unknown',
      firstSeenAt: now,
      lastSeenAt: now,
    };
    this.devices.push(entry);
    this.save();
    return entry;
  }
}

class WorkspaceRegistry {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.defaultStorageDir = opts.defaultStorageDir || path.join(this.dataDir, 'files-root');
    this.fileMaxBytes = opts.fileMaxBytes;
    this.uploadMaxBytes = opts.uploadMaxBytes;
    this.workspaces = new Map();
  }

  getWorkspace(workspaceId, entitlements) {
    const wid = normalizeWorkspaceId(workspaceId);
    let rec = this.workspaces.get(wid);
    if (!rec) {
      const baseDir = wid === 'default'
        ? this.defaultStorageDir
        : path.join(this.dataDir, 'workspaces', wid, 'files-root');
      const metaDir = wid === 'default'
        ? this.dataDir
        : path.join(this.dataDir, 'workspaces', wid);
      fs.mkdirSync(metaDir, { recursive: true });
      const fileStore = new FileStore({
        dataDir: baseDir,
        maxBytes: this.fileMaxBytes,
        uploadMaxBytes: this.uploadMaxBytes,
      });
      const clipboardStore = new ClipboardStore({ dataDir: metaDir });
      const noteStore = new NoteStore({ dataDir: metaDir });
      const shareStore = new ShareStore({ dataDir: metaDir });
      const devices = new DeviceRegistry(path.join(metaDir, 'devices.json'));
      rec = {
        workspaceId: wid,
        metaDir,
        fileStore,
        clipboardStore,
        noteStore,
        shareStore,
        devices,
      };
      this.workspaces.set(wid, rec);
    }

    if (entitlements && typeof entitlements === 'object') {
      if (typeof entitlements.storageQuotaBytes === 'number') {
        rec.fileStore.quotaBytes = entitlements.storageQuotaBytes;
      }
      if (typeof entitlements.maxFileVersions === 'number' && entitlements.maxFileVersions > 0) {
        rec.fileStore.maxVersions = entitlements.maxFileVersions;
      }
      if (typeof entitlements.clipboardMaxHistory === 'number' && entitlements.clipboardMaxHistory > 0) {
        rec.clipboardStore.maxHistory = entitlements.clipboardMaxHistory;
      }
    }
    return rec;
  }

  closeAllClipboardStreams() {
    // Kept as convenience hook alongside route stream registry
  }

  purgeExpiredShares() {
    for (const rec of this.workspaces.values()) {
      if (rec.shareStore && typeof rec.shareStore.purgeExpired === 'function') {
        rec.shareStore.purgeExpired();
      }
    }
  }

  usageSummary(workspaceId, entitlements) {
    const ws = this.getWorkspace(workspaceId, entitlements);
    const st = ws.fileStore.stats();
    const devs = ws.devices.list();
    return {
      workspaceId: ws.workspaceId,
      storageUsedBytes: st.totalBytes,
      storageQuotaBytes: entitlements ? entitlements.storageQuotaBytes : 0,
      fileCount: st.fileCount,
      versionCount: st.versionCount,
      deviceCount: devs.length,
      maxDevices: entitlements ? entitlements.maxDevices : 0,
    };
  }
}

module.exports = {
  DeviceRegistry,
  WorkspaceRegistry,
};
