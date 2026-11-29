#!/bin/sh
# GNX GitHub 同步助手：write PAT 从仓库外的 ~/.gnx_github_token 读取，
# token 绝不出现在仓库文件、文档或命令行参数中。
# 首次使用：printf '%s' '<你的PAT>' > ~/.gnx_github_token && chmod 600 ~/.gnx_github_token
set -e

TOKEN_FILE="$HOME/.gnx_github_token"
if [ ! -f "$TOKEN_FILE" ]; then
  echo "未找到 $TOKEN_FILE"
  echo "请先执行: printf '%s' '<PAT>' > $TOKEN_FILE && chmod 600 $TOKEN_FILE"
  exit 1
fi

TOKEN=$(tr -d ' \t\r\n' < "$TOKEN_FILE")
if [ -z "$TOKEN" ]; then
  echo "$TOKEN_FILE 为空，请写入 GitHub write PAT（Fine-grained，Contents: RW，仅 Gravity-Nexus）"
  exit 1
fi

if [ -z "$1" ]; then
  echo "用法: sh tools/sync_github.sh \"commit 说明\""
  exit 1
fi

GNX_GITHUB_TOKEN="$TOKEN" node tools/github_sync.js "$1"
