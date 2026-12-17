#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT_DIR/dist/GNX Sync.app"
DEST_DIR="${1:-/Applications}"
APP_DST="$DEST_DIR/GNX Sync.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

bash "$ROOT_DIR/scripts/build_app.sh"
mkdir -p "$DEST_DIR"
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$APP_DST" >/dev/null 2>&1 || true
fi

if launchctl print "gui/$(id -u)/com.gravity.nexus.backend" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$(id -u)/com.gravity.nexus.backend" >/dev/null 2>&1 || true
  echo "Restarted LaunchAgent: com.gravity.nexus.backend"
fi

echo "Installed: $APP_DST"
