/**
 * Zero-dependency DNS Provider adapters for DDNS (A/AAAA) and ACME DNS-01 (TXT).
 * 零第三方依赖 DNS 适配器：同时支撑内置 DDNS 与 ACME DNS-01 证书验证（支持 Cloudflare / 阿里云 / 腾讯云 DNSPod / Webhook）。
 */
'use strict';

const https = require('https');
const http = require('http');
const crypto = require('crypto');

class DnsProviderError extends Error {
  constructor(message) {
    super(message);
  }
}

function httpRequestJson(urlStr, options) {
  const opts = options || {};
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(urlStr);
    } catch (e) {
      reject(new DnsProviderError('Invalid DNS API URL: ' + urlStr));
      return;
    }
    const transport = parsed.protocol === 'http:' ? http : https;
    const req = transport.request(
      parsed,
      {
        method: opts.method || 'GET',
        headers: opts.headers || {},
        timeout: opts.timeoutMs || 15000,
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          let json = null;
          try {
            json = text === '' ? null : JSON.parse(text);
          } catch (e) {
            json = null;
          }
          resolve({ status: res.statusCode || 0, json, text });
        });
      }
    );
    req.on('timeout', () => {
      req.destroy(new DnsProviderError('DNS API request timed out'));
    });
    req.on('error', (err) => reject(err));
    if (opts.body !== undefined) {
      req.write(opts.body);
    }
    req.end();
  });
}

function splitDomainLabels(fqdn, zoneName) {
  const cleanFqdn = fqdn.replace(/\.$/, '').toLowerCase();
  const cleanZone = zoneName.replace(/\.$/, '').toLowerCase();
  if (cleanFqdn === cleanZone) {
    return { rr: '@', zone: cleanZone, fqdn: cleanFqdn };
  }
  const suffix = '.' + cleanZone;
  if (cleanFqdn.endsWith(suffix)) {
    return {
      rr: cleanFqdn.slice(0, cleanFqdn.length - suffix.length),
      zone: cleanZone,
      fqdn: cleanFqdn,
    };
  }
  return null;
}

const SECOND_LEVEL_SUFFIXES = new Set([
  'com.cn', 'net.cn', 'org.cn', 'gov.cn', 'edu.cn', 'ac.cn',
  'co.uk', 'org.uk', 'me.uk', 'co.jp', 'ne.jp', 'or.jp',
  'com.hk', 'com.tw', 'org.tw', 'com.au', 'net.au', 'org.au',
]);

function fallbackRootDomain(fqdn) {
  const parts = fqdn.replace(/\.$/, '').toLowerCase().split('.').filter(Boolean);
  if (parts.length < 2) {
    throw new DnsProviderError('Invalid domain: ' + fqdn);
  }
  if (parts.length === 2) {
    return { rr: '@', zone: parts.join('.'), fqdn: parts.join('.') };
  }
  const lastTwo = parts.slice(parts.length - 2).join('.');
  const zoneLen = SECOND_LEVEL_SUFFIXES.has(lastTwo) && parts.length >= 3 ? 3 : 2;
  if (parts.length === zoneLen) {
    return { rr: '@', zone: parts.join('.'), fqdn: parts.join('.') };
  }
  return {
    rr: parts.slice(0, parts.length - zoneLen).join('.'),
    zone: parts.slice(parts.length - zoneLen).join('.'),
    fqdn: parts.join('.'),
  };
}

// ---------------- 1. Cloudflare DNS v4 ----------------

async function cfResolveZone(fqdn, token) {
  const labels = fqdn.replace(/\.$/, '').toLowerCase().split('.').filter(Boolean);
  for (let i = 0; i <= labels.length - 2; i++) {
    const candidate = labels.slice(i).join('.');
    const res = await httpRequestJson(
      'https://api.cloudflare.com/client/v4/zones?name=' + encodeURIComponent(candidate),
      { headers: { Authorization: 'Bearer ' + token } }
    );
    if (res.status === 200 && res.json && res.json.success && Array.isArray(res.json.result) && res.json.result.length > 0) {
      return { id: res.json.result[0].id, name: res.json.result[0].name };
    }
  }
  throw new DnsProviderError('Cloudflare: 未找到域名 ' + fqdn + ' 对应的 Zone（检查 API Token Zone:Read/DNS:Edit 权限）');
}

async function cfUpsertRecord(fqdn, type, content, token, ttl = 120) {
  const zone = await cfResolveZone(fqdn, token);
  const name = fqdn.replace(/\.$/, '').toLowerCase();
  const baseUrl = 'https://api.cloudflare.com/client/v4/zones/' + encodeURIComponent(zone.id) + '/dns_records';
  const authHeaders = {
    Authorization: 'Bearer ' + token,
    'Content-Type': 'application/json',
  };

  if (type === 'TXT') {
    const createRes = await httpRequestJson(baseUrl, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ type: 'TXT', name, content, ttl }),
    });
    if (!createRes.json || !createRes.json.success) {
      throw new DnsProviderError('Cloudflare 创建 TXT 失败: ' + createRes.text);
    }
    return { provider: 'cloudflare', zoneId: zone.id, recordId: createRes.json.result.id };
  }

  const listRes = await httpRequestJson(
    baseUrl + '?type=' + encodeURIComponent(type) + '&name=' + encodeURIComponent(name),
    { headers: authHeaders }
  );
  const existing = listRes.json && Array.isArray(listRes.json.result) ? listRes.json.result[0] : null;
  const payload = JSON.stringify({ type, name, content, ttl, proxied: false });

  if (existing && existing.id) {
    if (existing.content === content) {
      return { provider: 'cloudflare', unchanged: true, recordId: existing.id };
    }
    const upd = await httpRequestJson(baseUrl + '/' + encodeURIComponent(existing.id), {
      method: 'PUT',
      headers: authHeaders,
      body: payload,
    });
    if (!upd.json || !upd.json.success) {
      throw new DnsProviderError('Cloudflare 更新记录失败: ' + upd.text);
    }
    return { provider: 'cloudflare', recordId: upd.json.result.id };
  }

  const created = await httpRequestJson(baseUrl, {
    method: 'POST',
    headers: authHeaders,
    body: payload,
  });
  if (!created.json || !created.json.success) {
    throw new DnsProviderError('Cloudflare 创建记录失败: ' + created.text);
  }
  return { provider: 'cloudflare', recordId: created.json.result.id };
}

async function cfDeleteRecord(handle, token) {
  if (!handle || !handle.zoneId || !handle.recordId) return;
  const url = 'https://api.cloudflare.com/client/v4/zones/' + encodeURIComponent(handle.zoneId)
    + '/dns_records/' + encodeURIComponent(handle.recordId);
  await httpRequestJson(url, {
    method: 'DELETE',
    headers: { Authorization: 'Bearer ' + token },
  });
}

// ---------------- 2. Aliyun DNS RPC Signature ----------------

function aliyunPercentEncode(str) {
  return encodeURIComponent(String(str))
    .replace(/!/g, '%21')
    .replace(/'/g, '%27')
    .replace(/\(/g, '%28')
    .replace(/\)/g, '%29')
    .replace(/\*/g, '%2A');
}

async function aliyunCall(action, params, keyId, keySecret) {
  const all = Object.assign({
    Action: action,
    Format: 'JSON',
    Version: '2015-01-09',
    AccessKeyId: keyId,
    SignatureMethod: 'HMAC-SHA1',
    Timestamp: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
    SignatureVersion: '1.0',
    SignatureNonce: crypto.randomBytes(12).toString('hex'),
  }, params || {});

  const sortedKeys = Object.keys(all).sort();
  const canonicalized = sortedKeys.map((k) => aliyunPercentEncode(k) + '=' + aliyunPercentEncode(all[k])).join('&');
  const stringToSign = 'GET&%2F&' + aliyunPercentEncode(canonicalized);
  const sig = crypto.createHmac('sha1', keySecret + '&').update(stringToSign).digest('base64');
  const url = 'https://alidns.aliyuncs.com/?' + canonicalized + '&Signature=' + aliyunPercentEncode(sig);

  const res = await httpRequestJson(url, { method: 'GET' });
  if (res.status !== 200 || (res.json && res.json.Code)) {
    const msg = res.json && res.json.Message ? res.json.Message : res.text;
    throw new DnsProviderError('Aliyun DNS 失败 (' + action + '): ' + msg);
  }
  return res.json;
}

async function aliyunResolveParts(fqdn, keyId, keySecret) {
  const list = await aliyunCall('DescribeDomains', { PageSize: 100 }, keyId, keySecret);
  const domains = list && list.Domains && Array.isArray(list.Domains.Domain) ? list.Domains.Domain : [];
  let best = null;
  for (const d of domains) {
    const split = splitDomainLabels(fqdn, d.DomainName || '');
    if (split && (!best || split.zone.length > best.zone.length)) {
      best = split;
    }
  }
  return best || fallbackRootDomain(fqdn);
}

async function aliyunUpsertRecord(fqdn, type, value, keyId, keySecret) {
  const { rr, zone, fqdn: cleanFqdn } = await aliyunResolveParts(fqdn, keyId, keySecret);
  if (type === 'TXT') {
    const added = await aliyunCall('AddDomainRecord', {
      DomainName: zone,
      RR: rr,
      Type: 'TXT',
      Value: value,
    }, keyId, keySecret);
    return { provider: 'aliyun', recordId: added.RecordId };
  }

  const existing = await aliyunCall('DescribeSubDomainRecords', {
    SubDomain: cleanFqdn,
    Type: type,
  }, keyId, keySecret);
  const rows = existing && existing.DomainRecords && Array.isArray(existing.DomainRecords.Record)
    ? existing.DomainRecords.Record : [];
  if (rows.length > 0) {
    if (rows[0].Value === value) {
      return { provider: 'aliyun', unchanged: true, recordId: rows[0].RecordId };
    }
    const upd = await aliyunCall('UpdateDomainRecord', {
      RecordId: rows[0].RecordId,
      RR: rr,
      Type: type,
      Value: value,
    }, keyId, keySecret);
    return { provider: 'aliyun', recordId: upd.RecordId };
  }
  const added = await aliyunCall('AddDomainRecord', {
    DomainName: zone,
    RR: rr,
    Type: type,
    Value: value,
  }, keyId, keySecret);
  return { provider: 'aliyun', recordId: added.RecordId };
}

async function aliyunDeleteRecord(handle, keyId, keySecret) {
  if (!handle || !handle.recordId) return;
  await aliyunCall('DeleteDomainRecord', { RecordId: handle.recordId }, keyId, keySecret);
}

// ---------------- 3. Tencent Cloud DNSPod (TC3-HMAC-SHA256) ----------------

function sha256Hex(str) {
  return crypto.createHash('sha256').update(str, 'utf8').digest('hex');
}

function hmacSha256(key, str, enc) {
  return crypto.createHmac('sha256', key).update(str, 'utf8').digest(enc);
}

async function tencentCall(action, payloadObj, secretId, secretKey) {
  const host = 'dnspod.tencentcloudapi.com';
  const service = 'dnspod';
  const timestamp = Math.floor(Date.now() / 1000);
  const date = new Date(timestamp * 1000).toISOString().slice(0, 10);
  const payload = JSON.stringify(payloadObj || {});

  const canonicalHeaders = 'content-type:application/json; charset=utf-8\nhost:' + host + '\n';
  const signedHeaders = 'content-type;host';
  const canonicalRequest = 'POST\n/\n\n' + canonicalHeaders + '\n' + signedHeaders + '\n' + sha256Hex(payload);
  const credentialScope = date + '/' + service + '/tc3_request';
  const stringToSign = 'TC3-HMAC-SHA256\n' + timestamp + '\n' + credentialScope + '\n' + sha256Hex(canonicalRequest);

  const secretDate = hmacSha256('TC3' + secretKey, date);
  const secretService = hmacSha256(secretDate, service);
  const secretSigning = hmacSha256(secretService, 'tc3_request');
  const signature = hmacSha256(secretSigning, stringToSign, 'hex');

  const auth = 'TC3-HMAC-SHA256 Credential=' + secretId + '/' + credentialScope
    + ', SignedHeaders=' + signedHeaders + ', Signature=' + signature;

  const res = await httpRequestJson('https://' + host + '/', {
    method: 'POST',
    headers: {
      Authorization: auth,
      'Content-Type': 'application/json; charset=utf-8',
      Host: host,
      'X-TC-Action': action,
      'X-TC-Timestamp': String(timestamp),
      'X-TC-Version': '2021-03-23',
    },
    body: payload,
  });

  if (res.status !== 200 || !res.json || !res.json.Response || res.json.Response.Error) {
    const err = res.json && res.json.Response && res.json.Response.Error
      ? res.json.Response.Error.Message : res.text;
    throw new DnsProviderError('Tencent DNSPod 失败 (' + action + '): ' + err);
  }
  return res.json.Response;
}

async function tencentResolveParts(fqdn, secretId, secretKey) {
  try {
    const resp = await tencentCall('DescribeDomainList', { Limit: 100 }, secretId, secretKey);
    const domains = resp && Array.isArray(resp.DomainList) ? resp.DomainList : [];
    let best = null;
    for (const d of domains) {
      const split = splitDomainLabels(fqdn, d.Name || '');
      if (split && (!best || split.zone.length > best.zone.length)) {
        best = split;
      }
    }
    if (best) return best;
  } catch (e) {
    // 账号无 DescribeDomainList 权限时回退公开后缀匹配
  }
  return fallbackRootDomain(fqdn);
}

async function tencentUpsertRecord(fqdn, type, value, secretId, secretKey) {
  const { rr, zone } = await tencentResolveParts(fqdn, secretId, secretKey);
  if (type === 'TXT') {
    const created = await tencentCall('CreateRecord', {
      Domain: zone,
      SubDomain: rr,
      RecordType: 'TXT',
      RecordLine: '默认',
      Value: value,
    }, secretId, secretKey);
    return { provider: 'tencent', zone, recordId: created.RecordId };
  }

  let list = [];
  try {
    const resp = await tencentCall('DescribeRecordList', {
      Domain: zone,
      Subdomain: rr,
      RecordType: type,
    }, secretId, secretKey);
    list = Array.isArray(resp.RecordList) ? resp.RecordList : [];
  } catch (e) {
    list = [];
  }

  if (list.length > 0) {
    if (list[0].Value === value) {
      return { provider: 'tencent', zone, unchanged: true, recordId: list[0].RecordId };
    }
    const mod = await tencentCall('ModifyRecord', {
      Domain: zone,
      SubDomain: rr,
      RecordType: type,
      RecordLine: list[0].Line || '默认',
      Value: value,
      RecordId: list[0].RecordId,
    }, secretId, secretKey);
    return { provider: 'tencent', zone, recordId: mod.RecordId };
  }

  const created = await tencentCall('CreateRecord', {
    Domain: zone,
    SubDomain: rr,
    RecordType: type,
    RecordLine: '默认',
    Value: value,
  }, secretId, secretKey);
  return { provider: 'tencent', zone, recordId: created.RecordId };
}

async function tencentDeleteRecord(handle, secretId, secretKey) {
  if (!handle || !handle.zone || !handle.recordId) return;
  await tencentCall('DeleteRecord', {
    Domain: handle.zone,
    RecordId: handle.recordId,
  }, secretId, secretKey);
}

// ---------------- Unified Dispatch ----------------

async function upsertDnsRecord(paConfig, fqdn, type, value) {
  const p = paConfig.dnsProvider;
  if (p === 'cloudflare') {
    if (!paConfig.dnsToken) throw new DnsProviderError('请先填写 Cloudflare API Token');
    return cfUpsertRecord(fqdn, type, value, paConfig.dnsToken);
  }
  if (p === 'aliyun') {
    if (!paConfig.dnsKeyId || !paConfig.dnsKeySecret) throw new DnsProviderError('请先填写阿里云 AccessKey ID 与 Secret');
    return aliyunUpsertRecord(fqdn, type, value, paConfig.dnsKeyId, paConfig.dnsKeySecret);
  }
  if (p === 'tencent') {
    if (!paConfig.dnsKeyId || !paConfig.dnsKeySecret) throw new DnsProviderError('请先填写腾讯云 SecretId 与 SecretKey');
    return tencentUpsertRecord(fqdn, type, value, paConfig.dnsKeyId, paConfig.dnsKeySecret);
  }
  if (p === 'webhook') {
    if (!paConfig.dnsToken) throw new DnsProviderError('请先填写 DDNS Webhook URL');
    const ipv4Val = type === 'A' ? value : '';
    const ipv6Val = type === 'AAAA' ? value : '';
    const targetUrl = paConfig.dnsToken
      .replace(/\{domain\}/g, encodeURIComponent(fqdn))
      .replace(/\{type\}/g, encodeURIComponent(type))
      .replace(/\{value\}/g, encodeURIComponent(value))
      .replace(/\{ip\}/g, encodeURIComponent(value))
      .replace(/\{ipv4\}/g, encodeURIComponent(ipv4Val))
      .replace(/\{ipv6\}/g, encodeURIComponent(ipv6Val));
    const res = await httpRequestJson(targetUrl, { method: 'GET' });
    if (res.status < 200 || res.status >= 300) {
      throw new DnsProviderError('Webhook 返回 HTTP ' + res.status);
    }
    return { provider: 'webhook' };
  }
  throw new DnsProviderError('不支持的 DNS 服务商: ' + p);
}

async function deleteDnsTxtRecord(paConfig, handle) {
  if (!handle) return;
  if (handle.provider === 'cloudflare' && paConfig.dnsToken) {
    await cfDeleteRecord(handle, paConfig.dnsToken);
  } else if (handle.provider === 'aliyun' && paConfig.dnsKeyId && paConfig.dnsKeySecret) {
    await aliyunDeleteRecord(handle, paConfig.dnsKeyId, paConfig.dnsKeySecret);
  } else if (handle.provider === 'tencent' && paConfig.dnsKeyId && paConfig.dnsKeySecret) {
    await tencentDeleteRecord(handle, paConfig.dnsKeyId, paConfig.dnsKeySecret);
  }
}

module.exports = {
  DnsProviderError,
  httpRequestJson,
  splitDomainLabels,
  fallbackRootDomain,
  upsertDnsRecord,
  deleteDnsTxtRecord,
};
