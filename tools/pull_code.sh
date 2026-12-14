#!/bin/sh
# GNX: 从 GitHub 拉取最新代码与文档到 Fold S 本地 PROJECT_ROOT 与 DOCS_ROOT（免 git）
# 用法: GNX_BRANCH=main sh tools/pull_code.sh [--force] [--dry-run] [--prune]
# 注意:
# - 跳过 build-profile.json5、backend/data/、build/、.hvigor/、oh_modules/ 等构建与签名产物
# - 不加 --force 时遇到本地差异文件会报错中止，加 --force 才覆盖本地差异
# - 若远端删除了旧文件，需加 --prune 才会同步删除本地多余文件
set -e

TOKEN_FILE="$HOME/.gnx_github_token"
if [ ! -f "$TOKEN_FILE" ]; then
  echo "ERROR: token file not found: $TOKEN_FILE"
  exit 1
fi
TOKEN=$(tr -d ' \t\r\n' < "$TOKEN_FILE")
if [ -z "$TOKEN" ]; then
  echo "ERROR: token file is empty: $TOKEN_FILE"
  exit 1
fi

GNX_GITHUB_TOKEN="$TOKEN" node tools/github_pull_code.js "$@"
