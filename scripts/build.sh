#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/common.sh"

APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

ensure_app_icon

echo "==> Compiling $APP_NAME (Swift release build)..."
swiftc \
    -O \
    -whole-module-optimization \
    -module-cache-path "$MODULE_CACHE" \
    -target "$WAVE_SWIFT_TARGET" \
    "${WAVE_FRAMEWORKS[@]}" \
    "${WAVE_APP_SOURCES[@]}" \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Assembling $APP_NAME.app..."
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp -R "$ROOT_DIR/Resources/en.lproj" "$APP_BUNDLE/Contents/Resources/"
cp -R "$ROOT_DIR/Resources/zh-Hans.lproj" "$APP_BUNDLE/Contents/Resources/"

echo "==> Ad-hoc signing $APP_NAME.app..."
codesign --force --deep --sign - "$APP_BUNDLE"
touch "$APP_BUNDLE" "$APP_BUNDLE/Contents/Info.plist"

echo "==> Build succeeded: $APP_BUNDLE"
