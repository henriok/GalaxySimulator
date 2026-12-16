#!/bin/bash
# Package and (optionally) publish the Koïnon content pack on GitHub Releases.
#
#   scripts/release_koinon.sh <packVersion> [--publish]
#
# Builds the pack from the private repo (scripts/build_koinon_pack.py), archives it with Apple Archive and writes
# koinon-manifest.json. With --publish: release koinon-<version> gets the archive, and the fixed release
# koinon-latest gets the manifest that the app reads ("Tillägg…").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${GALAXY_REPO:-henriok/GalaxySimulator}"
VERSION="${1:?usage: release_koinon.sh <packVersion> [--publish]}"
PUBLISH="${2:-}"
[[ "$VERSION" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?$ ]] || { echo "Version must look like 2026.12.16 or 2026.12.16.1" >&2; exit 1; }
if [[ "$PUBLISH" == "--publish" ]] && gh release view "koinon-$VERSION" -R "$REPO" >/dev/null 2>&1; then
    echo "koinon-$VERSION is already published; use a new version such as $VERSION.1" >&2; exit 1
fi
MIN_APP="${MIN_APP:-0.11.0}"
OUT="$ROOT/builds/KoinonRelease/$VERSION"
ARCHIVE="koinon-pack-$VERSION.aar"
python3 "$ROOT/scripts/build_koinon_pack.py" "$VERSION" --output "$ROOT/builds/KoinonPack"
rm -rf "$OUT" && mkdir -p "$OUT"
aa archive -a lzfse -d "$ROOT/builds/KoinonPack/$VERSION" -o "$OUT/$ARCHIVE"

python3 - "$OUT/$ARCHIVE" "$OUT/koinon-manifest.json" "$VERSION" "$MIN_APP" "$REPO" <<'EOF'
import hashlib, json, sys
from pathlib import Path
archive, target, version, min_app, repo = sys.argv[1:]
data = Path(archive).read_bytes()
name = Path(archive).name
manifest = {
    "id": "koinon", "packVersion": version, "schemaVersion": 1, "minAppVersion": min_app,
    "title": "Koïnon-världen",
    "summary": "Stjärnkartan, hemvärldarna, nebulosorna och synligheten från hemvärldarna.",
    "archive": {"name": name, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                "url": f"https://github.com/{repo}/releases/download/koinon-{version}/{name}"},
}
Path(target).write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
print(json.dumps(manifest["archive"], indent=2))
EOF

# Round trip: the archive extracts to a complete pack.
CHECK="$(mktemp -d)"; trap 'rm -rf "$CHECK"' EXIT
aa extract -i "$OUT/$ARCHIVE" -d "$CHECK"
python3 -c 'import json,sys,os; m=json.load(open(sys.argv[1]+"/pack.json")); assert all(os.path.exists(sys.argv[1]+"/"+f) for f in m["files"]); print("pack ok:", m)' "$CHECK"

if [[ "$PUBLISH" == "--publish" ]]; then
    gh release create "koinon-$VERSION" -R "$REPO" --title "Koïnon-paketet $VERSION" --latest=false \
        --notes "Tillägget Koïnon-världen för Galaxy Simulator (Tillägg… i appen)." "$OUT/$ARCHIVE" "$OUT/koinon-manifest.json"
    if gh release view koinon-latest -R "$REPO" >/dev/null 2>&1; then
        gh release upload koinon-latest -R "$REPO" --clobber "$OUT/koinon-manifest.json"
    else
        gh release create koinon-latest -R "$REPO" --title "Koïnon-paketet (senaste)" --latest=false --prerelease \
            --notes "Fast adress för appen: koinon-manifest.json pekar på den senaste versionen." "$OUT/koinon-manifest.json"
    fi
fi
echo "$OUT"
