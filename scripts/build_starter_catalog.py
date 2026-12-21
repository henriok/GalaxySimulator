#!/usr/bin/env python3
"""Build the bundled starter catalog from an exported Mac catalog (docs/distribution-plan.md, step 2).

The app ships with this small catalog so it works offline and on first launch; the
full catalog is downloaded separately. Same schema and format as the full catalog
(stars.bin, metadata.sqlite, manifest.json), so the app reads it unchanged.

Kept: the Sun, every star within STARTER_LY, every labelable (named) star, every
star brighter than STARTER_MAG from Earth, the hosts of data/exoplanets/systems.json,
and the catalog stars linked from the Koinon layer and data/systems/*.planetsystem.
Rows keep their catalog id; render indices are renumbered (the app resolves links by id).
Only the short aliases are kept (MAX_ALIAS_PRIORITY).
"""
from __future__ import annotations

import argparse
import json
import shutil
import sqlite3
import tempfile
from pathlib import Path

import export_mac_catalog as exporter

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogPublic"
OUT = ROOT / "mac/Catalog"
STARTER_LY = 50.0
STARTER_MAG = 6.5
# Aliases kept in the starter: names, HIP, HD, GJ and Gaia ids plus Bayer/Flamsteed forms
# ('* alf Cyg', 'Alpha Cygni', 'α Cygni'). The long SIMBAD identifier lists (priority 60,
# ~26 per star) come with the downloaded full catalog.
MAX_ALIAS_PRIORITY = 41


def linked_ids(koinon: Path, planets: Path, systems: Path) -> set[str]:
    ids = set()
    if koinon.exists():
        ids |= {s["catalog_link"]["id"] for s in json.loads(koinon.read_text())["stars"] if s.get("catalog_link")}
    if planets.exists():
        ids |= {s["star_id"] for s in json.loads(planets.read_text())["systems"]}
    # .planetsystem: the catalogue id is the star id, except Sol ("Sol"), whose catalogue id is in extensions.
    for path in sorted(systems.glob("*.planetsystem")) if systems.exists() else ():
        system = json.loads(path.read_text()).get("system", {})
        cid = system.get("extensions", {}).get("galaxySimulator.catalogId") or system.get("starId")
        if cid:
            ids.add(cid)
    return ids


def to_source(metadata: Path, target: Path, keep_ids: set[str], max_ly: float, max_mag: float) -> int:
    """Selected rows of an exported metadata.sqlite in the exporter's input shape (stars + star_aliases)."""
    with sqlite3.connect(f"file:{metadata}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        columns = [r[1] for r in db.execute("PRAGMA table_info(stars)") if r[1] != "render_index"]
        rows = db.execute(
            "SELECT * FROM stars WHERE id = 'sun' OR distance_ly <= ? OR apparent_magnitude <= ? "
            "OR common_name IS NOT NULL OR constellation_name IS NOT NULL", (max_ly, max_mag)).fetchall()
        chosen = {r["id"]: r for r in rows}
        for chunk in range(0, len(keep_ids), 500):
            part = sorted(keep_ids)[chunk:chunk + 500]
            for r in db.execute(f"SELECT * FROM stars WHERE id IN ({','.join('?' * len(part))})", part):
                chosen[r["id"]] = r
        index_to_id = {r["render_index"]: r["id"] for r in chosen.values()}
        aliases = [(index_to_id[a["render_index"]], a["alias"], a["priority"])
                   for a in db.execute("SELECT render_index, alias, priority FROM aliases WHERE priority <= ? "
                                       "OR alias GLOB '[*] *' OR alias GLOB 'Alpha *' OR alias GLOB 'Alfa *' "
                                       "OR alias GLOB '[α-ω]*' OR alias GLOB '* * [A-Z][a-z]*i' OR alias GLOB '* * [A-Z][a-z]*is' "
                                       "OR alias GLOB '* * [A-Z][a-z]*ae' OR alias GLOB '* * [A-Z][a-z]*orum'",
                                       (MAX_ALIAS_PRIORITY,))
                   if a["render_index"] in index_to_id]
    target.unlink(missing_ok=True)
    with sqlite3.connect(target) as out:
        out.execute(f"CREATE TABLE stars ({', '.join(f'{c!r}' for c in columns)})".replace("'", '"'))
        out.execute("CREATE TABLE star_aliases (star_id TEXT, alias TEXT, priority INTEGER)")
        marks = ",".join("?" * len(columns))
        out.executemany(f"INSERT INTO stars VALUES ({marks})", [[r[c] for c in columns] for r in chosen.values()])
        out.executemany("INSERT INTO star_aliases VALUES (?,?,?)", aliases)
    return len(chosen)


def build(source: Path = SOURCE, output: Path = OUT, max_ly: float = STARTER_LY, max_mag: float = STARTER_MAG,
          koinon: Path = ROOT / "data/koinon/public_star_chart.json",
          planets: Path = ROOT / "data/exoplanets/systems.json", systems: Path = ROOT / "data/systems") -> dict:
    keep = linked_ids(koinon, planets, systems)
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "builds") as temporary:
        work = Path(temporary)
        count = to_source(source / "metadata.sqlite", work / "starter.sqlite", keep, max_ly, max_mag)
        staged = work / "export"
        manifest = exporter.export_catalog(work / "starter.sqlite", staged)
        for name in ("stars.bin", "metadata.sqlite", "manifest.json"):
            shutil.copyfile(staged / name, output / (name + ".tmp"))
        for name in ("stars.bin", "metadata.sqlite", "manifest.json"):
            (output / (name + ".tmp")).replace(output / name)
    return {"stars": count, "linked_ids": len(keep), "files": manifest["files"]}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE, help="exported full catalog directory")
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--max-ly", type=float, default=STARTER_LY)
    parser.add_argument("--max-mag", type=float, default=STARTER_MAG)
    parser.add_argument("--koinon", type=Path, default=ROOT / "data/koinon/public_star_chart.json")
    args = parser.parse_args()
    print(json.dumps(build(args.source, args.output, args.max_ly, args.max_mag, args.koinon), indent=2))


if __name__ == "__main__":
    main()
