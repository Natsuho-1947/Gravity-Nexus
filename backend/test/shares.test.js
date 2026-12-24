/**
 * Ephemeral board share regression suite (/shares + ShareStore).
 * Covers: creation with bundled file snapshot isolation, password protection (scrypt),
 * TTL expiry & physical blob deletion, file restore after original deletion,
 * manual destroy, and auth enforcement.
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

const { ShareStore } = require('../shares/store');
const { FileStore } = require('../storage/store');

const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = Number(process.env.GNX_SHARES_TEST_PORT) > 0
  ? Number(process.env.GNX_SHARES_TEST_PORT) : 18771;
const TEST_DATA_DIR = path.join(os.tmpdir(), 'gnx-shares-test-' + process.pid);
const TOKEN = 'gnx-dev-token';

let child = null;

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function request(method, reqPath, options) {
  const opts = options || {};
  return new Promise((resolve, reject) => {
    const headers = Object.assign({}, opts.headers || {});
    if (opts.token !== false) {
      headers.Authorization = 'Bearer ' + TOKEN;
    }
    let rawBody = null;
    if (opts.rawBody !== undefined) {
      rawBody = opts.rawBody;
    } else if (opts.body !== undefined) {
      rawBody = Buffer.from(JSON.stringify(opts.body), 'utf8');
      headers['Content-Type'] = 'application/json';
    }
    if (rawBody !== null) {
      headers['Content-Length'] = rawBody.length;
    }
    const req = http.request(
      { host: '127.0.0.1', port: TEST_PORT, method, path: reqPath, headers },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const buffer = Buffer.concat(chunks);
          const text = buffer.toString('utf8');
          let json = null;
          try {
            json = text === '' ? null : JSON.parse(text);
          } catch (e) {
            json = null;
          }
          resolve({ status: res.statusCode, json, text, buffer, headers: res.headers });
        });
      }
    );
    req.on('error', reject);
    if (rawBody !== null) req.write(rawBody);
    req.end();
  });
}

async function waitForServer(tries) {
  for (let i = 0; i < tries; i++) {
    try {
      const res = await request('GET', '/health', { token: false });
      if (res.status === 200) return;
    } catch (e) {
      // retry
    }
    await new Promise((r) => setTimeout(r, 80));
  }
  throw new Error('shares test server did not become ready');
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  child = spawn(process.execPath, [SERVER_JS], {
    env: Object.assign({}, process.env, {
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
      GNX_SHARE_SWEEP_MS: '60',
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  await waitForServer(50);
});

after(async () => {
  if (child && child.exitCode === null) {
    const exiting = new Promise((resolve) => child.once('exit', resolve));
    child.kill('SIGTERM');
    await exiting;
  }
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('ShareStore unit: TTL expiry purges blobs and returns 410 SHARE_EXPIRED', () => {
  const dir = path.join(os.tmpdir(), 'gnx-share-unit-' + process.pid);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  let fakeNow = Date.parse('2026-12-24T01:00:00.000Z');
  try {
    const fileStore = new FileStore({ dataDir: path.join(dir, 'files-root') });
    const content = Buffer.from('hello snapshot audio');
    const savedFile = fileStore.put({
      name: 'note.m4a',
      mimeType: 'audio/mp4',
      buffer: content,
    });

    const shareStore = new ShareStore({ dataDir: dir, nowFn: () => fakeNow });
    const meta = shareStore.create({
      title: '限时语音脑图',
      password: '秘密密码',
      ttlHours: 1,
      pack: {
        format: 'gnx-board-pack',
        v: 1,
        title: '限时语音脑图',
        nodes: [
          { id: 'n1', kind: 'text', text: '主题', x: 0, y: 0, w: 160, h: 56 },
          { id: 'n2', kind: 'file', text: 'note.m4a', x: 200, y: 0, w: 200, h: 68, fileRef: { fileId: savedFile.id, name: 'note.m4a', mime: 'audio/mp4', size: content.length, sha256: savedFile.sha256 } },
        ],
        edges: [{ id: 'e1', from: 'n1', to: 'n2' }],
        fileRefs: [{ fileId: savedFile.id, name: 'note.m4a', mime: 'audio/mp4', size: content.length, sha256: savedFile.sha256 }],
      },
    }, fileStore);

    assert.equal(meta.hasPassword, true);
    assert.equal(meta.fileCount, 1);
    assert.equal(fs.existsSync(shareStore.blobPath(meta.id, savedFile.id)), true);

    // Wrong password rejected
    assert.throws(() => shareStore.open(meta.id, 'wrong'), (e) => e.status === 403 && e.code === 'INVALID_PASSWORD');

    // Original deleted -> snapshot still intact!
    fileStore.remove(savedFile.id);
    const opened = shareStore.open(meta.id, '秘密密码');
    assert.equal(opened.pack.nodes.length, 2);
    const restored = shareStore.restoreFilesToLibrary(meta.id, '秘密密码', fileStore);
    assert.equal(restored.restoredCount, 1);
    assert.ok(restored.mapping[savedFile.id].fileId);

    // Advance past 1h -> purged + 410
    fakeNow += 3600 * 1000 + 10;
    assert.throws(() => shareStore.open(meta.id, '秘密密码'), (e) => e.status === 410 && e.code === 'SHARE_EXPIRED');
    assert.equal(fs.existsSync(shareStore.shareDir(meta.id)), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('HTTP /shares: end-to-end create, isolate from /files, password open, download, destroy', async () => {
  // Unauth rejected
  const unauth = await request('GET', '/shares', { token: false });
  assert.equal(unauth.status, 401);

  // Upload an image-like file to /files
  const imgBuf = Buffer.from('FAKE_PNG_BYTES_12345');
  const uploaded = await request('POST', '/files', {
    rawBody: imgBuf,
    headers: {
      'X-File-Name': encodeURIComponent('封面.png'),
      'X-File-Name-Encoding': 'uri',
      'Content-Type': 'image/png',
      'X-File-Sha256': sha256(imgBuf),
    },
  });
  assert.equal(uploaded.status, 201);
  const fileId = uploaded.json.id;

  // Create password-protected board share
  const createRes = await request('POST', '/shares', {
    body: {
      title: 'Q1 架构分享',
      password: '猫猫密码123',
      ttlHours: 24,
      recipientIds: ['c-seed-1'],
      pack: {
        format: 'gnx-board-pack',
        v: 1,
        title: 'Q1 架构分享',
        nodes: [
          { id: 'a', kind: 'file', text: '封面.png', x: 0, y: 0, w: 208, h: 148, fileRef: { fileId, name: '封面.png', mime: 'image/png', size: imgBuf.length, sha256: uploaded.json.sha256 } },
        ],
        edges: [],
        fileRefs: [{ fileId, name: '封面.png', mime: 'image/png', size: imgBuf.length, sha256: uploaded.json.sha256 }],
      },
    },
  });
  assert.equal(createRes.status, 201);
  const shareId = createRes.json.id;
  assert.equal(createRes.json.hasPassword, true);
  assert.equal(createRes.json.fileCount, 1);
  assert.equal(createRes.json.passwordHash, undefined);

  // /files list must NOT contain share packs
  const filesList = await request('GET', '/files');
  assert.equal(filesList.status, 200);
  assert.equal(filesList.json.files.length, 1);
  assert.equal(filesList.json.files[0].id, fileId);

  // Meta endpoint hides pack payload
  const metaRes = await request('GET', '/shares/' + shareId + '/meta');
  assert.equal(metaRes.status, 200);
  assert.equal(metaRes.json.pack, undefined);
  assert.equal(metaRes.json.hasPassword, true);

  // Wrong password rejected
  const badOpen = await request('POST', '/shares/' + shareId + '/open', { body: { password: 'wrong' } });
  assert.equal(badOpen.status, 403);

  // Correct password opens pack
  const goodOpen = await request('POST', '/shares/' + shareId + '/open', { body: { password: '猫猫密码123' } });
  assert.equal(goodOpen.status, 200);
  assert.equal(goodOpen.json.pack.nodes.length, 1);

  // Bundled file download requires password header (URI encoded for unicode)
  const noPwFile = await request('GET', '/shares/' + shareId + '/files/' + fileId + '/content');
  assert.equal(noPwFile.status, 403);

  const okFile = await request('GET', '/shares/' + shareId + '/files/' + fileId + '/content', {
    headers: {
      'X-Share-Password': encodeURIComponent('猫猫密码123'),
      'X-Share-Password-Encoding': 'uri',
    },
  });
  assert.equal(okFile.status, 200);
  assert.deepEqual(okFile.buffer, imgBuf);

  // Destroy share -> original file in /files MUST remain intact
  const delRes = await request('DELETE', '/shares/' + shareId);
  assert.equal(delRes.status, 200);
  const afterMeta = await request('GET', '/shares/' + shareId + '/meta');
  assert.equal(afterMeta.status, 410);
  const origFile = await request('GET', '/files/' + fileId + '/content');
  assert.equal(origFile.status, 200);
  assert.deepEqual(origFile.buffer, imgBuf);
});
