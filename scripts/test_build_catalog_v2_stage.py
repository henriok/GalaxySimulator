#!/usr/bin/env python3
"""Offline tests for the <=100 pc staging build: bias correction, pairs, NSS, GCNS."""
import csv
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path

import build_catalog_v2_probe as rules
import build_catalog_v2_stage as stage

MAX = 6917529027641081856
GAIA_FIELDS = ["source_id", "ra", "dec", "parallax", "parallax_error", "tentative_parallax_bias", "pmra", "pmdec",
               "ruwe", "astrometry_origin", "unreliable_astrometry", "phot_g_mean_mag", "bp_rp", "teff"]


def put(base, dataset, rows, fields=None):
    folder = base / dataset
    folder.mkdir(parents=True)
    key = f"0_{MAX + 1}"
    with (folder / f"{key}.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields or list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    (folder / "manifest.json").write_text(json.dumps({key: {"rows": len(rows)}}))


def gaia(source_id, plx, err="0.05", bias="-0.06", origin="all_source_astrometry", unreliable="false", ra="10"):
    return {"source_id": source_id, "ra": ra, "dec": "20", "parallax": plx, "parallax_error": err,
            "tentative_parallax_bias": bias, "pmra": "", "pmdec": "", "ruwe": "1.0", "astrometry_origin": origin,
            "unreliable_astrometry": unreliable, "phot_g_mean_mag": "11", "bp_rp": "1.0", "teff": ""}


class BiasTests(unittest.TestCase):
    def test_sign_is_subtract(self):
        # ESA DR4: corrected = parallax - tentative_parallax_bias (bias is typically negative).
        self.assertAlmostEqual(rules.corrected_parallax(20.0, -0.06, "all_source_astrometry")[0], 20.06)
        self.assertEqual(rules.corrected_parallax(20.0, -0.06, "all_source_astrometry")[1], -0.06)

    def test_not_applied_twice_to_nearest_stars_dynamics(self):
        self.assertEqual(rules.corrected_parallax(316.5696, -0.0591, "nearest_stars_dynamics"), (316.5696, None))

    def test_missing_bias_leaves_raw(self):
        self.assertEqual(rules.corrected_parallax(20.0, None, "nss_acc"), (20.0, None))


class StageBuildTests(unittest.TestCase):
    def build(self, extra=None):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        base = Path(folder.name)
        rows_gaia = [gaia("100", "20.0"),                                   # plain, corrected
                     gaia("200", "", err="", origin="nss_two_body_orbit"),   # NSS-only astrometry
                     gaia("300", "12.0", unreliable="true"),                 # unreliable, no rescue
                     gaia("400", "50.0", ra="30"), gaia("401", "50.1", ra="30.001"),  # resolved pair
                     gaia("500", "10.0", err="5.0")]                         # low S/N -> GCNS
        put(base, "gaia", rows_gaia, GAIA_FIELDS)
        nss = {"source_id": "200", "solution_type": "Orbital", "ra": "11", "dec": "21", "parallax": "25.0",
               "parallax_error": "0.1", "pmra": "", "pmdec": ""}
        put(base, "nss_orb", [nss])
        for name in ("nss_acc", "nss_mult"):
            put(base, name, [], list(nss))
        put(base, "pairs", [{"source_id": "400", "source_id_secondary": "401", "solution_type": "ResolvedPairLinear",
                             "parallax": "50.05", "parallax_error": "0.05", "separation": "3600", "ra_primary": "30",
                             "dec_primary": "20", "ra_diff": "0.001", "dec_diff": "0", "pmra_primary": "",
                             "pmdec_primary": "", "pmra_diff": "", "pmdec_diff": "", "ra_barycentre": "",
                             "dec_barycentre": ""}])
        put(base, "gcns", [{"dr3_id": "500", "ra": "10", "dec": "20", "parallax": "10", "parallax_error": "5",
                            "dist_16": "0.08", "dist_50": "0.09", "dist_84": "0.1", "gcns_prob": "1",
                            "phot_g_mean_mag": "11"}])
        probe = base / "probe"
        probe.mkdir()
        report = stage.build(base, probe, base / "out", name_links=None)
        db = sqlite3.connect(base / "out/catalog.sqlite")
        self.addCleanup(db.close)
        return report, db

    def test_bias_stored_and_applied(self):
        _, db = self.build()
        raw, bias, used, method, note = db.execute(
            "SELECT parallax_raw_mas, parallax_bias_mas, parallax_used_mas, distance_method, bias_correction "
            "FROM objects WHERE gaia_dr4_id='100'").fetchone()
        self.assertEqual((raw, bias, method, note), (20.0, -0.06, "dr4_parallax", "lindegren2026_subtracted"))
        self.assertAlmostEqual(used, 20.06)

    def test_nss_pairs_gcns_and_rejections(self):
        report, db = self.build()
        methods = dict(db.execute("SELECT gaia_dr4_id, distance_method FROM objects"))
        self.assertEqual(methods["200"], "dr4_nss_parallax")
        self.assertNotIn("300", methods)
        self.assertEqual(methods["500"], "gcns_posterior")
        # Resolved pair: two separate objects linked in the pairs table, never merged.
        self.assertIn("400", methods)
        self.assertIn("401", methods)
        self.assertEqual(db.execute("SELECT primary_in_catalog, secondary_in_catalog FROM pairs").fetchone(), (1, 1))
        self.assertEqual(report["duplicate_gaia_dr4_id"], 0)
        self.assertEqual(report["rejected_unreliable"], 1)
        self.assertTrue(report["partitions_complete"]["gaia"])

    def test_pair_secondary_offset_is_plain_degrees(self):
        astro = stage.pair_astrometry([{"source_id": "1", "source_id_secondary": "2", "ra_primary": "359.9995",
                                        "dec_primary": "0", "ra_diff": "0.001", "dec_diff": "0.002",
                                        "parallax": "40", "parallax_error": "0.1"}])
        self.assertAlmostEqual(astro["2"][0], 0.0005, places=6)
        self.assertAlmostEqual(astro["2"][1], 0.002)

    def test_pair_only_low_snr_is_rejected(self):
        self.assertEqual(stage.pick_astrometry("9", None, {t: {} for t in stage.NSS_ORDER}, {},
                                               {"9": (1.0, 2.0, 10.0, 2.0)}), "pair_low_snr")


if __name__ == "__main__":
    unittest.main()
