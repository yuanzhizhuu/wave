#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Wave"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/$APP_NAME.dmg"
STAGING_DIR="$ROOT_DIR/build/dmg_staging"

echo "==> Building fresh $APP_NAME.app from current sources..."
"$ROOT_DIR/scripts/build.sh"

if [ ! -d "$APP_BUNDLE" ]; then
    echo "error: expected built app at $APP_BUNDLE" >&2
    exit 1
fi

rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"

echo "==> Preparing DMG staging directory..."
cp -R "$APP_BUNDLE" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

supports_diskutil_image_create_from() {
    local help_output
    help_output="$(diskutil image create from --help 2>&1)" || return 1
    [[ "$help_output" == *"USAGE: diskutil image create from"* && \
       "$help_output" == *"--volumeName"* && \
       "$help_output" == *"--format"* ]]
}

echo "==> Creating $DMG_PATH..."
if supports_diskutil_image_create_from; then
    diskutil image create from \
        --volumeName "$APP_NAME" \
        --format UDZO \
        "$STAGING_DIR" \
        "$DMG_PATH"
else
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$STAGING_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH"
fi

rm -rf "$ROOT_DIR/build"

echo "==> DMG ready: $DMG_PATH"
