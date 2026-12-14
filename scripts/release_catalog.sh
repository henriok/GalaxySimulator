#!/bin/bash
# Package the public star catalog for GitHub Releases (docs/distribution-plan.md, step 4).
#
#   scripts/release_catalog.sh <catalogVersion> [--publish]
#
# Without --publish the archive and manifest are only written to builds/CatalogRelease/<version>/.
# With --publish the release catalog-<version> is created with both files, and the fixed release
# catalog-latest gets the new catalog-manifest.json (the app reads it from there; the manifest
# points at the archive in catalog-<version>, so the large file is uploaded once).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${GALAXY_REPO:-henriok/GalaxySimulator}"
SOURCE="${CATALOG_SOURCE:-$ROOT/builds/CatalogPublic}"
VERSION="${1:?usage: release_catalog.sh <catalogVersion> [--publish]}"
PUBLISH="${2:-}"
[[ "$VERSION" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?$ ]] || { echo "Version must look like 2026.12.14 or 2026.12.14.1" >&2; exit 1; }
MIN_APP="$(grep -m1 -o 'MARKETING_VERSION = [0-9.]*' "$ROOT/mac/GalaxySimulator.xcodeproj/project.pbxproj" | awk '{print $3}')"
if [[ "$PUBLISH" == "--publish" ]] && gh release view "catalog-$VERSION" -R "$REPO" >/dev/null 2>&1; then
    echo "catalog-$VERSION is already published; use a new version such as $VERSION.1" >&2; exit 1
fi
OUT="$ROOT/builds/CatalogRelease/$VERSION"
ARCHIVE="galaxy-catalog-$VERSION.aar"

# The public catalog must not carry private Koinon content.
if sqlite3 -readonly "$SOURCE/metadata.sqlite" .dump | grep -qiE "niva|talashan|tal'ashan|kargavagga|karga vagga|koinon|corridor|homeworld"; then
    echo "Refusing: $SOURCE/metadata.sqlite contains private Koinon strings" >&2; exit 1
fi

rm -rf "$OUT" && mkdir -p "$OUT/stage"
cp "$SOURCE/manifest.json" "$SOURCE/stars.bin" "$SOURCE/metadata.sqlite" "$OUT/stage/"
cp "$ROOT/DATA_LICENSE.md" "$OUT/stage/"
aa archive -a lzfse -d "$OUT/stage" -o "$OUT/$ARCHIVE"
rm -rf "$OUT/stage"

python3 - "$SOURCE/manifest.json" "$OUT/$ARCHIVE" "$OUT/catalog-manifest.json" "$VERSION" "$MIN_APP" "$REPO" <<'EOF'
import hashlib, json, sys
from pathlib import Path
source, archive, target, version, min_app, repo = sys.argv[1:]
inner = json.loads(Path(source).read_text())
digest = hashlib.sha256()
with open(archive, "rb") as f:
    for block in iter(lambda: f.read(1 << 20), b""):
        digest.update(block)
name = Path(archive).name
manifest = {
    "catalogVersion": version,
    "schemaVersion": inner["schemaVersion"],
    "minAppVersion": min_app,
    "totalStars": inner["totalStars"],
    "archive": {"name": name, "bytes": Path(archive).stat().st_size, "sha256": digest.hexdigest(),
                "url": f"https://github.com/{repo}/releases/download/catalog-{version}/{name}"},
    "files": inner["files"],
    "licence": "CC BY-SA 4.0 (DATA_LICENSE.md)",
}
Path(target).write_text(json.dumps(manifest, indent=2) + "\n")
print(json.dumps({k: manifest[k] for k in ("catalogVersion", "totalStars", "archive")}, indent=2))
EOF

# Round trip: the archive extracts to exactly the files in the manifest.
CHECK="$(mktemp -d)"; trap 'rm -rf "$CHECK"' EXIT
aa extract -d "$CHECK" -i "$OUT/$ARCHIVE"
for f in stars.bin metadata.sqlite manifest.json; do cmp -s "$SOURCE/$f" "$CHECK/$f" || { echo "Archive mismatch: $f" >&2; exit 1; }; done
echo "Packaged $OUT"

[[ "$PUBLISH" == "--publish" ]] || exit 0
NOTES="Stjärnkatalog $VERSION för Galaxy Simulator ≥ $MIN_APP: $(python3 -c "import json;print(json.load(open('$OUT/catalog-manifest.json'))['totalStars'])") stjärnor. Data: CC BY-SA 4.0 (Gaia/ESA/DPAC, SIMBAD/CDS, NASA Exoplanet Archive)."
gh release create "catalog-$VERSION" -R "$REPO" --title "Stjärnkatalog $VERSION" --notes "$NOTES" --latest=false \
    "$OUT/$ARCHIVE" "$OUT/catalog-manifest.json"
if ! gh release view catalog-latest -R "$REPO" >/dev/null 2>&1; then
    gh release create catalog-latest -R "$REPO" --title "Senaste stjärnkatalogen" --latest=false \
        --notes "Fast adress för appen: catalog-manifest.json pekar på den senaste katalogversionen."
fi
gh release upload catalog-latest -R "$REPO" --clobber "$OUT/catalog-manifest.json"
echo "Published catalog-$VERSION and updated catalog-latest"
