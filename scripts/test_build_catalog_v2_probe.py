#!/usr/bin/env python3
"""Offline tests for the DR4 + GCNS identity and distance rules."""
import csv
import sqlite3
import tempfile
import unittest
from pathlib import Path

import build_catalog_v2_probe as probe


def write(path, rows):
    with path.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


class RuleTests(unittest.TestCase):
    def test_identity_rules_never_guess(self):
        neighbours = {"2": [{"dr4_id": "20", "probable_match": "true"}],
                      "3": [{"dr4_id": "30", "probable_match": "true"}, {"dr4_id": "31", "probable_match": "true"}],
                      "4": [{"dr4_id": "40", "probable_match": "false"}]}
        self.assertEqual(probe.resolve_dr3("1", {"1"}, neighbours), ("1", "same_source_id"))
        self.assertEqual(probe.resolve_dr3("2", set(), neighbours), ("20", "unique_probable_neighbour"))
        self.assertEqual(probe.resolve_dr3("3", set(), neighbours), (None, "unresolved_multiple"))
        self.assertEqual(probe.resolve_dr3("4", set(), neighbours), (None, "unresolved_none"))

    def test_distance_priority(self):
        dynamics = {"1": {"distance_pc": "1.3", "distance_pc_error": "0.01"}}
        self.assertEqual(probe.choose_distance("1", (500.0, 1.0, "dr4_parallax"), dynamics, None)[3], "dr4_nearest_dynamics")
        self.assertEqual(probe.choose_distance("2", (100.0, 1.0, "dr4_parallax"), {}, (9.0, 8.0, 10.0))[3], "dr4_parallax")
        self.assertEqual(probe.choose_distance("2", (100.0, 50.0, "dr4_parallax"), {}, (9.0, 8.0, 10.0))[3:], ("gcns_posterior", "medium"))
        self.assertEqual(probe.choose_distance("2", (100.0, 15.0, "dr4_parallax"), {}, None)[4], "low")
        self.assertIsNone(probe.choose_distance("2", (100.0, 50.0, "dr4_parallax"), {}, None))

    def test_best_dynamics_lowest_chi2(self):
        rows = [{"source_id": "1", "chi2": "20914", "distance_pc": "2.57"},
                {"source_id": "1", "chi2": "23.1", "distance_pc": "2.627"}]
        self.assertEqual(probe.best_dynamics(rows)["1"]["distance_pc"], "2.627")

    def test_build_keeps_ids_exact_and_honours_dynamics_over_flag(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            big = "5853498713190525696"
            gaia = {"source_id": big, "ra": "217.4", "dec": "-62.7", "ref_epoch": "2017.5", "parallax": "768",
                    "parallax_error": "0.02", "parallax_over_error": "38000", "tentative_parallax_bias": "",
                    "pmra": "", "pmdec": "", "ruwe": "1.0", "unreliable_astrometry": "true",
                    "astrometry_origin": "all_source_astrometry", "astrometric_params": "95",
                    "phot_g_mean_mag": "9.0", "bp_rp": "3.8", "teff": ""}
            write(base / "gcns10_dr4.csv", [gaia])
            write(base / "nsd_full.csv", [{"source_id": big, "dr3_source_id": big, "hip": "70890", "simbad": "alf Cen C",
                                           "common_name": "Proxima Cen", "gliese": "", "chi2": "2.27", "distance_pc": "1.3019",
                                           "distance_pc_error": "0.00002", "ra": "217.4", "dec": "-62.7", "g_mag": "9.0"}])
            write(base / "gcns10.csv", [{"dr3_id": big, "dist_16": "0.0013", "dist_50": "0.0013", "dist_84": "0.0013"}])
            write(base / "gcns10_nb.csv", [{"dr3_source_id": big, "dr4_id": big, "probable_match": "true"}])
            report = probe.build(base, base / "out")
            self.assertEqual(report["objects"], 1)
            with sqlite3.connect(base / "out/catalog.sqlite") as db:
                stored, method = db.execute("SELECT gaia_dr4_id, distance_method FROM objects").fetchone()
                aliases = {row[0] for row in db.execute("SELECT value FROM identifiers")}
            self.assertEqual(stored, big)
            self.assertEqual(method, "dr4_nearest_dynamics")
            self.assertIn("HIP 70890", aliases)


if __name__ == "__main__":
    unittest.main()
