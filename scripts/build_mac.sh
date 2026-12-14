#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUILD_ROOT="$ROOT/builds"
if [[ ! -f "$ROOT/mac/Catalog/manifest.json" ]]; then
    python3 "$ROOT/scripts/export_mac_catalog.py"
fi
# The nebula layer is a separate, optional catalog file next to the star catalog.
cp "$ROOT/data/nebulae.json" "$ROOT/mac/Catalog/nebulae.json"
# The Koinon layer: the private chart when available, otherwise the public subset.
source "$ROOT/scripts/koinon_source.sh"
cp "$KOINON_CHART" "$ROOT/mac/Catalog/koinon.json"
cp "$ROOT/data/exoplanets/systems.json" "$ROOT/mac/Catalog/planets.json"
# Star-system descriptions (data/systems/*.json) for the system, planet and surface views.
rm -rf "$ROOT/mac/Catalog/systems" && mkdir -p "$ROOT/mac/Catalog/systems"
cp "$ROOT"/data/systems/*.json "$ROOT/mac/Catalog/systems/"
xcodebuild -project "$ROOT/mac/GalaxySimulator.xcodeproj" -scheme GalaxySimulator \
    -configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$BUILD_ROOT/DerivedData" build
printf '\nBuilt app: %s\n' "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app"
