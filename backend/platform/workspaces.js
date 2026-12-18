/**
 * Multi-workspace storage/clipboard/device/token-usage isolation registry.
 * 多工作空间隔离注册表：
 * - 'default' 工作空间原地复用 DATA_DIR/files-root 与 DATA_DIR/clipboard.json，兼容已有单机数据；
 * - 独立租户按 DATA_DIR/workspaces/<workspaceId>/ 隔离文件、剪贴板、活跃设备与月度 AI Token 计量。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { FileStore } = require('../storage/store');
const { ClipboardStore } = require('../clipboard/store');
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

class UsageLedger {
  constructor(filePath) {
    this.filePath = filePath;
    this.months = {};
    this.load();
  }

  load() {
    const parsed = readJsonSafe(this.filePath, null);
    this.months = parsed && parsed.months && typeof parsed.months === 'object' ? parsed.months : {};
  }

  save() {
    writeJsonAtomic(this.filePath, { months: this.months });
  }

  static currentMonthKey(now = new Date()) {
    return now.toISOString().slice(0, 7);
  }

  summary(monthKey = UsageLedger.currentMonthKey()) {
    const row = this.months[monthKey] || {};
    return {
      month: monthKey,
      promptTokens: Number(row.promptTokens) || 0,
      completionTokens: Number(row.completionTokens) || 0,
      totalTokens: Number(row.totalTokens) || 0,
      requests: Number(row.requests) || 0,
    };
  }

  checkAgentAllowance(monthlyLimit, monthKey = UsageLedger.currentMonthKey()) {
    if (!(monthlyLimit > 0)) {
      return;
    }
    const cur = this.summary(monthKey);
    if (cur.totalTokens >= monthlyLimit) {
      throw new EntitlementError(
        402,
        'AGENT_QUOTA_EXCEEDED',
        'Monthly GNX Agent token quota (' + monthlyLimit + ') exceeded; upgrade plan or use BYOK/OpenClaw.'
      );
    }
  }

  recordAgentUsage(tokens, monthKey = UsageLedger.currentMonthKey()) {
    const t = tokens && typeof tokens === 'object' ? tokens : {};
    const prompt = Math.max(0, Math.floor(Number(t.promptTokens) || 0));
    const completion = Math.max(0, Math.floor(Number(t.completionTokens) || 0));
    const total = Math.max(prompt + completion, Math.floor(Number(t.totalTokens) || 0));
    const prev = this.summary(monthKey);
    this.months[monthKey] = {
      promptTokens: prev.promptTokens + prompt,
      completionTokens: prev.completionTokens + completion,
      totalTokens: prev.totalTokens + total,
      requests: prev.requests + 1,
    };
    this.save();
    return this.months[monthKey];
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
      const devices = new DeviceRegistry(path.join(metaDir, 'devices.json'));
      const usage = new UsageLedger(path.join(metaDir, 'usage.json'));
      rec = {
        workspaceId: wid,
        metaDir,
        fileStore,
        clipboardStore,
        devices,
        usage,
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

  usageSummary(workspaceId, entitlements) {
    const ws = this.getWorkspace(workspaceId, entitlements);
    const st = ws.fileStore.stats();
    const ai = ws.usage.summary();
    const devs = ws.devices.list();
    return {
      workspaceId: ws.workspaceId,
      storageUsedBytes: st.totalBytes,
      storageQuotaBytes: entitlements ? entitlements.storageQuotaBytes : 0,
      fileCount: st.fileCount,
      versionCount: st.versionCount,
      deviceCount: devs.length,
      maxDevices: entitlements ? entitlements.maxDevices : 0,
      agentMonth: ai.month,
      agentTokensUsed: ai.totalTokens,
      agentTokensQuota: entitlements ? entitlements.monthlyAgentTokens : 0,
      agentRequests: ai.requests,
    };
  }
}

module.exports = {
  DeviceRegistry,
  UsageLedger,
  WorkspaceRegistry,
};
