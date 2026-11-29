#!/bin/sh
# GNX: 拉取远端文档更新到本地快照（推送前先跑这个，防止旧快照覆盖远端新改动）
# 用法: sh tools/pull_docs.sh [--force]
#   默认: 下载远端独有文件；本地与远端不同的文件只列出、不覆盖
#   --force: 用远端版本覆盖不同的文件（确认本地无未推送修改后使用）
TOKEN_FILE="$HOME/.gnx_github_token"
if [ ! -f "$TOKEN_FILE" ]; then
  echo "ERROR: token file not found: $TOKEN_FILE"
  exit 1
fi
GNX_GITHUB_TOKEN=$(tr -d ' \t\r\n' < "$TOKEN_FILE") node tools/github_pull.js "$@"
