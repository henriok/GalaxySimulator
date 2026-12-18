#!/bin/bash
# Builds the public Release app and zips it for GitHub Releases. Refuses when the bundle carries Koïnon content.
#   scripts/package_app.sh            -> builds/AppRelease/Galaxy.Simulator-<version>.zip
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GALAXY_PUBLIC=1 CONFIGURATION=Release bash "$ROOT/scripts/build_mac.sh" >/dev/null
APP="$ROOT/builds/DerivedData/Build/Products/Release/Galaxy Simulator.app"
bash "$ROOT/scripts/check_public_bundle.sh" "$APP"
VERSION="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)"
OUT="$ROOT/builds/AppRelease/Galaxy.Simulator-$VERSION.zip"
mkdir -p "$(dirname "$OUT")" && rm -f "$OUT"
ditto -c -k --norsrc --keepParent "$APP" "$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1))"
