#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_ROOT="$(cd "$ROOT_DIR/../.." && pwd)"
APP_NAME="GNX Sync"
BUNDLE_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
LOGO_PNG="$REPO_ROOT/assets/brand/logo/Gravity Nexus LOGO V1.1.1.png"

cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/GNXSyncApp"
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/GNXSyncApp"
chmod +x "$MACOS_DIR/GNXSyncApp"

BACKEND_SRC="$REPO_ROOT/backend"
if [ -f "$BACKEND_SRC/server.js" ]; then
  BACKEND_DST="$RESOURCES_DIR/backend"
  rm -rf "$BACKEND_DST"
  mkdir -p "$BACKEND_DST"
  cp "$BACKEND_SRC/server.js" "$BACKEND_DST/"
  for sub in storage clipboard lucky platform agent notes shares; do
    if [ -d "$BACKEND_SRC/$sub" ]; then
      cp -R "$BACKEND_SRC/$sub" "$BACKEND_DST/"
    fi
  done
fi

if [ -f "$LOGO_PNG" ] && command -v iconutil >/dev/null 2>&1; then
  TMP_ICONSET="$ROOT_DIR/.build/AppIcon.iconset"
  BASE_ICON="$ROOT_DIR/.build/AppIcon1024.png"
  rm -rf "$TMP_ICONSET"
  mkdir -p "$TMP_ICONSET"
  swift "$ROOT_DIR/scripts/make_icon.swift" "$LOGO_PNG" "$BASE_ICON"
  sips -z 16 16     "$BASE_ICON" --out "$TMP_ICONSET/icon_16x16.png" >/dev/null
  sips -z 32 32     "$BASE_ICON" --out "$TMP_ICONSET/icon_16x16@2x.png" >/dev/null
  sips -z 32 32     "$BASE_ICON" --out "$TMP_ICONSET/icon_32x32.png" >/dev/null
  sips -z 64 64     "$BASE_ICON" --out "$TMP_ICONSET/icon_32x32@2x.png" >/dev/null
  sips -z 128 128   "$BASE_ICON" --out "$TMP_ICONSET/icon_128x128.png" >/dev/null
  sips -z 256 256   "$BASE_ICON" --out "$TMP_ICONSET/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$BASE_ICON" --out "$TMP_ICONSET/icon_256x256.png" >/dev/null
  sips -z 512 512   "$BASE_ICON" --out "$TMP_ICONSET/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$BASE_ICON" --out "$TMP_ICONSET/icon_512x512.png" >/dev/null
  cp "$BASE_ICON"                      "$TMP_ICONSET/icon_512x512@2x.png"
  iconutil -c icns "$TMP_ICONSET" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$TMP_ICONSET" "$BASE_ICON"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>GNXSyncApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.gravity.nexus.macsync</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>GNX Sync</string>
  <key>CFBundleDisplayName</key>
  <string>引枢同步</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$BUNDLE_DIR"
echo "Built bundle: $BUNDLE_DIR"
