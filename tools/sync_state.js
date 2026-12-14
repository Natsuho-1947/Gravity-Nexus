'use strict';

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

function blobSha(buf) {
  const header = Buffer.from('blob ' + buf.length + '\0', 'utf8');
  return crypto.createHash('sha1').update(Buffer.concat([header, buf])).digest('hex');
}

function loadSyncState(stateFile) {
  try {
    if (!fs.existsSync(stateFile)) return { version: 1, branches: {} };
    const parsed = JSON.parse(fs.readFileSync(stateFile, 'utf8'));
    if (!parsed || typeof parsed !== 'object' || !parsed.branches || typeof parsed.branches !== 'object') {
      return { version: 1, branches: {} };
    }
    return { version: 1, branches: parsed.branches };
  } catch (_) {
    return { version: 1, branches: {} };
  }
}

function saveSyncState(stateFile, branch, commitSha, filesMap) {
  const state = loadSyncState(stateFile);
  const plainFiles = {};
  if (filesMap instanceof Map) {
    for (const [k, v] of filesMap.entries()) plainFiles[k] = v;
  } else if (filesMap && typeof filesMap === 'object') {
    for (const k of Object.keys(filesMap)) plainFiles[k] = filesMap[k];
  }
  state.branches[branch] = {
    commitSha,
    updatedAt: new Date().toISOString(),
    files: plainFiles
  };
  fs.mkdirSync(path.dirname(stateFile), { recursive: true });
  const tmp = stateFile + '.tmp-' + process.pid;
  fs.writeFileSync(tmp, JSON.stringify(state, null, 2) + '\n', 'utf8');
  fs.renameSync(tmp, stateFile);
}

function resolveBaseline(state, branch, remoteCommitSha) {
  if (!state || !state.branches) return null;
  if (state.branches[branch]) return state.branches[branch];
  if (state.branches.main && state.branches.main.commitSha === remoteCommitSha) {
    return state.branches.main;
  }
  for (const b of Object.keys(state.branches)) {
    if (state.branches[b] && state.branches[b].commitSha === remoteCommitSha) {
      return state.branches[b];
    }
  }
  return null;
}

/**
 * 3-way push safety check to prevent stale local snapshots from overwriting newer GitHub commits.
 * @returns {{ ok: boolean, reason?: string, remoteAhead?: boolean, issues: Array<{ type: string, repoPath: string }> }}
 */
function evaluatePushSafety({ state, branch, remoteCommitSha, localFilesMap, remoteMap, allowOverwrite }) {
  if (allowOverwrite) {
    return { ok: true, overridden: true, issues: [] };
  }

  const base = resolveBaseline(state, branch, remoteCommitSha);
  if (!base) {
    return {
      ok: false,
      reason: 'NO_BASELINE',
      issues: []
    };
  }

  if (base.commitSha === remoteCommitSha) {
    return { ok: true, remoteAhead: false, issues: [] };
  }

  const baseFiles = base.files || {};
  const issues = [];

  for (const [repoPath, localSha] of localFilesMap.entries()) {
    const remoteSha = remoteMap.get(repoPath);
    const baseSha = baseFiles[repoPath];

    if (localSha === remoteSha) continue;

    if (remoteSha === undefined) {
      if (baseSha !== undefined) {
        issues.push({ type: 'REMOTE_DELETED', repoPath });
      }
      continue;
    }

    if (remoteSha === baseSha) {
      continue;
    }

    if (localSha === baseSha) {
      issues.push({ type: 'STALE_LOCAL', repoPath });
    } else {
      issues.push({ type: 'CONFLICT', repoPath });
    }
  }

  if (issues.length > 0) {
    return { ok: false, reason: 'REMOTE_DIVERGED', remoteAhead: true, issues };
  }
  return { ok: true, remoteAhead: true, issues: [] };
}

module.exports = {
  blobSha,
  loadSyncState,
  saveSyncState,
  resolveBaseline,
  evaluatePushSafety
};
