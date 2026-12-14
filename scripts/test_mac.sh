#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="$ROOT/builds"
SMOKE="$BUILD_ROOT/SmokeTests"
mkdir -p "$SMOKE" "$BUILD_ROOT/ModuleCache"
cp "$ROOT/data/nebulae.json" "$ROOT/mac/Catalog/nebulae.json"
# The Koinon layer: the private chart when available, otherwise the public subset.
source "$ROOT/scripts/koinon_source.sh"
cp "$KOINON_CHART" "$ROOT/mac/Catalog/koinon.json"
cp "$ROOT/data/exoplanets/systems.json" "$ROOT/mac/Catalog/planets.json"
# Star-system descriptions (data/systems/*.json) for the system, planet and surface views.
rm -rf "$ROOT/mac/Catalog/systems" && mkdir -p "$ROOT/mac/Catalog/systems"
cp "$ROOT"/data/systems/*.json "$ROOT/mac/Catalog/systems/"
python3 -m unittest discover -s "$ROOT/scripts" -p 'test_fetch_nebulae.py'
swift test --package-path "$ROOT/mac" --scratch-path "$BUILD_ROOT/SwiftPackage"
# Compile the app's shader source ahead of time, exactly as Xcode does for the app.
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Stars.metal" -o "$SMOKE/Stars.air"
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Nebulae.metal" -o "$SMOKE/Nebulae.air"
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Worlds.metal" -o "$SMOKE/Worlds.air"
xcrun metallib "$SMOKE/Stars.air" "$SMOKE/Nebulae.air" "$SMOKE/Worlds.air" -o "$SMOKE/Stars.metallib"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.0 \
    -module-cache-path "$BUILD_ROOT/ModuleCache" \
    "$ROOT/mac/Sources/GalaxyCatalog/Catalog.swift" \
    "$ROOT/mac/App/SceneMath.swift" \
    "$ROOT/mac/App/SceneInteraction.swift" \
    "$ROOT/mac/App/Nebulae.swift" \
    "$ROOT/mac/App/Koinon.swift" \
    "$ROOT/mac/App/Planets.swift" \
    "$ROOT/mac/App/NebulaRenderer.swift" \
    "$ROOT/mac/App/AppModel.swift" \
    "$ROOT/mac/App/StarPhysics.swift" \
    "$ROOT/mac/App/StarSystems.swift" \
    "$ROOT/mac/App/GeneratedSystems.swift" \
    "$ROOT/mac/App/PlanetNoise.swift" \
    "$ROOT/mac/App/PlanetTerrain.swift" \
    "$ROOT/mac/App/PlanetMesh.swift" \
    "$ROOT/mac/App/WorldMath.swift" \
    "$ROOT/mac/App/WorldCamera.swift" \
    "$ROOT/mac/App/WorldState.swift" \
    "$ROOT/mac/App/WorldSky.swift" \
    "$ROOT/mac/SmokeTests/SkySmoke.swift" \
    "$ROOT/mac/SmokeTests/main.swift" -o "$SMOKE/metal-smoke"
"$SMOKE/metal-smoke" "$ROOT" "$SMOKE/Stars.metallib"
