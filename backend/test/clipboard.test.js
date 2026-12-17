/**
 * Cross-device clipboard sync regression suite (/clipboard + ClipboardStore).
 * 跨端剪贴板同步回归测试：鉴权、读写、SHA-256 防回环去重、重启持久化、过期清理与清空。
 */
'use strict';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const http = require('http');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');

const { ClipboardStore } = require('../clipboard/store');

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = Number(process.env.GNX_CLIPBOARD_TEST_PORT) > 0
  ? Number(process.env.GNX_CLIPBOARD_TEST_PORT) : 18767;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-clipboard-test-' + process.pid);
const TOKEN = 'gnx-dev-token';

let child = null;

function sha256(text) {
  return crypto.createHash('sha256').update(Buffer.from(text, 'utf8')).digest('hex');
}

function request(method, reqPath, options) {
  const opts = options || {};
  return new Promise((resolve, reject) => {
    const headers = {};
    if (opts.token !== false) {
      headers.Authorization = 'Bearer ' + TOKEN;
    }
    const rawBody = opts.rawBody !== undefined
      ? opts.rawBody
      : (opts.body !== undefined ? Buffer.from(JSON.stringify(opts.body), 'utf8') : null);
    if (rawBody !== null) {
      headers['Content-Type'] = 'application/json';
      headers['Content-Length'] = rawBody.length;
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
            json = text === '' ? null : JSON.parse(text);
          } catch (e) {
            json = null;
          }
          resolve({ status: res.statusCode, json, text });
        });
      }
    );
    req.on('error', reject);
    if (rawBody !== null) {
      req.write(rawBody);
    }
    req.end();
  });
}

async function waitForServer(tries) {
  for (let i = 0; i < tries; i++) {
    try {
      const res = await request('GET', '/health', { token: false });
      if (res.status === 200) {
        return;
      }
    } catch (e) {
      // Wait for server startup.
    }
    await new Promise((r) => setTimeout(r, 80));
  }
  throw new Error('clipboard test server did not become ready');
}

function startServer() {
  child = spawn(process.execPath, [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
}

async function stopServer() {
  if (!child || child.exitCode !== null) {
    return;
  }
  const exiting = new Promise((resolve) => child.once('exit', resolve));
  child.kill('SIGTERM');
  await exiting;
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  startServer();
  await waitForServer(60);
});

after(async () => {
  await stopServer();
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('clipboard: rejects requests without bearer token', async () => {
  const res = await request('GET', '/clipboard', { token: false });
  assert.equal(res.status, 401);
});

test('clipboard: starts empty, pushes CJK text, and deduplicates identical content', async () => {
  const initial = await request('GET', '/clipboard');
  assert.equal(initial.status, 200);
  assert.equal(initial.json.rev, 0);
  assert.equal(initial.json.latest, null);
  assert.deepEqual(initial.json.history, []);

  const sample = 'Gravity Nexus 跨端剪贴板测试 🚀';
  const push1 = await request('POST', '/clipboard', {
    body: {
      text: sample,
      sourceDevice: 'Mac mini',
      sourcePlatform: 'macos',
      retentionMinutes: 60,
    },
  });
  assert.equal(push1.status, 200);
  assert.equal(push1.json.deduplicated, false);
  assert.equal(push1.json.rev, 1);
  assert.equal(push1.json.latest.text, sample);
  assert.equal(push1.json.latest.sha256, sha256(sample));
  assert.equal(push1.json.latest.sourceDevice, 'Mac mini');
  assert.equal(push1.json.latest.sourcePlatform, 'macos');

  // Re-pushing identical text (anti-echo loop) must not bump rev.
  const pushDup = await request('PUT', '/clipboard', {
    body: {
      text: sample,
      sourceDevice: 'Fold S',
      sourcePlatform: 'harmonyos',
    },
  });
  assert.equal(pushDup.status, 200);
  assert.equal(pushDup.json.deduplicated, true);
  assert.equal(pushDup.json.rev, 1);
  assert.equal(pushDup.json.history.length, 1);
});

test('clipboard: validates empty/oversize payloads and maintains newest-first history', async () => {
  const emptyRes = await request('POST', '/clipboard', { body: { text: '' } });
  assert.equal(emptyRes.status, 400);
  assert.equal(emptyRes.json.error.code, 'EMPTY_TEXT');

  const tooBig = 'x'.repeat(50 * 1024);
  const bigRes = await request('POST', '/clipboard', { body: { text: tooBig } });
  assert.equal(bigRes.status, 413);

  const push2 = await request('POST', '/clipboard', {
    body: { text: 'Second item from Fold S', sourceDevice: 'Fold S', sourcePlatform: 'harmonyos' },
  });
  assert.equal(push2.status, 200);
  assert.equal(push2.json.rev, 2);
  assert.equal(push2.json.history.length, 2);
  assert.equal(push2.json.history[0].text, 'Second item from Fold S');
  assert.equal(push2.json.history[1].text, 'Gravity Nexus 跨端剪贴板测试 🚀');
});

test('clipboard: persists across server restarts and clears cleanly on DELETE', async () => {
  await stopServer();
  startServer();
  await waitForServer(60);

  const afterRestart = await request('GET', '/clipboard');
  assert.equal(afterRestart.status, 200);
  assert.equal(afterRestart.json.rev, 2);
  assert.equal(afterRestart.json.latest.text, 'Second item from Fold S');

  const cleared = await request('DELETE', '/clipboard');
  assert.equal(cleared.status, 200);
  assert.equal(cleared.json.rev, 3);
  assert.equal(cleared.json.latest, null);
  assert.deepEqual(cleared.json.history, []);
});

test('clipboard store: auto-prunes expired entries based on retentionMinutes', () => {
  const unitDir = path.join(TEST_DATA_DIR, 'unit-ttl');
  const store = new ClipboardStore({ dataDir: unitDir });
  const t0 = Date.parse('2026-12-17T08:00:00.000Z');
  const res = store.pushText({ text: 'ephemeral secret', retentionMinutes: 5 }, t0);
  assert.equal(res.rev, 1);
  assert.equal(store.snapshot(t0 + 4 * 60 * 1000).latest.text, 'ephemeral secret');
  assert.equal(store.snapshot(t0 + 6 * 60 * 1000).latest, null);
  assert.equal(store.snapshot(t0 + 6 * 60 * 1000).rev, 1);
});
