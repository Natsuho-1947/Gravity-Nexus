/**
 * Built-in DDNS engine (optional, disabled by default so existing DDNS-GO users never collide).
 * 内置 DDNS 模块：独立开关控制（默认关闭，已有 DDNS-GO 的用户无需启用）。
 */
'use strict';

const https = require('https');
const net = require('net');
const { upsertDnsRecord } = require('./dnsProviders');

function fetchText(urlStr, timeoutMs = 4500) {
  return new Promise((resolve, reject) => {
    const req = https.get(urlStr, { timeout: timeoutMs }, (res) => {
      if (res.statusCode < 200 || res.statusCode >= 300) {
        res.resume();
        reject(new Error('HTTP ' + res.statusCode));
        return;
      }
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve(Buffer.concat(chunks).toString('utf8').trim()));
    });
    req.on('timeout', () => req.destroy(new Error('IP lookup timeout')));
    req.on('error', reject);
  });
}

async function detectPublicIp(family) {
  const urls = family === 6
    ? ['https://api6.ipify.org', 'https://6.ident.me']
    : ['https://api4.ipify.org', 'https://4.ident.me'];
  const validator = family === 6 ? net.isIPv6 : net.isIPv4;

  let lastErr = null;
  for (const url of urls) {
    try {
      const candidate = await fetchText(url);
      if (validator(candidate)) {
        return candidate;
      }
    } catch (e) {
      lastErr = e;
    }
  }
  throw lastErr || new Error('Failed to detect public IPv' + family);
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
  if (!pa.domain) {
    throw new Error('请先配置公网域名后再运行内置 DDNS');
  }

  const results = [];
  const wantV4 = pa.ddns.recordType === 'A' || pa.ddns.recordType === 'BOTH';
  const wantV6 = pa.ddns.recordType === 'AAAA' || pa.ddns.recordType === 'BOTH';

  let nextV4 = pa.ddns.lastPublicIpv4;
  let nextV6 = pa.ddns.lastPublicIpv6;

  if (wantV4) {
    const ip4 = opts.mockIpv4 || await detectPublicIp(4);
    const r = await upsertDnsRecord(pa, pa.domain, 'A', ip4);
    nextV4 = ip4;
    results.push('IPv4=' + ip4 + (r.unchanged ? '(未变)' : '(已更新)'));
  }

  if (wantV6) {
    const ip6 = opts.mockIpv6 || await detectPublicIp(6);
    const r = await upsertDnsRecord(pa, pa.domain, 'AAAA', ip6);
    nextV6 = ip6;
    results.push('IPv6=' + ip6 + (r.unchanged ? '(未变)' : '(已更新)'));
  }

  const nowIso = new Date().toISOString();
  const statusMsg = 'DDNS 同步成功：' + results.join(' · ');
  configStore.update({
    publicAccess: {
      ddns: {
        lastPublicIpv4: nextV4,
        lastPublicIpv6: nextV6,
        lastUpdatedAt: nowIso,
        lastStatus: statusMsg,
      },
    },
  });

  return { skipped: false, ipv4: nextV4, ipv6: nextV6, status: statusMsg };
}

class DdnsScheduler {
  constructor(configStore) {
    this.configStore = configStore;
    this.timer = null;
    this.inFlight = false;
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
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }

  triggerSafe() {
    if (this.inFlight) return;
    this.inFlight = true;
    runDdnsOnce(this.configStore)
      .catch((err) => {
        const msg = 'DDNS 失败：' + (err && err.message ? err.message : String(err));
        try {
          this.configStore.update({
            publicAccess: { ddns: { lastStatus: msg, lastUpdatedAt: new Date().toISOString() } },
          });
        } catch (e) {
          // Ignore persistence error in background loop.
        }
      })
      .finally(() => {
        this.inFlight = false;
      });
  }
}

module.exports = {
  detectPublicIp,
  runDdnsOnce,
  DdnsScheduler,
};
