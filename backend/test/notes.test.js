/**
 * Structured Multi-Device Notes backend regression suite (isolated server instance):
 * - Auth guard
 * - Markdown note CRUD, tags, pinned sorting, query filter & SHA-256 deduplication
 * - Optimistic concurrency 409 REV_CONFLICT returning currentRecord
 * - Sketch/Board kind & canvasData forward-compatibility persistence
 * - Tombstone soft-delete + sinceRev incremental delta sync + server restart persistence
 * - SSE /notes/events live broadcast (snapshot, note.upsert, note.delete + ping) & workspace isolation
 */
'use strict';

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');

const { issueSignedEntitlementToken } = require('../platform/entitlements');

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = 18770;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-notes-test-' + process.pid);
const HOST_TOKEN = 'gnx-dev-token';
const LICENSE_SECRET = 'gnx-notes-test-license-secret-0123';

let child = null;
let tenantToken = '';

function request(method, reqPath, opts = {}) {
  return new Promise((resolve, reject) => {
    const token = opts.token === undefined ? HOST_TOKEN : opts.token;
    const headers = Object.assign({}, opts.headers || {});
    if (token) {
      headers.Authorization = 'Bearer ' + token;
    }
    const bodyBuf = opts.body !== undefined ? Buffer.from(JSON.stringify(opts.body), 'utf8') : null;
    if (bodyBuf) {
      headers['Content-Type'] = 'application/json';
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
          resolve({ status: res.statusCode, json, text });
        });
      }
    );
    req.on('error', reject);
    if (bodyBuf) req.write(bodyBuf);
    req.end();
  });
}

function openSse(reqPath, token, onEvent, onPing) {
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
          reject(new Error('SSE status ' + res.statusCode));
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
              if (line === ': ping' && typeof onPing === 'function') onPing();
              else if (line.startsWith('event:')) evt = line.slice(6).trim();
              else if (line.startsWith('data:')) dataLines.push(line.slice(5).trim());
            }
            if (dataLines.length > 0) {
              onEvent(evt, JSON.parse(dataLines.join('\n')));
            }
          }
        });
        resolve({ close: () => req.destroy() });
      }
    );
    req.on('error', reject);
    req.end();
  });
}

async function waitUntil(pred, timeoutMs = 3000, msg = 'timed out') {
  const deadline = Date.now() + timeoutMs;
  while (!pred()) {
    if (Date.now() > deadline) throw new Error(msg);
    await new Promise((r) => setTimeout(r, 25));
  }
}

async function waitForServer(tries = 60) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await request('GET', '/health', { token: false });
      if (r.status === 200) return;
    } catch (e) { /* retry */ }
    await new Promise((r) => setTimeout(r, 80));
  }
  throw new Error('notes test server failed to start');
}

function startServer() {
  child = spawn(process.execPath, [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
      GNX_LICENSE_SECRET: LICENSE_SECRET,
      GNX_NOTES_PING_MS: '120',
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', () => {});
  child.stderr.on('data', () => {});
}

function stopServer() {
  return new Promise((resolve) => {
    if (!child) return resolve();
    child.once('exit', () => {
      child = null;
      resolve();
    });
    child.kill('SIGTERM');
  });
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  tenantToken = issueSignedEntitlementToken({ workspaceId: 'ws_notes_tenant', plan: 'pro' }, LICENSE_SECRET);
  startServer();
  await waitForServer();
});

after(async () => {
  await stopServer();
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('notes: requires bearer auth and supports CRUD, search, tags, pinning and deduplication', async () => {
  const unauth = await request('GET', '/notes', { token: false });
  assert.equal(unauth.status, 401);

  const empty = await request('GET', '/notes');
  assert.equal(empty.status, 200);
  assert.equal(empty.json.registryRev, 0);
  assert.deepEqual(empty.json.notes, []);

  const n1 = await request('POST', '/notes', {
    body: {
      title: 'OpenClaw 集成备忘',
      kind: 'markdown',
      content: '先把 Fold S 笔记列表做通',
      tags: ['工作', 'OpenClaw'],
      pinned: false,
      sourceApp: 'gnx',
      sourceDevice: 'Fold S',
    },
  });
  assert.equal(n1.status, 201);
  assert.equal(n1.json.created, true);
  assert.equal(n1.json.note.rev, 1);
  assert.deepEqual(n1.json.note.tags, ['工作', 'OpenClaw']);

  // Deduplication on identical re-post.
  const dup = await request('POST', '/notes', {
    body: {
      id: n1.json.note.id,
      title: 'OpenClaw 集成备忘',
      content: '先把 Fold S 笔记列表做通',
      tags: ['工作', 'OpenClaw'],
      pinned: false,
    },
  });
  assert.equal(dup.status, 200);
  assert.equal(dup.json.deduplicated, true);
  assert.equal(dup.json.registryRev, 1);

  // Second note pinned + canvasData board scaffold.
  const n2 = await request('POST', '/notes', {
    body: {
      title: '产品思维路线',
      kind: 'board',
      content: '',
      pinned: true,
      canvasData: {
        viewport: { x: 0, y: 0, scale: 1 },
        nodes: [{ id: 'node_1', text: '同步中心' }],
        edges: [],
      },
    },
  });
  assert.equal(n2.status, 201);
  assert.equal(n2.json.note.kind, 'board');
  assert.equal(n2.json.note.canvasData.nodes[0].text, '同步中心');

  const list = await request('GET', '/notes');
  assert.equal(list.json.notes.length, 2);
  assert.equal(list.json.notes[0].id, n2.json.note.id, 'pinned note should sort first');

  const qRes = await request('GET', '/notes?q=openclaw');
  assert.equal(qRes.json.notes.length, 1);
  assert.equal(qRes.json.notes[0].id, n1.json.note.id);

  const kindRes = await request('GET', '/notes?kind=board');
  assert.equal(kindRes.json.notes.length, 1);
  assert.equal(kindRes.json.notes[0].id, n2.json.note.id);
});

test('notes: enforces optimistic baseRev conflict checks, tombstones & persistence', async () => {
  const created = await request('POST', '/notes', {
    body: { title: '冲突测试', content: 'v1' },
  });
  const id = created.json.note.id;
  const r1 = created.json.note.rev;

  const updOk = await request('PUT', '/notes/' + id, {
    body: { baseRev: r1, content: 'v2' },
  });
  assert.equal(updOk.status, 200);
  assert.equal(updOk.json.note.content, 'v2');
  const r2 = updOk.json.note.rev;

  const stale = await request('PUT', '/notes/' + id, {
    body: { baseRev: r1, content: 'v-stale' },
  });
  assert.equal(stale.status, 409);
  assert.equal(stale.json.error.code, 'REV_CONFLICT');
  assert.equal(stale.json.error.currentRecord.content, 'v2');

  const del = await request('DELETE', '/notes/' + id + '?baseRev=' + r2);
  assert.equal(del.status, 200);
  assert.equal(del.json.note.deleted, true);

  const active = await request('GET', '/notes');
  assert.equal(active.json.notes.some((n) => n.id === id), false);

  const delta = await request('GET', '/notes?includeDeleted=1&sinceRev=' + r1);
  assert.equal(delta.json.notes.some((n) => n.id === id && n.deleted === true), true);

  // Persist across restart.
  await stopServer();
  startServer();
  await waitForServer();

  const afterRestart = await request('GET', '/notes');
  assert.ok(afterRestart.json.notes.some((n) => n.title === 'OpenClaw 集成备忘'));
});

test('notes SSE & isolation: streams snapshot/upsert/delete and isolates tenant streams', async () => {
  const hostEvents = [];
  const tenantEvents = [];
  let hostPings = 0;

  const hSse = await openSse('/notes/events', HOST_TOKEN, (e, d) => hostEvents.push({ e, d }), () => {
    hostPings += 1;
  });
  const tSse = await openSse('/notes/events', tenantToken, (e, d) => tenantEvents.push({ e, d }));
  try {
    await waitUntil(() => hostEvents.length >= 1 && tenantEvents.length >= 1 && hostPings >= 1, 2500, 'sse init & ping');
    assert.equal(hostEvents[0].e, 'snapshot');
    assert.equal(tenantEvents[0].d.notes.length, 0, 'tenant starts empty');

    const created = await request('POST', '/notes', {
      token: HOST_TOKEN,
      body: { title: 'SSE 实时推送笔记', content: 'Mac 编辑即时同步 Fold S' },
    });
    assert.equal(created.status, 201);

    await waitUntil(() => hostEvents.some((x) => x.e === 'note.upsert' && x.d.note.id === created.json.note.id), 2500, 'upsert sse');
    await new Promise((r) => setTimeout(r, 120));
    assert.equal(tenantEvents.some((x) => x.e === 'note.upsert'), false, 'tenant must not receive host notes SSE');

    const del = await request('DELETE', '/notes/' + created.json.note.id, { token: HOST_TOKEN });
    assert.equal(del.status, 200);
    await waitUntil(() => hostEvents.some((x) => x.e === 'note.delete' && x.d.note.id === created.json.note.id), 2500, 'delete sse');
  } finally {
    hSse.close();
    tSse.close();
  }
});
