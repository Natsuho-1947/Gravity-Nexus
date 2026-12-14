#!/usr/bin/env node
/**
 * GNX GitHub 同步脚本（免 git 二进制，走 GitHub git data API）
 * Sync local project state to github.com/Natsuho-1947/Gravity-Nexus (monorepo,
 * restructured 2026-11-29 commit df58aab, see docs/DECISIONS.md):
 *   root: docs/ + AGENTS.md + README.md + knowledge/ + backend/ + tools/ + configs
 *   apps/harmonyos7/ ← 本脚本负责的鸿蒙客户端（entry/ + 工程根配置）
 *   apps/macos/ ← Mac 端 teammate 维护，本脚本不触碰
 *
 * Usage:
 *   GNX_GITHUB_TOKEN=<fine-grained PAT, Contents: RW> node tools/github_sync.js "commit message"
 *
 * Notes:
 * - Zero dependencies (https + crypto only). Blob SHAs computed locally; only
 *   changed files are uploaded. No deletions are performed (logged instead).
 * - Token must NOT be hardcoded or committed. Read from env only.
 */
'use strict';

const https = require('https');
const fs = require('fs');
const path = require('path');
const { blobSha, loadSyncState, saveSyncState, evaluatePushSafety } = require('./sync_state');

const REPO = 'Natsuho-1947/Gravity-Nexus';
const BRANCH = process.env.GNX_BRANCH || 'main';
const TOKEN = process.env.GNX_GITHUB_TOKEN;
const ALLOW_OVERWRITE = process.argv.includes('--force-overwrite');

// 2026-11-29 Monorepo migration: the HarmonyOS client now lives under apps/harmonyos7/.
// The local DevEco project root remains unchanged; only the remote repository prefix changes.
const HARMONY_PREFIX = 'apps/harmonyos7/';

const PROJECT_ROOT = process.env.GNX_PROJECT_ROOT || '/storage/Users/currentUser/Documents/DevEcoStudioProjects/GNX';
const DOCS_ROOT = process.env.GNX_DOCS_ROOT || '/data/storage/el2/base/temp/deveco/gravity-nexus-repo';
const STATE_FILE = process.env.GNX_SYNC_STATE || path.join(PROJECT_ROOT, '.gnx_pull_state.json');

// 'test' 不再整体跳过（PR #11 审查修复）：backend/test（node:test 服务端回归）
// 与 entry/src/ohosTest/ets/test（hypium 客户端回归）是必须入库的测试源码；
// 'data' 仍跳过（backend/data/tasks.json 为真实登记表，绝不入库）
const SKIP_DIRS = new Set(['build', '.hvigor', 'oh_modules', 'node_modules', '.cxx',
  '.deveco', '.preview', 'intermediates', '.idea', '.git', 'hvigor', 'data']);
const SKIP_FILES = new Set(['local.properties', 'server.log', '.gnx_pull_state.json']);
const SKIP_EXT = new Set(['.hap', '.p12', '.p7b', '.cer', '.csr', '.log']);

function fail(msg) {
  console.error('ERROR: ' + msg);
  process.exit(1);
}

if (!TOKEN) fail('GNX_GITHUB_TOKEN env not set (fine-grained PAT with Contents: Read and write).');
if (process.argv.length < 3) fail('Usage: node tools/github_sync.js "commit message"');
const MESSAGE = process.argv[2];

function api(method, urlPath, body) {
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : JSON.stringify(body);
    const req = https.request({
      hostname: 'api.github.com',
      path: '/repos/' + REPO + urlPath,
      method: method,
      headers: {
        'Authorization': 'Bearer ' + TOKEN,
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'gnx-sync',
        'Content-Type': 'application/json',
        'Content-Length': payload ? Buffer.byteLength(payload) : 0
      }
    }, (res) => {
      let chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        const json = text ? JSON.parse(text) : null;
        if (res.statusCode >= 400) {
          reject(new Error('HTTP ' + res.statusCode + ' ' + method + ' ' + urlPath + ': ' + text.slice(0, 400)));
        } else {
          resolve(json);
        }
      });
    });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

function walk(dir, base, out) {
  for (const name of fs.readdirSync(dir)) {
    const full = path.join(dir, name);
    const rel = base ? base + '/' + name : name;
    const st = fs.statSync(full);
    if (st.isDirectory()) {
      if (SKIP_DIRS.has(name)) continue;
      walk(full, rel, out);
    } else if (st.isFile()) {
      if (SKIP_FILES.has(name)) continue;
      if (SKIP_EXT.has(path.extname(name))) continue;
      out.push({ local: full, repoPath: rel });
    }
  }
}

// blobSha imported from ./sync_state

async function main() {
  // 1. 收集本地文件 → repo 路径
  const files = [];
  // 文档快照（仓库根：README.md / AGENTS.md / docs/* / knowledge/*）
  walk(DOCS_ROOT, '', files);
  // 项目根配置 + 交接文档（交接文档在仓库根，工程配置在 harmonyos7/ 下）
  const rootFiles = ['SESSION_HANDOFF.md'];
  for (const f of rootFiles) {
    const p = path.join(PROJECT_ROOT, f);
    if (fs.existsSync(p)) files.push({ local: p, repoPath: f });
  }
  // build-profile.json5 不同步（Issue #9）：签名材料（material 密文）由 DevEco 每次构建本地
  // 轮换，推远端只会产生签名噪音（PR #6/#8 连续三次人工回退）；真实签名密文不应进仓库，
  // 也不提供参数同步真实密文。远端版本停留为最后一次人工确认版；普通构建配置变更
  // 后续通过脱敏模板共享（待办）。oh-package.json5 / hvigorfile.ts 继续正常同步。
  const harmonyRootFiles = ['oh-package.json5', 'hvigorfile.ts', 'hvigor/hvigor-config.json5'];
  for (const f of harmonyRootFiles) {
    const p = path.join(PROJECT_ROOT, f);
    if (fs.existsSync(p)) files.push({ local: p, repoPath: HARMONY_PREFIX + f });
  }
  // 后端 + 客户端源码 + AppScope + 同步脚本（backend/tools 留仓库根共享；entry/AppScope 在 harmonyos7/ 下）
  walk(path.join(PROJECT_ROOT, 'backend'), 'backend', files);
  const appScopeDir = path.join(PROJECT_ROOT, 'AppScope');
  if (fs.existsSync(appScopeDir)) walk(appScopeDir, HARMONY_PREFIX + 'AppScope', files);
  walk(path.join(PROJECT_ROOT, 'entry'), HARMONY_PREFIX + 'entry', files);
  walk(path.join(PROJECT_ROOT, 'tools'), 'tools', files);
  // 去重：同一 repoPath 可能同时来自 DOCS_ROOT 快照与本项目（如 checkout 里残留 apps/harmonyos7）。
  // 保留后出现的条目（本项目源码优先），避免过期快照覆盖活代码（85ad851 回退事故根因）。
  const dedup = new Map();
  const duplicates = [];
  for (const f of files) {
    if (dedup.has(f.repoPath) && dedup.get(f.repoPath).local !== f.local) duplicates.push(f.repoPath);
    dedup.set(f.repoPath, f);
  }
  if (duplicates.length) {
    console.log('WARN duplicate repoPath resolved to project source: ' + duplicates.join(', '));
  }
  files.length = 0;
  for (const f of dedup.values()) files.push(f);
  console.log('Local managed files: ' + files.length);

  // 2. 远端当前 commit / tree
  const ref = await api('GET', '/git/ref/heads/' + BRANCH);
  const remoteCommitSha = ref.object.sha;
  const remoteCommit = await api('GET', '/git/commits/' + remoteCommitSha);
  const remoteTreeSha = remoteCommit.tree.sha;
  const remoteTree = await api('GET', '/git/trees/' + remoteTreeSha + '?recursive=1');
  const remoteMap = new Map();
  for (const it of remoteTree.tree) {
    if (it.type === 'blob') remoteMap.set(it.path, it.sha);
  }
  console.log('Remote tree files: ' + remoteMap.size + ' (branch ' + BRANCH + ' @ ' + remoteCommitSha.slice(0, 7) + ')');

  // 3. 找出变更并执行三路防覆盖检查
  const localPaths = new Set(files.map((f) => f.repoPath));
  const localFilesMap = new Map();
  const changed = [];
  const orphans = [];
  for (const f of files) {
    const buf = fs.readFileSync(f.local);
    const sha = blobSha(buf);
    localFilesMap.set(f.repoPath, sha);
    if (remoteMap.get(f.repoPath) !== sha) changed.push({ f, buf, sha });
  }
  for (const p of remoteMap.keys()) {
    if (!localPaths.has(p)) orphans.push(p);
  }
  if (orphans.length) console.log('WARN remote-only files (not deleted, review manually): ' + orphans.join(', '));
  if (changed.length === 0) {
    saveSyncState(STATE_FILE, BRANCH, remoteCommitSha, remoteMap);
    console.log('No changes. Remote already up to date.');
    return;
  }

  const guard = evaluatePushSafety({
    state: loadSyncState(STATE_FILE),
    branch: BRANCH,
    remoteCommitSha,
    localFilesMap,
    remoteMap,
    allowOverwrite: ALLOW_OVERWRITE
  });
  if (!guard.ok) {
    if (guard.reason === 'NO_BASELINE') {
      fail('Refusing blind push: no pull baseline for branch "' + BRANCH + '" @ ' + remoteCommitSha.slice(0, 7) +
        '. Run "GNX_BRANCH=' + BRANCH + ' sh tools/pull_code.sh" first (or pass --force-overwrite after verifying diff).');
    }
    for (const iss of guard.issues) {
      console.error('  [' + iss.type + '] ' + iss.repoPath);
    }
    const hasDeleted = guard.issues.some((i) => i.type === 'REMOTE_DELETED');
    fail('Refusing push: remote branch diverged on ' + guard.issues.length + ' file(s). Run "GNX_BRANCH=' + BRANCH +
      ' sh tools/pull_code.sh --force' + (hasDeleted ? ' --prune' : '') + '" to sync before pushing.');
  }
  if (guard.overridden) console.log('WARN --force-overwrite enabled: bypassing 3-way overwrite guard.');
  else if (guard.remoteAhead) console.log('INFO remote moved forward without overlapping conflicts; proceeding cleanly.');

  console.log('Changed/new files: ' + changed.length);
  for (const c of changed) console.log('  ' + (remoteMap.has(c.f.repoPath) ? 'M' : 'A') + ' ' + c.f.repoPath);

  // 4. 上传变更 blob
  const treeEntries = [];
  for (const c of changed) {
    const blob = await api('POST', '/git/blobs', { content: c.buf.toString('base64'), encoding: 'base64' });
    treeEntries.push({ path: c.f.repoPath, mode: '100644', type: 'blob', sha: blob.sha });
  }

  // 5. 建 tree → commit → 推分支，并更新本地同步基线
  const newTree = await api('POST', '/git/trees', { base_tree: remoteTreeSha, tree: treeEntries });
  const newCommit = await api('POST', '/git/commits', {
    message: MESSAGE,
    tree: newTree.sha,
    parents: [remoteCommitSha]
  });
  await api('PATCH', '/git/refs/heads/' + BRANCH, { sha: newCommit.sha, force: false });

  const nextFilesMap = new Map(remoteMap);
  for (const c of changed) nextFilesMap.set(c.f.repoPath, c.sha);
  saveSyncState(STATE_FILE, BRANCH, newCommit.sha, nextFilesMap);

  console.log('Pushed ' + newCommit.sha.slice(0, 7) + ': ' + MESSAGE);
  console.log('https://github.com/' + REPO + '/commit/' + newCommit.sha);
}

main().catch((e) => fail(e.message));
