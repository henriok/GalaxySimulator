#!/usr/bin/env python3
"""Resumable, partitioned ESA TAP fetch for the homeworld-sky layer.

Selects DR4 sources that may be naked-eye visible (m_k <= 6.5) from any
observer in scripts/homeworlds.py. The observer distance is computed in ADQL
from ra/dec/parallax (Cartesian); the cut is loose (raw parallax, magnitude
margin, S/N >= 4.5) and the builder applies the exact bias-corrected cut.
Writes only under builds/DR4Homeworlds/.
"""
from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

import fetch_dr4_stage as stage
import homeworlds

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "builds/DR4Homeworlds"
MARGIN_MAG = 0.75
MIN_PLX = 0.2  # 5 kpc: beyond that nothing in DR4 reaches m <= 6.5 at S/N >= 5
MIN_SNR = 4.5
EPS = "0.000001"


def distance2_pc(alias: str, observer_ly) -> str:
    """ADQL: squared distance (pc^2) from the observer, raw parallax, guarded division."""
    d = f"(1000/(ABS({alias}.parallax)+{EPS}))"
    ra, dec = f"RADIANS({alias}.ra)", f"RADIANS({alias}.dec)"
    axes = (f"{d}*COS({dec})*COS({ra})", f"{d}*COS({dec})*SIN({ra})", f"{d}*SIN({dec})")
    terms = []
    for axis, o_ly in zip(axes, observer_ly):
        o = f"{o_ly / homeworlds.LY_PER_PC:.4f}"
        terms.append(f"({axis}-({o}))*({axis}-({o}))")
    return "(" + "+".join(terms) + ")"


def visible(alias: str, observer_ly, limit: float, extinction: str = "g.ag") -> str:
    """ADQL: m_k = G - A_G + 2.5 log10(d_k^2 / d_sun^2) < limit (no extinction toward the observer).

    M_G0 = G - A_G - 5 log10(d_sun/10 pc) and m_k = M_G0 + 5 log10(d_k/10 pc). Until 0.6.2 the
    query used d_k^2/100 (dropping the d_sun term), so only the Sun clause ever matched."""
    if not any(observer_ly):
        return f"g.phot_g_mean_mag - {extinction} < {limit}"
    d_sun = f"(1000/(ABS({alias}.parallax)+{EPS}))"
    return (f"g.phot_g_mean_mag - {extinction} + 2.5*LOG10({distance2_pc(alias, observer_ly)}"
            f"/({d_sun}*{d_sun})+{EPS}) < {limit}")


def selection(alias: str) -> str:
    """Loose server cut: any observer, ag when present else 0 (as the NSS outer cut)."""
    limit = homeworlds.NAKED_EYE_LIMIT + MARGIN_MAG
    with_ag = " OR ".join(f"({visible(alias, pos, limit)})" for pos in homeworlds.expected_positions())
    no_ag = " OR ".join(f"({visible(alias, pos, limit, '0')})" for pos in homeworlds.expected_positions())
    return f"((g.ag IS NOT NULL AND ({with_ag})) OR (g.ag IS NULL AND ({no_ag})))"


GAIA_COLS = ("g.source_id, g.ra, g.dec, g.parallax, g.parallax_error, g.tentative_parallax_bias, g.pmra, "
             "g.pmdec, g.ruwe, g.astrometry_origin, g.unreliable_astrometry, g.phot_g_mean_mag, g.bp_rp, "
             "g.teff, g.ag")
NSS_COLS = ("n.source_id, n.solution_type, n.ra, n.dec, n.parallax, n.parallax_error, n.pmra, n.pmdec, "
            "g.tentative_parallax_bias, g.ruwe, g.astrometry_origin, g.unreliable_astrometry, "
            "g.phot_g_mean_mag, g.bp_rp, g.teff, g.ag")
NB_COLS = "nb.source_id, nb.dr3_source_id, nb.angular_distance, nb.probable_match"


def gaia_where() -> str:
    return (f"g.parallax >= {MIN_PLX} AND g.parallax_over_error >= {MIN_SNR} "
            f"AND g.unreliable_astrometry = 'false' AND " + selection("g"))


def nss_where() -> str:
    return (f"n.parallax >= {MIN_PLX} AND n.parallax_error > 0 AND n.parallax >= {MIN_SNR} * n.parallax_error "
            "AND g.parallax IS NULL AND " + selection("n"))


def configure() -> None:
    gs = "gaiadr4.gaia_source AS g"
    nss_join = "gaiadr4.{table} AS n JOIN " + gs + " ON g.source_id = n.source_id"
    queries = {
        "gaia": f"SELECT {GAIA_COLS} FROM {gs} WHERE {{range}} AND {gaia_where()}",
        "neighbourhood": (f"SELECT {NB_COLS} FROM gaiadr4.dr3_neighbourhood AS nb JOIN {gs} "
                          f"ON g.source_id = nb.source_id WHERE {{range}} AND {gaia_where()}"),
    }
    tables = {"acc": "nss_acceleration_astro", "orb": "nss_two_body_orbit", "mult": "nss_multiple_orbits"}
    for short, table in tables.items():
        join = nss_join.replace("{table}", table)
        queries[f"nss_{short}"] = f"SELECT {NSS_COLS} FROM {join} WHERE {{range}} AND {nss_where()}"
        if short != "mult":
            queries[f"neighbourhood_nss_{short}"] = (
                f"SELECT {NB_COLS} FROM gaiadr4.dr3_neighbourhood AS nb JOIN {join} "
                f"ON n.source_id = nb.source_id WHERE {{range}} AND {nss_where()}")
    stage.DATASETS.clear()
    stage.DATASETS.update(queries)
    stage.START_PARTS.clear()
    stage.START_PARTS.update({"gaia": 128, "neighbourhood": 128, "nss_acc": 16, "nss_orb": 16,
                              "nss_mult": 4, "neighbourhood_nss_acc": 16, "neighbourhood_nss_orb": 16})


class Fetcher(stage.Fetcher):
    def query(self, lo: int, hi: int) -> str:
        column = "n.source_id" if self.dataset.startswith(("nss_", "neighbourhood_nss")) else "g.source_id"
        return stage.DATASETS[self.dataset].format(range=f"{column} >= {lo} AND {column} < {hi}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("datasets", nargs="*")
    parser.add_argument("--stage", type=Path, default=OUT)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--print-query", help="print one dataset query and exit")
    parser.add_argument("--neighbour-ids", type=Path,
                        help="file with DR4 ids (one per line): fetch dr3_neighbourhood rows by id list")
    args = parser.parse_args()
    if args.neighbour_ids:
        # The neighbourhood join times out in dense fields (LMC); id lists stay small.
        ids = [line.strip() for line in args.neighbour_ids.read_text().split() if line.strip()]
        stage.LOOKUPS["neighbourhood_by_dr4"] = (
            "SELECT source_id, dr3_source_id, angular_distance, probable_match "
            "FROM gaiadr4.dr3_neighbourhood WHERE source_id IN ({ids})")
        sys.exit(0 if stage.lookup("neighbourhood_by_dr4", ids, args.stage, args.workers) else 1)
    configure()
    if args.print_query:
        print(stage.DATASETS[args.print_query].format(range="g.source_id >= 0 AND g.source_id < 1"))
        return
    status = {}
    for dataset in args.datasets or [d for d in stage.DATASETS if not d.startswith("neighbourhood")]:
        fetcher = Fetcher(dataset, args.stage)
        status[dataset] = fetcher.run(stage.START_PARTS[dataset], args.workers)
        print(dataset, "complete" if status[dataset] else "INCOMPLETE",
              sum(v["rows"] for v in fetcher.manifest.values()), "rows", flush=True)
    sys.exit(0 if all(status.values()) else 1)


if __name__ == "__main__":
    main()
