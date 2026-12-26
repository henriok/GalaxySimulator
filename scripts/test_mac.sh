#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="$ROOT/builds"
SMOKE="$BUILD_ROOT/SmokeTests"
mkdir -p "$SMOKE" "$BUILD_ROOT/ModuleCache"
source "$ROOT/scripts/koinon_source.sh"
rm -f "$ROOT/mac/Catalog/koinon.json"
# Nebulae are star packs in the library now (tools/galaxy-pack/nebulae.py), not part of the bundle.
rm -f "$ROOT/mac/Catalog/nebulae.json"
cp "$ROOT/data/exoplanets/systems.json" "$ROOT/mac/Catalog/planets.json"
# Inspector notes for nebulae (keyed by id, so they cover the nebula packs too).
cp "$ROOT/data/nebula_notes.json" "$ROOT/mac/Catalog/nebula_notes.json"
# Star systems (data/systems/*.planetsystem, PlanetKit format) for the system, planet and surface views.
rm -rf "$ROOT/mac/Catalog/systems" && mkdir -p "$ROOT/mac/Catalog/systems"
cp "$ROOT"/data/systems/*.planetsystem "$ROOT/mac/Catalog/systems/"
python3 -m unittest discover -s "$ROOT/scripts" -p 'test_fetch_nebulae.py'
python3 -m unittest discover -s "$ROOT/scripts" -p 'test_localization.py'
swift test --package-path "$ROOT/mac" --scratch-path "$BUILD_ROOT/SwiftPackage"
# Compile the app's shader source ahead of time, exactly as Xcode does for the app.
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Stars.metal" -o "$SMOKE/Stars.air"
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Nebulae.metal" -o "$SMOKE/Nebulae.air"
xcrun metal -c -target air64-apple-macos27.0 "$ROOT/mac/App/Worlds.metal" -o "$SMOKE/Worlds.air"
xcrun metallib "$SMOKE/Stars.air" "$SMOKE/Nebulae.air" "$SMOKE/Worlds.air" -o "$SMOKE/Stars.metallib"
# PlanetKit's PlanetCore and PlanetForge (render contract, forge) as built by `swift test` above.
PK="$BUILD_ROOT/SwiftPackage/debug"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.0 \
    -module-cache-path "$BUILD_ROOT/ModuleCache" \
    -I "$PK" "$PK/PlanetCore.o" "$PK/PlanetForge.o" \
    "$ROOT/mac/Sources/GalaxyCatalog/Catalog.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/CatalogStore.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/CatalogDownloader.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/StarPack.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/MergedCatalog.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/StarNames.swift" \
    "$ROOT/mac/Sources/GalaxyCatalog/StarLibrary.swift" \
    "$ROOT/mac/App/StarLibraryModel.swift" \
    "$ROOT/mac/App/SceneMath.swift" \
    "$ROOT/mac/App/SceneInteraction.swift" \
    "$ROOT/mac/App/Nebulae.swift" \
    "$ROOT/mac/App/WorldTags.swift" \
    "$ROOT/mac/App/BlackHoles.swift" \
    "$ROOT/mac/App/Planets.swift" \
    "$ROOT/mac/App/NebulaRenderer.swift" \
    "$ROOT/mac/App/NebulaNotes.swift" \
    "$ROOT/mac/App/Localization.swift" \
    "$ROOT/mac/App/AppModel.swift" \
    "$ROOT/mac/App/CatalogUpdates.swift" \
    "$ROOT/mac/App/StarPhysics.swift" \
    "$ROOT/mac/App/StarSystems.swift" \
    "$ROOT/mac/App/StarFeatures.swift" \
    "$ROOT/mac/App/KnownObjects.swift" \
    "$ROOT/mac/App/WorldSkyOverlay.swift" \
    "$ROOT/mac/App/GeneratedSystems.swift" \
    "$ROOT/mac/App/ForgedSystems.swift" \
    "$ROOT/mac/App/ForgedPlanets.swift" \
    "$ROOT/mac/App/ForgedMoons.swift" \
    "$ROOT/mac/App/ForgedLook.swift" \
    "$ROOT/mac/App/ForgedSurface.swift" \
    "$ROOT/mac/App/PlanetNoise.swift" \
    "$ROOT/mac/App/PlanetTerrain.swift" \
    "$ROOT/mac/App/PlanetMesh.swift" \
    "$ROOT/mac/App/WorldMath.swift" \
    "$ROOT/mac/App/WorldCamera.swift" \
    "$ROOT/mac/App/WorldState.swift" \
    "$ROOT/mac/App/WorldSky.swift" \
    "$ROOT/mac/App/WorldLocalSky.swift" \
    "$ROOT/mac/App/RenderContractBridge.swift" \
    "$ROOT/mac/App/StarPackType.swift" \
    "$ROOT/mac/App/SystemExport.swift" \
    "$ROOT/mac/App/SystemImport.swift" \
    "$ROOT/mac/App/SpecSurvey.swift" \
    "$ROOT/mac/SmokeTests/SystemFileSmoke.swift" \
    "$ROOT/mac/SmokeTests/SkySmoke.swift" \
    "$ROOT/mac/SmokeTests/main.swift" -o "$SMOKE/metal-smoke"
# Star data: GS_CATALOG_DIR when set (full public or private catalog), else the starter in mac/Catalog.
if [[ -z "${GS_CATALOG_DIR:-}" && "$KOINON_PRIVATE" == 1 && -f "$KOINON_DATA/catalog/manifest.json" ]]; then
    export GS_CATALOG_DIR="$KOINON_DATA/catalog"
fi
# The Koïnon chart pack for the world-tag smoke test: built from the private repo when it is present.
if [[ "$KOINON_PRIVATE" == 1 ]]; then
    python3 "$ROOT/tools/galaxy-pack/koinon_chart.py" smoke --koinon-data "$KOINON_DATA" --output "$BUILD_ROOT/SmokeTests/koinon.gspack" >/dev/null
    export GS_KOINON_PACK="$BUILD_ROOT/SmokeTests/koinon.gspack"
fi
# PlanetCore finds its fixtures in the resource bundle next to the executable.
rm -rf "$SMOKE/PlanetKit_PlanetCore.bundle" && cp -R "$PK/PlanetKit_PlanetCore.bundle" "$SMOKE/"
"$SMOKE/metal-smoke" "$ROOT" "$SMOKE/Stars.metallib"
