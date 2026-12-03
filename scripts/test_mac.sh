#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="$ROOT/builds"
mkdir -p "$BUILD_ROOT/SmokeTests" "$BUILD_ROOT/ModuleCache"
swift test --package-path "$ROOT/mac" --scratch-path "$BUILD_ROOT/SwiftPackage"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.0 \
    -module-cache-path "$BUILD_ROOT/ModuleCache" \
    "$ROOT/mac/Sources/GalaxyCatalog/Catalog.swift" \
    "$ROOT/mac/App/SceneMath.swift" "$ROOT/mac/App/ShaderSource.swift" \
    "$ROOT/mac/SmokeTests/main.swift" -o "$BUILD_ROOT/SmokeTests/metal-smoke"
"$BUILD_ROOT/SmokeTests/metal-smoke" "$ROOT"
