#!/bin/bash
# Shared build configuration and cache helpers for Wave scripts.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Wave"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
MODULE_CACHE="$BUILD_DIR/ModuleCache"
ICON_GENERATOR_BIN="$BUILD_DIR/generate-icon"
ICNS_PATH="$BUILD_DIR/AppIcon.icns"

mkdir -p "$MODULE_CACHE"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

WAVE_SWIFT_TARGET="arm64-apple-macosx13.0"
WAVE_FRAMEWORKS=(
    -framework Cocoa
    -framework Network
    -framework SystemConfiguration
    -framework ServiceManagement
)

shopt -s nullglob
WAVE_CORE_UI_SOURCES=(
    "$ROOT_DIR"/Sources/Core/*.swift
    "$ROOT_DIR"/Sources/UI/*.swift
)
WAVE_APP_SOURCES=(
    "${WAVE_CORE_UI_SOURCES[@]}"
    "$ROOT_DIR"/Sources/App/*.swift
)
WAVE_TEST_SOURCES=("${WAVE_CORE_UI_SOURCES[@]}")
for src in "$ROOT_DIR"/Sources/App/*.swift; do
    [[ "$(basename "$src")" == "main.swift" ]] && continue
    WAVE_TEST_SOURCES+=("$src")
done

ensure_icon_generator() {
    local icon_src="$ROOT_DIR/scripts/generate_icon.swift"
    if [[ ! -x "$ICON_GENERATOR_BIN" || "$icon_src" -nt "$ICON_GENERATOR_BIN" ]]; then
        echo "==> Compiling icon generator..."
        swiftc -O -module-cache-path "$MODULE_CACHE" "$icon_src" -o "$ICON_GENERATOR_BIN"
    fi
}

ensure_app_icon() {
    local output_png="${1:-}"
    local icon_src="$ROOT_DIR/scripts/generate_icon.swift"
    ensure_icon_generator

    if [[ -n "$output_png" ]]; then
        echo "==> Generating AppIcon.icns and $(basename "$output_png")..."
        "$ICON_GENERATOR_BIN" "$ICNS_PATH" "$output_png"
    elif [[ ! -f "$ICNS_PATH" || "$icon_src" -nt "$ICNS_PATH" || "$ICON_GENERATOR_BIN" -nt "$ICNS_PATH" ]]; then
        echo "==> Generating AppIcon.icns..."
        "$ICON_GENERATOR_BIN" "$ICNS_PATH"
    else
        echo "==> Reusing cached AppIcon.icns"
    fi
}
