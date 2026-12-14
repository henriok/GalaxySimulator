#!/usr/bin/env python3
"""Derive the public catalog source from the private v2 build.

Input: builds/CatalogV2/corridors/catalog.sqlite (the full private build).
Output: builds/CatalogV2/public/catalog.sqlite, ready for export_mac_catalog_v2.py.

What the public catalog keeps (docs/distribution-plan.md):
  core_100pc      the baked core, minus the stars kept only as corridor members ('_keep_corridor')
  outer_luminous  re-selected with the Sun-only taper (600 -> 1400 pc, no homeworld or wide spheres);
                  named and naked-eye stars still bypass the taper
  reviewed_literature  unchanged
What it drops: the homeworld_sky, homeworld_neighbourhood and corridor layers, the
apparent_mag_<homeworld> columns and every non-Sun key in visible_from, and the
homeworld provenance entries. Nothing here reads the private configuration, so the
public catalog can be rebuilt from this repository alone.
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import sqlite3
from collections import Counter
from pathlib import Path

import build_catalog_v2_full as full

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogV2/corridors/catalog.sqlite"
OUT = ROOT / "builds/CatalogV2/public"
NAME_LINKS = ROOT / "builds/CatalogV2/names/name_links.json"
PUBLIC_LAYERS = ("core_100pc", "outer_luminous")
PRIVATE_PROVENANCE = ("corridor", "homeworld_neighbourhood", "homeworld_neighbourhood_centres",
                      "homeworld_observers", "homeworld_sky")
SELECTION = (f"luminous_mg0_le_{full.THRESHOLD:g}_taper_{full.TAPER_START_PC:g}-{full.OUTER_PC:g}pc_"
             f"to_{full.TAPER_END_LIMIT:g}_snr10_unreliable_false")


def named_dr4(path: Path = NAME_LINKS) -> frozenset:
    if not path.exists():
        return frozenset()
    return frozenset(link["gaia_dr4"] for link in json.loads(path.read_text())["links"]
                     if link["gaia_dr4"] and link["status"] in ("linked", "linked_reviewed"))


def outer_keeps(row, named: frozenset) -> str | None:
    """Sun-only outer rule on the stored (bias-corrected) astrometry; None = keep, else the reason."""
    c = {"ra": row["ra_deg"], "dec": row["dec_deg"], "used": row["parallax_used_mas"],
         "err": row["parallax_error_mas"], "g": row["phot_g_mean_mag"], "ag": row["ag_mag"]}
    reason = full.select_outer(c, full.THRESHOLD, source_id=row["gaia_dr4_id"])
    if reason in ("fainter_than_taper", "taper_thinned") and full.protection(row["gaia_dr4_id"], c, named):
        reason = full.select_outer(c, full.THRESHOLD, math.inf, None, start_pc=math.inf)
    return reason


def build(source: Path = SOURCE, out: Path = OUT, named: frozenset | None = None) -> dict:
    named = named_dr4() if named is None else named
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    target.unlink(missing_ok=True)
    shutil.copyfile(source, target)
    stats = Counter()
    with sqlite3.connect(target) as db:
        db.row_factory = sqlite3.Row
        marks = ",".join("?" * len(PUBLIC_LAYERS))
        stats["dropped_private_layers"] = db.execute(
            f"DELETE FROM objects WHERE layer NOT IN ({marks})", PUBLIC_LAYERS).rowcount
        drop = []
        for row in db.execute("SELECT * FROM objects WHERE layer = 'outer_luminous' AND gaia_dr4_id IS NOT NULL"):
            reason = outer_keeps(row, named)
            if reason:
                stats["outer_dropped_" + reason] += 1
                drop.append(row["object_id"])
        for chunk in range(0, len(drop), 5000):
            part = drop[chunk:chunk + 5000]
            db.execute(f"DELETE FROM objects WHERE object_id IN ({','.join('?' * len(part))})", part)
        db.execute("UPDATE objects SET selection = ? WHERE layer = 'outer_luminous' AND gaia_dr4_id IS NOT NULL",
                   (SELECTION,))
        # Core stars tagged '_keep_corridor' survived the baked 30 ly thinning only because they lie in a
        # Koinon lane (protected stars carry their own '_keep_' reason). Kept, they would trace the lanes.
        stats["dropped_core_corridor"] = db.execute(
            "DELETE FROM objects WHERE selection LIKE '%_keep_corridor%'").rowcount
        db.execute("DELETE FROM identifiers WHERE object_id NOT IN (SELECT object_id FROM objects)")
        db.execute("DELETE FROM crossmatch WHERE dr4_id IS NOT NULL AND 'gaia-dr4-' || dr4_id NOT IN "
                   "(SELECT object_id FROM objects)")
        db.execute("DELETE FROM pairs WHERE primary_id NOT IN (SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL)")
        db.execute("UPDATE objects SET visible_from = CASE WHEN visible_from LIKE '%sun%' THEN 'sun' END")
        for column in [r[1] for r in db.execute("PRAGMA table_info(objects)")]:
            if column.startswith("apparent_mag_") and column != "apparent_mag_sun":
                db.execute(f'ALTER TABLE objects DROP COLUMN "{column}"')
        db.execute(f"DELETE FROM provenance WHERE name IN ({','.join('?' * len(PRIVATE_PROVENANCE))})",
                   PRIVATE_PROVENANCE)
        db.execute("INSERT OR REPLACE INTO provenance VALUES ('public_catalog', ?)",
                   (json.dumps({"layers": PUBLIC_LAYERS, "outer_selection": SELECTION,
                                "observers": ["sun"]}),))
        db.commit()
        stats["objects"] = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
        stats.update({f"layer_{k}": v for k, v in db.execute("SELECT layer, COUNT(*) FROM objects GROUP BY 1")})
    with sqlite3.connect(target) as db:
        db.execute("VACUUM")
    report = dict(sorted(stats.items()))
    (out / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args()
    print(json.dumps(build(args.source, args.out), indent=2))


if __name__ == "__main__":
    main()
