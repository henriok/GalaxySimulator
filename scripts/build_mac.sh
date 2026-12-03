#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUILD_ROOT="$ROOT/builds"
if [[ ! -f "$ROOT/mac/Catalog/manifest.json" ]]; then
    python3 "$ROOT/scripts/export_mac_catalog.py"
fi
xcodebuild -project "$ROOT/mac/GalaxySimulator.xcodeproj" -scheme GalaxySimulator \
    -configuration "$CONFIGURATION" -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$BUILD_ROOT/DerivedData" build
printf '\nBuilt app: %s\n' "$BUILD_ROOT/DerivedData/Build/Products/$CONFIGURATION/Galaxy Simulator.app"
