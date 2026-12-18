/**
 * Built-in DDNS engine replacing standalone DDNS-GO when enabled.
 * 内置 DDNS 引擎：国内优先公网 IP 探测、本机网卡公网 IPv6 兜底、IP 变化短路缓存、
 * 多域名批量同步、休眠唤醒漂移检测与开机断网退避重试。
 */
'use strict';

const http = require('http');
const https = require('https');
const net = require('net');
const os = require('os');
const { upsertDnsRecord } = require('./dnsProviders');

const DEFAULT_RECONCILE_MS = 30 * 60 * 1000;
const DOMESTIC_IPV4_URLS = [
  'https://4.ipw.cn',
  'https://myip.ipip.net/s',
  'http://ddns.oray.com/checkip',
];
const GLOBAL_IPV4_URLS = [
  'https://api4.ipify.org',
  'https://4.ident.me',
];
const DOMESTIC_IPV6_URLS = [
  'https://6.ipw.cn',
  'https://speed.neu6.edu.cn/getIP.php',
];
const GLOBAL_IPV6_URLS = [
  'https://api6.ipify.org',
  'https://6.ident.me',
];

function isPublicIp(ip, family) {
  if (typeof ip !== 'string' || ip === '') return false;
  if (family === 4) {
    if (!net.isIPv4(ip)) return false;
    const parts = ip.split('.').map(Number);
    const a = parts[0];
    const b = parts[1];
    if (a === 0 || a === 10 || a === 127) return false;
    if (a === 169 && b === 254) return false;
    if (a === 172 && b >= 16 && b <= 31) return false;
    if (a === 192 && b === 168) return false;
    if (a >= 224) return false;
    return true;
  }
  if (family === 6) {
    if (!net.isIPv6(ip)) return false;
    const clean = ip.split('%')[0].toLowerCase();
    if (clean === '::' || clean === '::1' || clean.startsWith('::ffff:')) return false;
    const firstPart = clean.split(':')[0];
    if (!firstPart) return false;
    const first = parseInt(firstPart, 16);
    if (!Number.isFinite(first)) return false;
    if ((first & 0xffc0) === 0xfe80) return false; // Link-local fe80::/10
    if ((first & 0xfe00) === 0xfc00) return false; // ULA fc00::/7
    if ((first & 0xff00) === 0xff00) return false; // Multicast ff00::/8
    return (first & 0xe000) === 0x2000; // Global Unicast 2000::/3
  }
  return false;
}

function extractPublicIp(text, family) {
  if (typeof text !== 'string' || text.trim() === '') return '';
  const trimmed = text.trim();
  if (isPublicIp(trimmed, family)) {
    return trimmed;
  }
  const regex = family === 6
    ? /[0-9a-fA-F:]{3,39}/g
    : /\b(?:\d{1,3}\.){3}\d{1,3}\b/g;
  const matches = trimmed.match(regex) || [];
  for (const cand of matches) {
    if (family === 6 && cand.split(':').length < 3) continue;
    if (isPublicIp(cand, family)) {
      return cand;
    }
  }
  return '';
}

function detectLocalPublicIpv6() {
  const ifaces = os.networkInterfaces();
  const names = Object.keys(ifaces).filter((name) => {
    const low = name.toLowerCase();
    return !low.startsWith('lo')
      && !low.startsWith('utun')
      && !low.startsWith('tun')
      && !low.startsWith('tap')
      && !low.startsWith('ppp')
      && !low.startsWith('awdl')
      && !low.startsWith('llw')
      && !low.startsWith('anpi')
      && !low.startsWith('gif')
      && !low.startsWith('stf')
      && !low.startsWith('bridge');
  });
  names.sort((a, b) => {
    const score = (n) => (n.startsWith('en') || n.startsWith('eth') || n.startsWith('wlan') ? 0 : 1);
    return score(a) - score(b);
  });

  for (const name of names) {
    const list = ifaces[name] || [];
    for (const info of list) {
      if (info && info.family === 'IPv6' && !info.internal && isPublicIp(info.address, 6)) {
        return info.address.split('%')[0];
      }
    }
  }
  return '';
}

function fetchText(urlStr, timeoutMs = 2800) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(urlStr);
    } catch (e) {
      reject(new Error('Invalid IP lookup URL: ' + urlStr));
      return;
    }
    const transport = parsed.protocol === 'http:' ? http : https;
    const req = transport.get(
      parsed,
      {
        timeout: timeoutMs,
        headers: { 'User-Agent': 'GNX-Lucky-DDNS/1.0' },
      },
      (res) => {
        if (res.statusCode < 200 || res.statusCode >= 300) {
          res.resume();
          reject(new Error('HTTP ' + res.statusCode));
          return;
        }
        const chunks = [];
        let bytes = 0;
        res.on('data', (c) => {
          bytes += c.length;
          if (bytes <= 16384) chunks.push(c);
        });
        res.on('end', () => resolve(Buffer.concat(chunks).toString('utf8').trim()));
      }
    );
    req.on('timeout', () => req.destroy(new Error('IP lookup timeout')));
    req.on('error', reject);
  });
}

function raceFirstPublicIp(urls, family, timeoutMs) {
  return new Promise((resolve, reject) => {
    if (!urls || urls.length === 0) {
      reject(new Error('No lookup URLs'));
      return;
    }
    let settled = false;
    let remaining = urls.length;
    let lastErr = null;
    for (const url of urls) {
      fetchText(url, timeoutMs)
        .then((text) => {
          const ip = extractPublicIp(text, family);
          if (!ip) {
            throw new Error('Invalid public IP response from ' + url);
          }
          if (!settled) {
            settled = true;
            resolve(ip);
          }
        })
        .catch((err) => {
          lastErr = err;
          remaining -= 1;
          if (remaining === 0 && !settled) {
            reject(lastErr || new Error('Failed to detect public IPv' + family));
          }
        });
    }
  });
}

async function detectPublicIp(family, customUrl = '') {
  if (customUrl) {
    const text = await fetchText(customUrl, 3500);
    const customIp = extractPublicIp(text, family);
    if (customIp) return customIp;
    throw new Error('自定义 IP 接口未返回合法公网 IPv' + family);
  }

  const domestic = family === 6 ? DOMESTIC_IPV6_URLS : DOMESTIC_IPV4_URLS;
  const fallback = family === 6 ? GLOBAL_IPV6_URLS : GLOBAL_IPV4_URLS;

  try {
    return await raceFirstPublicIp(domestic, family, 2500);
  } catch (domErr) {
    if (family === 6) {
      const nicV6 = detectLocalPublicIpv6();
      if (nicV6) return nicV6;
    }
    try {
      return await raceFirstPublicIp(fallback, family, 3000);
    } catch (fbErr) {
      throw fbErr || domErr || new Error('Failed to detect public IPv' + family);
    }
  }
}

function normalizeDomainList(pa) {
  const out = [];
  const seen = new Set();
  const add = (raw) => {
    const clean = typeof raw === 'string' ? raw.trim().toLowerCase().replace(/\.$/, '') : '';
    if (clean && !seen.has(clean)) {
      seen.add(clean);
      out.push(clean);
    }
  };
  add(pa.domain);
  if (pa.ddns && Array.isArray(pa.ddns.extraDomains)) {
    for (const d of pa.ddns.extraDomains) {
      add(d);
    }
  }
  return out;
}

async function runDdnsOnce(configStore, options) {
  const opts = options || {};
  const cfg = configStore.load();
  const pa = cfg.publicAccess;

  if (!pa.enabled) {
    return { skipped: true, reason: 'public_access_disabled' };
  }
  if (!pa.ddns.enabled && !opts.force) {
    return { skipped: true, reason: 'ddns_disabled' };
  }

  const domains = normalizeDomainList(pa);
  if (domains.length === 0) {
    throw new Error('请先配置公网域名后再运行内置 DDNS');
  }

  const wantV4 = pa.ddns.recordType === 'A' || pa.ddns.recordType === 'BOTH';
  const wantV6 = pa.ddns.recordType === 'AAAA' || pa.ddns.recordType === 'BOTH';
  const upsertFn = typeof opts.upsertFn === 'function' ? opts.upsertFn : upsertDnsRecord;

  let ip4 = '';
  let ip6 = '';
  let v4Err = null;
  let v6Err = null;

  if (wantV4) {
    try {
      ip4 = opts.mockIpv4 || await detectPublicIp(4, pa.ddns.customIp4Url || '');
    } catch (e) {
      v4Err = e;
      if (!wantV6) throw e;
    }
  }

  if (wantV6) {
    try {
      ip6 = opts.mockIpv6 || await detectPublicIp(6, pa.ddns.customIp6Url || '');
    } catch (e) {
      v6Err = e;
      if (!wantV4 || !ip4) {
        throw (v4Err && !wantV6 ? v4Err : e);
      }
    }
  }

  if (!ip4 && !ip6) {
    throw v4Err || v6Err || new Error('未检测到可用公网 IP');
  }

  const targetSig = JSON.stringify({
    domains,
    provider: pa.dnsProvider,
    recordType: pa.ddns.recordType,
  });
  const reconcileMs = Number.isFinite(opts.reconcileMs) ? opts.reconcileMs : DEFAULT_RECONCILE_MS;
  const lastSyncMs = pa.ddns.lastDnsSyncAt ? Date.parse(pa.ddns.lastDnsSyncAt) : 0;
  const cacheFresh = pa.ddns.lastSyncedTarget === targetSig
    && Number.isFinite(lastSyncMs)
    && lastSyncMs > 0
    && (Date.now() - lastSyncMs) < reconcileMs;

  const v4Unchanged = !wantV4 || (!ip4 && v4Err) || (ip4 !== '' && ip4 === pa.ddns.lastPublicIpv4);
  const v6Unchanged = !wantV6 || (!ip6 && v6Err) || (ip6 !== '' && ip6 === pa.ddns.lastPublicIpv6);

  if (!opts.force && cacheFresh && v4Unchanged && v6Unchanged) {
    const cacheNotes = [];
    if (ip4) cacheNotes.push('IPv4=' + ip4 + '(未变)');
    if (ip6) cacheNotes.push('IPv6=' + ip6 + '(未变)');
    if (wantV6 && !ip6) cacheNotes.push('IPv6=无公网地址(跳过)');
    const nowIso = new Date().toISOString();
    const statusMsg = 'DDNS 正常（本地校验未变）：' + cacheNotes.join(' · ');
    configStore.update({
      publicAccess: {
        ddns: {
          lastUpdatedAt: nowIso,
          lastStatus: statusMsg,
        },
      },
    });
    return {
      skipped: false,
      unchangedLocal: true,
      ipv4: pa.ddns.lastPublicIpv4,
      ipv6: pa.ddns.lastPublicIpv6,
      status: statusMsg,
    };
  }

  const results = [];
  if (ip4) {
    let anyUpdated = false;
    for (const d of domains) {
      const r = await upsertFn(pa, d, 'A', ip4);
      if (!r || !r.unchanged) anyUpdated = true;
    }
    results.push('IPv4=' + ip4 + (anyUpdated ? '(已更新)' : '(未变)'));
  } else if (wantV4 && v4Err) {
    results.push('IPv4=未获取(跳过)');
  }

  if (ip6) {
    let anyUpdated = false;
    for (const d of domains) {
      const r = await upsertFn(pa, d, 'AAAA', ip6);
      if (!r || !r.unchanged) anyUpdated = true;
    }
    results.push('IPv6=' + ip6 + (anyUpdated ? '(已更新)' : '(未变)'));
  } else if (wantV6 && v6Err) {
    results.push('IPv6=无公网地址(跳过)');
  }

  const nextV4 = ip4 || pa.ddns.lastPublicIpv4;
  const nextV6 = ip6 || (wantV6 ? '' : pa.ddns.lastPublicIpv6);
  const nowIso = new Date().toISOString();
  const domainSuffix = domains.length > 1 ? '（' + domains.length + ' 个域名）' : '';
  const statusMsg = 'DDNS 同步成功' + domainSuffix + '：' + results.join(' · ');

  configStore.update({
    publicAccess: {
      ddns: {
        lastSyncedTarget: targetSig,
        lastDnsSyncAt: nowIso,
        lastPublicIpv4: nextV4,
        lastPublicIpv6: nextV6,
        lastUpdatedAt: nowIso,
        lastStatus: statusMsg,
      },
    },
  });

  return {
    skipped: false,
    unchangedLocal: false,
    domains,
    ipv4: nextV4,
    ipv6: nextV6,
    status: statusMsg,
  };
}

class DdnsScheduler {
  constructor(configStore) {
    this.configStore = configStore;
    this.timer = null;
    this.retryTimer = null;
    this.wakeTimer = null;
    this.inFlight = false;
    this.consecutiveErrors = 0;
    this.lastWallMs = Date.now();
  }

  restart() {
    this.stop();
    const cfg = this.configStore.load();
    if (!cfg.publicAccess.enabled || !cfg.publicAccess.ddns.enabled) {
      return;
    }
    const intervalMs = Math.max(60, cfg.publicAccess.ddns.intervalSec) * 1000;
    this.timer = setInterval(() => {
      this.triggerSafe();
    }, intervalMs);
    if (this.timer.unref) {
      this.timer.unref();
    }

    // Detect macOS/Linux sleep wake-up via wall-clock jump >= 45s.
    this.lastWallMs = Date.now();
    this.wakeTimer = setInterval(() => {
      const now = Date.now();
      const elapsed = now - this.lastWallMs;
      this.lastWallMs = now;
      if (elapsed >= 45000) {
        this.triggerSafe();
      }
    }, 15000);
    if (this.wakeTimer.unref) {
      this.wakeTimer.unref();
    }
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
    if (this.retryTimer) {
      clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
    if (this.wakeTimer) {
      clearInterval(this.wakeTimer);
      this.wakeTimer = null;
    }
    this.consecutiveErrors = 0;
  }

  triggerSafe() {
    if (this.inFlight) return;
    if (this.retryTimer) {
      clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
    this.inFlight = true;
    runDdnsOnce(this.configStore)
      .then(() => {
        this.consecutiveErrors = 0;
      })
      .catch((err) => {
        const msg = 'DDNS 失败：' + (err && err.message ? err.message : String(err));
        try {
          this.configStore.update({
            publicAccess: { ddns: { lastStatus: msg, lastUpdatedAt: new Date().toISOString() } },
          });
        } catch (e) {
          // Ignore persistence error in background loop.
        }
        this.consecutiveErrors += 1;
        if (this.timer && this.consecutiveErrors <= 3) {
          const delayMs = Math.min(60, 15 * this.consecutiveErrors) * 1000;
          this.retryTimer = setTimeout(() => {
            this.retryTimer = null;
            this.triggerSafe();
          }, delayMs);
          if (this.retryTimer.unref) {
            this.retryTimer.unref();
          }
        }
      })
      .finally(() => {
        this.inFlight = false;
      });
  }
}

module.exports = {
  isPublicIp,
  extractPublicIp,
  detectLocalPublicIpv6,
  detectPublicIp,
  normalizeDomainList,
  runDdnsOnce,
  DdnsScheduler,
};
