#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/wave-tests.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

MODULE_CACHE="$TMP_DIR/ModuleCache"
TEST_BIN="$TMP_DIR/WaveRegressionTests"
mkdir -p "$MODULE_CACHE"

export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

echo "==> Compiling Wave regression tests..."
swiftc \
    -Onone \
    -module-cache-path "$MODULE_CACHE" \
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
    "$ROOT_DIR/Tests/RegressionTests.swift" \
    -o "$TEST_BIN"

echo "==> Running Wave regression tests..."
"$TEST_BIN"
