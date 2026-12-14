'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { blobSha, loadSyncState, saveSyncState, evaluatePushSafety } = require('../sync_state');

test('guard allows clean local edits when remote matches baseline', () => {
  const localFilesMap = new Map([['a.ets', 'sha-a2'], ['b.ets', 'sha-b1']]);
  const remoteMap = new Map([['a.ets', 'sha-a1'], ['b.ets', 'sha-b1']]);
  const state = { branches: { main: { commitSha: 'c1', files: { 'a.ets': 'sha-a1', 'b.ets': 'sha-b1' } } } };

  const res = evaluatePushSafety({ state, branch: 'main', remoteCommitSha: 'c1', localFilesMap, remoteMap });
  assert.equal(res.ok, true);
  assert.equal(res.issues.length, 0);
});

test('guard blocks stale local snapshot when remote updated another file', () => {
  // Hakimi pushed a.ets -> sha-a2 on commit c2; DevEco edited b.ets -> sha-b2 without pulling c2.
  const localFilesMap = new Map([['a.ets', 'sha-a1'], ['b.ets', 'sha-b2']]);
  const remoteMap = new Map([['a.ets', 'sha-a2'], ['b.ets', 'sha-b1']]);
  const state = { branches: { main: { commitSha: 'c1', files: { 'a.ets': 'sha-a1', 'b.ets': 'sha-b1' } } } };

  const res = evaluatePushSafety({ state, branch: 'main', remoteCommitSha: 'c2', localFilesMap, remoteMap });
  assert.equal(res.ok, false);
  assert.equal(res.reason, 'REMOTE_DIVERGED');
  assert.deepEqual(res.issues, [{ type: 'STALE_LOCAL', repoPath: 'a.ets' }]);
});

test('guard blocks true two-sided conflict on the same file', () => {
  const localFilesMap = new Map([['a.ets', 'sha-a-local']]);
  const remoteMap = new Map([['a.ets', 'sha-a-remote']]);
  const state = { branches: { feat: { commitSha: 'c1', files: { 'a.ets': 'sha-a1' } } } };

  const res = evaluatePushSafety({ state, branch: 'feat', remoteCommitSha: 'c2', localFilesMap, remoteMap });
  assert.equal(res.ok, false);
  assert.deepEqual(res.issues, [{ type: 'CONFLICT', repoPath: 'a.ets' }]);
});

test('guard blocks zombie resurrection of files deleted on remote', () => {
  const localFilesMap = new Map([['old.ets', 'sha-old'], ['keep.ets', 'sha-k2']]);
  const remoteMap = new Map([['keep.ets', 'sha-k1']]);
  const state = { branches: { main: { commitSha: 'c1', files: { 'old.ets': 'sha-old', 'keep.ets': 'sha-k1' } } } };

  const res = evaluatePushSafety({ state, branch: 'main', remoteCommitSha: 'c2', localFilesMap, remoteMap });
  assert.equal(res.ok, false);
  assert.deepEqual(res.issues, [{ type: 'REMOTE_DELETED', repoPath: 'old.ets' }]);
});

test('guard resolves main baseline when pushing a newly branched feature ref', () => {
  const localFilesMap = new Map([['a.ets', 'sha-a2']]);
  const remoteMap = new Map([['a.ets', 'sha-a1']]);
  const state = { branches: { main: { commitSha: 'c1', files: { 'a.ets': 'sha-a1' } } } };

  const res = evaluatePushSafety({ state, branch: 'feat/new-branch', remoteCommitSha: 'c1', localFilesMap, remoteMap });
  assert.equal(res.ok, true);
});

test('guard blocks when no pull baseline exists unless allowOverwrite is set', () => {
  const localFilesMap = new Map([['a.ets', 'sha-a2']]);
  const remoteMap = new Map([['a.ets', 'sha-a1']]);
  const state = { branches: {} };

  const blocked = evaluatePushSafety({ state, branch: 'main', remoteCommitSha: 'c9', localFilesMap, remoteMap });
  assert.equal(blocked.ok, false);
  assert.equal(blocked.reason, 'NO_BASELINE');

  const forced = evaluatePushSafety({ state, branch: 'main', remoteCommitSha: 'c9', localFilesMap, remoteMap, allowOverwrite: true });
  assert.equal(forced.ok, true);
  assert.equal(forced.overridden, true);
});

test('saveSyncState persists and reloads git blob SHAs atomically', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gnx-sync-state-'));
  const stateFile = path.join(dir, '.gnx_pull_state.json');
  const sha = blobSha(Buffer.from('hello world\n', 'utf8'));
  saveSyncState(stateFile, 'main', 'c100', new Map([['docs/a.md', sha]]));
  const loaded = loadSyncState(stateFile);
  assert.equal(loaded.branches.main.commitSha, 'c100');
  assert.equal(loaded.branches.main.files['docs/a.md'], sha);
  fs.rmSync(dir, { recursive: true, force: true });
});
