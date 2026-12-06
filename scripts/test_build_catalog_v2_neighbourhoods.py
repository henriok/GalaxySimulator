#!/usr/bin/env python3
"""Tests for the homeworld-neighbourhood spheres (fetch cones and exact selection)."""
import math
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_catalog_v2_neighbourhoods as nb  # noqa: E402
import build_catalog_v2_probe as rules  # noqa: E402
import fetch_dr4_neighbourhoods as fetch  # noqa: E402
import homeworlds  # noqa: E402

NIVA = next(pos for key, _, _, pos in homeworlds.OBSERVERS if key == "niva")


def row_at(position_ly, snr=20.0, g=15.0, bias=0.0):
    x, y, z = position_ly
    d = math.hypot(x, y, z)
    plx = 1000 / (d / rules.LY_PER_PC)
    return {"source_id": "1", "ra": str(math.degrees(math.atan2(y, x)) % 360),
            "dec": str(math.degrees(math.asin(z / d))), "parallax": str(plx + bias),
            "parallax_error": str(plx / snr), "tentative_parallax_bias": str(bias),
            "astrometry_origin": "gaia_source", "unreliable_astrometry": "false",
            "phot_g_mean_mag": str(g), "ag": "0.5", "bp_rp": "1.2", "teff": "4500", "ruwe": "1.0"}


class ConeTests(unittest.TestCase):
    def test_cone_covers_sphere(self):
        ra, dec, angle, lo, hi = fetch.cone(NIVA, 50)
        d_pc = math.hypot(*NIVA) / rules.LY_PER_PC
        self.assertLess(lo, 1000 / (d_pc + 50 / rules.LY_PER_PC))
        self.assertGreater(hi, 1000 / (d_pc - 50 / rules.LY_PER_PC))
        self.assertGreater(angle, math.degrees(math.asin(50 / math.hypot(*NIVA))))
        self.assertAlmostEqual(ra, 266.405, places=2)
        self.assertAlmostEqual(dec, -28.936, places=2)


class SelectionTests(unittest.TestCase):
    centres = {"niva": NIVA}

    def test_inside_sphere_is_kept(self):
        offset = (NIVA[0] + 20, NIVA[1], NIVA[2])
        reason, c, position, key = nb.select(row_at(offset), self.centres)
        self.assertIsNone(reason)
        self.assertEqual(key, "niva")
        self.assertLess(math.dist(position, offset), 0.01)

    def test_outside_sphere_and_low_snr_rejected(self):
        far = (NIVA[0] * 1.1, NIVA[1] * 1.1, NIVA[2] * 1.1)
        self.assertEqual(nb.select(row_at(far), self.centres)[0], "outside_spheres")
        self.assertEqual(nb.select(row_at(NIVA, snr=4), self.centres)[0], "snr_below_min")

    def test_bias_correction_applied(self):
        # Raw parallax includes the bias; the corrected position must be the true one.
        reason, c, position, _ = nb.select(row_at(NIVA, bias=0.02), self.centres)
        self.assertIsNone(reason)
        self.assertLess(math.dist(position, NIVA), 0.5)


if __name__ == "__main__":
    unittest.main()
