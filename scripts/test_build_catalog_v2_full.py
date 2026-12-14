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
        far = full.outer_candidate(gaia_row(parallax="0.7", parallax_error="0.01", tentative_parallax_bias="0.0"))
        self.assertEqual(full.select_outer(far, 0.75), "outside_shell")
        faint = full.outer_candidate(gaia_row(phot_g_mean_mag="10.0"))
        self.assertEqual(full.select_outer(faint, 0.75), "fainter_than_threshold")
        bright = full.outer_candidate(gaia_row(phot_g_mean_mag="8.0"))
        self.assertIsNone(full.select_outer(bright, 0.75))

    def test_unreliable_rejected(self):
        self.assertIsNone(full.outer_candidate(gaia_row(unreliable_astrometry="true")))

    def test_taper_fraction_is_smooth_and_bounded(self):
        self.assertEqual(full.taper_fraction(300), 0.0)
        self.assertEqual(full.taper_fraction(full.TAPER_START_PC), 0.0)
        self.assertAlmostEqual(full.taper_fraction(full.OUTER_PC), 1.0)
        self.assertIsNone(full.taper_fraction(full.OUTER_PC + 1))
        mid = math.sqrt(full.TAPER_START_PC * full.OUTER_PC)  # x = 0.5 -> smoothstep 0.5
        self.assertAlmostEqual(full.taper_fraction(mid), 0.5)
        values = [full.taper_fraction(pc) for pc in range(600, 1401, 10)]
        self.assertEqual(values, sorted(values))
        # Smoothstep: zero slope at both ends (no kink where the taper starts)
        self.assertLess(full.taper_fraction(full.TAPER_START_PC * 1.01), 0.001)

    def test_taper_limit_runs_from_threshold_to_end_limit(self):
        self.assertEqual(full.taper_limit(500), full.THRESHOLD)
        self.assertAlmostEqual(full.taper_limit(full.OUTER_PC), full.TAPER_END_LIMIT)
        self.assertAlmostEqual(full.taper_limit(1000), 0.5 - 2.5 * full.taper_fraction(1000))
        self.assertIsNone(full.taper_limit(2000))

    def test_tail_fetch_margin_covers_taper(self):
        # Each tail slice (cut on RAW parallax) must contain everything the taper can keep in it.
        # DR4 bias is -0.04...-0.08 mas at these distances, so corrected = raw + b; the raw-parallax
        # M_G0 is brighter than the corrected one by 5 log10((raw + b)/raw).
        import fetch_dr4_outer as fetch
        for lo, hi, limit in fetch.TAIL_SLICES:
            for raw in (lo, (lo + hi) / 2, hi):
                for b in (0.03, 0.05, 0.08):
                    need = full.taper_limit(1000 / (raw + b)) - 5 * math.log10((raw + b) / raw)
                    self.assertGreaterEqual(limit, need + 0.05, (lo, hi, raw, b))

    def test_keep_hash_is_deterministic_and_uniform(self):
        self.assertEqual(full.keep_hash("4472832130942575872"), full.keep_hash(4472832130942575872))
        values = [full.keep_hash(i) for i in range(20000)]
        self.assertTrue(all(0 <= v < 1 for v in values))
        self.assertAlmostEqual(sum(values) / len(values), 0.5, delta=0.01)
        self.assertAlmostEqual(sum(v < 0.25 for v in values) / len(values), 0.25, delta=0.01)

    def test_taper_keeps_probability(self):
        self.assertTrue(all(full.taper_keeps(i, 550) for i in range(1000)))
        self.assertFalse(any(full.taper_keeps(i, full.OUTER_PC + 1) for i in range(1000)))
        s = full.taper_fraction(1000)
        kept = sum(full.taper_keeps(i, 1000) for i in range(20000)) / 20000
        self.assertAlmostEqual(kept, 1 - s, delta=0.015)

    def test_named_and_naked_eye_bypass_taper(self):
        c = {"g": 6.0, "ag": 0.0, "used": 1.0, "ra": 10.0, "dec": 20.0}
        self.assertEqual(full.protection("7", c, frozenset({"7"})), "named")
        self.assertEqual(full.protection("8", c), "naked_eye")
        faint = dict(c, g=8.0)  # M_G0 = -2 at 1 kpc
        self.assertIsNone(full.protection("8", faint, observers={"far": (1e6, 0.0, 0.0)}))
        position = full.rules.cartesian(10.0, 20.0, 1000 * full.rules.LY_PER_PC)
        near = {"home": tuple(p * 0.9 for p in position)}  # 100 pc away -> m = 3
        self.assertEqual(full.protection("8", faint, observers=near), "naked_eye_observer")

    def test_select_outer_taper(self):
        # 1000 pc (corrected parallax 1.0): limit ~ -0.80 -> M_G0 -0.5 rejected, -1.5 kept unless thinned
        def at_kpc(m_g0):
            g = m_g0 + 10.0 + 0.5  # distance modulus 10 at 1 kpc, ag 0.5
            return full.outer_candidate(gaia_row(parallax="1.0", parallax_error="0.02",
                                                 tentative_parallax_bias="0.0", phot_g_mean_mag=str(g)))
        self.assertEqual(full.select_outer(at_kpc(-0.5), 0.5), "fainter_than_taper")
        self.assertIsNone(full.select_outer(at_kpc(-1.5), 0.5))  # no source_id: magnitude part only
        s = full.taper_fraction(1000)
        ids = range(4000)
        reasons = [full.select_outer(at_kpc(-1.5), 0.5, source_id=i) for i in ids]
        self.assertTrue(set(reasons) <= {None, "taper_thinned"})
        self.assertAlmostEqual(reasons.count(None) / len(ids), 1 - s, delta=0.03)
        # Inside the taper start the base rule applies unchanged
        inside = full.outer_candidate(gaia_row(phot_g_mean_mag="10.0"))
        self.assertEqual(full.select_outer(inside, 0.5, source_id=1), "fainter_than_threshold")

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


class NearestObserverTaperTests(unittest.TestCase):
    """v0.6.2: the taper uses the nearest of the Sun (600-1400 pc) and the homeworlds (200-800 pc)."""
    TAL = (170.0, -850.0, -680.0)  # fixture homeworld, ICRS pc (invented)

    def test_sun_only_unchanged(self):
        for pc in (500, 900, 1300):
            self.assertEqual(full.observer_fraction(pc, (pc, 0, 0), ()), full.taper_fraction(pc))
        self.assertIsNone(full.observer_fraction(1500, (1500, 0, 0), ()))

    def test_minimum_over_observers(self):
        beyond = tuple(v * 1.4 for v in self.TAL)  # ~1428 pc from the Sun, ~400 pc beyond the homeworld
        s = full.observer_fraction(math.dist(beyond, (0, 0, 0)), beyond, (self.TAL,))
        expected = full.taper_fraction(math.dist(beyond, self.TAL), 200, 800)
        self.assertAlmostEqual(s, expected)
        self.assertTrue(0 < s < 1)
        self.assertEqual(full.observer_fraction(math.dist(self.TAL, (0, 0, 0)), self.TAL, (self.TAL,)), 0.0)

    def test_fades_continuously_beyond_homeworld(self):
        unit = tuple(v / math.dist(self.TAL, (0, 0, 0)) for v in self.TAL)
        previous = 0.0
        home = math.dist(self.TAL, (0, 0, 0))
        for d in range(int(home), int(home) + 880, 20):
            p = tuple(u * d for u in unit)
            s = full.observer_fraction(d, p, (self.TAL,))
            s = 1.0 if s is None else s
            self.assertGreaterEqual(s + 1e-12, previous)
            self.assertLess(s - previous, 0.08)  # no jump
            previous = s
        self.assertEqual(previous, 1.0)

    def test_select_outer_keeps_bright_star_beyond_homeworld(self):
        # Star 1428 pc from the Sun behind the homeworld: rejected by the Sun-only taper, kept near it.
        beyond = tuple(v * 1.4 for v in self.TAL)
        d = math.dist(beyond, (0, 0, 0))
        ra = math.degrees(math.atan2(beyond[1], beyond[0])) % 360
        dec = math.degrees(math.asin(beyond[2] / d))
        c = {"ra": ra, "dec": dec, "used": 1000 / d, "err": 0.01, "g": 5 * math.log10(d / 10) - 3.0, "ag": 0.0}
        self.assertEqual(full.select_outer(c, 0.5), "outside_shell")
        s = full.observer_fraction(d, beyond, (self.TAL,))
        self.assertIsNone(full.select_outer(c, 0.5, observers_pc=(self.TAL,)))
        sid = next(i for i in range(1, 10000) if full.keep_hash(i) >= s)
        self.assertIsNone(full.select_outer(c, 0.5, source_id=sid, observers_pc=(self.TAL,)))


if __name__ == "__main__":
    unittest.main()
