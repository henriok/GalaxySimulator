#!/usr/bin/env python3
"""Add the homeworld-sky layer and naked-eye visibility tags to the v2 build.

Input: builds/CatalogV2/full/catalog.sqlite (core_100pc + outer_luminous) and
builds/DR4Homeworlds/ (scripts/fetch_dr4_homeworlds.py). Output:
builds/CatalogV2/homeworlds/catalog.sqlite with
  - new objects (layer 'homeworld_sky') for DR4 sources not yet in the catalog
    that reach m_k <= 6.5 from any observer in scripts/homeworlds.py;
  - for ALL objects: apparent_mag_<key> per observer and visible_from
    (comma-separated observer keys with m_k <= 6.5).
m_k = M_G0 + 5 log10(d_k / 10 pc); extinction only on the Earth line (DR4 ag).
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
import build_catalog_v2_probe as rules
import build_catalog_v2_stage as stage
import homeworlds

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogV2/full/catalog.sqlite"
FETCH = ROOT / "builds/DR4Homeworlds"
OUT = ROOT / "builds/CatalogV2/homeworlds"
MIN_SNR = 10.0


def magnitudes(abs_mag, position_ly, observers):
    """key -> m_k (None when M_G0 is unknown)."""
    if abs_mag is None:
        return {key: None for key in observers}
    return {key: homeworlds.apparent_from(abs_mag, position_ly, pos) for key, pos in observers.items()}


def visible_keys(mags) -> str:
    return ",".join(k for k, m in mags.items() if m is not None and m <= homeworlds.NAKED_EYE_LIMIT)


def candidate_snr(c):
    if c is None or None in (c["ra"], c["dec"], c["used"], c["err"]) or c["err"] <= 0 or c["used"] <= 0:
        return None
    return c["used"] / c["err"]


def select_homeworld(c, observers, min_snr=MIN_SNR):
    """Exact cut on bias-corrected astrometry. Returns (reason, mags, position)."""
    snr = candidate_snr(c)
    if snr is None:
        return "no_astrometry", None, None
    abs_mag = full.absolute_g(c["g"], c["used"], c["ag"])
    if abs_mag is None:
        return "no_photometry", None, None
    ly = 1000 / c["used"] * rules.LY_PER_PC
    position = rules.cartesian(c["ra"], c["dec"], ly)
    mags = magnitudes(abs_mag, position, observers)
    if not visible_keys(mags):
        return "not_naked_eye", mags, position
    if snr < min_snr:
        return f"snr_below_{min_snr:g}", mags, position
    return None, mags, position


def new_objects(fetch: Path, observers, exclude: set, min_snr: float = MIN_SNR):
    """Homeworld-sky candidates not already in the catalog (dedup on DR4 source_id)."""
    gaia, nss, neighbours = full.load_outer(fetch)
    for r in stage.lookup_rows(fetch, "neighbourhood_by_dr4"):
        if r not in neighbours[r["source_id"]]:
            neighbours[r["source_id"]].append(r)
    stats, objects, identifiers, dr3_owner = Counter(), [], [], {}
    for source_id in sorted(set(gaia) | {s for t in nss.values() for s in t}, key=int):
        row = gaia.get(source_id)
        nss_row = None
        preferred = stage.NSS_ORIGIN.get((row or {}).get("astrometry_origin"))
        for table in ((preferred,) if preferred else ()) + stage.NSS_ORDER:
            if table and source_id in nss[table]:
                nss_row = nss[table][source_id]
                break
        has_plx = row and rules.num(row.get("parallax")) is not None
        c = full.outer_candidate(row) if has_plx else full.outer_candidate(None, nss_row)
        reason, mags, position = select_homeworld(c, observers, 0.0)
        if reason:
            stats["rejected_" + reason] += 1
            continue
        snr = candidate_snr(c)
        for level in (5, 10):
            if snr >= level:
                stats[f"naked_eye_snr_ge_{level}"] += 1
                for key in visible_keys(mags).split(","):
                    stats[f"naked_eye_snr_ge_{level}_{key}"] += 1
        if source_id in exclude:
            stats["already_in_catalog"] += 1
            continue
        if snr < min_snr:
            stats[f"rejected_snr_below_{min_snr:g}"] += 1
            continue
        pc = 1000 / c["used"]
        quality = "high" if snr >= 10 else "low_snr"
        if quality == "high" and ((c["ruwe"] is not None and c["ruwe"] >= 1.4)
                                  or c["origin"] == "gaia_source_environment"):
            quality = "medium"
        object_id = f"gaia-dr4-{source_id}"
        correction = "lindegren2026_subtracted" if c["bias"] is not None else "none_bias_missing"
        objects.append((object_id, source_id, c["ra"], c["dec"], rules.DR4_EPOCH, pc,
                        1000 / (c["used"] + c["err"]), 1000 / max(c["used"] - c["err"], 1e-9),
                        pc * rules.LY_PER_PC, *position, c["method"], quality, c["g"], c["bp_rp"], c["teff"],
                        c["origin"], c["ruwe"], c["raw"], c["bias"], c["used"], c["err"], correction, c["ag"],
                        full.absolute_g(c["g"], c["used"], c["ag"])))
        identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4"))
        dr3, rule = full.dr3_for(source_id, neighbours.get(source_id, []))
        stats["crossmatch_" + rule] += 1
        if dr3:
            dr3_owner.setdefault(dr3, []).append(object_id)
        stats["added_" + c["method"]] += 1
    for dr3, owners in dr3_owner.items():
        if len(owners) == 1:
            identifiers.append((owners[0], "gaia_dr3", dr3, "dr3_neighbourhood"))
        else:
            stats["crossmatch_duplicate_dr3_target"] += 1
    return objects, identifiers, stats


def object_abs_mag(row) -> float | None:
    """M_G0 of an existing object: abs_g_mag when stored (outer), else G - 5 log10(d/10)
    (core: no ag within 100 pc; literature: SIMBAD magnitude, no extinction)."""
    if row["abs_g_mag"] is not None:
        return row["abs_g_mag"]
    g, pc = row["phot_g_mean_mag"], row["distance_pc"]
    if g is None or not pc or pc <= 0:
        return None
    return g - 5 * math.log10(pc / 10)


def build(source: Path, fetch: Path, out: Path, min_snr: float = MIN_SNR) -> dict:
    observers = homeworlds.observers()
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    shutil.copyfile(source, target)
    stats = Counter()
    with sqlite3.connect(target) as db:
        db.row_factory = sqlite3.Row
        present = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
        owned_dr3 = {r[0] for r in db.execute("SELECT value FROM identifiers WHERE scheme = 'gaia_dr3'")}
        objects, identifiers, new_stats = new_objects(fetch, observers, present, min_snr)
        stats.update(new_stats)
        selection = f"naked_eye_m_le_{homeworlds.NAKED_EYE_LIMIT:g}_any_observer_snr{min_snr:g}_unreliable_false"
        cols = full.OUTER_COLUMNS
        db.executemany(f"INSERT INTO objects ({','.join(cols)}, layer, selection) VALUES "
                       f"({','.join('?' * (len(cols) + 2))})",
                       [(*o, "homeworld_sky", selection) for o in objects])
        kept = [i for i in identifiers if not (i[1] == "gaia_dr3" and i[2] in owned_dr3)]
        stats["dr3_link_already_owned"] = len(identifiers) - len(kept)
        (out / "new_dr4_ids.txt").write_text("".join(o[1] + "\n" for o in objects))
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", kept)
        for key in observers:
            db.execute(f"ALTER TABLE objects ADD COLUMN apparent_mag_{key} REAL")
        db.execute("ALTER TABLE objects ADD COLUMN visible_from TEXT")
        updates = []
        for row in db.execute("SELECT object_id, abs_g_mag, phot_g_mean_mag, distance_pc, x_ly, y_ly, z_ly "
                              "FROM objects").fetchall():
            mags = magnitudes(object_abs_mag(row), (row["x_ly"], row["y_ly"], row["z_ly"]), observers)
            updates.append((*mags.values(), visible_keys(mags) or None, row["object_id"]))
        sets = ", ".join(f"apparent_mag_{key} = ?" for key in observers)
        db.executemany(f"UPDATE objects SET {sets}, visible_from = ? WHERE object_id = ?", updates)
        for key in observers:
            stats[f"visible_{key}"] = db.execute(
                "SELECT COUNT(*) FROM objects WHERE ',' || visible_from || ',' LIKE ?", (f"%,{key},%",)).fetchone()[0]
        stats["visible_union"] = db.execute("SELECT COUNT(*) FROM objects WHERE visible_from IS NOT NULL").fetchone()[0]
        stats["layers"] = dict(db.execute("SELECT layer, COUNT(*) FROM objects GROUP BY 1").fetchall())
        stats["duplicate_gaia_dr4_id"] = db.execute(
            "SELECT COUNT(*) FROM (SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL "
            "GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0]
        stats["partitions_complete"] = {n: stage.complete(fetch, n) for n in (
            "gaia", "nss_acc", "nss_orb", "nss_mult")}
        lookup = fetch / "neighbourhood_by_dr4" / "manifest.json"
        looked_up = sum(v["ids"] for v in json.loads(lookup.read_text()).values()) if lookup.exists() else 0
        stats["neighbourhood_lookup_ids"] = looked_up
        db.executemany("INSERT OR REPLACE INTO provenance VALUES (?,?)", [
            ("homeworld_observers", json.dumps({k: [round(v, 3) for v in p] for k, p in observers.items()})),
            ("homeworld_sky", f"m_k = M_G0 + 5 log10(d_k/10 pc) <= {homeworlds.NAKED_EYE_LIMIT} for any observer; "
                              f"bias-corrected parallax S/N >= {min_snr:g}; unreliable_astrometry=false; "
                              "extinction only on the Earth line (DR4 ag), not along observer paths")])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    report = {"objects": total, "new_objects": len(objects), "min_snr": min_snr, **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--fetch", type=Path, default=FETCH)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--min-snr", type=float, default=MIN_SNR)
    args = parser.parse_args()
    print(json.dumps(build(args.source, args.fetch, args.output, args.min_snr), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
