/**
 * Phase 4 Slice 1 regression suite — Storage Node prototype (/files).
 * Phase 4 Slice 1 回归测试 —— Storage Node 原型（/files）。
 *
 * Isolated server instance (GNX_PORT + GNX_DATA_DIR + GNX_STORAGE_DIR temp),
 * never touches real backend/data. / 隔离实例，绝不触碰真实数据目录。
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

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = Number(process.env.GNX_STORAGE_TEST_PORT) > 0
  ? Number(process.env.GNX_STORAGE_TEST_PORT) : 18766;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-storage-test-' + process.pid);
const TEST_STORAGE_DIR = path.join(TEST_DATA_DIR, 'files-root');
const TOKEN = 'gnx-dev-token';
const MAX_BYTES = 2048;

let child = null;

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function request(method, reqPath, options) {
  const opts = options || {};
  return new Promise((resolve, reject) => {
    const headers = {};
    if (opts.token !== false) {
      headers.Authorization = 'Bearer ' + TOKEN;
    }
    const body = opts.body === undefined ? null : opts.body;
    if (body !== null) {
      headers['Content-Length'] = body.length;
    }
    Object.assign(headers, opts.headers || {});
    const req = http.request(
      { host: '127.0.0.1', port: TEST_PORT, method, path: reqPath, headers },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const buf = Buffer.concat(chunks);
          let json = null;
          const text = buf.toString('utf8');
          try {
            json = text === '' ? null : JSON.parse(text);
          } catch (e) {
            json = null;
          }
          resolve({ status: res.statusCode, json, text, headers: res.headers, buffer: buf });
        });
      }
    );
    req.on('error', reject);
    if (body !== null) {
      req.write(body);
    }
    req.end();
  });
}

async function waitForServer() {
  for (let i = 0; i < 100; i++) {
    try {
      const res = await request('GET', '/files');
      if (res.status === 200) {
        return;
      }
    } catch (e) {
      // not ready yet
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('storage test server did not become ready');
}

function startServer() {
  child = spawn(NODE_BIN(), [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
      GNX_STORAGE_DIR: TEST_STORAGE_DIR,
      GNX_STORAGE_MAX_BYTES: String(MAX_BYTES),
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
}

function NODE_BIN() {
  return process.execPath;
}

function stopServer() {
  return new Promise((resolve) => {
    if (child === null) {
      return resolve();
    }
    child.once('exit', () => {
      child = null;
      resolve();
    });
    child.kill('SIGKILL');
  });
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  startServer();
  await waitForServer();
});

after(async () => {
  await stopServer();
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('storage: rejects requests without bearer token', async () => {
  const res = await request('GET', '/files', { token: false });
  assert.equal(res.status, 401);
  assert.equal(res.json.error.code, 'UNAUTHORIZED');
});

test('storage: upload, list metadata and download bytes with matching sha256', async () => {
  const body = Buffer.from('hello gnx storage');
  const hash = sha256(body);
  const up = await request('POST', '/files', {
    body,
    headers: {
      'Content-Type': 'text/plain',
      'X-File-Name': 'hello.txt',
      'X-File-Sha256': hash,
    },
  });
  assert.equal(up.status, 201);
  assert.equal(up.json.name, 'hello.txt');
  assert.equal(up.json.size, body.length);
  assert.equal(up.json.sha256, hash);
  assert.equal(up.json.rev, 1);

  const list = await request('GET', '/files');
  assert.equal(list.status, 200);
  assert.equal(list.json.files.length, 1);
  assert.equal(list.json.files[0].id, up.json.id);

  const down = await request('GET', '/files/' + up.json.id + '/content');
  assert.equal(down.status, 200);
  assert.equal(down.buffer.equals(body), true);
  assert.equal(down.headers['x-file-sha256'], hash);
  assert.equal(Number(down.headers['content-length']), body.length);
});

test('storage: rejects hash mismatch without writing', async () => {
  const body = Buffer.from('tampered payload');
  const res = await request('POST', '/files', {
    body,
    headers: { 'X-File-Name': 'bad.txt', 'X-File-Sha256': sha256(Buffer.from('other')) },
  });
  assert.equal(res.status, 400);
  assert.equal(res.json.error.code, 'HASH_MISMATCH');
  const list = await request('GET', '/files');
  assert.equal(list.json.files.some((f) => f.name === 'bad.txt'), false);
});

test('storage: update requires matching baseRev and bumps rev', async () => {
  const body = Buffer.from('v1');
  const up = await request('POST', '/files', { body, headers: { 'X-File-Name': 'rev.txt' } });
  const id = up.json.id;
  const stale = await request('PUT', '/files/' + id + '/content', {
    body: Buffer.from('v2-stale'),
    headers: { 'X-Base-Rev': '999' },
  });
  assert.equal(stale.status, 409);
  assert.equal(stale.json.error.code, 'REV_CONFLICT');

  const ok = await request('PUT', '/files/' + id + '/content', {
    body: Buffer.from('v2'),
    headers: { 'X-Base-Rev': String(up.json.rev) },
  });
  assert.equal(ok.status, 200);
  assert.equal(ok.json.rev, up.json.rev + 1);
  const down = await request('GET', '/files/' + id + '/content');
  assert.equal(down.buffer.toString('utf8'), 'v2');
});

test('storage: rejects oversize body with 413', async () => {
  const body = Buffer.alloc(MAX_BYTES + 16, 1);
  const res = await request('POST', '/files', { body, headers: { 'X-File-Name': 'big.bin' } });
  assert.equal(res.status, 413);
  assert.equal(res.json.error.code, 'BODY_TOO_LARGE');
});

test('storage: path traversal ids are rejected', async () => {
  const res = await request('GET', '/files/..%2F..%2Fetc%2Fpasswd/content');
  assert.equal(res.status, 400);
  assert.equal(res.json.error.code, 'INVALID_ID');
});

test('storage: metadata survives a server restart', async () => {
  const body = Buffer.from('persist me');
  const up = await request('POST', '/files', { body, headers: { 'X-File-Name': 'persist.txt' } });
  await stopServer();
  startServer();
  await waitForServer();
  const list = await request('GET', '/files');
  const item = list.json.files.find((f) => f.id === up.json.id);
  assert.ok(item);
  assert.equal(item.sha256, sha256(body));
  const down = await request('GET', '/files/' + up.json.id + '/content');
  assert.equal(down.buffer.equals(body), true);
});

test('storage: delete removes metadata and blob', async () => {
  const body = Buffer.from('delete me');
  const up = await request('POST', '/files', { body, headers: { 'X-File-Name': 'del.txt' } });
  const del = await request('DELETE', '/files/' + up.json.id);
  assert.equal(del.status, 200);
  const list = await request('GET', '/files');
  assert.equal(list.json.files.some((f) => f.id === up.json.id), false);
  const down = await request('GET', '/files/' + up.json.id + '/content');
  assert.equal(down.status, 404);
  const blob = path.join(TEST_STORAGE_DIR, 'files', up.json.id + '.bin');
  assert.equal(fs.existsSync(blob), false);
});

test('storage: URI-encoded non-ASCII file names round-trip correctly', async () => {
  const body = Buffer.from('会议内容');
  const name = '会议纪要 2026.txt';
  const up = await request('POST', '/files', {
    body,
    headers: {
      'Content-Type': 'text/plain',
      'X-File-Name': encodeURIComponent(name),
      'X-File-Name-Encoding': 'uri',
    },
  });
  assert.equal(up.status, 201);
  assert.equal(up.json.name, name);
  const list = await request('GET', '/files');
  const item = list.json.files.find((f) => f.id === up.json.id);
  assert.ok(item);
  assert.equal(item.name, name);
  const down = await request('GET', '/files/' + up.json.id + '/content');
  assert.equal(down.buffer.equals(body), true);
});

test('storage: invalid URI-encoded name is rejected', async () => {
  const res = await request('POST', '/files', {
    body: Buffer.from('x'),
    headers: { 'X-File-Name': '%E0%A4%A', 'X-File-Name-Encoding': 'uri' },
  });
  assert.equal(res.status, 400);
  assert.equal(res.json.error.code, 'INVALID_NAME');
});
