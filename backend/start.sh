#!/bin/sh
# Start the GNX Phase 1 prototype backend on the Fold S toolchain Node.
# 在 Fold S 上使用工具链 Node 启动 GNX Phase 1 原型后端。
NODE=/data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/node/bin/node
DIR="$(cd "$(dirname "$0")" && pwd)"
nohup "$NODE" "$DIR/server.js" >> "$DIR/server.log" 2>&1 &
echo "started pid $!, log: $DIR/server.log"
