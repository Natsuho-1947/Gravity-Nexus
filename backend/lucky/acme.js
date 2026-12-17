/**
 * Zero-dependency TLS Certificate loader + RFC 8555 ACME v2 DNS-01 manager.
 * 零依赖 TLS 证书与 ACME v2 (DNS-01) 自动签发/续期模块：无需 80/443 端口即可拿正规 HTTPS 证书。
 */
'use strict';

const fs = require('fs');
const path = require('path');
const https = require('https');
const crypto = require('crypto');
const dns = require('dns').promises;
const { execFileSync } = require('child_process');
const { upsertDnsRecord, deleteDnsTxtRecord } = require('./dnsProviders');

const ACME_PROD_DIR = 'https://acme-v02.api.letsencrypt.org/directory';
const ACME_STAGING_DIR = 'https://acme-staging-v02.api.letsencrypt.org/directory';
const RENEW_BEFORE_MS = 25 * 24 * 60 * 60 * 1000;

function base64Url(buf) {
  return Buffer.from(buf)
    .toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

function jwkThumbprint(jwk) {
  // RFC 7638 canonical member order for EC P-256: crv, kty, x, y
  const ordered = JSON.stringify({
    crv: jwk.crv,
    kty: jwk.kty,
    x: jwk.x,
    y: jwk.y,
  });
  return base64Url(crypto.createHash('sha256').update(ordered, 'utf8').digest());
}

function signJws(url, payloadObj, privateKey, jwk, nonce, kid) {
  const prot = {
    alg: 'ES256',
    nonce: nonce,
    url: url,
  };
  if (kid) {
    prot.kid = kid;
  } else {
    prot.jwk = { kty: jwk.kty, crv: jwk.crv, x: jwk.x, y: jwk.y };
  }
  const protectedB64 = base64Url(JSON.stringify(prot));
  const payloadB64 = payloadObj === null ? '' : base64Url(JSON.stringify(payloadObj));
  const signingInput = protectedB64 + '.' + payloadB64;
  const sig = crypto.sign('sha256', Buffer.from(signingInput, 'utf8'), {
    key: privateKey,
    dsaEncoding: 'ieee-p1363',
  });
  return JSON.stringify({
    protected: protectedB64,
    payload: payloadB64,
    signature: base64Url(sig),
  });
}

function acmeHttp(method, urlStr, body, contentType) {
  return new Promise((resolve, reject) => {
    const parsed = new URL(urlStr);
    const headers = { 'User-Agent': 'GravityNexus-ACME/1.0' };
    if (body !== undefined && body !== null) {
      headers['Content-Type'] = contentType || 'application/jose+json';
      headers['Content-Length'] = Buffer.byteLength(body);
    }
    const req = https.request(parsed, { method, headers, timeout: 20000 }, (res) => {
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
        resolve({ status: res.statusCode || 0, headers: res.headers, json, text });
      });
    });
    req.on('timeout', () => req.destroy(new Error('ACME request timeout')));
    req.on('error', reject);
    if (body !== undefined && body !== null) {
      req.write(body);
    }
    req.end();
  });
}

function loadOrCreateAccountKey(certsDir) {
  const accPath = path.join(certsDir, 'account.jwk.json');
  try {
    const saved = JSON.parse(fs.readFileSync(accPath, 'utf8'));
    const privateKey = crypto.createPrivateKey({ key: saved, format: 'jwk' });
    return { privateKey, jwk: saved };
  } catch (e) {
    // Generate fresh P-256 keypair.
  }
  const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const jwk = privateKey.export({ format: 'jwk' });
  fs.mkdirSync(certsDir, { recursive: true });
  fs.writeFileSync(accPath, JSON.stringify(jwk, null, 2), { mode: 0o600 });
  return { privateKey, jwk };
}

function createCsrDer(domain, leafKeyPath) {
  const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const keyPem = privateKey.export({ type: 'pkcs8', format: 'pem' });
  fs.writeFileSync(leafKeyPath, keyPem, { mode: 0o600 });
  const csrDer = execFileSync('openssl', [
    'req', '-new', '-sha256',
    '-key', leafKeyPath,
    '-subj', '/CN=' + domain,
    '-addext', 'subjectAltName=DNS:' + domain,
    '-outform', 'DER',
  ]);
  return { keyPem, csrDer };
}

function inspectCertPem(certPem) {
  const x509 = new crypto.X509Certificate(certPem);
  const expiresAt = x509.validToDate ? x509.validToDate.toISOString() : '';
  const subject = x509.subject || '';
  const subjectAltName = x509.subjectAltName || '';
  return {
    expiresAt,
    validToMs: x509.validToDate ? x509.validToDate.getTime() : 0,
    subject,
    subjectAltName,
  };
}

function resolveActiveCertFiles(configStore) {
  const cfg = configStore.load();
  const pa = cfg.publicAccess;
  if (pa.tlsMode === 'custom_pem') {
    if (!pa.customCertPath || !pa.customKeyPath) {
      return null;
    }
    try {
      const certPem = fs.readFileSync(pa.customCertPath, 'utf8');
      const keyPem = fs.readFileSync(pa.customKeyPath, 'utf8');
      const info = inspectCertPem(certPem);
      return { cert: certPem, key: keyPem, info, certPath: pa.customCertPath, keyPath: pa.customKeyPath };
    } catch (e) {
      return null;
    }
  }

  const certPath = path.join(configStore.certsDir, 'server.fullchain.pem');
  const keyPath = path.join(configStore.certsDir, 'server.key.pem');
  try {
    const certPem = fs.readFileSync(certPath, 'utf8');
    const keyPem = fs.readFileSync(keyPath, 'utf8');
    const info = inspectCertPem(certPem);
    return { cert: certPem, key: keyPem, info, certPath, keyPath };
  } catch (e) {
    return null;
  }
}

async function waitForTxtPropagation(fqdn, expectedValue, maxWaitMs = 28000) {
  const deadline = Date.now() + maxWaitMs;
  while (Date.now() < deadline) {
    try {
      const records = await dns.resolveTxt(fqdn);
      const flat = records.map((chunks) => chunks.join(''));
      if (flat.includes(expectedValue)) {
        return true;
      }
    } catch (e) {
      // NXDOMAIN / propagation delay.
    }
    await new Promise((r) => setTimeout(r, 2500));
  }
  return false;
}

async function issueCertificateDns01(configStore) {
  const cfg = configStore.load();
  const pa = cfg.publicAccess;
  if (!pa.domain) {
    throw new Error('请先填写公网域名后再签发证书');
  }

  const dirUrl = pa.acmeDirectory === 'letsencrypt_staging' ? ACME_STAGING_DIR : ACME_PROD_DIR;
  const dirRes = await acmeHttp('GET', dirUrl);
  if (dirRes.status !== 200 || !dirRes.json) {
    throw new Error('无法读取 ACME Directory: HTTP ' + dirRes.status);
  }
  const directory = dirRes.json;

  let nonce = '';
  const refreshNonce = async () => {
    const nr = await acmeHttp('HEAD', directory.newNonce);
    if (nr.headers['replay-nonce']) {
      nonce = nr.headers['replay-nonce'];
    }
  };
  await refreshNonce();

  const { privateKey, jwk } = loadOrCreateAccountKey(configStore.certsDir);
  let kid = '';

  const postJws = async (url, payloadObj) => {
    if (!nonce) await refreshNonce();
    const signed = signJws(url, payloadObj, privateKey, jwk, nonce, kid || null);
    const resp = await acmeHttp('POST', url, signed);
    if (resp.headers['replay-nonce']) {
      nonce = resp.headers['replay-nonce'];
    }
    return resp;
  };

  const accBody = {
    termsOfServiceAgreed: true,
    contact: pa.acmeEmail ? ['mailto:' + pa.acmeEmail] : [],
  };
  const accRes = await postJws(directory.newAccount, accBody);
  if (accRes.status !== 200 && accRes.status !== 201) {
    throw new Error('ACME 注册账户失败: ' + accRes.text);
  }
  kid = accRes.headers.location || '';

  const orderRes = await postJws(directory.newOrder, {
    identifiers: [{ type: 'dns', value: pa.domain }],
  });
  if (orderRes.status !== 201 || !orderRes.json) {
    throw new Error('ACME 创建订单失败: ' + orderRes.text);
  }
  const orderUrl = orderRes.headers.location;
  let order = orderRes.json;

  const txtHandles = [];
  try {
    const thumb = jwkThumbprint(jwk);
    for (const authzUrl of order.authorizations || []) {
      const authzRes = await postJws(authzUrl, null);
      const authz = authzRes.json || {};
      if (authz.status === 'valid') continue;
      const chal = (authz.challenges || []).find((c) => c.type === 'dns-01');
      if (!chal) {
        throw new Error('ACME 未返回 dns-01 挑战');
      }
      const keyAuth = chal.token + '.' + thumb;
      const txtValue = base64Url(crypto.createHash('sha256').update(keyAuth, 'utf8').digest());
      const challengeDomain = '_acme-challenge.' + pa.domain;

      const handle = await upsertDnsRecord(pa, challengeDomain, 'TXT', txtValue);
      txtHandles.push(handle);

      await waitForTxtPropagation(challengeDomain, txtValue, 28000);
      await postJws(chal.url, {});

      for (let i = 0; i < 20; i++) {
        await new Promise((r) => setTimeout(r, 2000));
        const checkRes = await postJws(authzUrl, null);
        if (checkRes.json && checkRes.json.status === 'valid') {
          break;
        }
        if (checkRes.json && checkRes.json.status === 'invalid') {
          throw new Error('DNS-01 验证失败: ' + JSON.stringify(checkRes.json));
        }
      }
    }

    const tmpKeyPath = path.join(configStore.certsDir, 'server.key.pem.tmp');
    const { keyPem, csrDer } = createCsrDer(pa.domain, tmpKeyPath);
    const finRes = await postJws(order.finalize, { csr: base64Url(csrDer) });
    if (finRes.status !== 200 && finRes.status !== 201) {
      throw new Error('ACME finalize 失败: ' + finRes.text);
    }
    order = finRes.json || order;

    for (let i = 0; i < 20 && order.status !== 'valid'; i++) {
      await new Promise((r) => setTimeout(r, 2000));
      const ordCheck = await postJws(orderUrl, null);
      if (ordCheck.json) {
        order = ordCheck.json;
        if (order.status === 'invalid') {
          throw new Error('ACME 订单失败: ' + JSON.stringify(order));
        }
      }
    }

    if (!order.certificate) {
      throw new Error('ACME 未下发证书 URL');
    }
    const certRes = await postJws(order.certificate, null);
    if (certRes.status !== 200 || !certRes.text.includes('BEGIN CERTIFICATE')) {
      throw new Error('下载证书链失败: ' + certRes.text);
    }

    const info = inspectCertPem(certRes.text);
    const finalCertPath = path.join(configStore.certsDir, 'server.fullchain.pem');
    const finalKeyPath = path.join(configStore.certsDir, 'server.key.pem');
    fs.writeFileSync(finalCertPath + '.tmp', certRes.text, { mode: 0o644 });
    fs.renameSync(finalCertPath + '.tmp', finalCertPath);
    fs.writeFileSync(finalKeyPath + '.tmp', keyPem, { mode: 0o600 });
    fs.renameSync(finalKeyPath + '.tmp', finalKeyPath);
    try { fs.unlinkSync(tmpKeyPath); } catch (e) { /* ignore */ }

    const nowIso = new Date().toISOString();
    configStore.update({
      publicAccess: {
        certStatus: {
          issuedDomain: pa.domain,
          expiresAt: info.expiresAt,
          lastRenewAt: nowIso,
          lastStatus: '证书已签发（有效期至 ' + info.expiresAt.slice(0, 10) + '）',
        },
      },
    });
    return { ok: true, certPath: finalCertPath, keyPath: finalKeyPath, info };
  } finally {
    for (const h of txtHandles) {
      try {
        await deleteDnsTxtRecord(pa, h);
      } catch (e) {
        // Best effort TXT cleanup.
      }
    }
  }
}

function needsAutoRenew(configStore) {
  const cfg = configStore.load();
  const pa = cfg.publicAccess;
  if (!pa.enabled || pa.tlsMode !== 'acme_dns01' || !pa.domain) {
    return false;
  }
  const active = resolveActiveCertFiles(configStore);
  if (!active || !active.info.validToMs) {
    return true;
  }
  return active.info.validToMs - Date.now() < RENEW_BEFORE_MS;
}

module.exports = {
  ACME_PROD_DIR,
  ACME_STAGING_DIR,
  base64Url,
  jwkThumbprint,
  signJws,
  inspectCertPem,
  resolveActiveCertFiles,
  issueCertificateDns01,
  needsAutoRenew,
};
