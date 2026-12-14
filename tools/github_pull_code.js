#!/usr/bin/env node
/**
 * GNX GitHub 全量代码 + 文档拉取脚本（免 git 二进制，走 GitHub Git Data API）
 * Pull remote code and docs changes from github.com/Natsuho-1947/Gravity-Nexus
 * into DevEco's local PROJECT_ROOT and DOCS_ROOT safely.
 *
 * Usage:
 *   GNX_BRANCH=<branch> GNX_GITHUB_TOKEN=<PAT> node tools/github_pull_code.js [--force] [--dry-run] [--prune]
 *
 * Safety guarantees (matches tools/github_sync.js 1:1):
 * - Never overwrites build-profile.json5, local.properties, backend/data/**,
 *   build/, .hvigor/, oh_modules/, node_modules/, or signing files (.p12/.p7b/.cer/.hap).
 * - Only downloads blobs whose Git SHA-1 differs from the local file.
 * - Without --force, differing local files are reported and NOT overwritten.
 * - Without --prune, remote-deleted files are reported as warnings and NOT deleted.
 */
'use strict';

const https = require('https');
const fs = require('fs');
const path = require('path');
const { blobSha, saveSyncState } = require('./sync_state');

const REPO = 'Natsuho-1947/Gravity-Nexus';
const BRANCH = process.env.GNX_BRANCH || 'main';
const TOKEN = process.env.GNX_GITHUB_TOKEN;

const PROJECT_ROOT = process.env.GNX_PROJECT_ROOT || '/storage/Users/currentUser/Documents/DevEcoStudioProjects/GNX';
const DOCS_ROOT = process.env.GNX_DOCS_ROOT || '/data/storage/el2/base/temp/deveco/gravity-nexus-repo';
const STATE_FILE = process.env.GNX_SYNC_STATE || path.join(PROJECT_ROOT, '.gnx_pull_state.json');
const HARMONY_PREFIX = 'apps/harmonyos7/';

const FORCE = process.argv.includes('--force');
const DRY_RUN = process.argv.includes('--dry-run');
const PRUNE = process.argv.includes('--prune');
const PROJECT_ONLY = process.argv.includes('--project-only');
const DOCS_ONLY = process.argv.includes('--docs-only');

const SKIP_DIRS = new Set([
  'build', '.hvigor', 'oh_modules', 'node_modules', '.cxx',
  '.deveco', '.preview', 'intermediates', '.idea', '.git', 'hvigor', 'data'
]);
const SKIP_FILES = new Set(['build-profile.json5', 'local.properties', 'server.log', '.gnx_pull_state.json']);
const SKIP_EXT = new Set(['.hap', '.p12', '.p7b', '.cer', '.csr', '.log']);

function fail(msg) {
  console.error('ERROR: ' + msg);
  process.exit(1);
}

if (!TOKEN) fail('GNX_GITHUB_TOKEN env not set.');
if (PROJECT_ONLY && DOCS_ONLY) fail('Cannot specify both --project-only and --docs-only.');

function api(urlPath) {
  return new Promise((resolve, reject) => {
    const req = https.request({
      hostname: 'api.github.com',
      path: '/repos/' + REPO + urlPath,
      method: 'GET',
      headers: {
        'Authorization': 'Bearer ' + TOKEN,
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'gnx-pull-code'
      }
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        if (res.statusCode >= 400) {
          reject(new Error('HTTP ' + res.statusCode + ' ' + urlPath + ': ' + text.slice(0, 300)));
        } else {
          resolve(text ? JSON.parse(text) : null);
        }
      });
    });
    req.on('error', reject);
    req.end();
  });
}

function isSkippedRelPath(relPath) {
  const parts = relPath.split('/');
  for (let i = 0; i < parts.length - 1; i++) {
    if (SKIP_DIRS.has(parts[i])) return true;
  }
  const base = parts[parts.length - 1];
  if (SKIP_FILES.has(base)) return true;
  if (SKIP_EXT.has(path.extname(base))) return true;
  return false;
}

function mapToProjectLocal(repoPath) {
  if (repoPath === HARMONY_PREFIX + 'hvigor/hvigor-config.json5') {
    return path.join(PROJECT_ROOT, 'hvigor/hvigor-config.json5');
  }
  if (isSkippedRelPath(repoPath)) return null;
  if (repoPath === 'SESSION_HANDOFF.md') return path.join(PROJECT_ROOT, 'SESSION_HANDOFF.md');
  if (repoPath === HARMONY_PREFIX + 'oh-package.json5') return path.join(PROJECT_ROOT, 'oh-package.json5');
  if (repoPath === HARMONY_PREFIX + 'hvigorfile.ts') return path.join(PROJECT_ROOT, 'hvigorfile.ts');
  if (repoPath.startsWith(HARMONY_PREFIX + 'AppScope/') || repoPath.startsWith(HARMONY_PREFIX + 'entry/')) {
    return path.join(PROJECT_ROOT, repoPath.slice(HARMONY_PREFIX.length));
  }
  if (repoPath.startsWith('backend/') || repoPath.startsWith('tools/')) {
    return path.join(PROJECT_ROOT, repoPath);
  }
  return null;
}

function mapToDocsLocal(repoPath) {
  if (isSkippedRelPath(repoPath)) return null;
  const parts = repoPath.split('/');
  if (parts.length === 1) {
    if (repoPath === 'README.md' || repoPath === 'AGENTS.md') {
      return path.join(DOCS_ROOT, repoPath);
    }
    return null;
  }
  const top = parts[0];
  if (top === 'docs' || top === 'knowledge' || top === 'packages') {
    return path.join(DOCS_ROOT, repoPath);
  }
  return null;
}

function walkManagedLocal(dir, base, out) {
  if (!fs.existsSync(dir)) return;
  for (const name of fs.readdirSync(dir)) {
    const full = path.join(dir, name);
    const rel = base ? base + '/' + name : name;
    const st = fs.statSync(full);
    if (st.isDirectory()) {
      if (SKIP_DIRS.has(name)) continue;
      walkManagedLocal(full, rel, out);
    } else if (st.isFile()) {
      if (SKIP_FILES.has(name)) continue;
      if (SKIP_EXT.has(path.extname(name))) continue;
      out.push(full);
    }
  }
}

function collectLocalManagedTargets(includeProject, includeDocs) {
  const localPaths = [];
  if (includeProject) {
    for (const f of ['SESSION_HANDOFF.md', 'oh-package.json5', 'hvigorfile.ts', 'hvigor/hvigor-config.json5']) {
      const p = path.join(PROJECT_ROOT, f);
      if (fs.existsSync(p)) localPaths.push(p);
    }
    walkManagedLocal(path.join(PROJECT_ROOT, 'AppScope'), 'AppScope', localPaths);
    walkManagedLocal(path.join(PROJECT_ROOT, 'entry'), 'entry', localPaths);
    walkManagedLocal(path.join(PROJECT_ROOT, 'backend'), 'backend', localPaths);
    walkManagedLocal(path.join(PROJECT_ROOT, 'tools'), 'tools', localPaths);
  }
  if (includeDocs && fs.existsSync(DOCS_ROOT)) {
    for (const f of ['README.md', 'AGENTS.md']) {
      const p = path.join(DOCS_ROOT, f);
      if (fs.existsSync(p)) localPaths.push(p);
    }
    for (const d of ['docs', 'knowledge', 'packages']) {
      walkManagedLocal(path.join(DOCS_ROOT, d), d, localPaths);
    }
  }
  return localPaths;
}

async function fetchBlob(sha) {
  const json = await api('/git/blobs/' + sha);
  return Buffer.from(json.content, 'base64');
}

async function main() {
  const includeProject = !DOCS_ONLY;
  const includeDocs = !PROJECT_ONLY && fs.existsSync(DOCS_ROOT);

  if (includeProject && !fs.existsSync(PROJECT_ROOT)) {
    fail('PROJECT_ROOT not found: ' + PROJECT_ROOT);
  }

  const ref = await api('/git/ref/heads/' + encodeURIComponent(BRANCH));
  const commitSha = ref.object.sha;
  const commit = await api('/git/commits/' + commitSha);
  const tree = await api('/git/trees/' + commit.tree.sha + '?recursive=1');

  console.log('Remote: ' + BRANCH + ' @ ' + commitSha.slice(0, 7) + ' (' + tree.tree.length + ' tree entries)');
  if (includeProject) console.log('Project root: ' + PROJECT_ROOT);
  if (includeDocs) console.log('Docs root:    ' + DOCS_ROOT);
  if (DRY_RUN) console.log('Mode: DRY RUN (no files will be modified)');

  const desiredLocalSet = new Set();
  const targets = [];

  for (const it of tree.tree) {
    if (it.type !== 'blob') continue;
    if (includeProject) {
      const pLocal = mapToProjectLocal(it.path);
      if (pLocal) {
        desiredLocalSet.add(path.resolve(pLocal));
        targets.push({ repoPath: it.path, sha: it.sha, localPath: pLocal });
      }
    }
    if (includeDocs) {
      const dLocal = mapToDocsLocal(it.path);
      if (dLocal) {
        desiredLocalSet.add(path.resolve(dLocal));
        targets.push({ repoPath: it.path, sha: it.sha, localPath: dLocal });
      }
    }
  }

  let added = 0;
  let updated = 0;
  let skipped = 0;
  let pruned = 0;

  for (const t of targets) {
    if (!fs.existsSync(t.localPath)) {
      console.log('  + ' + t.repoPath + ' -> ' + t.localPath);
      if (!DRY_RUN) {
        const buf = await fetchBlob(t.sha);
        fs.mkdirSync(path.dirname(t.localPath), { recursive: true });
        fs.writeFileSync(t.localPath, buf);
        if (t.localPath.endsWith('.sh')) fs.chmodSync(t.localPath, 0o755);
      }
      added++;
      continue;
    }

    const localBuf = fs.readFileSync(t.localPath);
    if (blobSha(localBuf) === t.sha) continue;

    if (FORCE) {
      console.log('  ~ ' + t.repoPath + ' -> ' + t.localPath + (DRY_RUN ? ' (would overwrite)' : ' (overwritten)'));
      if (!DRY_RUN) {
        const buf = await fetchBlob(t.sha);
        fs.writeFileSync(t.localPath, buf);
      }
      updated++;
    } else {
      console.log('  ! ' + t.repoPath + ' (differs locally, skipped — re-run with --force to update)');
      skipped++;
    }
  }

  const localManaged = collectLocalManagedTargets(includeProject, includeDocs);
  for (const lp of localManaged) {
    if (!desiredLocalSet.has(path.resolve(lp))) {
      if (PRUNE) {
        console.log('  - ' + lp + (DRY_RUN ? ' (would delete local-only file)' : ' (deleted local-only file)'));
        if (!DRY_RUN) fs.unlinkSync(lp);
        pruned++;
      } else {
        console.log('  ? ' + lp + ' (local-only / removed on remote — pass --prune to delete)');
      }
    }
  }

  console.log('Summary: added=' + added + ' updated=' + updated + ' skipped=' + skipped + ' pruned=' + pruned);
  if (skipped > 0 && !FORCE) {
    fail('Refusing silent skip: ' + skipped + ' differing file(s) need review or --force.');
  }
  if (!DRY_RUN && !PROJECT_ONLY && !DOCS_ONLY) {
    const syncedMap = new Map();
    for (const t of targets) syncedMap.set(t.repoPath, t.sha);
    saveSyncState(STATE_FILE, BRANCH, commitSha, syncedMap);
    console.log('Saved pull baseline: ' + STATE_FILE + ' (' + BRANCH + ' @ ' + commitSha.slice(0, 7) + ')');
  }
}

main().catch((e) => fail(e.message));
