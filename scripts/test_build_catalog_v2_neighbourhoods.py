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

HOME = (-300.0, -1000.0, -500.0)  # fixture homeworld (invented), ICRS ly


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
        ra, dec, angle, lo, hi = fetch.cone(HOME, 50)
        d_pc = math.hypot(*HOME) / rules.LY_PER_PC
        self.assertLess(lo, 1000 / (d_pc + 50 / rules.LY_PER_PC))
        self.assertGreater(hi, 1000 / (d_pc - 50 / rules.LY_PER_PC))
        self.assertGreater(angle, math.degrees(math.asin(50 / math.hypot(*HOME))))
        d = math.hypot(*HOME)
        self.assertAlmostEqual(ra, math.degrees(math.atan2(HOME[1], HOME[0])) % 360, places=2)
        self.assertAlmostEqual(dec, math.degrees(math.asin(HOME[2] / d)), places=2)

    def test_shells_cover_taper(self):
        plan = fetch.shells(150, 20)
        self.assertEqual(plan[0], (40.0, None))
        self.assertEqual(plan[-1][0], 150)
        # Each sphere's server cut is at least as loose as the taper anywhere outside its inner radius.
        for (inner, _), (outer, limit) in zip(plan, plan[1:]):
            self.assertGreaterEqual(limit, fetch.taper_limit(inner, 20, 150))
        self.assertIn("ag IS NULL AND phot_g_mean_mag + 5", fetch.query(fetch.cone(HOME, 60), limit=11.0))


class TaperTests(unittest.TestCase):
    def test_limits_fade_to_outer_field_rule(self):
        self.assertEqual(nb.limits(10, 20, 150), (16.0, 5.0))
        self.assertEqual(nb.limits(20, 20, 150), (16.0, 5.0))
        mag, snr = nb.limits(150, 20, 150)
        self.assertAlmostEqual(mag, 0.5)
        self.assertAlmostEqual(snr, 10.0)
        self.assertIsNone(nb.limits(150.1, 20, 150))
        # Logarithmic: halfway in log distance is halfway in magnitude.
        self.assertAlmostEqual(nb.limits(math.sqrt(20 * 150), 20, 150)[0], 8.25)
        values = [nb.limits(d, 20, 150)[0] for d in range(20, 151, 5)]
        self.assertEqual(values, sorted(values, reverse=True))

    def test_defaults_match_earth_core(self):
        # Same radii as the Sun's "Jämn täthet" core at the default slider value: 30 ly full, 100 pc edge.
        self.assertEqual(nb.FULL_LY, 30.0)
        self.assertAlmostEqual(nb.RADIUS_LY, 326.156)
        self.assertEqual(nb.limits(30), (16.0, 5.0))
        self.assertAlmostEqual(nb.limits(326.156)[0], 0.5)
        plan = fetch.shells()
        self.assertEqual(plan[-1][0], nb.RADIUS_LY)
        for (inner, _), (outer, limit) in zip(plan, plan[1:]):
            if limit is not None:
                self.assertGreaterEqual(limit, fetch.taper_limit(inner))

    def test_profile_shells(self):
        shells = nb.profile([1, 5, 15, 149.9, 200], 150)
        self.assertEqual(len(shells), 15)
        self.assertEqual(shells[0]["stars"], 2)
        self.assertEqual(shells[-1]["stars"], 1)


class SelectionTests(unittest.TestCase):
    centres = {"alpha": HOME}

    def test_inside_full_radius_keeps_faint_star(self):
        offset = (HOME[0] + 10, HOME[1], HOME[2])
        reason, c, position, key, distance = nb.select(row_at(offset, g=18.5, snr=6), self.centres)
        self.assertIsNone(reason)
        self.assertEqual(key, "alpha")
        self.assertLess(abs(distance - 10), 0.01)
        self.assertLess(math.dist(position, offset), 0.01)

    def test_taper_rejects_faint_star_far_out(self):
        far = (HOME[0] + 250, HOME[1], HOME[2])
        # G = 15 at ~1260 ly gives M_G0 ~ +5, fainter than the ~2.2 limit at 250 ly (30 -> 326 ly taper).
        self.assertEqual(nb.select(row_at(far), self.centres)[0], "fainter_than_taper")
        self.assertIsNone(nb.select(row_at(far, g=9.0), self.centres)[0])
        self.assertEqual(nb.select(row_at(far, g=9.0, snr=7), self.centres)[0], "snr_below_taper")

    def test_nearest_homeworld_wins(self):
        other = (HOME[0] + 100, HOME[1], HOME[2])
        point = (HOME[0] + 90, HOME[1], HOME[2])
        reason, _, _, key, distance = nb.select(row_at(point, g=18.5, snr=20), {"alpha": HOME, "other": other})
        self.assertIsNone(reason)
        self.assertEqual(key, "other")
        self.assertLess(abs(distance - 10), 0.05)

    def test_outside_and_low_snr_rejected(self):
        far = (HOME[0] * 1.4, HOME[1] * 1.4, HOME[2] * 1.4)
        self.assertEqual(nb.select(row_at(far), self.centres)[0], "outside_bubbles")
        self.assertEqual(nb.select(row_at(HOME, snr=4), self.centres)[0], "snr_below_taper")

    def test_bias_correction_applied(self):
        # Raw parallax includes the bias; the corrected position must be the true one.
        reason, c, position, _, _ = nb.select(row_at(HOME, bias=0.02), self.centres)
        self.assertIsNone(reason)
        self.assertLess(math.dist(position, HOME), 0.5)


if __name__ == "__main__":
    unittest.main()
