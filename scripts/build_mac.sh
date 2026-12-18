#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUILD_ROOT="$ROOT/builds"
if [[ ! -f "$ROOT/mac/Catalog/manifest.json" ]]; then
    echo "mac/Catalog has no starter catalog: run scripts/build_starter_catalog.py (needs builds/CatalogPublic)" >&2
    exit 1
fi
# The nebula layer is a separate, optional catalog file next to the star catalog.
# The Koinon layer: the private chart when available, otherwise the public subset.
source "$ROOT/scripts/koinon_source.sh"
cp "$KOINON_CHART" "$ROOT/mac/Catalog/koinon.json"
cp "$NEBULAE" "$ROOT/mac/Catalog/nebulae.json"
cp "$ROOT/data/exoplanets/systems.json" "$ROOT/mac/Catalog/planets.json"
# Star-system descriptions (data/systems/*.json) for the system, planet and surface views.
rm -rf "$ROOT/mac/Catalog/systems" && mkdir -p "$ROOT/mac/Catalog/systems"
cp "$ROOT"/data/systems/*.json "$ROOT/mac/Catalog/systems/"
xcodebuild -project "$ROOT/mac/GalaxySimulator.xcodeproj" -scheme GalaxySimulator \
    -configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$BUILD_ROOT/DerivedData" build
# The app bundles the public starter catalog. On a machine with the private Koinon data the app
# reads the full private catalog instead (a user default; remove it with
# `defaults delete se.wannheden.galaxysimulator GSCatalogDirectory`).
if [[ "$KOINON_PRIVATE" == 1 && -f "$KOINON_DATA/catalog/manifest.json" && "${GALAXY_PUBLIC:-}" != 1 ]]; then
    defaults write se.wannheden.galaxysimulator GSCatalogDirectory "$(cd "$KOINON_DATA/catalog" && pwd)"
    printf 'Star catalog: private (%s)\n' "$KOINON_DATA/catalog"
fi
# The Koïnon pack for development: built from the private repo, read through a user default
# (remove with `defaults delete se.wannheden.galaxysimulator GSPackDirectory-koinon`).
if [[ "$KOINON_PRIVATE" == 1 ]]; then
    python3 "$ROOT/scripts/build_koinon_pack.py" dev --koinon-data "$KOINON_DATA" --output "$ROOT/builds/KoinonPack" >/dev/null
    defaults write se.wannheden.galaxysimulator GSPackDirectory-koinon "$KOINON_PACK_DIR"
    printf 'Koinon pack: development (%s)\n' "$KOINON_PACK_DIR"
else
    defaults delete se.wannheden.galaxysimulator GSPackDirectory-koinon 2>/dev/null || true
fi
# Quick Look preview for .gspack star packs (built with swiftc and embedded in the app).
bash "$ROOT/scripts/build_quicklook.sh" "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app" >/dev/null
printf '\nBuilt app: %s\n' "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app"
