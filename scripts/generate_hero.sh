#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CACHE_DIR="${TMPDIR:-/tmp}/wave-hero-cache"
MODULE_CACHE="$CACHE_DIR/ModuleCache"
HERO_BIN="$CACHE_DIR/GenerateHero"
mkdir -p "$MODULE_CACHE"

export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

echo "==> Compiling hero preview renderer against real Wave views..."
swiftc \
    -Onone \
    -module-cache-path "$MODULE_CACHE" \
    -target arm64-apple-macosx13.0 \
    -framework Cocoa \
    -framework Network \
    -framework SystemConfiguration \
    -framework ServiceManagement \
    -framework CoreImage \
    "$ROOT_DIR/Sources/NetworkMonitor.swift" \
    "$ROOT_DIR/Sources/SpeedFormatter.swift" \
    "$ROOT_DIR/Sources/SettingsStore.swift" \
    "$ROOT_DIR/Sources/StatusBarRenderer.swift" \
    "$ROOT_DIR/Sources/MenuHeaderView.swift" \
    "$ROOT_DIR/scripts/generate_hero.swift" \
    -o "$HERO_BIN"

echo "==> Rendering light & dark hero previews..."
"$HERO_BIN" "$ROOT_DIR"
