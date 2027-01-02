/**
 * PR #11 review fix regression suite — backend/server.js
 * PR #11 审查修复回归测试（服务端九步管线 + 空值统一）
 *
 * Runs against an ISOLATED server instance: private port (GNX_PORT) + temp
 * data dir (GNX_DATA_DIR). The real backend/data/tasks.json registry is
 * never touched.
 * 全部用例跑在隔离实例上（独立端口 + 临时数据目录），绝不触碰真实登记表
 * backend/data/tasks.json。
 *
 * Run / 运行方式：
 *   node --test backend/test/
 */

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');

const NODE_BIN = process.execPath;
const SERVER_JS = path.join(__dirname, '..', 'server.js');
const TEST_PORT = Number(process.env.GNX_TEST_PORT) > 0 ? Number(process.env.GNX_TEST_PORT) : 18765;
// PR #14 P2-1：临时数据目录可移植化——环境变量显式指定优先，否则用系统临时目录
// （os.tmpdir() 在 Fold S/OpenHarmony 与 macOS/CI 均可写，替代设备专属硬编码路径）。
const TEST_DATA_DIR = process.env.GNX_TEST_DATA_DIR
  || path.join(os.tmpdir(), 'gnx-backend-test-' + process.pid);
const TOKEN = 'gnx-dev-token';

let child = null;
let opCounter = 0;

function request(method, reqPath, body) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : Buffer.from(JSON.stringify(body));
    const headers = { Authorization: 'Bearer ' + TOKEN };
    if (data !== null) {
      headers['Content-Type'] = 'application/json';
      headers['Content-Length'] = data.length;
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
    if (data !== null) {
      req.write(data);
    }
    req.end();
  });
}

async function waitForServer(tries) {
  for (let i = 0; i < tries; i++) {
    try {
      const res = await request('GET', '/agent/tasks');
      if (res.status === 200) {
        return;
      }
    } catch (e) {
      // not up yet / 尚未就绪
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('test server did not become ready');
}

// Build an op. entityType handling:
//  - key absent → property omitted from JSON (legacy op format)
//  - entityType: '' or a non-string → property present with that exact value
// entityType 语义：不传该键 = 旧格式；传 '' / 非字符串 = 显式畸形值。
function op(o) {
  const x = {
    opId: o.opId !== undefined ? o.opId : 'op-' + (++opCounter),
    entityId: o.entityId,
    opType: o.opType,
    baseRev: o.baseRev,
    newRev: o.newRev,
    actor: 'user',
  };
  if ('entityType' in o) {
    x.entityType = o.entityType;
  }
  if (o.payload !== undefined) {
    x.payload = o.payload;
  }
  return x;
}

async function submitOps(ops) {
  const res = await request('POST', '/agent/tasks/ops', { deviceId: 'test-device', ops });
  assert.equal(res.status, 200);
  return res.json;
}

function registryTask(id) {
  return async () => {
    const res = await request('GET', '/agent/tasks');
    assert.equal(res.status, 200);
    for (const t of res.json.tasks) {
      if (t.id === id) {
        return t;
      }
    }
    return null;
  };
}

before(async () => {
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
  fs.mkdirSync(TEST_DATA_DIR, { recursive: true });
  child = spawn(NODE_BIN, [SERVER_JS], {
    env: {
      ...process.env,
      GNX_PORT: String(TEST_PORT),
      GNX_DATA_DIR: TEST_DATA_DIR,
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', () => {});
  child.stderr.on('data', () => {});
  await waitForServer(100);
});

after(async () => {
  if (child !== null) {
    child.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, 200));
    child = null;
  }
  fs.rmSync(TEST_DATA_DIR, { recursive: true, force: true });
});

test('fix #6: legacy op without entityType is applied and stored as project', async () => {
  const resp = await submitOps([op({ entityId: 'p-test-1', opType: 'upsert', baseRev: 0, newRev: 1, payload: { name: 'A' } })]);
  assert.equal(resp.results.length, 1);
  assert.equal(resp.results[0].status, 'applied');
  assert.ok(resp.registryRev >= 1);
  const stored = await registryTask('p-test-1')();
  assert.notEqual(stored, null);
  assert.equal(stored.entityType, 'project');
  assert.equal(stored.name, 'A');
});

test('fix #6: op with explicit empty-string entityType is invalid (no silent coercion to project)', async () => {
  const before = await request('GET', '/agent/tasks');
  const resp = await submitOps([op({ entityId: 'p-empty-et', opType: 'upsert', baseRev: 0, newRev: 1, entityType: '', payload: { name: 'X' } })]);
  assert.equal(resp.results[0].status, 'invalid');
  const after = await request('GET', '/agent/tasks');
  assert.equal(after.json.registryRev, before.json.registryRev, 'invalid op must not advance registryRev');
  assert.equal(await registryTask('p-empty-et')(), null, 'invalid op must not persist a record');
});

test('fix #6: op with non-string entityType is invalid', async () => {
  const resp = await submitOps([op({ entityId: 'p-num-et', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 123, payload: { name: 'X' } })]);
  assert.equal(resp.results[0].status, 'invalid');
  assert.equal(await registryTask('p-num-et')(), null);
});

test('fix #4/#6: unknown non-empty entityType is applied as-is (forward compatibility, not coerced to project)', async () => {
  const resp = await submitOps([op({ entityId: 'n-test-1', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 'note', payload: { name: 'N' } })]);
  assert.equal(resp.results[0].status, 'applied');
  const stored = await registryTask('n-test-1')();
  assert.notEqual(stored, null);
  assert.equal(stored.entityType, 'note');
});

test('fix #4: type guard — op entityType mismatching stored type is invalid', async () => {
  // p-test-1 is stored as 'project'; a schedule op against it must be rejected
  const resp = await submitOps([op({ entityId: 'p-test-1', opType: 'upsert', baseRev: 1, newRev: 2, entityType: 'schedule', payload: { name: 'S' } })]);
  assert.equal(resp.results[0].status, 'invalid');
});

test('fix #4: payload entityType explicitly mismatching op entityType is invalid', async () => {
  const resp = await submitOps([op({ entityId: 'p-test-2', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 'project', payload: { name: 'X', entityType: 'schedule' } })]);
  assert.equal(resp.results[0].status, 'invalid');
  assert.equal(await registryTask('p-test-2')(), null);
});

test('fix #4: payload entityType absent is filled with the op entityType', async () => {
  const resp = await submitOps([op({ entityId: 's-test-1', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 'schedule', payload: { name: 'S' } })]);
  assert.equal(resp.results[0].status, 'applied');
  const stored = await registryTask('s-test-1')();
  assert.notEqual(stored, null);
  assert.equal(stored.entityType, 'schedule');
});

test('pipeline: stale baseRev yields conflict with currentRecord', async () => {
  const resp = await submitOps([op({ entityId: 'p-test-1', opType: 'upsert', baseRev: 0, newRev: 5, entityType: 'project', payload: { name: 'stale' } })]);
  assert.equal(resp.results[0].status, 'conflict');
  assert.ok(resp.results[0].currentRecord !== null && resp.results[0].currentRecord !== undefined);
  assert.equal(resp.results[0].currentRecord.id, 'p-test-1');
});

test('pipeline: delete with matching rev is applied and produces a tombstone', async () => {
  const upd = await submitOps([op({ entityId: 'p-test-1', opType: 'upsert', baseRev: 1, newRev: 2, entityType: 'project', payload: { name: 'A2' } })]);
  assert.equal(upd.results[0].status, 'applied');
  const del = await submitOps([op({ opId: 'op-del-1', entityId: 'p-test-1', opType: 'delete', baseRev: 2, newRev: 3, entityType: 'project' })]);
  assert.equal(del.results[0].status, 'applied');
  const stored = await registryTask('p-test-1')();
  assert.notEqual(stored, null);
  assert.equal(stored.deleted, true);
  assert.equal(stored.revision, 3);
});

test('pipeline: duplicate opId is detected within the idempotency window', async () => {
  const dup = await submitOps([op({ opId: 'op-del-1', entityId: 'p-test-1', opType: 'delete', baseRev: 2, newRev: 3, entityType: 'project' })]);
  assert.equal(dup.results[0].status, 'duplicate');
});

test('registry: full-table GET returns normalized records and monotonic registryRev', async () => {
  const res = await request('GET', '/agent/tasks');
  assert.equal(res.status, 200);
  assert.ok(Array.isArray(res.json.tasks));
  assert.ok(res.json.tasks.length >= 3);
  assert.ok(typeof res.json.registryRev === 'number' && res.json.registryRev >= 3);
});

test('legacy full-table POST: preserved done state and refusal when unrepresentable data exists', async () => {
  // Registry currently holds schedule + unknown-type + tombstone records —
  // a legacy whole-table replacement must be refused (409), not silently wipe them.
  const refused = await request('POST', '/agent/tasks', {
    tasks: [{ id: 'p-full-1', name: 'F', revision: 1 }],
  });
  assert.equal(refused.status, 409);
  assert.equal(refused.json.error.code, 'SCHEDULE_RECORDS_PRESENT');

  // done-preservation on a clean registry: spin up behavior via a registry
  // that only holds plain project records. Current registry has schedule
  // records, so the preservation path is verified by direct op behavior:
  // an update payload without done must not wipe a stored done=true.
  const create = await submitOps([op({ entityId: 'p-done-1', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 'project', payload: { name: 'D', done: true, doneAt: '2026-12-06T00:00:00.000Z' } })]);
  assert.equal(create.results[0].status, 'applied');
  const edit = await submitOps([op({ entityId: 'p-done-1', opType: 'upsert', baseRev: 1, newRev: 2, entityType: 'project', payload: { name: 'D2' } })]);
  assert.equal(edit.results[0].status, 'applied');
  const stored = await registryTask('p-done-1')();
  assert.equal(stored.done, true, 'field-less edit must preserve stored done state');
  assert.equal(stored.doneAt, '2026-12-06T00:00:00.000Z');
  assert.equal(stored.name, 'D2');
});

test('project status passthrough: active/paused/archived round-trip cleanly via ops', async () => {
  const c = await submitOps([
    op({ entityId: 'p-status-1', opType: 'upsert', baseRev: 0, newRev: 1, entityType: 'project', payload: { name: 'PausedProj', status: 'paused', done: false } }),
  ]);
  assert.equal(c.results[0].status, 'applied');
  let stored = await registryTask('p-status-1')();
  assert.equal(stored.status, 'paused');
  assert.equal(stored.done, false);

  const u = await submitOps([
    op({ entityId: 'p-status-1', opType: 'upsert', baseRev: 1, newRev: 2, entityType: 'project', payload: { name: 'ArchivedProj', status: 'archived', done: false } }),
  ]);
  assert.equal(u.results[0].status, 'applied');
  stored = await registryTask('p-status-1')();
  assert.equal(stored.status, 'archived');
});

test('linked resources passthrough: linkedNoteIds and linkedFilePaths survive ops round-trip', async () => {
  const res = await submitOps([
    op({
      entityId: 'p-links-1',
      opType: 'upsert',
      baseRev: 0,
      newRev: 1,
      entityType: 'project',
      payload: {
        name: 'LinkedProj',
        status: 'active',
        linkedNoteIds: ['note_a', 'note_b'],
        linkedFilePaths: ['docs/spec.pdf', 'hardware/BOM_v2.xlsx'],
      },
    }),
  ]);
  assert.equal(res.results[0].status, 'applied');
  const stored = await registryTask('p-links-1')();
  assert.deepEqual(stored.linkedNoteIds, ['note_a', 'note_b']);
  assert.deepEqual(stored.linkedFilePaths, ['docs/spec.pdf', 'hardware/BOM_v2.xlsx']);
});
