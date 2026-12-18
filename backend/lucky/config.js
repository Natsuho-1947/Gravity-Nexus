/**
 * Built-in Lucky network configuration store (LAN vs Public HTTPS + optional DDNS).
 * 内置 Lucky 网络配置中心：支持局域网极简模式、高位端口原生 HTTPS、DNS-01 自动证书与独立 DDNS 开关。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

const DEFAULT_LAN_PORT = 8765;
const DEFAULT_HTTPS_PORT = 18443;
const DEFAULT_PLACEHOLDER_TOKEN = 'gnx-dev-token';

function defaultConfig() {
  return {
    lanPort: DEFAULT_LAN_PORT,
    authToken: '',
    publicAccess: {
      enabled: false,
      domain: '',
      httpsPort: DEFAULT_HTTPS_PORT,
      tlsMode: 'acme_dns01', // 'acme_dns01' | 'custom_pem'
      customCertPath: '',
      customKeyPath: '',
      acmeEmail: '',
      acmeDirectory: 'letsencrypt', // 'letsencrypt' | 'letsencrypt_staging'
      dnsProvider: 'cloudflare', // 'cloudflare' | 'aliyun' | 'tencent' | 'webhook'
      dnsToken: '',
      dnsKeyId: '',
      dnsKeySecret: '',
      ddns: {
        enabled: false, // 独立开关，默认关闭；已使用 DDNS-GO 的用户无需打开
        recordType: 'A', // 'A' | 'AAAA' | 'BOTH'
        intervalSec: 300,
        extraDomains: [],
        customIp4Url: '',
        customIp6Url: '',
        lastSyncedTarget: '',
        lastDnsSyncAt: '',
        lastPublicIpv4: '',
        lastPublicIpv6: '',
        lastUpdatedAt: '',
        lastStatus: '',
      },
      certStatus: {
        issuedDomain: '',
        expiresAt: '',
        lastRenewAt: '',
        lastStatus: '',
      },
    },
  };
}

function clampPort(v, fallback) {
  const n = Number(v);
  if (!Number.isInteger(n) || n < 1 || n > 65535) {
    return fallback;
  }
  return n;
}

function cleanStr(v, maxLen = 256) {
  if (typeof v !== 'string') {
    return '';
  }
  return v.trim().slice(0, maxLen);
}

function normalizeConfig(raw) {
  const base = defaultConfig();
  const src = raw && typeof raw === 'object' ? raw : {};
  base.lanPort = clampPort(src.lanPort, DEFAULT_LAN_PORT);
  base.authToken = cleanStr(src.authToken, 256);

  const pa = src.publicAccess && typeof src.publicAccess === 'object' ? src.publicAccess : {};
  base.publicAccess.enabled = pa.enabled === true;
  base.publicAccess.domain = cleanStr(pa.domain, 253).toLowerCase();
  base.publicAccess.httpsPort = clampPort(pa.httpsPort, DEFAULT_HTTPS_PORT);
  base.publicAccess.tlsMode = pa.tlsMode === 'custom_pem' ? 'custom_pem' : 'acme_dns01';
  base.publicAccess.customCertPath = cleanStr(pa.customCertPath, 1024);
  base.publicAccess.customKeyPath = cleanStr(pa.customKeyPath, 1024);
  base.publicAccess.acmeEmail = cleanStr(pa.acmeEmail, 254);
  base.publicAccess.acmeDirectory = pa.acmeDirectory === 'letsencrypt_staging'
    ? 'letsencrypt_staging' : 'letsencrypt';
  if (['cloudflare', 'aliyun', 'tencent', 'webhook'].includes(pa.dnsProvider)) {
    base.publicAccess.dnsProvider = pa.dnsProvider;
  }
  base.publicAccess.dnsToken = cleanStr(pa.dnsToken, 512);
  base.publicAccess.dnsKeyId = cleanStr(pa.dnsKeyId, 256);
  base.publicAccess.dnsKeySecret = cleanStr(pa.dnsKeySecret, 512);

  const ddns = pa.ddns && typeof pa.ddns === 'object' ? pa.ddns : {};
  base.publicAccess.ddns.enabled = ddns.enabled === true;
  base.publicAccess.ddns.recordType = ['A', 'AAAA', 'BOTH'].includes(ddns.recordType) ? ddns.recordType : 'A';
  const iv = Number(ddns.intervalSec);
  base.publicAccess.ddns.intervalSec = Number.isFinite(iv)
    ? Math.max(60, Math.min(86400, Math.round(iv))) : 300;
  base.publicAccess.ddns.extraDomains = Array.isArray(ddns.extraDomains)
    ? ddns.extraDomains.map((d) => cleanStr(d, 253).toLowerCase()).filter(Boolean).slice(0, 32)
    : [];
  base.publicAccess.ddns.customIp4Url = cleanStr(ddns.customIp4Url, 512);
  base.publicAccess.ddns.customIp6Url = cleanStr(ddns.customIp6Url, 512);
  base.publicAccess.ddns.lastSyncedTarget = cleanStr(ddns.lastSyncedTarget, 1024);
  base.publicAccess.ddns.lastDnsSyncAt = cleanStr(ddns.lastDnsSyncAt, 64);
  base.publicAccess.ddns.lastPublicIpv4 = cleanStr(ddns.lastPublicIpv4, 64);
  base.publicAccess.ddns.lastPublicIpv6 = cleanStr(ddns.lastPublicIpv6, 128);
  base.publicAccess.ddns.lastUpdatedAt = cleanStr(ddns.lastUpdatedAt, 64);
  base.publicAccess.ddns.lastStatus = cleanStr(ddns.lastStatus, 256);

  const cs = pa.certStatus && typeof pa.certStatus === 'object' ? pa.certStatus : {};
  base.publicAccess.certStatus.issuedDomain = cleanStr(cs.issuedDomain, 253);
  base.publicAccess.certStatus.expiresAt = cleanStr(cs.expiresAt, 64);
  base.publicAccess.certStatus.lastRenewAt = cleanStr(cs.lastRenewAt, 64);
  base.publicAccess.certStatus.lastStatus = cleanStr(cs.lastStatus, 256);

  return base;
}

function generateStrongToken() {
  return 'gnx_' + crypto.randomBytes(24).toString('base64url');
}

function writeFileAtomic(filePath, content) {
  const dir = path.dirname(filePath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  const tmp = filePath + '.tmp';
  fs.writeFileSync(tmp, content, { encoding: 'utf8', mode: 0o600 });
  fs.renameSync(tmp, filePath);
}

function detectLanAddresses(lanPort) {
  const out = [];
  const ifaces = os.networkInterfaces();
  for (const name of Object.keys(ifaces)) {
    const list = ifaces[name] || [];
    for (const info of list) {
      if (info.family === 'IPv4' && !info.internal && info.address) {
        out.push('http://' + info.address + ':' + String(lanPort));
      }
    }
  }
  return out;
}

class NetworkConfigStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.filePath = opts.configFile && opts.configFile !== ''
      ? opts.configFile
      : path.join(this.dataDir, 'network_config.json');
    this.certsDir = path.join(this.dataDir, 'certs');
    this.config = this.load();
  }

  load() {
    try {
      const raw = fs.readFileSync(this.filePath, 'utf8');
      this.config = normalizeConfig(JSON.parse(raw));
    } catch (e) {
      this.config = defaultConfig();
    }
    return this.config;
  }

  save(nextConfig) {
    const normalized = normalizeConfig(nextConfig);
    this.config = normalized;
    writeFileAtomic(this.filePath, JSON.stringify(normalized, null, 2));
    return this.config;
  }

  update(patch) {
    const current = JSON.parse(JSON.stringify(this.load()));
    const src = patch && typeof patch === 'object' ? patch : {};
    if (src.lanPort !== undefined) current.lanPort = src.lanPort;
    if (typeof src.authToken === 'string') current.authToken = src.authToken;
    if (src.publicAccess && typeof src.publicAccess === 'object') {
      const pa = src.publicAccess;
      const keys = ['enabled', 'domain', 'httpsPort', 'tlsMode', 'customCertPath', 'customKeyPath',
        'acmeEmail', 'acmeDirectory', 'dnsProvider', 'dnsToken', 'dnsKeyId', 'dnsKeySecret'];
      for (const k of keys) {
        if (pa[k] !== undefined) {
          // Preserve stored secret if caller leaves empty sentinel with keepSecrets=true
          if ((k === 'dnsToken' || k === 'dnsKeySecret') && pa[k] === '' && src.keepExistingSecrets) {
            continue;
          }
          current.publicAccess[k] = pa[k];
        }
      }
      if (pa.ddns && typeof pa.ddns === 'object') {
        const ddnsKeys = ['enabled', 'recordType', 'intervalSec', 'extraDomains', 'customIp4Url',
          'customIp6Url', 'lastSyncedTarget', 'lastDnsSyncAt', 'lastPublicIpv4', 'lastPublicIpv6',
          'lastUpdatedAt', 'lastStatus'];
        for (const k of ddnsKeys) {
          if (pa.ddns[k] !== undefined) {
            if ((k === 'lastPublicIpv4' || k === 'lastPublicIpv6' || k === 'lastUpdatedAt'
              || k === 'lastStatus' || k === 'lastSyncedTarget' || k === 'lastDnsSyncAt')
              && pa.ddns[k] === '' && current.publicAccess.ddns[k]) {
              continue;
            }
            current.publicAccess.ddns[k] = pa.ddns[k];
          }
        }
      }
      if (pa.certStatus && typeof pa.certStatus === 'object') {
        Object.assign(current.publicAccess.certStatus, pa.certStatus);
      }
    }
    return this.save(current);
  }

  effectiveToken() {
    const envTok = cleanStr(process.env.GNX_TOKEN, 256);
    if (envTok !== '') {
      return envTok;
    }
    if (this.config.authToken !== '') {
      return this.config.authToken;
    }
    return DEFAULT_PLACEHOLDER_TOKEN;
  }

  effectiveLanPort() {
    const envPort = Number(process.env.GNX_PORT);
    if (Number.isInteger(envPort) && envPort > 0 && envPort <= 65535) {
      return envPort;
    }
    return this.config.lanPort || DEFAULT_LAN_PORT;
  }

  redactedView() {
    const c = JSON.parse(JSON.stringify(this.load()));
    const hasDnsToken = c.publicAccess.dnsToken !== '';
    const hasDnsKeySecret = c.publicAccess.dnsKeySecret !== '';
    c.publicAccess.dnsToken = '';
    c.publicAccess.dnsKeySecret = '';
    c.publicAccess.hasDnsToken = hasDnsToken;
    c.publicAccess.hasDnsKeySecret = hasDnsKeySecret;
    c.hasCustomToken = this.effectiveToken() !== DEFAULT_PLACEHOLDER_TOKEN;
    c.authToken = '';
    return c;
  }
}

module.exports = {
  DEFAULT_LAN_PORT,
  DEFAULT_HTTPS_PORT,
  DEFAULT_PLACEHOLDER_TOKEN,
  NetworkConfigStore,
  normalizeConfig,
  generateStrongToken,
  detectLanAddresses,
};
