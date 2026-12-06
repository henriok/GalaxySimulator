#!/usr/bin/env python3
"""Resumable, partitioned ESA TAP fetch for the sparse outer luminous field.

Outer field (docs/catalog-architecture.md section 11): 100 pc < d <= ~920 pc,
unreliable_astrometry = false, parallax S/N >= 10 and an extinction-corrected
absolute magnitude cut. The server-side cut is deliberately loose (parallax
>= 1.0 mas, S/N >= 9.5, M_G0 < threshold + 0.25 with raw parallax) so the
builder can apply the exact bias-corrected cut locally. NSS and DR3
neighbourhood rows are fetched with a join restricted to the same selection,
so no id lists have to be shipped. Writes only under builds/DR4Outer/.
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
    args = parser.parse_args()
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
