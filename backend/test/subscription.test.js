/**
 * Cloud Subscription & OpenClaw Agent Foundation regression suite (isolated instance):
 * - HMAC-SHA256 signed workspace tokens & expiration/tamper checks
 * - Cloud plans (free / pro / team): cloudRelay flag, storage quota, version limits, device cap
 * - Multi-tenant workspace isolation (files, clipboard, SSE streams, tasks, devices)
 * - Host-only route guard (403 HOST_ADMIN_ONLY) on /workspace/network* & /agent/config
 * - Agent Hub: mock fallback + free OpenClaw gateway (503 when unconfigured, 501 HARNESS_NOT_READY for deferred gnx_agent)
 */
'use strict';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');

const {
  PLAN_DEFS,
  buildEntitlements,
  issueSignedEntitlementToken,
  verifySignedEntitlementToken,
} = require('../platform/entitlements');
const { resolveOpenClawEndpoint, buildConversationMessages } = require('../agent/providers');

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = 18769;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-subscription-test-' + process.pid);
const HOST_TOKEN = 'gnx-dev-token';
const LICENSE_SECRET = 'gnx-test-license-secret-012345';

let child = null;
let mockOpenClawServer = null;
let mockOpenClawPort = 0;
const capturedGatewayRequests = [];

let aliceToken = '';
let bobToken = '';
let expiredToken = '';

function request(method, reqPath, opts = {}) {
  return new Promise((resolve, reject) => {
    const token = opts.token === undefined ? HOST_TOKEN : opts.token;
    const headers = Object.assign({}, opts.headers || {});
    if (token) {
      headers.Authorization = 'Bearer ' + token;
    }
    let bodyBuf = null;
    if (opts.rawBody !== undefined) {
      bodyBuf = Buffer.isBuffer(opts.rawBody) ? opts.rawBody : Buffer.from(opts.rawBody);
    } else if (opts.body !== undefined) {
      bodyBuf = Buffer.from(JSON.stringify(opts.body), 'utf8');
      if (!headers['Content-Type']) {
        headers['Content-Type'] = 'application/json';
      }
    }
    if (bodyBuf && !headers['Content-Length']) {
      headers['Content-Length'] = String(bodyBuf.length);
    }

    const req = http.request(
      { host: '127.0.0.1', port: TEST_PORT, method, path: reqPath, headers },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          let json = null;
          try {
            json = text ? JSON.parse(text) : null;
          } catch (e) {
            json = null;
          }
          resolve({ status: res.statusCode, headers: res.headers, text, json });
        });
      }
    );
    req.on('error', reject);
    if (bodyBuf) req.write(bodyBuf);
    req.end();
  });
}

function openSse(reqPath, token, onEvent) {
  return new Promise((resolve, reject) => {
    let buf = '';
    const req = http.request(
      {
        host: '127.0.0.1',
        port: TEST_PORT,
        method: 'GET',
        path: reqPath,
        headers: token ? { Authorization: 'Bearer ' + token } : {},
      },
      (res) => {
        if (res.statusCode !== 200) {
          reject(new Error('SSE unexpected status ' + res.statusCode));
          return;
        }
        res.setEncoding('utf8');
        res.on('data', (chunk) => {
          buf += chunk;
          const blocks = buf.split(/\r?\n\r?\n/);
          buf = blocks.pop();
          for (const block of blocks) {
            let evt = 'message';
            const dataLines = [];
            for (const line of block.split(/\r?\n/)) {
              if (line.startsWith('event:')) evt = line.slice(6).trim();
              else if (line.startsWith('data:')) dataLines.push(line.slice(5).trim());
            }
            if (dataLines.length > 0) {
              const raw = dataLines.join('\n');
              try {
                onEvent(evt, JSON.parse(raw));
              } catch (e) {
                onEvent(evt, raw);
              }
            }
          }
        });
        resolve({ req, res, close: () => req.destroy() });
      }
    );
    req.on('error', reject);
    req.end();
  });
}

async function waitUntil(pred, timeoutMs = 4000, msg = 'condition timed out') {
  const deadline = Date.now() + timeoutMs;
  while (!pred()) {
    if (Date.now() > deadline) {
      throw new Error(msg);
    }
    await new Promise((r) => setTimeout(r, 25));
  }
}

async function waitForServer(tries = 60) {
  for (let i = 0; i < tries; i++) {
    try {
      const res = await request('GET', '/health', { token: false });
      if (res.status === 200) return;
    } catch (e) { /* retry */ }
    await new Promise((r) => setTimeout(r, 80));
  }
  throw new Error('subscription test server failed to start');
}

function startMockOpenClawServer() {
  return new Promise((resolve, reject) => {
    mockOpenClawServer = http.createServer((req, res) => {
      const chunks = [];
      req.on('data', (c) => chunks.push(c));
      req.on('end', () => {
        const raw = Buffer.concat(chunks).toString('utf8');
        let parsed = null;
        try {
          parsed = raw ? JSON.parse(raw) : null;
        } catch (e) { /* ignore */ }
        capturedGatewayRequests.push({
          url: req.url,
          headers: req.headers,
          body: parsed,
        });

        res.writeHead(200, {
          'Content-Type': 'text/event-stream; charset=utf-8',
          'Cache-Control': 'no-cache',
        });

        if (req.url === '/openclaw/v1/chat/completions') {
          res.write('data: ' + JSON.stringify({ choices: [{ delta: { content: 'OpenClaw ' } }] }) + '\n\n');
          res.write('data: ' + JSON.stringify({ choices: [{ delta: { content: 'Online!' } }] }) + '\n\n');
          res.write('data: [DONE]\n\n');
          res.end();
          return;
        }

        res.write('data: [DONE]\n\n');
        res.end();
      });
    });
    mockOpenClawServer.on('error', reject);
    mockOpenClawServer.listen(0, '127.0.0.1', () => {
      mockOpenClawPort = mockOpenClawServer.address().port;
      resolve();
    });
  });
}

before(async () => {
  await startMockOpenClawServer();
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });

  aliceToken = issueSignedEntitlementToken({
    workspaceId: 'ws_alice',
    plan: 'free',
    overrides: { storageQuotaBytes: 100, maxDevices: 2 },
  }, LICENSE_SECRET);
  bobToken = issueSignedEntitlementToken({
    workspaceId: 'ws_bob',
    plan: 'pro',
  }, LICENSE_SECRET);
  expiredToken = issueSignedEntitlementToken({
    workspaceId: 'ws_expired',
    plan: 'pro',
    exp: Math.floor(Date.now() / 1000) - 60,
  }, LICENSE_SECRET);

  child = spawn(process.execPath, [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
      GNX_DEPLOYMENT_MODE: 'cloud',
      GNX_PLAN: 'free',
      GNX_LICENSE_SECRET: LICENSE_SECRET,
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', () => {});
  child.stderr.on('data', () => {});
  await waitForServer(60);
});

after(async () => {
  if (child !== null) {
    child.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, 200));
    child = null;
  }
  if (mockOpenClawServer !== null) {
    await new Promise((r) => mockOpenClawServer.close(() => r()));
    mockOpenClawServer = null;
  }
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('entitlements unit: token signing, verification, cloud plan structure & OpenClaw URL helper', () => {
  assert.ok(PLAN_DEFS.self_hosted && PLAN_DEFS.free && PLAN_DEFS.pro && PLAN_DEFS.team);
  assert.equal(PLAN_DEFS.free.cloudRelay, false);
  assert.equal(PLAN_DEFS.pro.cloudRelay, true);
  assert.equal(PLAN_DEFS.pro.hostedAgent, false, 'GNX Harness remains disabled until implemented');

  const ents = buildEntitlements('free', { maxDevices: 5, cloudRelay: true });
  assert.equal(ents.plan, 'free');
  assert.equal(ents.maxDevices, 5);
  assert.equal(ents.cloudRelay, true);

  assert.throws(() => issueSignedEntitlementToken({ workspaceId: 'ws_1' }, 'too-short'));

  const tok = issueSignedEntitlementToken({ workspaceId: 'ws_unit', plan: 'pro' }, LICENSE_SECRET);
  const verified = verifySignedEntitlementToken(tok, LICENSE_SECRET);
  assert.equal(verified.expired, false);
  assert.equal(verified.workspaceId, 'ws_unit');
  assert.equal(verified.plan, 'pro');

  const tampered = tok.slice(0, -4) + 'XXXX';
  assert.equal(verifySignedEntitlementToken(tampered, LICENSE_SECRET), null);

  const expTok = issueSignedEntitlementToken({
    workspaceId: 'ws_old',
    plan: 'pro',
    exp: 1000,
  }, LICENSE_SECRET);
  assert.deepEqual(verifySignedEntitlementToken(expTok, LICENSE_SECRET, 2000), { expired: true });

  assert.equal(resolveOpenClawEndpoint('http://127.0.0.1:18789'), 'http://127.0.0.1:18789/v1/chat/completions');
  assert.equal(resolveOpenClawEndpoint('http://127.0.0.1:18789/v1/'), 'http://127.0.0.1:18789/v1/chat/completions');
  const msgs = buildConversationMessages({ messages: [{ role: 'user', content: 'hi', status: 'done' }] }, 'next');
  assert.equal(msgs.length, 2);
  assert.equal(msgs[1].content, 'next');
});

test('auth & entitlements: reports cloud plan, rejects expired/tampered licenses, guards host routes', async () => {
  const expRes = await request('GET', '/workspace/status', { token: expiredToken });
  assert.equal(expRes.status, 401);
  assert.equal(expRes.json.error.code, 'LICENSE_EXPIRED');

  const badRes = await request('GET', '/workspace/status', { token: aliceToken.slice(0, -3) + 'zzz' });
  assert.equal(badRes.status, 401);
  assert.equal(badRes.json.error.code, 'UNAUTHORIZED');

  const aliceStatus = await request('GET', '/workspace/status', { token: aliceToken });
  assert.equal(aliceStatus.status, 200);
  assert.equal(aliceStatus.json.workspaceId, 'ws_alice');
  assert.equal(aliceStatus.json.deploymentMode, 'cloud');
  assert.equal(aliceStatus.json.plan, 'free');
  assert.equal(aliceStatus.json.entitlements.cloudRelay, false);
  assert.equal(aliceStatus.json.entitlements.storageQuotaBytes, 100);
  assert.equal(aliceStatus.json.usage.storageUsedBytes, 0);

  const bobEnts = await request('GET', '/workspace/entitlements', { token: bobToken });
  assert.equal(bobEnts.status, 200);
  assert.equal(bobEnts.json.workspaceId, 'ws_bob');
  assert.equal(bobEnts.json.plan, 'pro');
  assert.equal(bobEnts.json.source, 'signed_license');
  assert.equal(bobEnts.json.entitlements.cloudRelay, true);
  assert.equal(bobEnts.json.entitlements.hostedAgent, false);
  assert.equal(bobEnts.json.entitlements.openClaw, true);

  const forbiddenCfg = await request('GET', '/agent/config', { token: aliceToken });
  assert.equal(forbiddenCfg.status, 403);
  assert.equal(forbiddenCfg.json.error.code, 'HOST_ADMIN_ONLY');

  const forbiddenNet = await request('GET', '/workspace/network', { token: aliceToken });
  assert.equal(forbiddenNet.status, 403);
  assert.equal(forbiddenNet.json.error.code, 'HOST_ADMIN_ONLY');
});

test('devices: tracks active devices and enforces maxDevices cap per workspace', async () => {
  const d1 = await request('GET', '/workspace/status', {
    token: aliceToken,
    headers: {
      'X-GNX-Device-Id': 'alice-dev-1',
      'X-GNX-Device-Name': 'Fold S',
      'X-GNX-Client-Platform': 'harmonyos',
    },
  });
  assert.equal(d1.status, 200);

  const d2 = await request('GET', '/workspace/status', {
    token: aliceToken,
    headers: {
      'X-GNX-Device-Id': 'alice-dev-2',
      'X-GNX-Device-Name': 'MacBook',
      'X-GNX-Client-Platform': 'macos',
    },
  });
  assert.equal(d2.status, 200);

  const d3 = await request('GET', '/workspace/status', {
    token: aliceToken,
    headers: {
      'X-GNX-Device-Id': 'alice-dev-3',
      'X-GNX-Device-Name': 'Extra Tablet',
      'X-GNX-Client-Platform': 'harmonyos',
    },
  });
  assert.equal(d3.status, 403);
  assert.equal(d3.json.error.code, 'DEVICE_LIMIT_REACHED');

  const ents = await request('GET', '/workspace/entitlements', { token: aliceToken });
  assert.equal(ents.status, 200);
  assert.equal(ents.json.devices.length, 2);

  // Bob's cloud pro plan has maxDevices=0 (unlimited).
  for (const id of ['bob-1', 'bob-2', 'bob-3', 'bob-4']) {
    const r = await request('GET', '/workspace/status', {
      token: bobToken,
      headers: { 'X-GNX-Device-Id': id },
    });
    assert.equal(r.status, 200);
  }
});

test('isolation & storage quota: separates tenants across files, clipboard SSE & tasks', async () => {
  const aUp1 = await request('POST', '/files', {
    token: aliceToken,
    rawBody: Buffer.alloc(60, 0x61),
    headers: { 'Content-Type': 'text/plain', 'X-File-Name': 'alice.txt' },
  });
  assert.equal(aUp1.status, 201);

  const aOver = await request('POST', '/files', {
    token: aliceToken,
    rawBody: Buffer.alloc(50, 0x62),
    headers: { 'Content-Type': 'text/plain', 'X-File-Name': 'overflow.txt' },
  });
  assert.equal(aOver.status, 402);
  assert.equal(aOver.json.error.code, 'QUOTA_EXCEEDED');

  const aChunkOver = await request('POST', '/files/uploads', {
    token: aliceToken,
    body: { name: 'big.bin', totalSize: 50, chunkSize: 25 },
  });
  assert.equal(aChunkOver.status, 402);
  assert.equal(aChunkOver.json.error.code, 'QUOTA_EXCEEDED');

  const bUp = await request('POST', '/files', {
    token: bobToken,
    rawBody: Buffer.alloc(150, 0x63),
    headers: { 'Content-Type': 'text/plain', 'X-File-Name': 'bob.txt' },
  });
  assert.equal(bUp.status, 201);

  const aList = await request('GET', '/files', { token: aliceToken });
  const bList = await request('GET', '/files', { token: bobToken });
  assert.deepEqual(aList.json.files.map((f) => f.name), ['alice.txt']);
  assert.deepEqual(bList.json.files.map((f) => f.name), ['bob.txt']);

  // Clipboard & SSE tenant isolation
  const aliceEvents = [];
  const bobEvents = [];
  const aSse = await openSse('/clipboard/events', aliceToken, (evt, data) => aliceEvents.push({ evt, data }));
  const bSse = await openSse('/clipboard/events', bobToken, (evt, data) => bobEvents.push({ evt, data }));
  try {
    await waitUntil(() => aliceEvents.length >= 1 && bobEvents.length >= 1, 2500, 'clipboard snapshots');
    const pushA = await request('POST', '/clipboard', {
      token: aliceToken,
      body: { text: 'Alice secret note' },
    });
    assert.equal(pushA.status, 200);
    await waitUntil(() => aliceEvents.some((e) => e.evt === 'clipboard'), 2500, 'alice clipboard sse');
    await new Promise((r) => setTimeout(r, 120));
    assert.equal(bobEvents.some((e) => e.evt === 'clipboard'), false, 'Bob SSE must not see Alice clipboard');
    const bobClip = await request('GET', '/clipboard', { token: bobToken });
    assert.equal(bobClip.json.rev, 0);
  } finally {
    aSse.close();
    bSse.close();
  }

  // Task registry isolation
  const taskRes = await request('POST', '/agent/tasks/ops', {
    token: aliceToken,
    body: {
      deviceId: 'alice-dev-1',
      ops: [{
        opId: 'op-iso-1',
        entityId: 't-alice-only',
        entityType: 'project',
        opType: 'upsert',
        baseRev: 0,
        newRev: 1,
        payload: { name: 'Alice Project' },
      }],
    },
  });
  assert.equal(taskRes.status, 200);
  const bobTasks = await request('GET', '/agent/tasks', { token: bobToken });
  assert.equal(bobTasks.json.tasks.some((t) => t.id === 't-alice-only'), false);
});

test('agents: only OpenClaw + mock registered; unconfigured returns 503, gnx_agent returns 501 HARNESS_NOT_READY, OpenClaw streams free', async () => {
  // Before host configures OpenClaw, /agent/providers shows openclaw unconfigured & harnessReady=false.
  const preProv = await request('GET', '/agent/providers', { token: aliceToken });
  assert.equal(preProv.status, 200);
  assert.equal(preProv.json.harnessReady, false);
  const preById = Object.fromEntries(preProv.json.providers.map((p) => [p.id, p]));
  assert.deepEqual(Object.keys(preById).sort(), ['mock', 'openclaw']);
  assert.equal(preById.openclaw.configured, false);

  // Attempting to message unconfigured OpenClaw returns 503 AGENT_NOT_CONFIGURED.
  const unconfSess = await request('POST', '/agent/sessions', {
    token: aliceToken,
    body: { provider: 'openclaw' },
  });
  assert.equal(unconfSess.status, 201);
  const unconfMsg = await request('POST', '/agent/sessions/' + unconfSess.json.sessionId + '/messages', {
    token: aliceToken,
    body: { content: 'Not configured yet' },
  });
  assert.equal(unconfMsg.status, 503);
  assert.equal(unconfMsg.json.error.code, 'AGENT_NOT_CONFIGURED');

  // Requesting deferred gnx_agent returns 501 HARNESS_NOT_READY; unknown returns 400 INVALID_PROVIDER.
  const harnessSess = await request('POST', '/agent/sessions', {
    token: bobToken,
    body: { provider: 'gnx_agent' },
  });
  assert.equal(harnessSess.status, 501);
  assert.equal(harnessSess.json.error.code, 'HARNESS_NOT_READY');

  const badProv = await request('POST', '/agent/sessions', {
    token: aliceToken,
    body: { provider: 'nonexistent' },
  });
  assert.equal(badProv.status, 400);
  assert.equal(badProv.json.error.code, 'INVALID_PROVIDER');

  // Host configures OpenClaw with secret redaction & keepExistingSecrets behavior.
  const cfgRes = await request('POST', '/agent/config', {
    token: HOST_TOKEN,
    body: {
      openclaw: {
        gatewayUrl: 'http://127.0.0.1:' + mockOpenClawPort + '/openclaw',
        gatewayToken: 'oc-test-secret',
        agentId: 'main',
      },
    },
  });
  assert.equal(cfgRes.status, 200);
  assert.equal(cfgRes.json.config.openclaw.gatewayToken, '');
  assert.equal(cfgRes.json.config.openclaw.hasToken, true);

  const keepRes = await request('POST', '/agent/config', {
    token: HOST_TOKEN,
    body: {
      keepExistingSecrets: true,
      openclaw: { agentId: 'work', gatewayToken: '' },
    },
  });
  assert.equal(keepRes.status, 200);
  assert.equal(keepRes.json.config.openclaw.agentId, 'work');
  assert.equal(keepRes.json.config.openclaw.hasToken, true);

  // Free user sees openclaw configured and streams via OpenClaw gateway with x-openclaw-session.
  const postProv = await request('GET', '/agent/providers', { token: aliceToken });
  assert.equal(postProv.json.providers.find((p) => p.id === 'openclaw').configured, true);

  const ocSess = await request('POST', '/agent/sessions', {
    token: aliceToken,
    body: { title: 'OpenClaw Chat', provider: 'openclaw' },
  });
  assert.equal(ocSess.status, 201);
  assert.equal(ocSess.json.provider, 'openclaw');
  const ocEvents = [];
  const ocSse = await openSse('/agent/sessions/' + ocSess.json.sessionId + '/events', aliceToken, (_, data) => ocEvents.push(data));
  try {
    const sendOc = await request('POST', '/agent/sessions/' + ocSess.json.sessionId + '/messages', {
      token: aliceToken,
      body: { content: 'Hi OpenClaw' },
    });
    assert.ok(sendOc.status >= 200 && sendOc.status < 300);
    await waitUntil(() => ocEvents.some((e) => e && e.type === 'task.update' && e.taskState === 'succeeded'), 3000, 'openclaw sse done');
  } finally {
    ocSse.close();
  }
  const ocMsgs = await request('GET', '/agent/sessions/' + ocSess.json.sessionId + '/messages', { token: aliceToken });
  assert.equal(ocMsgs.json.messages.find((m) => m.role === 'assistant').content, 'OpenClaw Online!');

  const ocReq = capturedGatewayRequests.find((r) => r.url === '/openclaw/v1/chat/completions');
  assert.ok(ocReq);
  assert.equal(ocReq.headers.authorization, 'Bearer oc-test-secret');
  assert.equal(ocReq.headers['x-openclaw-session'], 'gnx:' + ocSess.json.sessionId);
  assert.equal(ocReq.body.model, 'openclaw:work');

  // Mock fallback works with zero external config.
  const mockSess = await request('POST', '/agent/sessions', {
    token: bobToken,
    body: { title: 'Mock Check', provider: 'mock' },
  });
  assert.equal(mockSess.status, 201);
  const mockEvents = [];
  const mockSse = await openSse('/agent/sessions/' + mockSess.json.sessionId + '/events', bobToken, (_, data) => mockEvents.push(data));
  try {
    const sendMock = await request('POST', '/agent/sessions/' + mockSess.json.sessionId + '/messages', {
      token: bobToken,
      body: { content: 'Ping mock' },
    });
    assert.ok(sendMock.status >= 200 && sendMock.status < 300);
    await waitUntil(() => mockEvents.some((e) => e && e.type === 'task.update' && e.taskState === 'succeeded'), 4000, 'mock sse done');
  } finally {
    mockSse.close();
  }
});
