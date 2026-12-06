#!/usr/bin/env python3
"""Tests for the outer luminous layer selection (build_catalog_v2_full)."""
import math
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_catalog_v2_full as full  # noqa: E402


def gaia_row(**overrides):
    row = {"source_id": "1", "ra": "10", "dec": "20", "parallax": "2.0", "parallax_error": "0.05",
           "tentative_parallax_bias": "-0.05", "astrometry_origin": "all_source_astrometry",
           "unreliable_astrometry": "false", "phot_g_mean_mag": "8.0", "ag": "0.5", "bp_rp": "1.0",
           "teff": "", "ruwe": "1.0"}
    row.update(overrides)
    return row


class OuterSelectionTests(unittest.TestCase):
    def test_absolute_magnitude_with_extinction(self):
        # d = 500 pc -> distance modulus 8.495; M_G0 = 8 - 8.495 - 0.5
        self.assertAlmostEqual(full.absolute_g(8.0, 2.0, 0.5), 8.0 - 5 * math.log10(50) - 0.5)
        self.assertAlmostEqual(full.absolute_g(8.0, 2.0, None), 8.0 - 5 * math.log10(50))

    def test_bias_corrected_parallax_is_used(self):
        c = full.outer_candidate(gaia_row())
        self.assertAlmostEqual(c["used"], 2.05)
        self.assertEqual(c["method"], "dr4_parallax")

    def test_cut_uses_corrected_snr(self):
        # raw S/N 9.8 -> corrected (1.0+0.05)/0.1 = 10.5 passes; raw 0.9 -> 9.5 fails
        ok = full.outer_candidate(gaia_row(parallax="1.4", parallax_error="0.14", phot_g_mean_mag="5"))
        self.assertIsNone(full.select_outer(ok, 0.75))
        bad = full.outer_candidate(gaia_row(parallax="1.2", parallax_error="0.13", phot_g_mean_mag="5"))
        self.assertEqual(full.select_outer(bad, 0.75), "snr_below_10")

    def test_shell_and_threshold(self):
        near = full.outer_candidate(gaia_row(parallax="10.5", phot_g_mean_mag="0"))
        self.assertEqual(full.select_outer(near, 0.75), "outside_shell")
        far = full.outer_candidate(gaia_row(parallax="1.0", parallax_error="0.01", tentative_parallax_bias="0.0"))
        self.assertEqual(full.select_outer(far, 0.75), "outside_shell")
        faint = full.outer_candidate(gaia_row(phot_g_mean_mag="10.0"))
        self.assertEqual(full.select_outer(faint, 0.75), "fainter_than_threshold")
        bright = full.outer_candidate(gaia_row(phot_g_mean_mag="8.0"))
        self.assertIsNone(full.select_outer(bright, 0.75))

    def test_unreliable_rejected(self):
        self.assertIsNone(full.outer_candidate(gaia_row(unreliable_astrometry="true")))

    def test_nss_fallback_when_gaia_parallax_null(self):
        row = gaia_row(parallax="", parallax_error="", astrometry_origin="nss_two_body_orbit")
        nss = dict(row, parallax="3.0", parallax_error="0.02", ra="11", dec="21")
        c = full.outer_candidate(None, nss)
        self.assertEqual(c["method"], "dr4_nss_parallax")
        self.assertAlmostEqual(c["used"], 3.05)
        self.assertEqual(c["ra"], 11.0)

    def test_dr3_rule(self):
        rows = [{"dr3_source_id": "5", "probable_match": "true"}, {"dr3_source_id": "6", "probable_match": "false"}]
        self.assertEqual(full.dr3_for("9", rows), ("5", "unique_probable_neighbour"))
        self.assertEqual(full.dr3_for("6", rows), ("6", "same_source_id"))
        rows.append({"dr3_source_id": "7", "probable_match": "true"})
        self.assertEqual(full.dr3_for("9", rows)[0], None)


if __name__ == "__main__":
    unittest.main()
