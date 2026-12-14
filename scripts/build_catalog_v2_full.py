#!/usr/bin/env python3
"""Build the full v2 catalog: <=100 pc core plus the sparse outer luminous field.

Layers (docs/catalog-architecture.md section 11):
  core_100pc      every object of the <=100 pc staging build (faint stars kept)
  outer_luminous  100 pc < d <= OUTER_PC, unreliable_astrometry = false,
                  bias-corrected parallax S/N >= 10, M_G0 <= threshold, with a
                  tapered edge beyond TAPER_START_PC (see taper_limit/taper_keeps)
Reviewed literature objects (too bright for DR4) get the layer of their
distance and selection 'reviewed_literature'. Writes builds/CatalogV2/full/.
"""
from __future__ import annotations

import argparse
import json
import math
import sqlite3
from collections import Counter, defaultdict
from pathlib import Path

import build_catalog_v2_probe as rules
import build_catalog_v2_stage as stage

ROOT = Path(__file__).resolve().parents[1]
OUTER = ROOT / "builds/DR4Outer"
OUT = ROOT / "builds/CatalogV2/full"
OUTER_PC = 1400.0  # end of the tapered tail (docs section 15)
THRESHOLD = 0.5
# Tapered outer edge (docs section 15): the full +0.5 limit out to TAPER_START_PC, then with
# x = ln(d/start)/ln(end/start) and s = smoothstep(x): M_G0 <= 0.5 + (TAPER_END_LIMIT - 0.5) s
# and a deterministic keep probability 1 - s (hash of source_id), so the shell density falls
# to 0 at OUTER_PC without a visible edge and the tail is not only the most luminous giants.
TAPER_START_PC = 600.0
TAPER_END_LIMIT = -2.0
# Nearest-observer taper (docs section 16, v0.6.2): around every homeworld observer the field is
# full (M_G0 <= +0.5) within HW_TAPER_START_PC and fades with the same smoothstep rule to 0 at
# HW_TAPER_END_PC; the effective s is the minimum over the Sun and all homeworlds.
HW_TAPER_START_PC = 200.0
HW_TAPER_END_PC = 800.0
# Homeworlds with the Sun's full 600 -> 1400 pc sphere (docs section 17.3), from the private configuration.
import homeworlds as _homeworlds
WIDE_OBSERVERS = _homeworlds.WIDE_OBSERVERS
WIDE_TAIL = ROOT / "builds/DR4OuterWide"
OBSERVER_TAIL = ROOT / "builds/DR4OuterObservers"
TAIL = ROOT / "builds/DR4OuterTail"
NAKED_EYE_G = 6.5


def taper_fraction(pc, start_pc=TAPER_START_PC, end_pc=OUTER_PC):
    """s in [0, 1]: 0 inside start_pc, smoothstep of the log distance, 1 at end_pc (None beyond)."""
    if pc > end_pc:
        return None
    if pc <= start_pc:
        return 0.0
    x = math.log(pc / start_pc) / math.log(end_pc / start_pc)
    return x * x * (3 - 2 * x)


def taper_limit(pc, threshold=THRESHOLD, start_pc=TAPER_START_PC, end_pc=OUTER_PC, end_limit=TAPER_END_LIMIT):
    """M_G0 limit at distance pc (None beyond end_pc)."""
    s = taper_fraction(pc, start_pc, end_pc)
    return None if s is None else threshold + (end_limit - threshold) * s


def keep_hash(source_id) -> float:
    """Deterministic uniform value in [0, 1) from a DR4 source_id (splitmix64 finaliser)."""
    z = (int(source_id) + 0x9E3779B97F4A7C15) & 0xFFFFFFFFFFFFFFFF
    z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
    z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
    return ((z ^ (z >> 31)) >> 11) / float(1 << 53)


def taper_keeps(source_id, pc, start_pc=TAPER_START_PC, end_pc=OUTER_PC) -> bool:
    """Probabilistic part of the taper: keep with probability 1 - s."""
    s = taper_fraction(pc, start_pc, end_pc)
    return s is not None and keep_hash(source_id) >= s


def observer_positions() -> dict:
    """All naked-eye observers (ICRS ly, Sun included); expected positions if the chart is unavailable."""
    import homeworlds
    try:
        return homeworlds.observers()
    except Exception:
        return dict(zip((k for k, *_ in homeworlds.OBSERVERS), homeworlds.expected_positions()))


def protection(source_id, c, named=frozenset(), observers=None):
    """Why a star bypasses the taper: 'named', 'naked_eye' (observed G <= 6.5 from Earth),
    'naked_eye_observer' (M_G0 + 5 log10(d_k/10 pc) <= 6.5 from the Sun or a homeworld, the
    visible_from rule of the homeworld-sky layer), else None."""
    if source_id in named:
        return "named"
    if c["g"] is not None and c["g"] <= NAKED_EYE_G:
        return "naked_eye"
    mg = absolute_g(c["g"], c["used"], c["ag"])
    if mg is None or not observers:
        return None
    position = rules.cartesian(c["ra"], c["dec"], 1000 / c["used"] * rules.LY_PER_PC)
    for observer in observers.values():
        d_pc = max(math.dist(position, observer) / rules.LY_PER_PC, 1e-6)
        if mg + 5 * math.log10(d_pc / 10) <= NAKED_EYE_G:
            return "naked_eye_observer"
    return None


def absolute_g(g, parallax_mas, ag):
    """M_G0 = G - 5 log10(d/10) - A_G with d = 1000/parallax; A_G = 0 when DR4 has none."""
    if g is None or not parallax_mas or parallax_mas <= 0:
        return None
    return g + 5 * math.log10(parallax_mas / 100) - (ag or 0.0)


def outer_candidate(row, nss_row=None):
    """Return the adopted astrometry dict for one outer source, or None.

    gaia_source astrometry when it has a parallax, else the NSS solution
    (sources whose adopted solution is NSS have NULL gaia_source parallax)."""
    base = row or nss_row
    if base is None or base.get("unreliable_astrometry") == "true":
        return None
    source = row if row and rules.num(row.get("parallax")) is not None else nss_row
    if source is None:
        return None
    raw, err = rules.num(source.get("parallax")), rules.num(source.get("parallax_error"))
    origin = base.get("astrometry_origin") or "gaia_source"
    method = "dr4_parallax" if source is row else "dr4_nss_parallax"
    bias = rules.num(base.get("tentative_parallax_bias"))
    used, applied = rules.corrected_parallax(raw, bias, origin)
    return {"ra": rules.num(source.get("ra")), "dec": rules.num(source.get("dec")), "raw": raw, "err": err,
            "bias": applied, "used": used, "origin": origin, "method": method,
            "g": rules.num(base.get("phot_g_mean_mag")), "ag": rules.num(base.get("ag")),
            "bp_rp": rules.num(base.get("bp_rp")), "teff": rules.num(base.get("teff")),
            "ruwe": rules.num(base.get("ruwe"))}


def observer_fraction(pc, position_pc, observers_pc, start_pc=TAPER_START_PC, end_pc=OUTER_PC,
                      hw_start_pc=None, hw_end_pc=None, wide_pc=()):
    """Nearest-observer taper (docs section 16): s = min of the Sun's taper_fraction(d_sun) and
    taper_fraction(d_k, HW_TAPER_START_PC, HW_TAPER_END_PC) for every homeworld k; None when no
    observer reaches the star. The field surrounds every observer and fades smoothly.
    wide_pc: homeworlds with the Sun's own start_pc -> end_pc profile (section 17.3)."""
    hw_start_pc = HW_TAPER_START_PC if hw_start_pc is None else hw_start_pc
    hw_end_pc = HW_TAPER_END_PC if hw_end_pc is None else hw_end_pc
    fractions = [taper_fraction(pc, start_pc, end_pc)]
    for observer in observers_pc:
        if any(observer):
            fractions.append(taper_fraction(math.dist(position_pc, observer), hw_start_pc, hw_end_pc))
    for observer in wide_pc:
        fractions.append(taper_fraction(math.dist(position_pc, observer), start_pc, end_pc))
    fractions = [f for f in fractions if f is not None]
    return min(fractions) if fractions else None


def select_outer(c, threshold, outer_pc=OUTER_PC, source_id=None, start_pc=TAPER_START_PC,
                 end_limit=TAPER_END_LIMIT, observers_pc=(), wide_pc=()):
    """Exact outer cut on bias-corrected astrometry with the tapered edge; returns a rejection reason or None.
    observers_pc: homeworld positions (pc) for the nearest-observer taper; empty = Sun only."""
    if c is None or None in (c["ra"], c["dec"], c["used"], c["err"]) or c["err"] <= 0:
        return "no_astrometry"
    if c["used"] / c["err"] < 10:
        return "snr_below_10"
    pc = 1000 / c["used"] if c["used"] > 0 else math.inf
    if pc <= 100:
        return "outside_shell"
    position = rules.cartesian(c["ra"], c["dec"], pc) if observers_pc else None
    s = observer_fraction(pc, position, observers_pc, start_pc, outer_pc, wide_pc=wide_pc) if observers_pc else \
        taper_fraction(pc, start_pc, outer_pc)
    if s is None:
        return "outside_shell"
    mg = absolute_g(c["g"], c["used"], c["ag"])
    if mg is None:
        return "no_photometry"
    if mg > threshold + (end_limit - threshold) * s:
        return "fainter_than_threshold" if s == 0 else "fainter_than_taper"
    if source_id is not None and keep_hash(source_id) < s:
        return "taper_thinned"
    return None


def load_outer(outer: Path, tail: Path | None = None):
    gaia = {}
    folders = (outer,) + tuple(f for f in (tail, OBSERVER_TAIL if tail else None, WIDE_TAIL if tail and WIDE_OBSERVERS else None)
                               if f and f.exists())
    # gaia_no_ag (sources without DR4 extinction) is not used: the ag IS NULL scan
    # does not finish within the TAP limit and covers only ~0.01 % of the selection.
    for folder in folders:
        for r in stage.rows(folder, "gaia"):
            gaia.setdefault(r["source_id"], r)
    nss = {t: {} for t in stage.NSS_ORDER}
    neighbours = defaultdict(list)
    # NSS: last row per source_id wins (as before the tail existed); the main fetch overrides the tail.
    # Caveat: several solutions per source (e.g. OrbitalAlternative / OrbitalPoorlyConstrained) come
    # back in server order, so a refetch can switch the adopted one (18 objects in v0.6.2). Kept
    # as-is because a strict rule would move ~330 existing outer stars and their render indices.
    for folder in reversed(folders):
        for t in stage.NSS_ORDER:
            for r in stage.rows(folder, t):
                nss[t][r["source_id"]] = r
    for folder in folders:
        for dataset in ("neighbourhood", "neighbourhood_nss_acc", "neighbourhood_nss_orb"):
            for r in stage.rows(folder, dataset):
                if r not in neighbours[r["source_id"]]:
                    neighbours[r["source_id"]].append(r)
    return gaia, nss, neighbours


def dr3_for(dr4_id, rows):
    """Rule: DR3 identity via same source_id, else exactly one probable match."""
    if any(r["dr3_source_id"] == dr4_id for r in rows):
        return dr4_id, "same_source_id"
    probable = [r["dr3_source_id"] for r in rows if r["probable_match"] == "true"]
    if len(probable) == 1:
        return probable[0], "unique_probable_neighbour"
    return None, "unresolved_multiple" if probable else "unresolved_none"


def outer_objects(outer: Path, threshold: float, exclude: set, outer_pc: float = OUTER_PC,
                  tail: Path | None = None, protected: frozenset = frozenset()):
    """protected: DR4 ids (named stars) that bypass the taper; stars naked-eye (m <= 6.5)
    from Earth or any homeworld observer bypass it too. All still need the base +0.5 cut and S/N."""
    gaia, nss, neighbours = load_outer(outer, tail)
    observers = observer_positions()
    homeworlds_pc = tuple(tuple(v / rules.LY_PER_PC for v in p) for p in observers.values() if any(p))
    wide_pc = tuple(tuple(v / rules.LY_PER_PC for v in observers[k]) for k in WIDE_OBSERVERS if k in observers)
    stats, objects, identifiers = Counter(), [], []
    candidates = set(gaia) | {s for t in nss.values() for s in t}
    dr3_owner = {}
    for source_id in sorted(candidates, key=int):
        if source_id in exclude:
            stats["outer_skipped_in_core"] += 1
            continue
        row = gaia.get(source_id)
        nss_row = None
        preferred = stage.NSS_ORIGIN.get((row or {}).get("astrometry_origin"))
        for table in ((preferred,) if preferred else ()) + stage.NSS_ORDER:
            if table and source_id in nss[table]:
                nss_row = nss[table][source_id]
                break
        if row and rules.num(row.get("parallax")) is not None:
            c = outer_candidate(row)
        else:
            c = outer_candidate(None, nss_row)
        reason = select_outer(c, threshold, outer_pc, source_id, observers_pc=homeworlds_pc, wide_pc=wide_pc)
        if reason in ("fainter_than_taper", "taper_thinned"):
            why = protection(source_id, c, protected, observers)
            if why:
                stats["outer_taper_protected_" + why] += 1
                # Inside the field's reach: only the base +0.5 cut and S/N apply.
                reason = select_outer(c, threshold, math.inf, None, start_pc=math.inf)
        if reason:
            stats["outer_rejected_" + reason] += 1
            continue
        pc = 1000 / c["used"]
        quality = "high"
        if (c["ruwe"] is not None and c["ruwe"] >= 1.4) or c["origin"] == "gaia_source_environment":
            quality = "medium"
        ly = pc * rules.LY_PER_PC
        x, y, z = rules.cartesian(c["ra"], c["dec"], ly)
        object_id = f"gaia-dr4-{source_id}"
        correction = "lindegren2026_subtracted" if c["bias"] is not None else "none_bias_missing"
        objects.append((object_id, source_id, c["ra"], c["dec"], rules.DR4_EPOCH, pc,
                        1000 / (c["used"] + c["err"]), 1000 / max(c["used"] - c["err"], 1e-9), ly, x, y, z,
                        c["method"], quality, c["g"], c["bp_rp"], c["teff"], c["origin"], c["ruwe"], c["raw"],
                        c["bias"], c["used"], c["err"], correction, c["ag"],
                        absolute_g(c["g"], c["used"], c["ag"])))
        identifiers.append((object_id, "gaia_dr4", source_id, "gaiadr4"))
        dr3, rule = dr3_for(source_id, neighbours.get(source_id, []))
        stats["outer_crossmatch_" + rule] += 1
        if dr3:
            dr3_owner.setdefault(dr3, []).append(object_id)
        stats["outer_distance_" + c["method"]] += 1
        stats["outer_quality_" + quality] += 1
        stats["outer_bias_" + correction] += 1
        stats["outer_ag_" + ("present" if c["ag"] is not None else "missing")] += 1
    for dr3, owners in dr3_owner.items():
        if len(owners) == 1:
            identifiers.append((owners[0], "gaia_dr3", dr3, "dr3_neighbourhood"))
        else:
            stats["outer_crossmatch_duplicate_dr3_target"] += 1
    return objects, identifiers, stats


EXTRA_COLUMNS = ("ag_mag REAL", "abs_g_mag REAL", "layer TEXT", "selection TEXT")
OUTER_COLUMNS = stage.COLUMNS + ("ag_mag", "abs_g_mag")


def build(core: Path, outer: Path, out: Path, threshold: float = THRESHOLD, outer_pc: float = OUTER_PC,
          name_links: Path | None = None, supplements_db: Path | None = None, tail: Path | None = TAIL) -> dict:
    out.mkdir(parents=True, exist_ok=True)
    target = out / "catalog.sqlite"
    target.unlink(missing_ok=True)
    stats = Counter()
    with sqlite3.connect(target) as db:
        db.execute("ATTACH DATABASE ? AS core", (f"{core.resolve().as_uri()}?mode=ro",))
        db.executescript(stage.SCHEMA)
        for column in EXTRA_COLUMNS:
            db.execute(f"ALTER TABLE objects ADD COLUMN {column}")
        # Core: every non-literature object of the <=100 pc build, unchanged.
        cols = ",".join(stage.COLUMNS)
        db.execute(f"INSERT INTO objects ({cols}, layer, selection) SELECT {cols}, 'core_100pc', "
                   "'volume_100pc_all_detected' FROM core.objects WHERE object_id NOT LIKE 'lit-%'")
        db.execute("INSERT INTO identifiers SELECT * FROM core.identifiers WHERE object_id NOT LIKE 'lit-%' "
                   "AND scheme NOT IN ('wgsn_name')")
        db.execute("INSERT INTO crossmatch SELECT * FROM core.crossmatch")
        db.execute("INSERT INTO pairs SELECT * FROM core.pairs")
        core_ids = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
        stats["core_objects"] = len(core_ids)
        protected = frozenset()
        if name_links and name_links.exists():
            protected = frozenset(link["gaia_dr4"] for link in json.loads(name_links.read_text())["links"]
                                  if link["gaia_dr4"] and link["status"] in ("linked", "linked_reviewed"))
        objects, identifiers, outer_stats = outer_objects(outer, threshold, core_ids, outer_pc, tail, protected)
        stats.update(outer_stats)
        selection = (f"luminous_mg0_le_{threshold:g}_taper_{TAPER_START_PC:g}-{outer_pc:g}pc_"
                     f"hw_{HW_TAPER_START_PC:g}-{HW_TAPER_END_PC:g}pc_wide_{'+'.join(WIDE_OBSERVERS)}_"
                     f"to_{TAPER_END_LIMIT:g}_snr10_unreliable_false")
        db.executemany(f"INSERT INTO objects ({','.join(OUTER_COLUMNS)}, layer, selection) VALUES "
                       f"({','.join('?' * (len(OUTER_COLUMNS) + 2))})",
                       [(*o, "outer_luminous", selection) for o in objects])
        db.executemany("INSERT OR IGNORE INTO identifiers VALUES (?,?,?,?)", identifiers)
        db.commit()
        db.execute("DETACH DATABASE core")
        if name_links and name_links.exists():
            links = json.loads(name_links.read_text())["links"]
            stats["name_link_statuses"] = dict(Counter(link["status"] for link in links))
            supplements = rules.read_supplements(supplements_db, outer_pc) if supplements_db else {}
            supplements.update(reviewed_supplements(links, supplements_db, outer_pc))
            named, literature = rules.attach_names(db, links, supplements)
            stats["named_objects"] = len(named)
            stats["named_literature_objects"] = len(literature)
            present = {r[0] for r in db.execute("SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL")}
            stats["named_dr4_links_outside_catalog"] = sorted(
                link["name"] for link in links if link["gaia_dr4"] and link["gaia_dr4"] not in present
                and link["status"] in ("linked", "linked_reviewed"))
        db.execute("UPDATE objects SET layer = CASE WHEN distance_pc <= 100 THEN 'core_100pc' ELSE 'outer_luminous' END, "
                   "selection = 'reviewed_literature', bias_correction = 'not_applicable_literature' "
                   "WHERE object_id LIKE 'lit-%'")
        db.execute("CREATE INDEX objects_distance ON objects(distance_pc)")
        db.execute("CREATE INDEX identifiers_value ON identifiers(scheme, value)")
        stats["layers"] = {f"{layer}/{sel}": n for layer, sel, n in db.execute(
            "SELECT layer, selection, COUNT(*) FROM objects GROUP BY 1, 2")}
        stats["distance_methods"] = {f"{layer}/{m}": n for layer, m, n in db.execute(
            "SELECT layer, distance_method, COUNT(*) FROM objects GROUP BY 1, 2")}
        stats["duplicate_gaia_dr4_id"] = db.execute(
            "SELECT COUNT(*) FROM (SELECT gaia_dr4_id FROM objects WHERE gaia_dr4_id IS NOT NULL "
            "GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0]
        stats["duplicate_wgsn_name"] = db.execute(
            "SELECT COUNT(*) FROM (SELECT value FROM identifiers WHERE scheme='wgsn_name' "
            "GROUP BY 1 HAVING COUNT(*) > 1)").fetchone()[0]
        stats["outer_partitions_complete"] = {
            f"{folder.name}/{name}": stage.complete(folder, name)
            for folder in (outer,) + tuple(f for f in (tail, OBSERVER_TAIL if tail else None,
                                                       WIDE_TAIL if tail and WIDE_OBSERVERS else None) if f and f.exists())
            for name in
            ("gaia", "nss_acc", "nss_orb", "nss_mult", "neighbourhood",
             "neighbourhood_nss_acc", "neighbourhood_nss_orb")}
        db.executemany("INSERT INTO provenance VALUES (?,?)", [
            ("bias_correction", "parallax - tentative_parallax_bias (Lindegren et al. 2026); "
                                "not re-applied to nearest_stars_dynamics"),
            ("layers", "core_100pc: all <=100 pc objects of the staging build; outer_luminous: "
                       f"100 < d <= {outer_pc} pc, unreliable_astrometry=false, parallax S/N >= 10 after bias "
                       f"correction, M_G0 = G + 5 log10(plx/100) - ag <= {threshold} (ag=0 when DR4 has none); "
                       f"tapered edge beyond {TAPER_START_PC:g} pc: smoothstep s of ln(d/start)/ln(end/start), "
                       f"M_G0 <= {threshold} + ({TAPER_END_LIMIT} - {threshold}) s and keep probability 1 - s "
                       "(splitmix64 hash of source_id); named and G <= 6.5 stars bypass the taper"),
            ("outer_taper_start_pc", str(TAPER_START_PC)), ("outer_taper_end_limit", str(TAPER_END_LIMIT)),
            ("outer_threshold_mg0", str(threshold)), ("outer_max_pc", str(outer_pc)),
            ("partitions_complete", json.dumps(stats["outer_partitions_complete"]))])
        total = db.execute("SELECT COUNT(*) FROM objects").fetchone()[0]
    db = sqlite3.connect(target)
    db.execute("VACUUM")
    db.close()
    report = {"objects": total, "threshold_mg0": threshold, "outer_max_pc": outer_pc,
              "sqlite_bytes": target.stat().st_size, **dict(sorted(stats.items()))}
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return report


def reviewed_supplements(links, supplements_db, max_pc):
    """Reviewed Hipparcos-system decisions (e.g. Castor A, Acrux) reuse the
    existing SIMBAD supplement row of the same HIP number, keyed by the
    reviewed SIMBAD oid, so the literature object carries the reviewed identity."""
    if not supplements_db or not supplements_db.exists():
        return {}
    with sqlite3.connect(f"{supplements_db.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        rows = db.execute("SELECT id, catalog_name, ra_deg, dec_deg, distance_pc, distance_ly, apparent_magnitude "
                          "FROM stars WHERE id LIKE 'simbad-%' AND distance_pc <= ?", (max_pc,)).fetchall()
    by_hip = {}
    for row in rows:
        for part in (row["catalog_name"] or "").split(";"):
            part = part.strip()
            if part.startswith("HIP "):
                by_hip[part[4:]] = dict(row)
    out = {}
    for link in links:
        if link["status"] == "linked_reviewed" and link.get("astrometry") == "hipparcos_system" and link["hip"]:
            row = by_hip.get(link["hip"])
            if row:
                out[str(link["simbad_oid"])] = row
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core", type=Path, default=ROOT / "builds/CatalogV2/stage100/catalog.sqlite")
    parser.add_argument("--outer", type=Path, default=OUTER)
    parser.add_argument("--tail", type=Path, default=TAIL)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--threshold", type=float, default=THRESHOLD)
    parser.add_argument("--max-pc", type=float, default=OUTER_PC)
    parser.add_argument("--name-links", type=Path, default=ROOT / "builds/CatalogV2/names/name_links.json")
    parser.add_argument("--supplements", type=Path, default=ROOT / "data/stars.sqlite")
    args = parser.parse_args()
    report = build(args.core, args.outer, args.output, args.threshold, args.max_pc, args.name_links,
                   args.supplements, args.tail)
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
