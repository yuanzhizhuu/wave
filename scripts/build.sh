#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Wave"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ICNS_PATH="$BUILD_DIR/AppIcon.icns"

rm -rf "$BUILD_DIR" "$APP_BUNDLE"
mkdir -p "$BUILD_DIR/ModuleCache" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
export SWIFT_MODULECACHE_PATH="$BUILD_DIR/ModuleCache"

echo "==> Generating AppIcon.icns..."
swiftc -O -module-cache-path "$BUILD_DIR/ModuleCache" "$ROOT_DIR/scripts/generate_icon.swift" -o "$BUILD_DIR/generate-icon"
"$BUILD_DIR/generate-icon" "$ICNS_PATH"

echo "==> Compiling $APP_NAME (Swift release build)..."
swiftc \
    -O \
    -whole-module-optimization \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -target arm64-apple-macosx13.0 \
    -framework Cocoa \
    -framework Network \
    -framework SystemConfiguration \
    -framework ServiceManagement \
    "$ROOT_DIR/Sources/Core/NetworkMonitor.swift" \
    "$ROOT_DIR/Sources/Core/SleepLifecycleState.swift" \
    "$ROOT_DIR/Sources/Core/SpeedFormatter.swift" \
    "$ROOT_DIR/Sources/Core/SettingsStore.swift" \
    "$ROOT_DIR/Sources/Core/UpdateChecker.swift" \
    "$ROOT_DIR/Sources/UI/StatusBarRenderer.swift" \
    "$ROOT_DIR/Sources/UI/SparklineModel.swift" \
    "$ROOT_DIR/Sources/UI/WaveSparklineView.swift" \
    "$ROOT_DIR/Sources/UI/NetworkIdentityRowView.swift" \
    "$ROOT_DIR/Sources/UI/MenuHeaderView.swift" \
    "$ROOT_DIR/Sources/App/AppDelegate.swift" \
    "$ROOT_DIR/Sources/App/AppDelegate+Menu.swift" \
    "$ROOT_DIR/Sources/App/main.swift" \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Assembling $APP_NAME.app..."
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp -R "$ROOT_DIR/Resources/en.lproj" "$APP_BUNDLE/Contents/Resources/"
cp -R "$ROOT_DIR/Resources/zh-Hans.lproj" "$APP_BUNDLE/Contents/Resources/"

echo "==> Ad-hoc signing $APP_NAME.app..."
codesign --force --deep --sign - "$APP_BUNDLE"
touch "$APP_BUNDLE" "$APP_BUNDLE/Contents/Info.plist"

rm -rf "$BUILD_DIR"

echo "==> Build succeeded: $APP_BUNDLE"
