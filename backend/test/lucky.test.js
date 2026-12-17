/**
 * Built-in Lucky regression suite: network config, strong GNX_TOKEN, custom-port HTTPS server,
 * DNS domain label splitting, RFC 8555 JWS ES256 signing, and independent DDNS toggle guard.
 */
'use strict';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const { execFileSync } = require('child_process');
const http = require('http');
const https = require('https');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const { NetworkConfigStore, generateStrongToken } = require('../lucky/config');
const { splitDomainLabels, fallbackRootDomain } = require('../lucky/dnsProviders');
const { runDdnsOnce } = require('../lucky/ddns');
const { jwkThumbprint, signJws, inspectCertPem } = require('../lucky/acme');

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = 18768;
const TEST_HTTPS_PORT = 18448;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-lucky-test-' + process.pid);

let child = null;

function httpJson(method, reqPath, token, body) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : Buffer.from(JSON.stringify(body), 'utf8');
    const headers = {};
    if (token) headers.Authorization = 'Bearer ' + token;
    if (data) {
      headers['Content-Type'] = 'application/json';
      headers['Content-Length'] = data.length;
    }
    const req = http.request({ host: '127.0.0.1', port: TEST_PORT, method, path: reqPath, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({ status: res.statusCode, json: text ? JSON.parse(text) : null, text });
      });
    });
    req.on('error', reject);
    if (data) req.write(data);
    req.end();
  });
}

function httpsGetJson(port, reqPath, token, caCert) {
  return new Promise((resolve, reject) => {
    const headers = token ? { Authorization: 'Bearer ' + token } : {};
    const req = https.request({
      host: '127.0.0.1',
      port,
      method: 'GET',
      path: reqPath,
      headers,
      ca: caCert,
      servername: 'gnx.example.test',
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({ status: res.statusCode, json: text ? JSON.parse(text) : null });
      });
    });
    req.on('error', reject);
    req.end();
  });
}

async function waitReady(tries) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await httpJson('GET', '/health', null);
      if (r.status === 200) return;
    } catch (e) { /* wait */ }
    await new Promise((r) => setTimeout(r, 80));
  }
  throw new Error('lucky test server failed to start');
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  child = spawn(process.execPath, [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  await waitReady(60);
});

after(async () => {
  if (child && child.exitCode === null) {
    const exiting = new Promise((resolve) => child.once('exit', resolve));
    child.kill('SIGTERM');
    await exiting;
  }
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('lucky dns: splits multi-level domain names and generates ES256 JWS cleanly', () => {
  assert.deepEqual(splitDomainLabels('gnx.home.example.com', 'example.com'), {
    rr: 'gnx.home',
    zone: 'example.com',
    fqdn: 'gnx.home.example.com',
  });
  assert.deepEqual(fallbackRootDomain('gnx.example.com'), {
    rr: 'gnx',
    zone: 'example.com',
    fqdn: 'gnx.example.com',
  });

  const { privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const jwk = privateKey.export({ format: 'jwk' });
  const thumb = jwkThumbprint(jwk);
  assert.ok(thumb.length > 20);
  const jws = JSON.parse(signJws('https://acme.test/order', { ok: true }, privateKey, jwk, 'nonce1', 'kid1'));
  assert.ok(jws.protected && jws.payload && jws.signature);
});

test('lucky ddns: stays skipped when publicAccess or independent ddns switch is OFF', async () => {
  const dir = path.join(TEST_DATA_DIR, 'ddns-guard');
  const store = new NetworkConfigStore({ dataDir: dir });
  const r1 = await runDdnsOnce(store);
  assert.equal(r1.skipped, true);
  assert.equal(r1.reason, 'public_access_disabled');

  store.update({ publicAccess: { enabled: true, domain: 'gnx.example.com', ddns: { enabled: false } } });
  const r2 = await runDdnsOnce(store);
  assert.equal(r2.skipped, true);
  assert.equal(r2.reason, 'ddns_disabled');
});

test('lucky runtime: serves non-443 HTTPS with imported PEM cert and enforces strong generated token', async () => {
  const certDir = path.join(TEST_DATA_DIR, 'custom-pem');
  fs.mkdirSync(certDir, { recursive: true });
  const certPath = path.join(certDir, 'cert.pem');
  const keyPath = path.join(certDir, 'key.pem');

  execFileSync('openssl', [
    'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
    '-keyout', keyPath, '-out', certPath, '-days', '7', '-nodes',
    '-subj', '/CN=gnx.example.test',
    '-addext', 'subjectAltName=DNS:gnx.example.test,IP:127.0.0.1',
  ]);

  const certPem = fs.readFileSync(certPath, 'utf8');
  assert.ok(inspectCertPem(certPem).expiresAt.length > 10);

  // Rotate to strong random token over LAN HTTP first
  const gen = await httpJson('POST', '/workspace/network/generate-token', 'gnx-dev-token');
  assert.equal(gen.status, 200);
  const strongToken = gen.json.token;
  assert.ok(strongToken.startsWith('gnx_') && strongToken.length >= 24);

  // Old placeholder token is now rejected immediately!
  const rejected = await httpJson('GET', '/workspace/network', 'gnx-dev-token');
  assert.equal(rejected.status, 401);

  // Enable Public HTTPS on custom high port 18448 (DDNS kept OFF like DDNS-GO user)
  const enabled = await httpJson('POST', '/workspace/network', strongToken, {
    publicAccess: {
      enabled: true,
      domain: 'gnx.example.test',
      httpsPort: TEST_HTTPS_PORT,
      tlsMode: 'custom_pem',
      customCertPath: certPath,
      customKeyPath: keyPath,
      ddns: { enabled: false },
    },
  });
  assert.equal(enabled.status, 200);
  assert.equal(enabled.json.httpsActive, true);
  assert.equal(enabled.json.httpsPort, TEST_HTTPS_PORT);
  assert.equal(enabled.json.config.publicAccess.ddns.enabled, false);
  assert.equal(enabled.json.publicUrl, 'https://gnx.example.test:' + TEST_HTTPS_PORT);

  // Verify real TLS endpoint serves GNX APIs with strong token!
  const tlsHealth = await httpsGetJson(TEST_HTTPS_PORT, '/health', null, certPem);
  assert.equal(tlsHealth.status, 200);
  assert.equal(tlsHealth.json.status, 'ok');

  const tlsClipboard = await httpsGetJson(TEST_HTTPS_PORT, '/clipboard', strongToken, certPem);
  assert.equal(tlsClipboard.status, 200);
  assert.equal(tlsClipboard.json.rev, 0);
});
