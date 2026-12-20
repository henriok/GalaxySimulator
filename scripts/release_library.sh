#!/bin/bash
# Packs, archives and (optionally) publishes the star catalogue library on GitHub Releases.
#
#   scripts/release_library.sh [--publish] [pack.gspack ...]
#
# Without pack arguments, every recipe in tools/galaxy-pack/recipes/ whose Gaia fetch is complete
# (builds/Library/fetch/<id>/) is packed into builds/Library/packs/. Extra .gspack files given on the command line
# (for example a hand-made pack) are added as they are. Each pack is stored as an lzfse Apple Archive
# <id>-<version>.gspack.aar; builds/Library/release/library.json indexes them.
# With --publish: the archives go to release library-<date> and library.json to the fixed release library-latest,
# which the app reads (Stjärnbibliotek…). Archives already published (same name) are linked, not uploaded again.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${GALAXY_REPO:-henriok/GalaxySimulator}"
PUBLISH=""
EXTRA=()
for arg in "$@"; do
    if [[ "$arg" == "--publish" ]]; then PUBLISH=1; else EXTRA+=("$arg"); fi
done
TAG="library-$(date +%Y.%m.%d)"
PACKS="$ROOT/builds/Library/packs"
OUT="$ROOT/builds/Library/release"
mkdir -p "$PACKS" "$OUT"

for recipe in "$ROOT"/tools/galaxy-pack/recipes/*.json; do
    id="$(basename "$recipe" .json)"
    target="$PACKS/$id.gspack"
    manifest="$ROOT/builds/Library/fetch/$id/manifest.json"
    [[ -f "$manifest" ]] || { echo "skip $id: not fetched"; continue; }
    if [[ -f "$target" && "$target" -nt "$manifest" && "$target" -nt "$recipe" ]]; then echo "up to date: $id"; continue; fi
    # `recipe` only re-queries partitions that are missing; a complete fetch packs straight from the cache.
    if ! python3 "$ROOT/tools/galaxy-pack/galaxy_pack.py" recipe "$recipe" -o "$target"; then
        echo "skip $id: fetch incomplete"; rm -f "$target"
    fi
done

FILES=("$PACKS"/*.gspack)
[[ ${#EXTRA[@]} -gt 0 ]] && FILES+=("${EXTRA[@]}")
python3 "$ROOT/tools/galaxy-pack/galaxy_pack.py" verify "${FILES[@]}"

python3 - "$OUT" "$REPO" "$TAG" "${FILES[@]}" <<'EOF'
import hashlib, json, os, sqlite3, subprocess, sys, tempfile
from datetime import datetime, timezone
from pathlib import Path
out, repo, tag, files = Path(sys.argv[1]), sys.argv[2], sys.argv[3], [Path(f) for f in sys.argv[4:]]
index_path = out / "library.json"
previous = {p["id"]: p for p in json.loads(index_path.read_text())["packs"]} if index_path.exists() else {}
packs = []
# Explicit extra files override the default pack with the same id (e.g. a rebuilt private slice).
by_id = {}
for file in files:
    with sqlite3.connect(f"{file.resolve().as_uri()}?mode=ro", uri=True) as db:
        by_id[dict(db.execute("SELECT key, value FROM info"))["id"]] = file
for file in by_id.values():
    with sqlite3.connect(f"{file.resolve().as_uri()}?mode=ro", uri=True) as db:
        info = dict(db.execute("SELECT key, value FROM info"))
    name = f"{info['id']}-{info['version']}.gspack.aar"
    archive = out / name
    if not archive.exists():
        with tempfile.TemporaryDirectory(dir=out) as staging:
            os.link(file.resolve(), Path(staging) / f"{info['id']}.gspack")
            subprocess.run(["aa", "archive", "-a", "lzfse", "-d", staging, "-o", str(archive)], check=True)
    data = archive.read_bytes()
    old = previous.get(info["id"], {})
    # A version already published keeps its release URL; new archives go to this run's tag.
    same = old.get("version") == info["version"] and old.get("sha256") == hashlib.sha256(data).hexdigest()
    url = old["url"] if same else f"https://github.com/{repo}/releases/download/{tag}/{name}"
    packs.append({
        "id": info["id"], "title": info["title"], "summary": info["summary"],
        "description": info.get("description"), "category": info.get("category"), "version": info["version"],
        "starCount": int(info["star_count"]), "nebulaCount": int(info.get("nebula_count", 0)),
        "maxDistanceLy": float(info["max_distance_ly"]),
        "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(), "url": url,
        # Nebula packs need the app that reads the nebulae table; older apps would show them as empty packs.
        "minAppVersion": "0.16.1" if info.get("metadata_schema") else ("0.14.0" if int(info.get("nebula_count", 0)) else "0.11.0"), "archive": name, "uploaded": same,
    })
    print(f"{info['id']:22} {int(info['star_count']):>9,} stars {int(info.get('nebula_count', 0)):>5} nebulae  {len(data)/1e6:7.1f} MB  {'(published)' if same else url}")
index = {"schemaVersion": 1, "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
         "packs": sorted(packs, key=lambda p: p["starCount"])}
(out / "library.pending.json").write_text(json.dumps(index, indent=2, ensure_ascii=False) + "\n")
EOF

if [[ -n "$PUBLISH" ]]; then
    UPLOADS=($(python3 -c 'import json,sys; print(" ".join(p["archive"] for p in json.load(open(sys.argv[1]))["packs"] if not p["uploaded"]))' "$OUT/library.pending.json"))
    if [[ ${#UPLOADS[@]} -gt 0 ]]; then
        gh release view "$TAG" -R "$REPO" >/dev/null 2>&1 || gh release create "$TAG" -R "$REPO" --latest=false \
            --title "Stjärnbiblioteket $(date +%Y-%m-%d)" --notes "Stjärnkatalogpaket (.gspack) för Galaxy Simulator – Stjärnbibliotek… i appen."
        (cd "$OUT" && gh release upload "$TAG" -R "$REPO" --clobber "${UPLOADS[@]}")
    fi
    python3 -c 'import json,sys
i=json.load(open(sys.argv[1]))
for p in i["packs"]: p.pop("archive"); p.pop("uploaded")
open(sys.argv[2],"w").write(json.dumps(i,indent=2,ensure_ascii=False)+"\n")' "$OUT/library.pending.json" "$OUT/library.json"
    gh release view library-latest -R "$REPO" >/dev/null 2>&1 || gh release create library-latest -R "$REPO" --latest=false \
        --title "Stjärnbiblioteket (index)" --notes "Indexet library.json som appen läser. Paketen ligger i releaserna library-<datum>."
    gh release upload library-latest -R "$REPO" --clobber "$OUT/library.json"
    echo "Published: https://github.com/$REPO/releases/download/library-latest/library.json"
else
    echo "Dry run: $OUT/library.pending.json (add --publish to upload)"
fi
