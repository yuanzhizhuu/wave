#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT_DIR/dist" "$ROOT_DIR/assets"
CACHE_DIR="$(mktemp -d "$ROOT_DIR/dist/artwork-XXXXXX")"
trap 'rm -rf "$CACHE_DIR"' EXIT
MODULE_CACHE="$CACHE_DIR/ModuleCache"
HERO_BIN="$CACHE_DIR/GenerateHero"
mkdir -p "$MODULE_CACHE"

export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

checks=(swift -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/Tests/ArtworkTests.swift")
if [[ "${1:-}" == "--with-icon" ]]; then
    swiftc -O -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/scripts/generate_icon.swift" -o "$CACHE_DIR/generate-icon"
    "$CACHE_DIR/generate-icon" "$CACHE_DIR/AppIcon.icns" "$ROOT_DIR/assets/icon.png"
    checks+=("$CACHE_DIR/AppIcon.icns")
fi

echo "==> Compiling hero preview renderer against real Wave views..."
swiftc \
    -Onone \
    -module-cache-path "$MODULE_CACHE" \
    -target arm64-apple-macosx13.0 \
    -framework Cocoa \
    -framework Network \
    -framework SystemConfiguration \
    -framework ServiceManagement \
    "$ROOT_DIR/Sources/NetworkMonitor.swift" \
    "$ROOT_DIR/Sources/SpeedFormatter.swift" \
    "$ROOT_DIR/Sources/SettingsStore.swift" \
    "$ROOT_DIR/Sources/StatusBarRenderer.swift" \
    "$ROOT_DIR/Sources/MenuHeaderView.swift" \
    "$ROOT_DIR/scripts/generate_hero.swift" \
    "$ROOT_DIR/scripts/generate_social_preview.swift" \
    -o "$HERO_BIN"

echo "==> Rendering light and dark previews and social card..."
"$HERO_BIN" "$ROOT_DIR"

"${checks[@]}"
