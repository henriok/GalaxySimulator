#!/usr/bin/env python3
"""Resumable, partitioned ESA TAP fetch for the sparse outer luminous field.

Outer field (docs/catalog-architecture.md sections 11 and 15): 100 pc < d <= 1400 pc,
unreliable_astrometry = false, parallax S/N >= 10 and an extinction-corrected
absolute magnitude cut that tapers brighter beyond 600 pc. The main fetch
(parallax >= 1.0 mas) goes to builds/DR4Outer/; --tail fetches the tapered tail
(0.70-1.0 mas, bright stars only) into builds/DR4OuterTail/. The server-side cut is deliberately loose (parallax
>= 1.0 mas, S/N >= 9.5, M_G0 < threshold + 0.25 with raw parallax) so the
builder can apply the exact bias-corrected cut locally. NSS and DR3
neighbourhood rows are fetched with a join restricted to the same selection,
so no id lists have to be shipped. Writes only under builds/DR4Outer*/.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import fetch_dr4_stage as stage

ROOT = Path(__file__).resolve().parents[1]
OUTER = ROOT / "builds/DR4Outer"
MARGIN_MAG = 0.25

# LOG10 is guarded with ABS: the TAP planner may evaluate it before the parallax filter.
CUT = ("g.parallax >= 1.0 AND g.parallax < 10.2 AND g.parallax_over_error >= 9.5 "
       "AND g.unreliable_astrometry = 'false' AND g.ag IS NOT NULL "
       "AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(g.parallax) + 0.000001) < {limit}")
CUT_NO_AG = ("g.parallax >= 1.0 AND g.parallax < 10.2 AND g.parallax_over_error >= 9.5 "
             "AND g.unreliable_astrometry = 'false' AND g.ag IS NULL "
             "AND g.phot_g_mean_mag + 5*LOG10(ABS(g.parallax) + 0.000001) < {limit}")
GAIA = ("SELECT g.source_id, g.ra, g.dec, g.parallax, g.parallax_error, g.tentative_parallax_bias, g.pmra, "
        "g.pmdec, g.ruwe, g.astrometry_origin, g.unreliable_astrometry, g.phot_g_mean_mag, g.bp_rp, g.teff, "
        "g.ag FROM gaiadr4.gaia_source AS g WHERE {range} AND (" + CUT + ")")
GAIA_NO_AG = GAIA.split(" WHERE ")[0] + " WHERE {range} AND (" + CUT_NO_AG + ")"
# Sources whose adopted astrometry is an NSS solution have NULL parallax in gaia_source,
# so the NSS cut uses the NSS parallax and carries the gaia_source photometry along.
NSS_CUT = ("n.parallax >= 1.0 AND n.parallax < 10.2 AND n.parallax >= 9.5 * n.parallax_error "
           "AND n.parallax_error > 0 AND ((g.ag IS NOT NULL "
           "AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(n.parallax) + 0.000001) < {limit}) OR (g.ag IS NULL "
           "AND g.phot_g_mean_mag + 5*LOG10(ABS(n.parallax) + 0.000001) < {limit}))")
NSS = ("SELECT n.source_id, n.solution_type, n.ra, n.dec, n.parallax, n.parallax_error, n.pmra, n.pmdec, "
       "g.tentative_parallax_bias, g.ruwe, g.astrometry_origin, g.unreliable_astrometry, g.phot_g_mean_mag, "
       "g.bp_rp, g.teff, g.ag FROM gaiadr4.{table} AS n JOIN gaiadr4.gaia_source AS g ON g.source_id = n.source_id "
       "WHERE {range} AND (" + NSS_CUT + ")")
NEIGHBOURS_NSS = ("SELECT nb.source_id, nb.dr3_source_id, nb.angular_distance, nb.probable_match "
                  "FROM gaiadr4.dr3_neighbourhood AS nb JOIN gaiadr4.{table} AS n ON n.source_id = nb.source_id "
                  "JOIN gaiadr4.gaia_source AS g ON g.source_id = n.source_id "
                  "WHERE {range} AND g.parallax IS NULL AND (" + NSS_CUT + ")")
NEIGHBOURS = ("SELECT nb.source_id, nb.dr3_source_id, nb.angular_distance, nb.probable_match "
              "FROM gaiadr4.dr3_neighbourhood AS nb JOIN gaiadr4.gaia_source AS g ON g.source_id = nb.source_id "
              "WHERE {range} AND (" + CUT + ")")


def configure(threshold: float) -> None:
    limit = round(threshold + 10.0 + MARGIN_MAG, 4)  # M_G0 = G - A_G + 5 log10(plx/100)
    stage.DATASETS.clear()
    stage.DATASETS.update({
        "gaia": GAIA.replace("{limit}", str(limit)),
        # Optional, not used by the builder: ag IS NULL forces full scans that exceed the TAP limit.
        "gaia_no_ag": GAIA_NO_AG.replace("{limit}", str(limit)),
        "nss_acc": NSS.replace("{table}", "nss_acceleration_astro").replace("{limit}", str(limit)),
        "nss_orb": NSS.replace("{table}", "nss_two_body_orbit").replace("{limit}", str(limit)),
        "nss_mult": NSS.replace("{table}", "nss_multiple_orbits").replace("{limit}", str(limit)),
        "neighbourhood": NEIGHBOURS.replace("{limit}", str(limit)),
        "neighbourhood_nss_acc": NEIGHBOURS_NSS.replace("{table}", "nss_acceleration_astro").replace("{limit}", str(limit)),
        "neighbourhood_nss_orb": NEIGHBOURS_NSS.replace("{table}", "nss_two_body_orbit").replace("{limit}", str(limit)),
    })
    stage.START_PARTS.clear()
    stage.START_PARTS.update({"gaia": 64, "gaia_no_ag": 8, "nss_acc": 16, "nss_orb": 16, "nss_mult": 4,
                              "neighbourhood": 64, "neighbourhood_nss_acc": 16, "neighbourhood_nss_orb": 16})


EXTENSION = ROOT / "builds/DR4OuterTail"
# Tapered tail beyond the main fetch (raw parallax >= 1.0 mas; docs section 15): raw parallax
# 0.70-1.0 mas (1000-1430 pc) in two slices, each asking only for stars brighter than the taper
# limit at the slice's NEAR edge + ~0.28 mag (bias margin). Taper limits
# (build_catalog_v2_full.taper_limit): -1.13 at 1000 pc, -1.54 at 1111 pc.
TAIL_SLICES = ((0.90, 1.0, -0.85), (0.70, 0.90, -1.25))


def tail_cut(plx: str, ag_term: str) -> str:
    """OR of the parallax slices; ag_term is the M_G0 expression without the limit."""
    return " OR ".join(f"({plx} >= {lo} AND {plx} < {hi} AND {ag_term} < {limit + 10.0})"
                       for lo, hi, limit in TAIL_SLICES)


def configure_tail() -> None:
    """Datasets of the outer tail; same tables and joins as the main outer fetch."""
    gaia_m = "g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(g.parallax) + 0.000001)"
    cut = ("g.parallax >= 0.70 AND g.parallax < 1.0 AND g.parallax_over_error >= 9.5 "
           "AND g.unreliable_astrometry = 'false' AND g.ag IS NOT NULL AND (" + tail_cut("g.parallax", gaia_m) + ")")
    nss_m_ag = "g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(n.parallax) + 0.000001)"
    nss_m_no = "g.phot_g_mean_mag + 5*LOG10(ABS(n.parallax) + 0.000001)"
    nss_cut = ("n.parallax >= 0.70 AND n.parallax < 1.0 AND n.parallax >= 9.5 * n.parallax_error "
               "AND n.parallax_error > 0 AND ((g.ag IS NOT NULL AND (" + tail_cut("n.parallax", nss_m_ag) + ")) "
               "OR (g.ag IS NULL AND (" + tail_cut("n.parallax", nss_m_no) + ")))")
    gaia = GAIA.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    nss = NSS.split(" WHERE ")[0] + " WHERE {range} AND (" + nss_cut + ")"
    nb_nss = NEIGHBOURS_NSS.split(" WHERE ")[0] + " WHERE {range} AND g.parallax IS NULL AND (" + nss_cut + ")"
    nb = NEIGHBOURS.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    stage.DATASETS.clear()
    stage.DATASETS.update({
        "gaia": gaia,
        "nss_acc": nss.replace("{table}", "nss_acceleration_astro"),
        "nss_orb": nss.replace("{table}", "nss_two_body_orbit"),
        "nss_mult": nss.replace("{table}", "nss_multiple_orbits"),
        "neighbourhood": nb,
        "neighbourhood_nss_acc": nb_nss.replace("{table}", "nss_acceleration_astro"),
        "neighbourhood_nss_orb": nb_nss.replace("{table}", "nss_two_body_orbit"),
    })
    stage.START_PARTS.clear()
    stage.START_PARTS.update({"gaia": 32, "nss_acc": 16, "nss_orb": 16, "nss_mult": 4,
                              "neighbourhood": 32, "neighbourhood_nss_acc": 16, "neighbourhood_nss_orb": 16})


OBSERVER_TAIL = ROOT / "builds/DR4OuterObservers"
# Observer tail (docs section 16): bright stars (M_G0 < +0.75, raw parallax) within
# OBSERVER_REACH_PC of a homeworld observer and raw parallax 0.50-1.0 mas, the part of the
# nearest-observer taper (end 800 pc from a homeworld) that the Sun-centred fetches miss.
OBSERVER_REACH_PC = 900.0  # 800 pc taper end + margin for the parallax bias (~6 % at 0.5 mas)
OBSERVER_PLX = (0.45, 1.0)


def observer_near(alias: str) -> str:
    """ADQL: within OBSERVER_REACH_PC of any homeworld observer (the Sun excluded)."""
    import fetch_dr4_homeworlds as hw
    import homeworlds
    reach2 = OBSERVER_REACH_PC ** 2
    return " OR ".join(f"{hw.distance2_pc(alias, pos)} < {reach2:.0f}"
                       for pos in homeworlds.expected_positions() if any(pos))


def configure_observers() -> None:
    """Datasets of the observer tail; same tables and joins as the main outer fetch."""
    lo, hi = OBSERVER_PLX
    limit = 10.75  # M_G0 < +0.75 with raw parallax
    cut = (f"g.parallax >= {lo} AND g.parallax < {hi} AND g.parallax_over_error >= 9.5 "
           "AND g.unreliable_astrometry = 'false' AND g.ag IS NOT NULL "
           f"AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(g.parallax) + 0.000001) < {limit} "
           f"AND ({observer_near('g')})")
    nss_cut = (f"n.parallax >= {lo} AND n.parallax < {hi} AND n.parallax >= 9.5 * n.parallax_error "
               "AND n.parallax_error > 0 AND ((g.ag IS NOT NULL "
               f"AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(n.parallax) + 0.000001) < {limit}) OR (g.ag IS NULL "
               f"AND g.phot_g_mean_mag + 5*LOG10(ABS(n.parallax) + 0.000001) < {limit})) "
               f"AND ({observer_near('n')})")
    gaia = GAIA.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    nss = NSS.split(" WHERE ")[0] + " WHERE {range} AND (" + nss_cut + ")"
    nb_nss = NEIGHBOURS_NSS.split(" WHERE ")[0] + " WHERE {range} AND g.parallax IS NULL AND (" + nss_cut + ")"
    nb = NEIGHBOURS.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    stage.DATASETS.clear()
    stage.DATASETS.update({
        "gaia": gaia,
        "nss_acc": nss.replace("{table}", "nss_acceleration_astro"),
        "nss_orb": nss.replace("{table}", "nss_two_body_orbit"),
        "nss_mult": nss.replace("{table}", "nss_multiple_orbits"),
        "neighbourhood": nb,
        "neighbourhood_nss_acc": nb_nss.replace("{table}", "nss_acceleration_astro"),
        "neighbourhood_nss_orb": nb_nss.replace("{table}", "nss_two_body_orbit"),
    })
    stage.START_PARTS.clear()
    stage.START_PARTS.update({"gaia": 64, "nss_acc": 16, "nss_orb": 16, "nss_mult": 4,
                              "neighbourhood": 64, "neighbourhood_nss_acc": 16, "neighbourhood_nss_orb": 16})


WIDE_TAIL = ROOT / "builds/DR4OuterWide"
# Wide observer sphere (docs section 17.3): a configured homeworld (homeworlds.WIDE_OBSERVERS, private)
# gets the Sun's 600 -> 1400 pc taper. The observer tail already holds M_G0 < +0.75 within 900 pc of
# it (0.45-1.0 mas); this adds 850-1500 pc, raw parallax 0.40-1.0 mas, M_G0 < taper limit at 850 pc
# (-0.55) + 0.25 margin.
WIDE_REACH_PC = (850.0, 1500.0)
WIDE_PLX = (0.40, 1.0)
WIDE_LIMIT = 9.85  # M_G0 < -0.15 with raw parallax (taper -0.42 at 850 pc + margin)


def configure_wide() -> None:
    """Datasets of the wide-observer sphere tail; same tables and joins as the main outer fetch."""
    import fetch_dr4_homeworlds as hw
    import homeworlds
    if not homeworlds.WIDE_OBSERVERS:
        raise SystemExit("No wide observers configured (private Koinon data missing)")
    positions = {k: p for k, *_, p in homeworlds.OBSERVERS}
    centres = [positions[k] for k in homeworlds.WIDE_OBSERVERS]
    lo, hi = WIDE_PLX
    near, far = WIDE_REACH_PC

    def shell(alias):
        parts = []
        for centre in centres:
            d2 = hw.distance2_pc(alias, centre)
            parts.append(f"({d2} >= {near ** 2:.0f} AND {d2} < {far ** 2:.0f})")
        return "(" + " OR ".join(parts) + ")"
    cut = (f"g.parallax >= {lo} AND g.parallax < {hi} AND g.parallax_over_error >= 9.5 "
           "AND g.unreliable_astrometry = 'false' AND g.ag IS NOT NULL "
           f"AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(g.parallax) + 0.000001) < {WIDE_LIMIT} AND {shell('g')}")
    nss_cut = (f"n.parallax >= {lo} AND n.parallax < {hi} AND n.parallax >= 9.5 * n.parallax_error "
               "AND n.parallax_error > 0 AND ((g.ag IS NOT NULL "
               f"AND g.phot_g_mean_mag - g.ag + 5*LOG10(ABS(n.parallax) + 0.000001) < {WIDE_LIMIT}) OR (g.ag IS NULL "
               f"AND g.phot_g_mean_mag + 5*LOG10(ABS(n.parallax) + 0.000001) < {WIDE_LIMIT})) AND {shell('n')}")
    gaia = GAIA.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    nss = NSS.split(" WHERE ")[0] + " WHERE {range} AND (" + nss_cut + ")"
    nb_nss = NEIGHBOURS_NSS.split(" WHERE ")[0] + " WHERE {range} AND g.parallax IS NULL AND (" + nss_cut + ")"
    nb = NEIGHBOURS.split(" WHERE ")[0] + " WHERE {range} AND (" + cut + ")"
    stage.DATASETS.clear()
    stage.DATASETS.update({
        "gaia": gaia,
        "nss_acc": nss.replace("{table}", "nss_acceleration_astro"),
        "nss_orb": nss.replace("{table}", "nss_two_body_orbit"),
        "nss_mult": nss.replace("{table}", "nss_multiple_orbits"),
        "neighbourhood": nb,
        "neighbourhood_nss_acc": nb_nss.replace("{table}", "nss_acceleration_astro"),
        "neighbourhood_nss_orb": nb_nss.replace("{table}", "nss_two_body_orbit"),
    })
    stage.START_PARTS.clear()
    stage.START_PARTS.update({"gaia": 64, "nss_acc": 16, "nss_orb": 16, "nss_mult": 4,
                              "neighbourhood": 64, "neighbourhood_nss_acc": 16, "neighbourhood_nss_orb": 16})


class Fetcher(stage.Fetcher):
    def query(self, lo: int, hi: int) -> str:
        column = "n.source_id" if self.dataset.startswith(("nss_", "neighbourhood_nss")) else "g.source_id"
        return stage.DATASETS[self.dataset].format(range=f"{column} >= {lo} AND {column} < {hi}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("datasets", nargs="*")
    parser.add_argument("--threshold", type=float, default=0.75, help="server-side cut (builder applies 0.5); keep >= builder threshold")
    parser.add_argument("--stage", type=Path, default=OUTER)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--tail", action="store_true",
                        help="fetch the tapered tail (0.70-1.0 mas) into builds/DR4OuterTail/")
    parser.add_argument("--observers", action="store_true",
                        help="fetch the observer tail (0.45-1.0 mas near homeworlds) into builds/DR4OuterObservers/")
    parser.add_argument("--wide", action="store_true",
                        help="fetch the wide-observer sphere tail (850-1500 pc) into builds/DR4OuterWide/")
    args = parser.parse_args()
    if args.wide:
        configure_wide()
        if args.stage == OUTER:
            args.stage = WIDE_TAIL
    elif args.observers:
        configure_observers()
        if args.stage == OUTER:
            args.stage = OBSERVER_TAIL
    elif args.tail:
        configure_tail()
        if args.stage == OUTER:
            args.stage = EXTENSION
    else:
        configure(args.threshold)
    status = {}
    for dataset in args.datasets or list(stage.DATASETS):
        fetcher = Fetcher(dataset, args.stage)
        status[dataset] = fetcher.run(stage.START_PARTS[dataset], args.workers)
        print(dataset, "complete" if status[dataset] else "INCOMPLETE",
              sum(v["rows"] for v in fetcher.manifest.values()), "rows", flush=True)
    sys.exit(0 if all(status.values()) else 1)


if __name__ == "__main__":
    main()
