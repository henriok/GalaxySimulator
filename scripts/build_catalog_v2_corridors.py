#!/usr/bin/env python3
"""v0.8.0 final stage: bake the 'Jämn täthet' rule into the core and add the trade corridors.

Input: builds/CatalogV2/neighbourhoods/catalog.sqlite and builds/DR4Corridors/
(scripts/fetch_dr4_corridors.py). Output: builds/CatalogV2/corridors/catalog.sqlite.

Core bake (docs section 17.1), d = distance from the Sun (ly), M = G - 5 log10(d / 32.6156 ly):
keep every core star with d <= FULL_LY; beyond, keep when M <= 16 + (0.5 - 16) t with
t = ln(d/FULL_LY)/ln(326.156/FULL_LY) (the app rule at the 30 ly default). Always kept:
named stars (identifiers wgsn_name / common_name / hip / gliese / simbad), G <= 6.5, NASA
exoplanet hosts within 100 pc (DR3 id, HIP or the current planets.json star ids), Koinon
real-star links, and stars selected by a corridor (scripts/corridors.py).
Corridor layer: new DR4 stars passing corridors.keeps, deduplicated on gaia_dr4_id.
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
import corridors
import homeworlds

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogV2/neighbourhoods/catalog.sqlite"
FETCH = ROOT / "builds/DR4Corridors"
OUT = ROOT / "builds/CatalogV2/corridors"
EXOPLANETS = ROOT / "data/exoplanets/pscomppars.csv"
SYSTEMS = ROOT / "data/exoplanets/systems.json"
FULL_LY = 30.0
EDGE_LY = 326.156
FAINT_LIMIT = 16.0
EDGE_LIMIT = 0.5
LAYER = "corridor"
NAMED_SCHEMES = ("wgsn_name", "common_name", "hip", "gliese", "simbad")


def core_keeps(distance_ly, g_mag, full_ly=FULL_LY, edge_ly=EDGE_LY) -> bool:
    """Baked 'Jämn täthet' rule (Sun-centred; mirrors keepsInThinnedCore with A_G = 0)."""
    if distance_ly <= full_ly or distance_ly >= edge_ly:
        return True
    if g_mag is None:
        return False
    if g_mag <= full.NAKED_EYE_G:
        return True
    absolute = g_mag - 5 * math.log10(distance_ly / 32.6156)
    t = math.log(distance_ly / full_ly) / math.log(edge_ly / full_ly)
    return absolute <= FAINT_LIMIT + (EDGE_LIMIT - FAINT_LIMIT) * t


def exoplanet_keys(path=EXOPLANETS, systems=SYSTEMS):
    """(DR3 ids, HIP numbers, object ids) of every NASA host within 100 pc; all must stay."""
    dr3, hip, ids = set(), set(), set()
    if path.exists():
        for row in csv.DictReader(path.open()):
            # The archive table now covers every distance; the catalog core only protects hosts within 100 pc.
            try:
                if float(row["sy_dist"]) > 100:
                    continue
            except ValueError:
                continue
            if row["gaia_dr3_id"]:
                dr3.add(row["gaia_dr3_id"].split()[-1])
            if row["hip_name"]:
                hip.add(row["hip_name"].split()[-1])
    if systems.exists():
        ids |= {s["star_id"] for s in json.loads(systems.read_text())["systems"]}
    return dr3, hip, ids


def protected_core(db, observers_ly) -> dict:
    """object_id -> reason for core stars that bypass the baked thinning."""
    out = {}
    marks = ",".join("?" * len(NAMED_SCHEMES))
    for (oid,) in db.execute(f"SELECT DISTINCT object_id FROM identifiers WHERE scheme IN ({marks})", NAMED_SCHEMES):
        out.setdefault(oid, "named")
    dr3, hip, ids = exoplanet_keys()
    for oid, scheme, value in db.execute("SELECT object_id, scheme, value FROM identifiers WHERE scheme IN ('gaia_dr3','hip')"):
        if (scheme == "gaia_dr3" and value in dr3) or (scheme == "hip" and value in hip):
            out.setdefault(oid, "exoplanet_host")
    for oid in ids:
        out.setdefault(oid, "exoplanet_host")
    # Labelable in the app (WGSN or legacy common/Bayer name), from the current export.
    current = ROOT / "mac/Catalog/metadata.sqlite"
    if current.exists():
        with sqlite3.connect(f"file:{current}?mode=ro", uri=True) as meta:
            for (oid,) in meta.execute("SELECT id FROM stars WHERE distance_ly < 330 AND "
                                       "(common_name IS NOT NULL OR constellation_name IS NOT NULL)"):
                out.setdefault(oid, "named")
    # Koinon real-star links: the Sun, alpha Cen A/B, tau Ceti are all < 30 ly (kept anyway); keep the ids explicitly.
    koinon = ROOT / "mac/Catalog/koinon.json"
    if koinon.exists():
        for star in json.loads(koinon.read_text())["stars"]:
            real = star.get("catalog_link") or {}
            if real.get("id"):
                out.setdefault(real["id"], "koinon")
    return out


def corridor_s(position_ly, positions):
    return corridors.lane_fraction(position_ly, corridors.LANES, positions)


def bake_core(db, positions, stats) -> list:
    """Delete thinned core stars; returns removed object ids. Corridor members stay (hash + magnitude rule)."""
    protected = protected_core(db, None)
    removed = []
    rows = db.execute("SELECT object_id, gaia_dr4_id, distance_ly, phot_g_mean_mag, x_ly, y_ly, z_ly "
                      "FROM objects WHERE layer = 'core_100pc'").fetchall()
    for oid, dr4, ly, g, x, y, z in rows:
        if core_keeps(ly, g):
            continue
        why = protected.get(oid)
        if why is None:
            s, lane = corridor_s((x, y, z), positions)
            absolute = None if g is None else g - 5 * math.log10(ly / 32.6156)
            if s is not None and dr4 and absolute is not None and absolute <= corridors.limits(s)[0] \
                    and full.keep_hash(dr4) >= s * s:
                why = "corridor_" + lane
        if why:
            stats["core_kept_" + why] += 1
            if why != "named":
                # Export sets the 'keep when thinning' flag for these (app 'Jämn täthet' must not drop them).
                db.execute("UPDATE objects SET selection = selection || '_keep_' || ? WHERE object_id = ?",
                           ("corridor" if why.startswith("corridor") else why, oid))
            continue
        removed.append(oid)
    stats["core_removed"] = len(removed)
    for chunk in range(0, len(removed), 5000):
        part = removed[chunk:chunk + 5000]
        marks = ",".join("?" * len(part))
        db.execute(f"DELETE FROM objects WHERE object_id IN ({marks})", part)
        db.execute(f"DELETE FROM identifiers WHERE object_id IN ({marks})", part)
    db.execute("DELETE FROM crossmatch WHERE dr4_id IS NOT NULL AND 'gaia-dr4-' || dr4_id NOT IN (SELECT object_id FROM objects)")
    return removed


def fetched_rows(fetch: Path):
    seen = set()
    for path in sorted(fetch.glob("*.csv")):
        with path.open() as stream:
            for row in csv.DictReader(stream):
                if row["source_id"] not in seen:
                    seen.add(row["source_id"])
                    yield row


def corridor_objects(fetch, positions, observers, present, stats):
    """New corridor-layer rows (same column order as the neighbourhood builder)."""
    objects, identifiers = [], []
    for row in fetched_rows(fetch):
        source_id = row["source_id"]
        c = full.outer_candidate(row)
        snr = sky.candidate_snr(c)
        if snr is None:
            stats["corridor_rejected_no_astrometry"] += 1
            continue
        pc = 1000 / c["used"]
        if pc <= 100:
            stats["corridor_rejected_core_volume"] += 1
            continue
        position = rules.cartesian(c["ra"], c["dec"], pc * rules.LY_PER_PC)
        s, lane = corridor_s(position, positions)
        abs_mag = full.absolute_g(c["g"], c["used"], c["ag"])
        if not corridors.keeps(source_id, abs_mag, snr, s):
            stats["corridor_rejected"] += 1
            continue
        if source_id in present:
            stats["corridor_already_in_catalog"] += 1
            continue
        quality = "high" if snr >= 10 else "low_snr"
        if quality == "high" and ((c["ruwe"] is not None and c["ruwe"] >= 1.4)
                                  or c["origin"] == "gaia_source_environment"):
            quality = "medium"
        mags = sky.magnitudes(abs_mag, position, observers)
        object_id = f"gaia-dr4-{source_id}"
        correction = "lindegren2026_subtracted" if c["bias"] is not None else "none_bias_missing"
        objects.append((object_id, source_id, c["ra"], c["dec"], rules.DR4_EPOCH, pc,
                        1000 / (c["used"] + c["err"]), 1000 / max(c["used"] - c["err"], 1e-9),
                        pc * rules.LY_PER_PC, *position, c["method"], quality, c["g"], c["bp_rp"], c["teff"],
                        c["origin"], c["ruwe"], c["raw"], c["bias"], c["used"], c["err"], correction, c["ag"],
                        abs_mag, LAYER, f"corridor_sigma{corridors.SIGMA_LY:g}ly_{lane}_keep_corridor",
                        *mags.values(), sky.visible_keys(mags) or None))
        identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4"))
        present.add(source_id)
        stats["corridor_added_" + lane] += 1
        stats["corridor_added_quality_" + quality] += 1
    return objects, identifiers


def build(source: Path, fetch: Path, out: Path) -> dict:
    positions = homeworlds.observers()
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    shutil.copyfile(source, target)
    stats = Counter()
    with sqlite3.connect(target) as db:
        before = dict(db.execute("SELECT layer, COUNT(*) FROM objects GROUP BY 1").fetchall())
        bake_core(db, positions, stats)
        present = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
        # Removed core stars are not re-added by the corridor layer (core volume is excluded there).
        objects, identifiers = corridor_objects(fetch, positions, positions, present, stats)
        cols = (*full.OUTER_COLUMNS, "layer", "selection", *(f"apparent_mag_{k}" for k in positions), "visible_from")
        db.executemany(f"INSERT INTO objects ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})", objects)
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", identifiers)
        stats["layers_before"] = before
        stats["layers"] = dict(db.execute("SELECT layer, COUNT(*) FROM objects GROUP BY 1").fetchall())
        stats["duplicate_gaia_dr4_id"] = db.execute(
            "SELECT COUNT(*) FROM (SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL "
            "GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0]
        db.executemany("INSERT OR REPLACE INTO provenance VALUES (?,?)", [
            ("core_bake", f"core_100pc thinned at build time: all within {FULL_LY:g} ly of the Sun, then "
                          f"M_G <= 16 + (0.5 - 16) ln(d/{FULL_LY:g})/ln({EDGE_LY:g}/{FULL_LY:g}); named, G <= 6.5, "
                          "exoplanet hosts, Koinon links and corridor members kept"),
            ("corridor", json.dumps({"lanes": corridors.LANES, "sigma_ly": corridors.SIGMA_LY,
                                     "waves": corridors.WAVES, "reach_sigma": corridors.REACH_SIGMA}))])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    db = sqlite3.connect(target)
    db.execute("VACUUM")
    db.close()
    report = {"objects": total, "new_corridor_objects": len(objects), **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=1, ensure_ascii=False) + "\n")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--fetch", type=Path, default=FETCH)
    parser.add_argument("--output", type=Path, default=OUT)
    args = parser.parse_args()
    print(json.dumps(build(args.source, args.fetch, args.output), indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
