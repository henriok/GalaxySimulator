#!/usr/bin/env python3
"""Build a small staged catalog (<=10 pc) from Gaia DR4 + GCNS probe files.

Implements docs/catalog-architecture.md on already-downloaded CSV files in
builds/DR4Probe. Writes only builds/CatalogV2/probe/catalog.sqlite and a report.
Never opens data/stars.sqlite for writing or touches mac/Catalog.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import sqlite3
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "builds/DR4Probe"
OUT = ROOT / "builds/CatalogV2/probe"
LY_PER_PC = 3.261563777
DR4_EPOCH = 2017.5
NSS_FILES = ("nss_acc_10pc.csv", "nss_orb_10pc.csv", "nss_mult_10pc.csv")


def num(value):
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        return None
    return parsed if math.isfinite(parsed) else None


def read(name, directory):
    path = directory / name
    return list(csv.DictReader(path.open())) if path.exists() else []


def resolve_dr3(dr3_id, dr4_ids, neighbours):
    """Rule order from the architecture: same id, then unique probable neighbour."""
    if dr3_id in dr4_ids:
        return dr3_id, "same_source_id"
    probable = [row["dr4_id"] for row in neighbours.get(dr3_id, []) if row["probable_match"] == "true"]
    if len(probable) == 1:
        return probable[0], "unique_probable_neighbour"
    return None, "unresolved_multiple" if probable else "unresolved_none"


def best_dynamics(rows):
    """Per source, keep the model with the lowest reduced chi2."""
    best = {}
    for row in rows:
        chi2 = num(row["chi2"])
        if num(row["distance_pc"]) is None or chi2 is None:
            continue
        current = best.get(row["source_id"])
        if current is None or chi2 < num(current["chi2"]):
            best[row["source_id"]] = row
    return best


def choose_distance(source_id, astrometry, dynamics, gcns):
    """Return (pc, lo, hi, method, quality) following the distance policy."""
    if source_id in dynamics:
        row = dynamics[source_id]
        d, e = num(row["distance_pc"]), num(row["distance_pc_error"]) or 0.0
        return d, d - e, d + e, "dr4_nearest_dynamics", "high"
    plx, err, method = astrometry
    if plx and plx > 0 and err and plx / err >= 10:
        return 1000 / plx, 1000 / (plx + err), 1000 / max(plx - err, 1e-9), method, "high"
    if gcns:
        return gcns[0], gcns[1], gcns[2], "gcns_posterior", "medium"
    if plx and plx > 0 and err and plx / err >= 5:
        return 1000 / plx, 1000 / (plx + err), 1000 / (plx - err), method + "_low_snr", "low"
    return None


def corrected_parallax(parallax, bias, origin):
    """DR4 parallax bias correction (Lindegren et al. 2026; ESA DR4 'Parallax bias
    correction' page): corrected = parallax - tentative_parallax_bias.
    nearest_stars_dynamics parallaxes are already bias-corrected and must not be
    passed here. Returns (parallax, bias_applied_mas)."""
    if parallax is None:
        return None, None
    if origin == "nearest_stars_dynamics" or bias is None:
        return parallax, None
    return parallax - bias, bias


def cartesian(ra_deg, dec_deg, distance_ly):
    ra, dec = math.radians(ra_deg), math.radians(dec_deg)
    return (distance_ly * math.cos(dec) * math.cos(ra),
            distance_ly * math.cos(dec) * math.sin(ra),
            distance_ly * math.sin(dec))


def attach_names(db, links, supplements):
    """Attach WGSN names via linked Gaia DR4 ids, or via SIMBAD oid for
    too-bright stars kept as reviewed supplements (rule 4). Never by position."""
    present = {row[0]: row[1] for row in db.execute("SELECT gaia_dr4_id, object_id FROM objects")}
    named, literature = [], []
    for link in links:
        if link["status"] not in ("linked", "linked_reviewed", "linked_no_gaia", "name_not_in_simbad"):
            continue
        object_id = present.get(link["gaia_dr4"]) if link["gaia_dr4"] else None
        if object_id is None and not link["gaia_dr4"] and str(link["simbad_oid"]) in supplements:
            row = supplements[str(link["simbad_oid"])]
            object_id = "lit-" + str(link["simbad_oid"])
            x, y, z = cartesian(row["ra_deg"], row["dec_deg"], row["distance_ly"])
            db.execute("INSERT INTO objects (object_id, gaia_dr4_id, ra_deg, dec_deg, epoch, distance_pc, "
                       "distance_lo_pc, distance_hi_pc, distance_ly, x_ly, y_ly, z_ly, distance_method, "
                       "distance_quality, phot_g_mean_mag, bp_rp, teff_k, astrometry_origin, ruwe) VALUES ("
                       + ",".join("?" * 19) + ") ON CONFLICT(object_id) DO NOTHING",
                       (object_id, None, row["ra_deg"], row["dec_deg"], 2000.0, row["distance_pc"], None, None,
                        row["distance_ly"], x, y, z, "literature_simbad_parallax", "medium",
                        row["apparent_magnitude"], None, None, "reviewed_supplement", None))
            literature.append(link["name"])
        if object_id:
            db.execute("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)",
                       (object_id, "wgsn_name", link["name"], "wgsn:" + link["status"]))
            if link["hip"]:
                db.execute("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)",
                           (object_id, "hip", "HIP " + link["hip"], "wgsn"))
            named.append(link["name"])
    return sorted(named), sorted(literature)


def read_supplements(database: Path, max_pc: float) -> dict:
    """Read-only: reviewed SIMBAD supplements keyed by SIMBAD oid."""
    if not database.exists():
        return {}
    with sqlite3.connect(f"{database.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        rows = db.execute("SELECT id, ra_deg, dec_deg, distance_pc, distance_ly, apparent_magnitude FROM stars "
                          "WHERE id LIKE 'simbad-%' AND distance_pc <= ?", (max_pc,)).fetchall()
    return {row["id"].removeprefix("simbad-"): dict(row) for row in rows}


def build(probe: Path, out: Path, max_pc: float = 10.0, name_links: Path | None = None,
          supplements_db: Path | None = None) -> dict:
    gaia = {}
    for path in sorted(probe.glob("rel10_*.csv")) + [probe / "gcns10_dr4.csv"]:
        for row in csv.DictReader(path.open()):
            gaia[row["source_id"]] = row
    nss = {}
    for name in NSS_FILES:
        for row in read(name, probe):
            nss.setdefault(row["source_id"], row)
    dynamics = best_dynamics(read("nsd_full.csv", probe))
    nsd_meta = {row["source_id"]: row for row in read("nsd_full.csv", probe)}
    gcns = {row["dr3_id"]: row for row in read("gcns10.csv", probe)}
    neighbours = defaultdict(list)
    for row in read("gcns10_nb.csv", probe):
        neighbours[row["dr3_source_id"]].append(row)

    dr4_ids = set(gaia) | set(nss)
    crossmatch, gcns_by_dr4, stats = [], {}, Counter()
    for dr3_id, row in gcns.items():
        dr4_id, rule = resolve_dr3(dr3_id, dr4_ids, neighbours)
        stats["crossmatch_" + rule] += 1
        crossmatch.append((dr3_id, dr4_id, rule))
        if dr4_id:
            gcns_by_dr4[dr4_id] = (dr3_id, row)

    objects, identifiers = [], []
    for source_id in sorted(dr4_ids | set(dynamics), key=int):
        row = gaia.get(source_id, {})
        nss_row = nss.get(source_id)
        if row.get("unreliable_astrometry") == "true" and not nss_row and source_id not in dynamics:
            stats["rejected_unreliable"] += 1
            continue
        if num(row.get("parallax")) is not None:
            plx, _ = corrected_parallax(num(row["parallax"]), num(row.get("tentative_parallax_bias")),
                                        row.get("astrometry_origin"))
            astrometry = (plx, num(row["parallax_error"]), "dr4_parallax")
            ra, dec = num(row["ra"]), num(row["dec"])
        elif nss_row:
            astrometry = (num(nss_row["parallax"]), num(nss_row["parallax_error"]), "dr4_nss_parallax")
            ra, dec = num(nss_row.get("ra")) or num(row.get("ra")), num(nss_row.get("dec")) or num(row.get("dec"))
        elif source_id in dynamics:
            astrometry = (None, None, "none")
            ra, dec = num(dynamics[source_id]["ra"]), num(dynamics[source_id]["dec"])
        else:
            stats["rejected_no_astrometry"] += 1
            continue
        match = gcns_by_dr4.get(source_id)
        posterior = None
        if match:
            g = match[1]
            posterior = tuple(num(g[k]) * 1000 for k in ("dist_50", "dist_16", "dist_84"))
        distance = choose_distance(source_id, astrometry, dynamics, posterior)
        if distance is None or ra is None or dec is None:
            stats["rejected_no_distance"] += 1
            continue
        pc, lo, hi, method, quality = distance
        if pc > max_pc:
            stats["outside_radius"] += 1
            continue
        ruwe = num(row.get("ruwe"))
        if ruwe is not None and ruwe >= 1.4 and quality == "high" and method != "dr4_nearest_dynamics":
            quality = "medium"
        ly = pc * LY_PER_PC
        x, y, z = cartesian(ra, dec, ly)
        object_id = f"gaia-dr4-{source_id}"
        magnitude = num(row.get("phot_g_mean_mag")) or num(nsd_meta.get(source_id, {}).get("g_mag"))
        objects.append((object_id, source_id, ra, dec, DR4_EPOCH, pc, lo, hi, ly, x, y, z, method, quality,
                        magnitude, num(row.get("bp_rp")), num(row.get("teff")),
                        row.get("astrometry_origin") or ("nss" if nss_row else "nearest_stars_dynamics"), ruwe))
        identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4.gaia_source"))
        if match:
            identifiers.append((object_id, "gaia_dr3", match[0], "gcns+dr3_neighbourhood"))
        meta = nsd_meta.get(source_id)
        if meta:
            for scheme, key in (("hip", "hip"), ("simbad", "simbad"), ("common_name", "common_name"), ("gliese", "gliese")):
                if meta.get(key):
                    value = f"HIP {meta[key]}" if scheme == "hip" else meta[key]
                    identifiers.append((object_id, scheme, value, "gaiadr4.nearest_stars_dynamics"))
        stats["distance_" + method] += 1
        stats["quality_" + quality] += 1

    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    target.unlink(missing_ok=True)
    with sqlite3.connect(target) as db:
        db.executescript("""
          CREATE TABLE objects (object_id TEXT PRIMARY KEY, gaia_dr4_id TEXT CHECK(gaia_dr4_id IS NULL OR typeof(gaia_dr4_id)='text'),
            ra_deg REAL NOT NULL, dec_deg REAL NOT NULL, epoch REAL NOT NULL,
            distance_pc REAL NOT NULL, distance_lo_pc REAL, distance_hi_pc REAL, distance_ly REAL NOT NULL,
            x_ly REAL NOT NULL, y_ly REAL NOT NULL, z_ly REAL NOT NULL,
            distance_method TEXT NOT NULL, distance_quality TEXT NOT NULL,
            phot_g_mean_mag REAL, bp_rp REAL, teff_k REAL, astrometry_origin TEXT, ruwe REAL);
          CREATE TABLE identifiers (object_id TEXT NOT NULL REFERENCES objects(object_id), scheme TEXT NOT NULL,
            value TEXT NOT NULL, source TEXT NOT NULL, PRIMARY KEY (object_id, scheme, value));
          CREATE TABLE crossmatch (dr3_id TEXT PRIMARY KEY, dr4_id TEXT, rule TEXT NOT NULL);
        """)
        db.executemany("INSERT INTO objects VALUES (" + ",".join("?" * 19) + ")", objects)
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", identifiers)
        db.executemany("INSERT INTO crossmatch VALUES (?,?,?)", crossmatch)
        if name_links and name_links.exists():
            links = json.loads(name_links.read_text())["links"]
            supplements = read_supplements(supplements_db, max_pc) if supplements_db else {}
            named, literature = attach_names(db, links, supplements)
            stats["named_objects"] = len(named)
            stats["named_list"] = named
            stats["named_literature_objects"] = literature
    with sqlite3.connect(target) as db:
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    report = {"objects": total, "max_pc": max_pc, **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, default=PROBE)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--name-links", type=Path, default=ROOT / "builds/CatalogV2/names/name_links.json")
    parser.add_argument("--supplements", type=Path, default=ROOT / "data/stars.sqlite")
    args = parser.parse_args()
    print(json.dumps(build(args.probe, args.output, name_links=args.name_links,
                           supplements_db=args.supplements), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
