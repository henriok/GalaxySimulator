#!/usr/bin/env python3
"""Build the <=100 pc Gaia DR4 + GCNS staging catalog (docs/catalog-architecture.md).

Reads partitions fetched by scripts/fetch_dr4_stage.py under builds/DR4Stage100/
plus the <=10 pc nearest_stars_dynamics probe file, and writes
builds/CatalogV2/stage100/catalog.sqlite + report.json. Never writes
data/stars.sqlite or mac/. Reuses the probe rules (identity, distance order,
bias correction, name attachment) from build_catalog_v2_probe.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import sqlite3
from collections import Counter, defaultdict
from pathlib import Path

import build_catalog_v2_probe as rules

ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / "builds/DR4Stage100"
OUT = ROOT / "builds/CatalogV2/stage100"
NSS_ORDER = ("nss_orb", "nss_mult", "nss_acc")  # orbit solutions before acceleration-only
NSS_ORIGIN = {"nss_two_body_orbit": "nss_orb", "nss_multiple_orbits": "nss_mult", "nss_acceleration_astro": "nss_acc"}

SCHEMA = """
CREATE TABLE objects (object_id TEXT PRIMARY KEY,
  gaia_dr4_id TEXT CHECK(gaia_dr4_id IS NULL OR typeof(gaia_dr4_id)='text'),
  ra_deg REAL NOT NULL, dec_deg REAL NOT NULL, epoch REAL NOT NULL,
  distance_pc REAL NOT NULL, distance_lo_pc REAL, distance_hi_pc REAL, distance_ly REAL NOT NULL,
  x_ly REAL NOT NULL, y_ly REAL NOT NULL, z_ly REAL NOT NULL,
  distance_method TEXT NOT NULL, distance_quality TEXT NOT NULL,
  phot_g_mean_mag REAL, bp_rp REAL, teff_k REAL, astrometry_origin TEXT, ruwe REAL,
  parallax_raw_mas REAL, parallax_bias_mas REAL, parallax_used_mas REAL, parallax_error_mas REAL,
  bias_correction TEXT NOT NULL DEFAULT 'not_applicable_literature');
CREATE TABLE identifiers (object_id TEXT NOT NULL REFERENCES objects(object_id), scheme TEXT NOT NULL,
  value TEXT NOT NULL, source TEXT NOT NULL, PRIMARY KEY (object_id, scheme, value));
CREATE TABLE crossmatch (dr3_id TEXT PRIMARY KEY, dr4_id TEXT, rule TEXT NOT NULL);
CREATE TABLE pairs (primary_id TEXT NOT NULL, secondary_id TEXT NOT NULL, solution_type TEXT,
  separation_mas REAL, pair_parallax_mas REAL, primary_in_catalog INTEGER, secondary_in_catalog INTEGER,
  PRIMARY KEY (primary_id, secondary_id));
CREATE TABLE provenance (name TEXT PRIMARY KEY, value TEXT NOT NULL);
"""
COLUMNS = ("object_id", "gaia_dr4_id", "ra_deg", "dec_deg", "epoch", "distance_pc", "distance_lo_pc",
           "distance_hi_pc", "distance_ly", "x_ly", "y_ly", "z_ly", "distance_method", "distance_quality",
           "phot_g_mean_mag", "bp_rp", "teff_k", "astrometry_origin", "ruwe", "parallax_raw_mas",
           "parallax_bias_mas", "parallax_used_mas", "parallax_error_mas", "bias_correction")


def rows(stage: Path, dataset: str):
    folder = stage / dataset
    manifest = folder / "manifest.json"
    if not manifest.exists():
        return
    for key in sorted(json.loads(manifest.read_text())):
        with (folder / f"{key}.csv").open() as stream:
            yield from csv.DictReader(stream)


def complete(stage: Path, dataset: str) -> bool:
    manifest = stage / dataset / "manifest.json"
    if not manifest.exists():
        return False
    spans = sorted(tuple(map(int, key.split("_"))) for key in json.loads(manifest.read_text()))
    edge = 0
    for lo, hi in spans:
        if lo > edge:
            return False
        edge = max(edge, hi)
    return edge > 6917529027641081856


def lookup_rows(stage: Path, name: str):
    folder = stage / name
    manifest = folder / "manifest.json"
    if not manifest.exists():
        return
    for key in sorted(json.loads(manifest.read_text())):
        with (folder / f"{key}.csv").open() as stream:
            yield from csv.DictReader(stream)


def pair_astrometry(pairs):
    """Per-component astrometry from nss_resolved_pair (each component separate).

    Primary at (ra_primary, dec_primary); secondary at primary + (ra_diff, dec_diff)
    (plain degree offsets, verified against gaia_source). Parallax is the pair
    solution's common parallax. Used only when a component lacks its own
    reliable gaia_source/NSS solution; never merges the two components."""
    out = {}
    for p in pairs:
        ra, dec = rules.num(p["ra_primary"]), rules.num(p["dec_primary"])
        dra, ddec = rules.num(p["ra_diff"]), rules.num(p["dec_diff"])
        plx, err = rules.num(p["parallax"]), rules.num(p["parallax_error"])
        if None in (ra, dec, plx, err):
            continue
        out.setdefault(p["source_id"], (ra, dec, plx, err))
        if dra is not None and ddec is not None:
            out.setdefault(p["source_id_secondary"], ((ra + dra) % 360.0, dec + ddec, plx, err))
    return out


def pick_astrometry(source_id, row, nss, dynamics, pair_astro=None):
    """Return (ra, dec, raw_plx, err, bias, origin, method) or None.

    Order: nearest_stars_dynamics (already bias-corrected), the NSS table named
    by astrometry_origin, gaia_source, then any NSS solution (orbit first)."""
    if source_id in dynamics:
        d = dynamics[source_id]
        return (rules.num(d["ra"]), rules.num(d["dec"]), rules.num(d["parallax"]), rules.num(d["parallax_error"]),
                None, "nearest_stars_dynamics", "dr4_nearest_dynamics")
    bias = rules.num(row.get("tentative_parallax_bias")) if row else None
    preferred = NSS_ORIGIN.get((row or {}).get("astrometry_origin"))
    if preferred and source_id in nss[preferred]:
        n = nss[preferred][source_id]
        return (rules.num(n["ra"]), rules.num(n["dec"]), rules.num(n["parallax"]), rules.num(n["parallax_error"]),
                bias, preferred, "dr4_nss_parallax")
    if row and rules.num(row.get("parallax")) is not None and row.get("unreliable_astrometry") != "true":
        return (rules.num(row["ra"]), rules.num(row["dec"]), rules.num(row["parallax"]),
                rules.num(row["parallax_error"]), bias, row.get("astrometry_origin") or "gaia_source", "dr4_parallax")
    for table in NSS_ORDER:
        if source_id in nss[table]:
            n = nss[table][source_id]
            return (rules.num(n["ra"]), rules.num(n["dec"]), rules.num(n["parallax"]),
                    rules.num(n["parallax_error"]), bias, table, "dr4_nss_parallax")
    if pair_astro and source_id in pair_astro:
        ra, dec, plx, err = pair_astro[source_id]
        if not (plx and err and plx / err >= 10):
            return "pair_low_snr"  # pair-only astrometry must be S/N >= 10; no GCNS/low-S/N fallback
        return ra, dec, plx, err, bias, "nss_resolved_pair", "dr4_pair_parallax"
    return None


def distance_from(plx, err, method, gcns_posterior):
    """Distance order for <=100 pc (dynamics handled by caller)."""
    if plx and plx > 0 and err and plx / err >= 10:
        return 1000 / plx, 1000 / (plx + err), 1000 / max(plx - err, 1e-9), method, "high"
    if gcns_posterior:
        return (*gcns_posterior, "gcns_posterior", "medium")
    if plx and plx > 0 and err and plx / err >= 5:
        return 1000 / plx, 1000 / (plx + err), 1000 / (plx - err), method + "_low_snr", "low"
    return None


def load(stage: Path, probe: Path):
    gaia = {r["source_id"]: r for r in rows(stage, "gaia")}
    for r in lookup_rows(stage, "gaia_by_id"):
        gaia.setdefault(r["source_id"], r)
    nss = {t: {r["source_id"]: r for r in rows(stage, t)} for t in NSS_ORDER}
    dynamics = rules.best_dynamics(rules.read("nsd_full.csv", probe))
    nsd_meta = {r["source_id"]: r for r in rules.read("nsd_full.csv", probe)}
    gcns = {r["dr3_id"]: r for r in rows(stage, "gcns")}
    neighbours = defaultdict(list)
    for r in lookup_rows(stage, "neighbourhood"):
        neighbours[r["dr3_source_id"]].append({"dr4_id": r["source_id"], "probable_match": r["probable_match"]})
    pairs = list(rows(stage, "pairs"))
    return gaia, nss, dynamics, nsd_meta, gcns, neighbours, pairs


def build(stage: Path, probe: Path, out: Path, max_pc: float = 100.0, name_links: Path | None = None,
          supplements_db: Path | None = None) -> dict:
    gaia, nss, dynamics, nsd_meta, gcns, neighbours, pairs = load(stage, probe)
    stats = Counter()
    candidates = set(gaia) | set(dynamics) | {s for t in nss.values() for s in t}
    pair_astro = pair_astrometry(pairs)
    candidates |= set(pair_astro)

    crossmatch, gcns_by_dr4 = [], {}
    for dr3_id, g in gcns.items():
        dr4_id, rule = rules.resolve_dr3(dr3_id, candidates, neighbours)
        stats["crossmatch_" + rule] += 1
        crossmatch.append((dr3_id, dr4_id, rule))
        if dr4_id:
            if dr4_id in gcns_by_dr4:
                stats["crossmatch_duplicate_dr4_target"] += 1
                gcns_by_dr4[dr4_id] = None  # never merge two DR3 sources onto one DR4 source
            else:
                gcns_by_dr4[dr4_id] = (dr3_id, g)
    return finish(stage, probe, out, max_pc, name_links, supplements_db, stats, gaia, nss, dynamics,
                  nsd_meta, gcns_by_dr4, crossmatch, pairs, candidates, pair_astro)


def finish(stage, probe, out, max_pc, name_links, supplements_db, stats, gaia, nss, dynamics, nsd_meta,
           gcns_by_dr4, crossmatch, pairs, candidates, pair_astro):
    objects, identifiers = [], []
    for source_id in sorted(candidates, key=int):
        row = gaia.get(source_id)
        in_nss = any(source_id in t for t in nss.values()) or source_id in pair_astro
        if row and row.get("unreliable_astrometry") == "true" and not in_nss and source_id not in dynamics:
            stats["rejected_unreliable"] += 1
            continue
        picked = pick_astrometry(source_id, row, nss, dynamics, pair_astro)
        if picked == "pair_low_snr":
            stats["rejected_pair_only_low_snr"] += 1
            continue
        if picked is None or picked[0] is None or picked[1] is None:
            stats["rejected_no_astrometry"] += 1
            continue
        ra, dec, raw, err, bias, origin, method = picked
        used, applied = rules.corrected_parallax(raw, bias, origin)
        if origin == "nearest_stars_dynamics":
            correction = "already_in_nearest_stars_dynamics"
            d = dynamics[source_id]
            pc, e = rules.num(d["distance_pc"]), rules.num(d["distance_pc_error"]) or 0.0
            distance = (pc, pc - e, pc + e, method, "high")
        else:
            correction = "lindegren2026_subtracted" if applied is not None else "none_bias_missing"
            match = gcns_by_dr4.get(source_id)
            posterior = tuple(rules.num(match[1][k]) * 1000 for k in ("dist_50", "dist_16", "dist_84")) if match else None
            distance = distance_from(used, err, method, posterior)
        if distance is None:
            stats["rejected_no_distance"] += 1
            continue
        pc, lo, hi, method, quality = distance
        if pc > max_pc:
            stats["outside_radius"] += 1
            continue
        ruwe = rules.num((row or {}).get("ruwe"))
        if ruwe is not None and ruwe >= 1.4 and quality == "high" and method != "dr4_nearest_dynamics":
            quality = "medium"
        # DR4 known issue: SEAPipe (gaia_source_environment) astrometric errors are underestimated
        # and these sources carry no tentative_parallax_bias.
        if origin == "gaia_source_environment" and quality == "high":
            quality = "medium"
        ly = pc * rules.LY_PER_PC
        x, y, z = rules.cartesian(ra, dec, ly)
        object_id = f"gaia-dr4-{source_id}"
        meta = nsd_meta.get(source_id, {})
        magnitude = rules.num((row or {}).get("phot_g_mean_mag")) or rules.num(meta.get("g_mag"))
        objects.append((object_id, source_id, ra, dec, rules.DR4_EPOCH, pc, lo, hi, ly, x, y, z, method, quality,
                        magnitude, rules.num((row or {}).get("bp_rp")), rules.num((row or {}).get("teff")),
                        origin, ruwe, raw, applied if applied is not None else rules.num(meta.get("tentative_parallax_bias")),
                        used, err, correction))
        identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4"))
        match = gcns_by_dr4.get(source_id)
        if match:
            identifiers.append((object_id, "gaia_dr3", match[0], "gcns+dr3_neighbourhood"))
        for scheme, key in (("hip", "hip"), ("simbad", "simbad"), ("common_name", "common_name"), ("gliese", "gliese")):
            if meta.get(key):
                identifiers.append((object_id, scheme, f"HIP {meta[key]}" if scheme == "hip" else meta[key],
                                    "gaiadr4.nearest_stars_dynamics"))
        stats["distance_" + method] += 1
        stats["quality_" + quality] += 1
        stats["bias_" + correction] += 1
    return write(out, max_pc, name_links, supplements_db, stats, objects, identifiers, crossmatch, pairs, stage)


def write(out, max_pc, name_links, supplements_db, stats, objects, identifiers, crossmatch, pairs, stage):
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    target.unlink(missing_ok=True)
    present = {o[1] for o in objects}
    with sqlite3.connect(target) as db:
        db.executescript(SCHEMA)
        db.executemany(f"INSERT INTO objects ({','.join(COLUMNS)}) VALUES ({','.join('?' * len(COLUMNS))})", objects)
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", identifiers)
        db.executemany("INSERT INTO crossmatch VALUES (?,?,?)", crossmatch)
        # Resolved pairs: both components stay separate objects; the pair is only a link.
        pair_rows = {}
        for p in pairs:
            a, b = p["source_id"], p["source_id_secondary"]
            pair_rows[(a, b)] = (a, b, p["solution_type"], rules.num(p["separation"]), rules.num(p["parallax"]),
                                 int(a in present), int(b in present))
        db.executemany("INSERT INTO pairs VALUES (?,?,?,?,?,?,?)", pair_rows.values())
        both = sum(1 for r in pair_rows.values() if r[5] and r[6])
        stats["pairs_total"] = len(pair_rows)
        stats["pairs_both_components_rendered"] = both
        stats["pairs_one_component_rendered"] = sum(1 for r in pair_rows.values() if r[5] + r[6] == 1)
        if name_links and name_links.exists():
            links = json.loads(name_links.read_text())["links"]
            stats["name_link_statuses"] = dict(Counter(link["status"] for link in links))
            supplements = rules.read_supplements(supplements_db, max_pc) if supplements_db else {}
            named, literature = rules.attach_names(db, links, supplements)
            stats["named_objects"] = len(named)
            stats["named_literature_objects"] = len(literature)
            stats["named_dr4_links_outside_catalog"] = sum(
                1 for link in links if link["gaia_dr4"] and link["status"] != "review_required"
                and link["gaia_dr4"] not in present)
        db.execute("CREATE INDEX objects_distance ON objects(distance_pc)")
        db.execute("CREATE INDEX identifiers_value ON identifiers(scheme, value)")
        checks = {
            "duplicate_gaia_dr4_id": db.execute("SELECT COUNT(*) FROM (SELECT gaia_dr4_id FROM objects WHERE "
                                                "gaia_dr4_id IS NOT NULL GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0],
            "duplicate_wgsn_name": db.execute("SELECT COUNT(*) FROM (SELECT value FROM identifiers WHERE "
                                              "scheme='wgsn_name' GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0],
            "objects_with_two_wgsn_names": db.execute("SELECT COUNT(*) FROM (SELECT object_id FROM identifiers WHERE "
                                                      "scheme='wgsn_name' GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0],
            "orphan_identifiers": db.execute("SELECT COUNT(*) FROM identifiers WHERE object_id NOT IN "
                                             "(SELECT object_id FROM objects)").fetchone()[0],
            "near_coincident_pairs_lt_120mas": near_duplicates(db),
        }
        stats.update(checks)
        datasets = {name: complete(stage, name) for name in ("gaia", "nss_acc", "nss_orb", "nss_mult", "pairs", "gcns")}
        stats["partitions_complete"] = datasets
        db.executemany("INSERT INTO provenance VALUES (?,?)", [
            ("bias_correction", "parallax - tentative_parallax_bias (Lindegren et al. 2026, ESA DR4 parallax bias "
                                "correction page); not re-applied to nearest_stars_dynamics (already bias-corrected)"),
            ("partitions_complete", json.dumps(datasets)), ("max_pc", str(max_pc))])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    db = sqlite3.connect(target)
    db.execute("VACUUM")
    db.close()
    size = target.stat().st_size
    report = {"objects": total, "max_pc": max_pc, "sqlite_bytes": size,
              "bytes_per_object": round(size / max(total, 1), 1), **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return report


def near_duplicates(db, limit_mas: float = 120.0) -> int:
    """Count object pairs closer than 120 mas on the sky and within 1% in distance
    (DR4 known issue: residual duplicates in gaia_source). Reported, not removed."""
    cells = defaultdict(list)
    size = limit_mas / 3.6e6
    for oid, ra, dec, pc in db.execute("SELECT object_id, ra_deg, dec_deg, distance_pc FROM objects"):
        cells[(int(dec / size), int(ra * math.cos(math.radians(dec)) / size))].append((oid, ra, dec, pc))
    count = 0
    for (cy, cx), members in cells.items():
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                for a in members:
                    for b in cells.get((cy + dy, cx + dx), ()):
                        if a[0] < b[0] and abs(a[3] - b[3]) < 0.01 * a[3]:
                            sep = math.degrees(math.acos(min(1.0, math.sin(math.radians(a[2])) * math.sin(math.radians(b[2])) +
                                  math.cos(math.radians(a[2])) * math.cos(math.radians(b[2])) * math.cos(math.radians(a[1] - b[1])))))
                            if sep * 3.6e6 < limit_mas:
                                count += 1
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, default=STAGE)
    parser.add_argument("--probe", type=Path, default=ROOT / "builds/DR4Probe")
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--max-pc", type=float, default=100.0)
    parser.add_argument("--name-links", type=Path, default=ROOT / "builds/CatalogV2/names/name_links.json")
    parser.add_argument("--supplements", type=Path, default=ROOT / "data/stars.sqlite")
    args = parser.parse_args()
    print(json.dumps(build(args.stage, args.probe, args.output, args.max_pc, args.name_links, args.supplements),
                     indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
