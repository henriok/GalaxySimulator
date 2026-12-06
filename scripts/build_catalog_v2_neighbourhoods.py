#!/usr/bin/env python3
"""Add tapered Gaia DR4 bubbles around the Koinon homeworlds to the v2 build.

Input: builds/CatalogV2/homeworlds/catalog.sqlite (core, outer, homeworld sky)
and builds/DR4Bubbles/ (scripts/fetch_dr4_neighbourhoods.py). Output:
builds/CatalogV2/neighbourhoods/catalog.sqlite with new objects in layer
'homeworld_neighbourhood'. Selection per star, with d the distance of its
bias-corrected position to the NEAREST homeworld (overlapping bubbles merge):

- d <= FULL_LY: every star with unreliable_astrometry = false and S/N >= the
  centre S/N;
- FULL_LY < d <= RADIUS_LY: t = ln(d/full)/ln(edge/full); keep stars with
  M_G0 <= 16 + (0.5 - 16) t and S/N >= SNR_CENTRE + (SNR_EDGE - SNR_CENTRE) t,
  the same logarithmic fade as Earth's "Jämn täthet" core, so at the edge the
  rule equals the outer luminous field (M_G0 <= +0.5, S/N >= 10).
Per-observer apparent magnitudes and visible_from are filled for new rows too.

At these distances the parallax error is comparable to the bubble radius, so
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
FULL_LY = fetcher.FULL_LY
SNR_CENTRE = 5.0
SNR_EDGE = 10.0
LAYER = "homeworld_neighbourhood"


def fetched_rows(fetch: Path):
    manifest = json.loads((fetch / "manifest.json").read_text())
    seen = set()
    for entry in manifest["homeworlds"].values():
        for shell in entry["shells"]:
            for name in shell["files"]:
                with (fetch / name).open() as stream:
                    for row in csv.DictReader(stream):
                        if row["source_id"] not in seen:
                            seen.add(row["source_id"])
                            yield row


def taper(distance_ly, full_ly=FULL_LY, edge_ly=RADIUS_LY):
    """0 inside full_ly, rising logarithmically to 1 at edge_ly (None beyond the edge)."""
    if distance_ly > edge_ly:
        return None
    if distance_ly <= full_ly:
        return 0.0
    return math.log(distance_ly / full_ly) / math.log(edge_ly / full_ly)


def limits(distance_ly, full_ly=FULL_LY, edge_ly=RADIUS_LY, snr_centre=SNR_CENTRE, snr_edge=SNR_EDGE):
    """(M_G0 limit, minimum S/N) at a distance from the nearest homeworld, or None outside."""
    t = taper(distance_ly, full_ly, edge_ly)
    if t is None:
        return None
    return (fetcher.FAINT_LIMIT + (fetcher.EDGE_LIMIT - fetcher.FAINT_LIMIT) * t,
            snr_centre + (snr_edge - snr_centre) * t)


def select(row, centres, full_ly=FULL_LY, edge_ly=RADIUS_LY, snr_centre=SNR_CENTRE, snr_edge=SNR_EDGE):
    """Tapered cut on bias-corrected astrometry. Returns (reason, candidate, position, nearest key, distance)."""
    c = full.outer_candidate(row)
    snr = sky.candidate_snr(c)
    if snr is None:
        return "no_astrometry", None, None, None, None
    ly = 1000 / c["used"] * rules.LY_PER_PC
    position = rules.cartesian(c["ra"], c["dec"], ly)
    key, distance = min(((k, math.dist(position, p)) for k, p in centres.items()), key=lambda t: t[1])
    rule = limits(distance, full_ly, edge_ly, snr_centre, snr_edge)
    if rule is None:
        return "outside_bubbles", None, None, None, None
    abs_mag = full.absolute_g(c["g"], c["used"], c["ag"])
    if abs_mag is None:
        return "no_photometry", None, None, None, None
    if snr < rule[1]:
        return "snr_below_taper", None, None, None, None
    if abs_mag > rule[0]:
        return "fainter_than_taper", None, None, None, None
    return None, c, position, key, distance


def profile(distances, edge_ly=RADIUS_LY, step_ly=10.0):
    """Stars per 10 ly shell and density (stars per 1000 ly^3) per shell."""
    counts = Counter(min(int(d // step_ly), int(edge_ly // step_ly) - 1) for d in distances if d <= edge_ly)
    out = []
    for i in range(int(edge_ly // step_ly)):
        lo, hi = i * step_ly, (i + 1) * step_ly
        volume = 4 / 3 * math.pi * (hi ** 3 - lo ** 3)
        out.append({"shell_ly": [lo, hi], "stars": counts[i], "per_1000_ly3": round(counts[i] / volume * 1000, 4)})
    return out


def catalog_profiles(db, centres, edge_ly=RADIUS_LY):
    """Radial profile of ALL catalog objects (every layer) around each homeworld."""
    near = {key: [] for key in centres}
    box = edge_ly + 1
    for key, (cx, cy, cz) in centres.items():
        for x, y, z in db.execute("SELECT x_ly, y_ly, z_ly FROM objects WHERE x_ly BETWEEN ? AND ? AND "
                                  "y_ly BETWEEN ? AND ? AND z_ly BETWEEN ? AND ?",
                                  (cx - box, cx + box, cy - box, cy + box, cz - box, cz + box)):
            near[key].append(math.dist((x, y, z), (cx, cy, cz)))
    return {key: profile(d, edge_ly) for key, d in near.items()}


def build(source: Path, fetch: Path, out: Path, full_ly: float = FULL_LY, edge_ly: float = RADIUS_LY,
          snr_centre: float = SNR_CENTRE, snr_edge: float = SNR_EDGE) -> dict:
    centres = fetcher.centres()
    observers = homeworlds.observers()
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    shutil.copyfile(source, target)
    stats = Counter()
    selection = f"taper_{full_ly:g}-{edge_ly:g}ly_snr{snr_centre:g}-{snr_edge:g}_unreliable_false"
    with sqlite3.connect(target) as db:
        before = catalog_profiles(db, centres, edge_ly)
        present = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
        objects, identifiers = [], []
        for row in fetched_rows(fetch):
            reason, c, position, key, distance = select(row, centres, full_ly, edge_ly, snr_centre, snr_edge)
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
                            abs_mag, LAYER, f"{selection}_{key}",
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
        after = catalog_profiles(db, centres, edge_ly)
        db.executemany("INSERT OR REPLACE INTO provenance VALUES (?,?)", [
            ("homeworld_neighbourhood", f"Tapered DR4 bubbles around the homeworlds: d = distance (bias-corrected "
                                        f"position) to the nearest homeworld; all stars within {full_ly:g} ly, then "
                                        f"M_G0 limit fading logarithmically from 16 to +0.5 and S/N from "
                                        f"{snr_centre:g} to {snr_edge:g} at {edge_ly:g} ly (= outer field rule); "
                                        "unreliable_astrometry=false; parallax errors are comparable to the radius"),
            ("homeworld_neighbourhood_centres", json.dumps({k: [round(v, 3) for v in p] for k, p in centres.items()}))])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    report = {"objects": total, "new_objects": len(objects), "full_ly": full_ly, "edge_ly": edge_ly,
              "snr_centre": snr_centre, "snr_edge": snr_edge, **dict(sorted(stats.items())),
              "profiles_before": before, "profiles_after": after}
    (out / "report.json").write_text(json.dumps(report, indent=1, ensure_ascii=False) + "\n")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--fetch", type=Path, default=FETCH)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--full-ly", type=float, default=FULL_LY)
    parser.add_argument("--edge-ly", type=float, default=RADIUS_LY)
    parser.add_argument("--snr-centre", type=float, default=SNR_CENTRE)
    parser.add_argument("--snr-edge", type=float, default=SNR_EDGE)
    args = parser.parse_args()
    report = build(args.source, args.fetch, args.output, args.full_ly, args.edge_ly, args.snr_centre, args.snr_edge)
    print(json.dumps({k: v for k, v in report.items() if not k.startswith("profiles")}, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
