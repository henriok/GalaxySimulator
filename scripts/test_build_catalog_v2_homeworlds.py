#!/usr/bin/env python3
"""Tests for the homeworld observers and the homeworld-sky selection."""
import math
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_catalog_v2_homeworlds as hw  # noqa: E402
import fetch_dr4_homeworlds as fetch  # noqa: E402
import homeworlds  # noqa: E402

# Fixture observers for the tests (invented positions, ICRS ly); the real ones are private.
OBS = {"sun": (0.0, 0.0, 0.0), "alpha": (-300.0, -1000.0, -500.0),
           "beta": (500.0, -2500.0, -2000.0), "gamma": (100.0, -800.0, 300.0)}


class ObserverTests(unittest.TestCase):
    def test_chart_conversion_is_a_rotation(self):
        # The chart origin maps to minus the Sun's chart position; lengths are preserved.
        got = homeworlds.chart_to_icrs(0, 0, 0, sun_chart=(1000.0, 0.0, 0.0))
        self.assertAlmostEqual(math.dist(got, (0, 0, 0)), 1000.0, places=6)
        self.assertEqual(homeworlds.chart_to_icrs(1000.0, 0, 0, sun_chart=(1000.0, 0.0, 0.0)), (0.0, 0.0, 0.0))

    def test_rotation_is_orthonormal(self):
        a = homeworlds.A_G
        for i in range(3):
            for j in range(3):
                dot = sum(a[i][k] * a[j][k] for k in range(3))
                self.assertAlmostEqual(dot, 1.0 if i == j else 0.0, places=9)

    def test_sun_is_always_an_observer(self):
        self.assertEqual(homeworlds.OBSERVERS[0][0], "sun")
        self.assertEqual(homeworlds.observers()["sun"], (0.0, 0.0, 0.0))


def candidate(ra, dec, plx, err, g, ag=0.0, bias=0.0):
    return {"ra": ra, "dec": dec, "raw": plx + bias, "err": err, "bias": bias, "used": plx,
            "origin": "gaia_source", "method": "dr4_parallax", "g": g, "ag": ag,
            "bp_rp": 1.0, "teff": 5000.0, "ruwe": 1.0}


def toward(observer_ly):
    """(ra, dec, distance_ly) of an observer seen from the Sun."""
    x, y, z = observer_ly
    d = math.sqrt(x * x + y * y + z * z)
    return math.degrees(math.atan2(y, x)) % 360, math.degrees(math.asin(z / d)), d


class SelectionTests(unittest.TestCase):
    def test_apparent_magnitude_formula(self):
        # M = 0 at 10 pc gives m = 0; at 100 pc m = 5.
        self.assertAlmostEqual(homeworlds.apparent_from(0.0, (10 * homeworlds.LY_PER_PC, 0, 0), (0, 0, 0)), 0.0)
        self.assertAlmostEqual(homeworlds.apparent_from(0.0, (100 * homeworlds.LY_PER_PC, 0, 0), (0, 0, 0)), 5.0)

    def test_faint_star_next_to_homeworld_is_visible_only_from_it(self):
        ra, dec, d = toward(OBS["alpha"])
        # A Sun-like star (M ~ 4.8) 20 ly beyond the homeworld along the line of sight.
        plx = 1000 / ((d + 20) / homeworlds.LY_PER_PC)
        g = 4.8 - 5 * math.log10(plx / 100)
        reason, mags, _ = hw.select_homeworld(candidate(ra, dec, plx, plx / 50, g), OBS)
        self.assertIsNone(reason)
        self.assertEqual(hw.visible_keys(mags), "alpha")
        self.assertAlmostEqual(mags["alpha"], 4.8 + 5 * math.log10(20 / homeworlds.LY_PER_PC / 10), places=3)

    def test_extinction_only_on_earth_line(self):
        ra, dec, d = toward(OBS["alpha"])
        plx = 1000 / ((d + 20) / homeworlds.LY_PER_PC)
        g = 4.8 - 5 * math.log10(plx / 100)
        _, plain, _ = hw.select_homeworld(candidate(ra, dec, plx, plx / 50, g), OBS)
        _, dusty, _ = hw.select_homeworld(candidate(ra, dec, plx, plx / 50, g + 2.0, ag=2.0), OBS)
        self.assertAlmostEqual(plain["alpha"], dusty["alpha"], places=6)

    def test_snr_threshold_and_not_visible(self):
        ra, dec, d = toward(OBS["beta"])
        plx = 1000 / ((d - 30) / homeworlds.LY_PER_PC)
        g = 0.0 - 5 * math.log10(plx / 100)
        reason, _, _ = hw.select_homeworld(candidate(ra, dec, plx, plx / 6, g), OBS)
        self.assertEqual(reason, "snr_below_10")
        reason, _, _ = hw.select_homeworld(candidate(ra, dec, plx, plx / 6, g), OBS, 5.0)
        self.assertIsNone(reason)
        reason, _, _ = hw.select_homeworld(candidate(0.0, 89.0, 1.0, 0.01, 18.0), OBS)
        self.assertEqual(reason, "not_naked_eye")

    def test_object_abs_mag_fallback(self):
        row = {"abs_g_mag": None, "phot_g_mean_mag": 5.0, "distance_pc": 100.0}
        self.assertAlmostEqual(hw.object_abs_mag(row), 0.0)
        self.assertEqual(hw.object_abs_mag({**row, "abs_g_mag": 1.5}), 1.5)


class QueryTests(unittest.TestCase):
    def test_server_cut_is_loose_and_balanced(self):
        fetch.configure()
        query = fetch.stage.DATASETS["gaia"]
        self.assertEqual(query.count("("), query.count(")"))
        self.assertIn("g.unreliable_astrometry = 'false'", query)
        self.assertIn(str(homeworlds.NAKED_EYE_LIMIT + fetch.MARGIN_MAG), query)
        self.assertNotIn("COALESCE", query)
        self.assertIn("g.parallax IS NULL", fetch.stage.DATASETS["nss_orb"])


class ServerClauseTest(unittest.TestCase):
    """The ADQL visibility clause must equal m_k = M_G0 + 5 log10(d_k/10 pc) (0.6.2 fix)."""

    @staticmethod
    def evaluate(clause, star):
        expr = clause.rsplit(" < ", 1)[0]
        env = {"COS": math.cos, "SIN": math.sin, "RADIANS": math.radians, "LOG10": math.log10, "ABS": abs,
               "g": type("Row", (), star)}
        return eval(expr, env)  # noqa: S307 - test-only, generated ADQL subset

    def test_remote_observer_matches_python_magnitude(self):
        # DR4 5957574841738878848, 1058 pc from the Sun, seen from a fixture observer about 250 pc away.
        star = {"ra": 265.97600888090454, "dec": -41.326283059778824, "parallax": 0.9455137720198451,
                "phot_g_mean_mag": 9.339121, "ag": 0.5553}
        observer = OBS["beta"]
        server = self.evaluate(fetch.visible("g", observer, 7.25), star)
        d = 1000 / star["parallax"]
        abs_mag = star["phot_g_mean_mag"] - star["ag"] - 5 * math.log10(d / 10)
        position = tuple(v * homeworlds.LY_PER_PC for v in (
            d * math.cos(math.radians(star["dec"])) * math.cos(math.radians(star["ra"])),
            d * math.cos(math.radians(star["dec"])) * math.sin(math.radians(star["ra"])),
            d * math.sin(math.radians(star["dec"]))))
        expected = homeworlds.apparent_from(abs_mag, position, observer)
        self.assertAlmostEqual(server, expected, places=3)
        self.assertLess(server, 6.5)


if __name__ == "__main__":
    unittest.main()
