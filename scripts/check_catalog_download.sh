#!/bin/bash
# Network check of the published catalog: fetch catalog-latest's manifest, cancel the download at
# about 20 %, resume it (HTTP range request), verify and install into a temporary directory.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/builds/NetworkChecks"
mkdir -p "$OUT" "$ROOT/builds/ModuleCache"
xcrun swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos27.0 \
    -module-cache-path "$ROOT/builds/ModuleCache" -I"$ROOT/mac/Sources/CSQLite" \
    "$ROOT"/mac/Sources/GalaxyCatalog/*.swift "$ROOT/mac/NetworkChecks/ResumeCheck.swift" -lsqlite3 -o "$OUT/resume-check"
"$OUT/resume-check"
