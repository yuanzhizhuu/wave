#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/common.sh"

TEST_BIN="$BUILD_DIR/WaveRegressionTests"

echo "==> Validating plist and localization files..."
plutil -lint \
    "$ROOT_DIR/Resources/Info.plist" \
    "$ROOT_DIR/Resources/en.lproj/Localizable.strings" \
    "$ROOT_DIR/Resources/zh-Hans.lproj/Localizable.strings"

echo "==> Compiling Wave regression tests..."
swiftc \
    -Onone \
    -module-cache-path "$MODULE_CACHE" \
    -target "$WAVE_SWIFT_TARGET" \
    "${WAVE_FRAMEWORKS[@]}" \
    "${WAVE_TEST_SOURCES[@]}" \
    "$ROOT_DIR/Tests/RegressionTests.swift" \
    -o "$TEST_BIN"

echo "==> Running Wave regression tests..."
"$TEST_BIN"

echo "==> Running artwork checks..."
artwork_args=()
if [[ -f "$ICNS_PATH" ]]; then
    artwork_args+=(--icon "$ICNS_PATH")
elif [[ -f "$DIST_DIR/$APP_NAME.app/Contents/Resources/AppIcon.icns" ]]; then
    artwork_args+=(--icon "$DIST_DIR/$APP_NAME.app/Contents/Resources/AppIcon.icns")
fi
if [[ -f "$DIST_DIR/social-preview.png" ]]; then
    artwork_args+=(--social "$DIST_DIR/social-preview.png")
fi
swift -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/Tests/ArtworkTests.swift" "${artwork_args[@]}"
