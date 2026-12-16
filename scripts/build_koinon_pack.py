#!/usr/bin/env python3
"""Build the downloadable Koïnon content pack from the private Koinon-data repo.

    scripts/build_koinon_pack.py <packVersion> [--koinon-data ../Koinon-data] [--public-catalog builds/CatalogPublic]

Writes builds/KoinonPack/<version>/ with:
  pack.json        id, version, schema and file list (ContentPack.Manifest)
  koinon.json      the full star chart (chart-frame keys made neutral: distance_from_origin_ly)
  nebulae.json     the nebula layer with the homeworld fields (replaces the app's public layer)
  visibility.json  naked-eye magnitudes from the homeworlds for stars of the public catalog, by catalog id

The public app and catalog never carry these files; without the pack the app shows no Koïnon world.
"""
import argparse
import json
import sqlite3
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAKED_EYE = 6.5


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("version")
    parser.add_argument("--koinon-data", default=str(ROOT.parent / "Koinon-data"))
    parser.add_argument("--public-catalog", default=str(ROOT / "builds/CatalogPublic"))
    parser.add_argument("--output", default=str(ROOT / "builds/KoinonPack"))
    args = parser.parse_args()

    data = Path(args.koinon_data)
    chart = json.loads((data / "data/star_chart.json").read_text())
    for star in chart["stars"]:
        if "distance_from_niva_ly" in star:
            star["distance_from_origin_ly"] = star.pop("distance_from_niva_ly")
    origin = next((s["name"] for s in chart["stars"] if s.get("chart_ly") == [0.0, 0.0, 0.0]), None)
    chart["chart_origin"] = origin
    observers = [o for o in chart.get("observers", []) if o["key"] != "sun"]

    # Magnitudes from the homeworlds, only for stars that the public catalog has (linked by id).
    columns = [f"apparent_mag_{o['key']}" for o in observers]
    db = sqlite3.connect(f"file:{data / 'catalog/metadata.sqlite'}?mode=ro", uri=True)
    db.execute("ATTACH DATABASE ? AS pub", (f"file:{Path(args.public_catalog) / 'metadata.sqlite'}?mode=ro",))
    visible = " OR ".join(f"s.{c} <= {NAKED_EYE}" for c in columns)
    rows = db.execute(f"SELECT s.id, {', '.join('s.' + c for c in columns)} FROM stars s "
                      f"JOIN pub.stars p ON p.id = s.id WHERE {visible}").fetchall()
    stars = {}
    for row in rows:
        mags = {o["key"]: round(m, 2) for o, m in zip(observers, row[1:]) if m is not None and m <= NAKED_EYE}
        if mags:
            stars[row[0]] = mags
    visibility = {"schema_version": 1, "naked_eye_limit": NAKED_EYE, "observers": observers, "stars": stars}

    out = Path(args.output) / args.version
    out.mkdir(parents=True, exist_ok=True)
    for old in out.iterdir():
        old.unlink()
    files = {
        "koinon.json": chart,
        "nebulae.json": json.loads((data / "data/nebulae.json").read_text()),
        "visibility.json": visibility,
    }
    for name, content in files.items():
        (out / name).write_text(json.dumps(content, ensure_ascii=False, separators=(",", ":")) + "\n")
    manifest = {"id": "koinon", "packVersion": args.version, "schemaVersion": 1, "files": sorted(files)}
    (out / "pack.json").write_text(json.dumps(manifest, indent=2) + "\n")
    size = sum(p.stat().st_size for p in out.iterdir())
    print(f"Koinon pack {args.version}: {len(chart['stars'])} chart stars, {len(files['nebulae.json']['objects'])} nebulae, "
          f"{len(stars)} stars with homeworld visibility, {size / 1e6:.1f} MB -> {out}")


if __name__ == "__main__":
    main()
