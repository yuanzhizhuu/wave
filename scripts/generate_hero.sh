#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/common.sh"

with_icon=false
render_hero=true
render_social=false

for arg in "$@"; do
    case "$arg" in
        --with-icon)
            with_icon=true
            ;;
        --with-social)
            render_social=true
            ;;
        --social-only)
            render_hero=false
            render_social=true
            ;;
        -h|--help)
            echo "Usage: $0 [--with-icon] [--with-social | --social-only]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $arg" >&2
            echo "Usage: $0 [--with-icon] [--with-social | --social-only]" >&2
            exit 1
            ;;
    esac
done

mkdir -p "$ROOT_DIR/assets" "$DIST_DIR"
HERO_BIN="$BUILD_DIR/GenerateHero"

checks=(swift -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/Tests/ArtworkTests.swift")
if [[ "$with_icon" == true ]]; then
    ensure_app_icon "$ROOT_DIR/assets/icon.png"
    checks+=(--icon "$ICNS_PATH")
fi

renderer_flags=()
if [[ "$render_hero" == true ]]; then
    renderer_flags+=(--hero)
fi
if [[ "$render_social" == true ]]; then
    renderer_flags+=(--social)
    checks+=(--social "$DIST_DIR/social-preview.png")
fi

echo "==> Compiling artwork renderer against real Wave views..."
swiftc \
    -O \
    -module-cache-path "$MODULE_CACHE" \
    -target "$WAVE_SWIFT_TARGET" \
    "${WAVE_FRAMEWORKS[@]}" \
    "${WAVE_CORE_UI_SOURCES[@]}" \
    "$ROOT_DIR/scripts/generate_hero.swift" \
    "$ROOT_DIR/scripts/generate_social_preview.swift" \
    -o "$HERO_BIN"

echo "==> Rendering requested artwork..."
"$HERO_BIN" "$ROOT_DIR" "${renderer_flags[@]}"

"${checks[@]}"
