#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="$ROOT/builds"
SMOKE="$BUILD_ROOT/SmokeTests"
mkdir -p "$SMOKE" "$BUILD_ROOT/ModuleCache"
cp "$ROOT/data/nebulae.json" "$ROOT/mac/Catalog/nebulae.json"
python3 -m unittest discover -s "$ROOT/scripts" -p 'test_fetch_nebulae.py'
swift test --package-path "$ROOT/mac" --scratch-path "$BUILD_ROOT/SwiftPackage"
# Compile the app's shader source ahead of time, exactly as Xcode does for the app.
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Stars.metal" -o "$SMOKE/Stars.air"
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Nebulae.metal" -o "$SMOKE/Nebulae.air"
xcrun metallib "$SMOKE/Stars.air" "$SMOKE/Nebulae.air" -o "$SMOKE/Stars.metallib"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.0 \
    -module-cache-path "$BUILD_ROOT/ModuleCache" \
    "$ROOT/mac/Sources/GalaxyCatalog/Catalog.swift" \
    "$ROOT/mac/App/SceneMath.swift" \
    "$ROOT/mac/App/SceneInteraction.swift" \
    "$ROOT/mac/App/Nebulae.swift" \
    "$ROOT/mac/App/NebulaRenderer.swift" \
    "$ROOT/mac/App/AppModel.swift" \
    "$ROOT/mac/SmokeTests/main.swift" -o "$SMOKE/metal-smoke"
"$SMOKE/metal-smoke" "$ROOT" "$SMOKE/Stars.metallib"
