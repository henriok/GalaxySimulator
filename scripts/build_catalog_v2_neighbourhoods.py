#!/usr/bin/env python3
"""Add dense Gaia DR4 bubbles around the Koinon homeworlds to the v2 build.

Input: builds/CatalogV2/homeworlds/catalog.sqlite (core, outer, homeworld sky)
and builds/DR4Neighbourhoods/ (scripts/fetch_dr4_neighbourhoods.py). Output:
builds/CatalogV2/neighbourhoods/catalog.sqlite with new objects in layer
'homeworld_neighbourhood': DR4 sources not yet in the catalog whose
bias-corrected position lies within RADIUS_LY of a homeworld, with
unreliable_astrometry = false and bias-corrected parallax S/N >= MIN_SNR.
Per-observer apparent magnitudes and visible_from are filled for new rows too.

At these distances the parallax error is comparable to the sphere radius, so
the bubble holds real stars measured to be about there; positions along the
line of sight are uncertain and are kept as measured (no deconvolution).
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import shutil
import sqlite3
from collections import Counter
from pathlib import Path

import build_catalog_v2_full as full
import build_catalog_v2_homeworlds as sky
import build_catalog_v2_probe as rules
import fetch_dr4_neighbourhoods as fetcher
import homeworlds

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogV2/homeworlds/catalog.sqlite"
FETCH = fetcher.OUT
OUT = ROOT / "builds/CatalogV2/neighbourhoods"
RADIUS_LY = fetcher.RADIUS_LY
MIN_SNR = 5.0
LAYER = "homeworld_neighbourhood"


def fetched_rows(fetch: Path):
    manifest = json.loads((fetch / "manifest.json").read_text())
    seen = set()
    for entry in manifest["homeworlds"].values():
        for name in entry["files"]:
            with (fetch / name).open() as stream:
                for row in csv.DictReader(stream):
                    if row["source_id"] not in seen:
                        seen.add(row["source_id"])
                        yield row


def select(row, centres, radius_ly=RADIUS_LY, min_snr=MIN_SNR):
    """Exact cut on bias-corrected astrometry. Returns (reason, candidate, position, nearest key)."""
    c = full.outer_candidate(row)
    snr = sky.candidate_snr(c)
    if snr is None:
        return "no_astrometry", None, None, None
    if snr < min_snr:
        return "snr_below_min", None, None, None
    ly = 1000 / c["used"] * rules.LY_PER_PC
    position = rules.cartesian(c["ra"], c["dec"], ly)
    key, distance = min(((k, math.dist(position, p)) for k, p in centres.items()), key=lambda t: t[1])
    if distance > radius_ly:
        return "outside_spheres", None, None, None
    if full.absolute_g(c["g"], c["used"], c["ag"]) is None:
        return "no_photometry", None, None, None
    return None, c, position, key


def build(source: Path, fetch: Path, out: Path, radius_ly: float = RADIUS_LY, min_snr: float = MIN_SNR) -> dict:
    centres = fetcher.centres()
    observers = homeworlds.observers()
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    shutil.copyfile(source, target)
    stats = Counter()
    with sqlite3.connect(target) as db:
        present = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
        objects, identifiers = [], []
        for row in fetched_rows(fetch):
            reason, c, position, key = select(row, centres, radius_ly, min_snr)
            if reason:
                stats["rejected_" + reason] += 1
                continue
            source_id = row["source_id"]
            if source_id in present:
                stats["already_in_catalog"] += 1
                continue
            snr = c["used"] / c["err"]
            quality = "high" if snr >= 10 else "low_snr"
            if quality == "high" and ((c["ruwe"] is not None and c["ruwe"] >= 1.4)
                                      or c["origin"] == "gaia_source_environment"):
                quality = "medium"
            pc = 1000 / c["used"]
            abs_mag = full.absolute_g(c["g"], c["used"], c["ag"])
            mags = sky.magnitudes(abs_mag, position, observers)
            object_id = f"gaia-dr4-{source_id}"
            correction = "lindegren2026_subtracted" if c["bias"] is not None else "none_bias_missing"
            objects.append((object_id, source_id, c["ra"], c["dec"], rules.DR4_EPOCH, pc,
                            1000 / (c["used"] + c["err"]), 1000 / max(c["used"] - c["err"], 1e-9),
                            pc * rules.LY_PER_PC, *position, c["method"], quality, c["g"], c["bp_rp"], c["teff"],
                            c["origin"], c["ruwe"], c["raw"], c["bias"], c["used"], c["err"], correction, c["ag"],
                            abs_mag, LAYER, f"sphere_{radius_ly:g}ly_{key}_snr{min_snr:g}_unreliable_false",
                            *mags.values(), sky.visible_keys(mags) or None))
            identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4"))
            present.add(source_id)
            stats[f"added_{key}"] += 1
            stats[f"added_quality_{quality}"] += 1
        cols = (*full.OUTER_COLUMNS, "layer", "selection", *(f"apparent_mag_{k}" for k in observers), "visible_from")
        db.executemany(f"INSERT INTO objects ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})", objects)
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", identifiers)
        stats["layers"] = dict(db.execute("SELECT layer, COUNT(*) FROM objects GROUP BY 1").fetchall())
        stats["duplicate_gaia_dr4_id"] = db.execute(
            "SELECT COUNT(*) FROM (SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL "
            "GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0]
        # Existing catalog stars that also lie inside a sphere (bright outer / sky stars).
        inside = Counter()
        for x, y, z in db.execute("SELECT x_ly, y_ly, z_ly FROM objects WHERE layer != ? AND distance_ly > 300",
                                  (LAYER,)):
            key, d = min(((k, math.dist((x, y, z), p)) for k, p in centres.items()), key=lambda t: t[1])
            if d <= radius_ly:
                inside[key] += 1
        stats["existing_inside"] = dict(inside)
        db.executemany("INSERT OR REPLACE INTO provenance VALUES (?,?)", [
            ("homeworld_neighbourhood", f"DR4 sources within {radius_ly:g} ly (bias-corrected position) of a "
                                        f"homeworld; parallax S/N >= {min_snr:g}; unreliable_astrometry=false; "
                                        "parallax errors are comparable to the radius"),
            ("homeworld_neighbourhood_centres", json.dumps({k: [round(v, 3) for v in p] for k, p in centres.items()}))])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    report = {"objects": total, "new_objects": len(objects), "radius_ly": radius_ly, "min_snr": min_snr,
              **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--fetch", type=Path, default=FETCH)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--radius-ly", type=float, default=RADIUS_LY)
    parser.add_argument("--min-snr", type=float, default=MIN_SNR)
    args = parser.parse_args()
    print(json.dumps(build(args.source, args.fetch, args.output, args.radius_ly, args.min_snr),
                     indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
