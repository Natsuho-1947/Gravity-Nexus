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

// ---------------- Phase 4 Slice 2: chunked upload + resume + versions ----------------

function chunkBuffer(total) {
  const words = [];
  for (let i = 0; i < total; i += 4) {
    words.push(Buffer.from([i % 251, (i + 1) % 251, (i + 2) % 251, (i + 3) % 251]));
  }
  return Buffer.concat(words).subarray(0, total);
}

async function initUpload(payload) {
  return request('POST', '/files/uploads', {
    body: Buffer.from(JSON.stringify(payload)),
    headers: { 'Content-Type': 'application/json' },
  });
}

test('chunked: init, resume query, idempotent chunk, complete with hash check', async () => {
  const total = 2500;
  const chunkSize = 1024;
  const body = chunkBuffer(total);
  const hash = sha256(body);
  const init = await initUpload({
    name: 'chunked.bin', mimeType: 'application/octet-stream', totalSize: total,
    chunkSize, expectedSha256: hash,
  });
  assert.equal(init.status, 201);
  const uploadId = init.json.uploadId;
  assert.equal(init.json.totalChunks, 3);

  const c0 = body.subarray(0, 1024);
  const r0 = await request('PUT', '/files/uploads/' + uploadId + '/chunks/0', {
    body: c0, headers: { 'X-Chunk-Sha256': sha256(c0) },
  });
  assert.equal(r0.status, 200);
  assert.deepEqual(r0.json.uploadedIndices, [0]);
  // 幂等重传同一分片
  const r0b = await request('PUT', '/files/uploads/' + uploadId + '/chunks/0', { body: c0 });
  assert.equal(r0b.status, 200);
  assert.deepEqual(r0b.json.uploadedIndices, [0]);

  // 断点查询：只剩 1、2 未传
  const status = await request('GET', '/files/uploads/' + uploadId);
  assert.deepEqual(status.json.uploadedIndices, [0]);

  const incomplete = await request('POST', '/files/uploads/' + uploadId + '/complete', { body: Buffer.alloc(0) });
  assert.equal(incomplete.status, 400);
  assert.equal(incomplete.json.error.code, 'INCOMPLETE_UPLOAD');

  const c1 = body.subarray(1024, 2048);
  const c2 = body.subarray(2048, 2500);
  await request('PUT', '/files/uploads/' + uploadId + '/chunks/1', { body: c1 });
  await request('PUT', '/files/uploads/' + uploadId + '/chunks/2', { body: c2 });
  const done = await request('POST', '/files/uploads/' + uploadId + '/complete', { body: Buffer.alloc(0) });
  assert.equal(done.status, 201);
  assert.equal(done.json.sha256, hash);
  assert.equal(done.json.size, total);

  const down = await request('GET', '/files/' + done.json.id + '/content');
  assert.equal(down.buffer.equals(body), true);
  // 会话目录已清理
  assert.equal(fs.existsSync(path.join(TEST_STORAGE_DIR, 'uploads', uploadId)), false);
});

test('chunked: chunk hash mismatch rejected', async () => {
  const init = await initUpload({ name: 'badchunk.bin', totalSize: 10, chunkSize: 10 });
  const uploadId = init.json.uploadId;
  const res = await request('PUT', '/files/uploads/' + uploadId + '/chunks/0', {
    body: Buffer.from('0123456789'), headers: { 'X-Chunk-Sha256': sha256(Buffer.from('other')) },
  });
  assert.equal(res.status, 400);
  assert.equal(res.json.error.code, 'HASH_MISMATCH');
});

test('chunked: full hash mismatch at completion rejected without polluting store', async () => {
  const body = Buffer.from('final-hash-bad');
  const init = await initUpload({
    name: 'fullbad.bin', totalSize: body.length, chunkSize: body.length,
    expectedSha256: sha256(Buffer.from('other')),
  });
  const uploadId = init.json.uploadId;
  await request('PUT', '/files/uploads/' + uploadId + '/chunks/0', { body });
  const res = await request('POST', '/files/uploads/' + uploadId + '/complete', { body: Buffer.alloc(0) });
  assert.equal(res.status, 400);
  assert.equal(res.json.error.code, 'HASH_MISMATCH');
  const list = await request('GET', '/files');
  assert.equal(list.json.files.some((f) => f.name === 'fullbad.bin'), false);
});

test('chunked: update existing file enforces baseRev and returns 409', async () => {
  const baseBody = Buffer.from('v1-content');
  const up = await request('POST', '/files', { body: baseBody, headers: { 'X-File-Name': 'chunkrev.txt' } });
  const id = up.json.id;
  const next = Buffer.from('v2-via-chunks');
  const init = await initUpload({
    name: 'chunkrev.txt', totalSize: next.length, chunkSize: next.length,
    expectedSha256: sha256(next), fileId: id, baseRev: 999,
  });
  assert.equal(init.status, 201);
  const uploadId = init.json.uploadId;
  await request('PUT', '/files/uploads/' + uploadId + '/chunks/0', { body: next });
  const complete = await request('POST', '/files/uploads/' + uploadId + '/complete', { body: Buffer.alloc(0) });
  assert.equal(complete.status, 409);
  assert.equal(complete.json.error.code, 'REV_CONFLICT');
});

test('versions: update archives old bytes, list and download version', async () => {
  const v1 = Buffer.from('version-one');
  const v2 = Buffer.from('version-two');
  const up = await request('POST', '/files', { body: v1, headers: { 'X-File-Name': 'hist.txt' } });
  const id = up.json.id;
  const upd = await request('PUT', '/files/' + id + '/content', {
    body: v2, headers: { 'X-Base-Rev': String(up.json.rev) },
  });
  assert.equal(upd.status, 200);
  assert.equal(upd.json.rev, 2);

  const list = await request('GET', '/files/' + id + '/versions');
  assert.equal(list.status, 200);
  assert.equal(list.json.versions.length, 1);
  assert.equal(list.json.versions[0].rev, 1);
  assert.equal(list.json.versions[0].sha256, sha256(v1));

  const dl = await request('GET', '/files/' + id + '/versions/1/content');
  assert.equal(dl.status, 200);
  assert.equal(dl.buffer.equals(v1), true);
  assert.equal(dl.headers['x-file-sha256'], sha256(v1));
});

test('versions: delete removes file and archived versions', async () => {
  const up = await request('POST', '/files', { body: Buffer.from('a'), headers: { 'X-File-Name': 'hist-del.txt' } });
  const id = up.json.id;
  await request('PUT', '/files/' + id + '/content', { body: Buffer.from('b'), headers: { 'X-Base-Rev': '1' } });
  const dir = path.join(TEST_STORAGE_DIR, 'versions', id);
  assert.equal(fs.existsSync(dir), true);
  const del = await request('DELETE', '/files/' + id);
  assert.equal(del.status, 200);
  assert.equal(fs.existsSync(dir), false);
  const v = await request('GET', '/files/' + id + '/versions');
  assert.equal(v.status, 404);
});

test('chunked: cancel removes upload session', async () => {
  const init = await initUpload({ name: 'cancel.bin', totalSize: 100, chunkSize: 50 });
  const uploadId = init.json.uploadId;
  const dir = path.join(TEST_STORAGE_DIR, 'uploads', uploadId);
  assert.equal(fs.existsSync(dir), true);
  const del = await request('DELETE', '/files/uploads/' + uploadId);
  assert.equal(del.status, 200);
  assert.equal(fs.existsSync(dir), false);
  const after = await request('GET', '/files/uploads/' + uploadId);
  assert.equal(after.status, 404);
});

test('folder-sync: nested relative path round-trips via chunked upload and list', async () => {
  const payload = Buffer.from('nested folder sync content', 'utf8');
  const fullSha = crypto.createHash('sha256').update(payload).digest('hex');
  const relPath = 'docs/子目录/readme.md';
  const init = await initUpload({
    name: relPath,
    mimeType: 'text/markdown',
    totalSize: payload.length,
    chunkSize: 64,
    expectedSha256: fullSha
  });
  assert.equal(init.status, 201);
  const put = await request('PUT', '/files/uploads/' + init.json.uploadId + '/chunks/0', {
    body: payload,
    headers: { 'X-Chunk-Sha256': fullSha }
  });
  assert.equal(put.status, 200);
  const fin = await request('POST', '/files/uploads/' + init.json.uploadId + '/complete', { json: {} });
  assert.equal(fin.status, 201);
  assert.equal(fin.json.name, relPath);
  const list = await request('GET', '/files');
  assert.equal(list.status, 200);
  const found = list.json.files.find((f) => f.id === fin.json.id);
  assert.equal(found.name, relPath);
  const dl = await request('GET', '/files/' + fin.json.id + '/content');
  assert.equal(dl.status, 200);
  assert.equal(dl.buffer.equals(payload), true);
  await request('DELETE', '/files/' + fin.json.id);
});

test('files SSE: /files/events streams snapshot and live upsert/delete notifications', async () => {
  const unauth = await request('GET', '/files/events', { token: false });
  assert.equal(unauth.status, 401);

  const frames = [];
  let raw = '';
  let reqObj = null;
  let resolveWait = null;
  const waitForCount = (n) => new Promise((resolve, reject) => {
    if (frames.length >= n) return resolve();
    const timer = setTimeout(() => reject(new Error('SSE timeout waiting for ' + n + ' frames, got ' + frames.length)), 4000);
    resolveWait = () => {
      if (frames.length >= n) {
        clearTimeout(timer);
        resolveWait = null;
        resolve();
      }
    };
  });

  await new Promise((resolve, reject) => {
    reqObj = http.request({
      host: '127.0.0.1',
      port: TEST_PORT,
      method: 'GET',
      path: '/files/events',
      headers: { Authorization: 'Bearer ' + TOKEN, Accept: 'text/event-stream' },
    }, (res) => {
      assert.equal(res.statusCode, 200);
      assert.match(String(res.headers['content-type']), /text\/event-stream/);
      res.on('data', (chunk) => {
        raw += chunk.toString('utf8');
        let idx = raw.indexOf('\n\n');
        while (idx !== -1) {
          const block = raw.slice(0, idx);
          raw = raw.slice(idx + 2);
          let event = 'message';
          let data = '';
          for (const line of block.split('\n')) {
            if (line.startsWith('event:')) event = line.slice(6).trim();
            if (line.startsWith('data:')) data += line.slice(5).trim();
          }
          if (data !== '') {
            frames.push({ event, data: JSON.parse(data) });
            if (resolveWait) resolveWait();
          }
          idx = raw.indexOf('\n\n');
        }
      });
      resolve();
    });
    reqObj.on('error', reject);
    reqObj.end();
  });

  try {
    await waitForCount(1);
    assert.equal(frames[0].event, 'snapshot');

    const body1 = Buffer.from('sse-v1', 'utf8');
    const created = await request('POST', '/files', {
      body: body1,
      headers: {
        'X-File-Name': 'sse-demo.txt',
        'Content-Type': 'text/plain',
        'X-File-Sha256': sha256(body1),
      },
    });
    assert.equal(created.status, 201);
    await waitForCount(2);
    assert.equal(frames[1].event, 'file.changed');
    assert.equal(frames[1].data.action, 'upsert');
    assert.equal(frames[1].data.id, created.json.id);
    assert.equal(frames[1].data.name, 'sse-demo.txt');
    assert.equal(frames[1].data.rev, 1);

    const body2 = Buffer.from('sse-v2', 'utf8');
    const updated = await request('PUT', '/files/' + created.json.id + '/content', {
      body: body2,
      headers: {
        'X-Base-Rev': '1',
        'Content-Type': 'text/plain',
        'X-File-Sha256': sha256(body2),
      },
    });
    assert.equal(updated.status, 200);
    await waitForCount(3);
    assert.equal(frames[2].event, 'file.changed');
    assert.equal(frames[2].data.action, 'upsert');
    assert.equal(frames[2].data.id, created.json.id);
    assert.equal(frames[2].data.rev, 2);

    const del = await request('DELETE', '/files/' + created.json.id);
    assert.equal(del.status, 200);
    await waitForCount(4);
    assert.equal(frames[3].event, 'file.changed');
    assert.equal(frames[3].data.action, 'delete');
    assert.equal(frames[3].data.id, created.json.id);
  } finally {
    if (reqObj) reqObj.destroy();
  }
});
