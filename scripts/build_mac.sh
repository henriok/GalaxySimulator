#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUILD_ROOT="$ROOT/builds"
if [[ ! -f "$ROOT/mac/Catalog/manifest.json" ]]; then
    echo "mac/Catalog has no starter catalog: run scripts/build_starter_catalog.py (needs builds/CatalogPublic)" >&2
    exit 1
fi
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
# Debug builds are optimized too (app and Swift packages): unoptimized PlanetKit builds planet maps
# 15-30x slower (Jorden 1.8 s instead of 60 ms), which made the first seconds of every view stutter.
# DEBUG stays defined, so Debug behaviour (no move-to-Applications prompt etc.) is unchanged.
# GALAXY_UNOPTIMIZED=1 gives a plain -Onone build for stepping in the debugger.
OPTIMIZE=()
if [[ "$CONFIGURATION" == Debug && "${GALAXY_UNOPTIMIZED:-}" != 1 ]]; then
    OPTIMIZE=(SWIFT_OPTIMIZATION_LEVEL=-O GCC_OPTIMIZATION_LEVEL=s)
fi
xcodebuild -project "$ROOT/mac/GalaxySimulator.xcodeproj" -scheme GalaxySimulator \
    -configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$BUILD_ROOT/DerivedData" ${OPTIMIZE[@]+"${OPTIMIZE[@]}"} build
# The app bundles the public starter catalog and downloads the full public catalog, like everyone else's copy.
# The private Koinon catalog is opt-in: GALAXY_PRIVATE_CATALOG=1 points the app at it (a user default);
# otherwise any earlier pointer is removed so the development build shows what users see.
if [[ "${GALAXY_PRIVATE_CATALOG:-}" == 1 && "$KOINON_PRIVATE" == 1 && -f "$KOINON_DATA/catalog/manifest.json" && "${GALAXY_PUBLIC:-}" != 1 ]]; then
    defaults write se.wannheden.galaxysimulator GSCatalogDirectory "$(cd "$KOINON_DATA/catalog" && pwd)"
    printf 'Star catalog: private (%s)\n' "$KOINON_DATA/catalog"
else
    defaults delete se.wannheden.galaxysimulator GSCatalogDirectory 2>/dev/null || true
fi
# The old Koïnon add-on is gone (Koïnon is star packs in the library now).
defaults delete se.wannheden.galaxysimulator GSPackDirectory-koinon 2>/dev/null || true
# Quick Look preview for .gspack star packs (built with swiftc and embedded in the app).
bash "$ROOT/scripts/build_quicklook.sh" "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app" >/dev/null
printf '\nBuilt app: %s\n' "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app"
