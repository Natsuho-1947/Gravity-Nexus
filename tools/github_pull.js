#!/usr/bin/env node
/**
 * GNX GitHub 文档拉取脚本（免 git 二进制，走 GitHub contents API）
 * Pull remote docs changes from github.com/Natsuho-1947/Gravity-Nexus into
 * the local repo snapshot (DOCS_ROOT), so a later push won't clobber
 * remote-only edits (e.g. docs edited directly on GitHub by GPT/user).
 *
 * Usage:
 *   GNX_GITHUB_TOKEN=<PAT> node tools/github_pull.js [--force]
 *
 * Behavior:
 * - Downloads remote-only files (within the snapshot scope: root *.md,
 *   docs/**, knowledge/**, packages/**) into the snapshot.
 * - Files that exist locally but differ from remote are LISTED but NOT
 *   overwritten unless --force is given (protects unpushed local edits;
 *   use --force after confirming no local-only changes are needed).
 * - .deveco / assets / apps / tests / infrastructure and other paths outside
 *   snapshot scope are ignored (owned by GPT / Mac teammate).
 */
'use strict';

const https = require('https');
const fs = require('fs');
const path = require('path');

const REPO = 'Natsuho-1947/Gravity-Nexus';
const BRANCH = process.env.GNX_BRANCH || 'main';
const TOKEN = process.env.GNX_GITHUB_TOKEN;
const FORCE = process.argv.includes('--force');

const DOCS_ROOT = '/data/storage/el2/base/temp/deveco/gravity-nexus-repo';
const SKIP_DIRS = new Set(['.deveco', 'assets', 'build', 'data', '.git']);

function fail(msg) {
  console.error('ERROR: ' + msg);
  process.exit(1);
}

if (!TOKEN) fail('GNX_GITHUB_TOKEN env not set.');
if (!fs.existsSync(DOCS_ROOT)) fail('Snapshot dir not found: ' + DOCS_ROOT);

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
        'User-Agent': 'gnx-pull'
      }
    }, (res) => {
      let chunks = [];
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

// 拉取范围内的远端路径 → 本地快照路径
function inScope(repoPath) {
  const parts = repoPath.split('/');
  for (const seg of parts) {
    if (SKIP_DIRS.has(seg)) return false;
  }
  const top = parts[0];
  if (parts.length === 1) return top === 'README.md' || top === 'AGENTS.md';
  return top === 'docs' || top === 'knowledge' || top === 'packages';
}

async function fetchFile(repoPath, localPath) {
  const json = await api('/contents/' + encodeURI(repoPath) + '?ref=' + BRANCH);
  const content = Buffer.from(json.content, 'base64');
  fs.mkdirSync(path.dirname(localPath), { recursive: true });
  fs.writeFileSync(localPath, content);
}

async function main() {
  const ref = await api('/git/ref/heads/' + BRANCH);
  const commit = await api('/git/commits/' + ref.object.sha);
  const tree = await api('/git/trees/' + commit.tree.sha + '?recursive=1');
  console.log('Remote: ' + BRANCH + ' @ ' + ref.object.sha.slice(0, 7) + ' (' + tree.tree.length + ' entries)');

  let pulled = 0;
  let skipped = 0;
  for (const it of tree.tree) {
    if (it.type !== 'blob') continue;
    if (!inScope(it.path)) continue;
    const localPath = path.join(DOCS_ROOT, it.path);
    if (!fs.existsSync(localPath)) {
      await fetchFile(it.path, localPath);
      console.log('  + ' + it.path + ' (remote-only, downloaded)');
      pulled++;
    } else {
      const localBuf = fs.readFileSync(localPath);
      const remoteJson = await api('/contents/' + encodeURI(it.path) + '?ref=' + BRANCH);
      const remoteBuf = Buffer.from(remoteJson.content, 'base64');
      if (!localBuf.equals(remoteBuf)) {
        if (FORCE) {
          fs.writeFileSync(localPath, remoteBuf);
          console.log('  ~ ' + it.path + ' (differed, overwritten with remote)');
          pulled++;
        } else {
          console.log('  ! ' + it.path + ' (differs from remote, NOT touched — re-run with --force to take remote)');
          skipped++;
        }
      }
    }
  }
  console.log('Done. pulled=' + pulled + ' differing-skipped=' + skipped);
  if (skipped > 0 && !FORCE) fail('Refusing to finish silently: ' + skipped + ' file(s) differ. Review above, then re-run with --force if remote version is correct.');
}

main().catch((e) => fail(e.message));
