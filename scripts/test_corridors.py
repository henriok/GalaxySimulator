#!/usr/bin/env python3
"""Tests for the trade corridors and the baked core thinning (docs section 17)."""
import math
import unittest

import build_catalog_v2_corridors as build
import build_catalog_v2_full as full
import corridors

# Fixture observers for the tests (invented positions, ICRS ly); the real ones are private.
POS = {"sun": (0.0, 0.0, 0.0), "alpha": (-300.0, -1000.0, -500.0),
           "beta": (500.0, -2500.0, -2000.0), "gamma": (100.0, -800.0, 300.0)}
LANES = (("sun", "alpha", 1.0), ("gamma", "alpha", 1.0), ("beta", "alpha", 1.0), ("gamma", "sun", 0.5))


class SegmentDistanceTests(unittest.TestCase):
    def test_perpendicular_and_capsule_ends(self):
        a, b = (0, 0, 0), (100, 0, 0)
        self.assertEqual(corridors.segment_distance((50, 30, 0), a, b), (30.0, 0.5))
        d, f = corridors.segment_distance((-40, 30, 0), a, b)
        self.assertAlmostEqual(d, 50.0)
        self.assertEqual(f, 0.0)
        d, f = corridors.segment_distance((130, 0, 40), a, b)
        self.assertAlmostEqual(d, 50.0)
        self.assertEqual(f, 1.0)

    def test_axis_of_real_lane_is_zero(self):
        mid = tuple((s + n) / 2 for s, n in zip(POS["sun"], POS["alpha"]))
        s, lane = corridors.lane_fraction(mid, LANES, POS)
        self.assertEqual(s, 0.0)
        self.assertEqual(lane, "sun-alpha")


class WidthTests(unittest.TestCase):
    def test_modulation_bounded_and_smooth(self):
        for lane in LANES:
            values = [corridors.width(lane, i / 200) for i in range(201)]
            base = corridors.SIGMA_LY * lane[2]
            amp = sum(a for a, _ in corridors.WAVES)
            self.assertTrue(all(base * (1 - amp) - 1e-9 <= w <= base * (1 + amp) + 1e-9 for w in values))
            self.assertGreater(max(values) - min(values), 0.1 * base)  # really varies
            steps = [abs(x - y) for x, y in zip(values, values[1:])]
            self.assertLess(max(steps), 0.05 * base)  # no jumps

    def test_lanes_differ_and_half_lane_is_narrower(self):
        full_lane, half = LANES[0], LANES[3]
        self.assertEqual(half[2], 0.5)
        self.assertNotAlmostEqual(corridors.width(LANES[0], 0.3), corridors.width(LANES[1], 0.3))
        mean = lambda lane: sum(corridors.width(lane, i / 50) for i in range(51)) / 51
        self.assertLess(mean(half), 0.7 * mean(full_lane))


class CrossProfileTests(unittest.TestCase):
    def test_limits_fade_to_outer_rule(self):
        self.assertEqual(corridors.limits(0.0), (16.0, 5.0))
        self.assertEqual(corridors.limits(1.0), (0.5, 10.0))

    def test_profile_is_monotonic_without_flat_core_or_edge(self):
        lane = LANES[0]
        a, b = POS["sun"], POS["alpha"]
        mid = [(x + y) / 2 for x, y in zip(a, b)]
        # perpendicular direction to the lane
        axis = [y - x for x, y in zip(a, b)]
        perp = (axis[1], -axis[0], 0.0)
        norm = math.hypot(*perp)
        perp = [v / norm for v in perp]
        values = []
        for r in range(0, 220, 5):
            p = [m + r * v for m, v in zip(mid, perp)]
            s, _ = corridors.lane_fraction(p, [lane], POS)
            values.append(1.0 if s is None else s)
        self.assertTrue(all(y >= x for x, y in zip(values, values[1:])))
        self.assertGreater(values[1], 0.0)  # no flat core: s rises immediately
        self.assertGreater(values[-2], 0.98)  # reaches the outer rule before the reach cut
        self.assertLess(max(y - x for x, y in zip(values, values[1:])), 0.12)  # no hard step

    def test_keeps_uses_hash_and_magnitude(self):
        self.assertTrue(corridors.keeps(12345, 15.0, 6.0, 0.0))
        self.assertFalse(corridors.keeps(12345, 16.5, 6.0, 0.0))
        self.assertFalse(corridors.keeps(12345, 1.0, 4.0, 0.0))
        self.assertFalse(corridors.keeps(12345, 1.0, 20.0, None))
        kept = sum(corridors.keeps(i, -5.0, 20.0, 0.7) for i in range(4000)) / 4000
        self.assertAlmostEqual(kept, 1 - 0.49, delta=0.03)
        self.assertEqual(full.keep_hash(77), full.keep_hash(77))


class CoreBakeTests(unittest.TestCase):
    def test_full_radius_and_naked_eye_kept(self):
        self.assertTrue(build.core_keeps(29.9, 25.0))
        self.assertTrue(build.core_keeps(200.0, 6.4))
        self.assertFalse(build.core_keeps(200.0, None))

    def test_log_fade_matches_app_rule(self):
        d = 100.0
        t = math.log(d / 30) / math.log(326.156 / 30)
        limit = 16 + (0.5 - 16) * t
        g_at_limit = limit + 5 * math.log10(d / 32.6156)
        self.assertTrue(build.core_keeps(d, g_at_limit - 0.01))
        self.assertFalse(build.core_keeps(d, g_at_limit + 0.01))

    def test_edge_equals_outer_field(self):
        d = 326.0
        g = 2.0 + 5 * math.log10(d / 32.6156)  # M = +2 (G = 7, not naked-eye): outside the outer rule
        self.assertFalse(build.core_keeps(d, g))
        self.assertTrue(build.core_keeps(d, 6.4))  # naked-eye always kept
        self.assertTrue(build.core_keeps(250.0, 2.0 + 5 * math.log10(250 / 32.6156)))  # limit 2.23 at 250 ly


class WideSphereTests(unittest.TestCase):
    def test_wide_observer_uses_sun_profile(self):
        wide_pc_ = tuple(v / 3.261563777 for v in POS["alpha"])
        unit = tuple(v / math.dist(wide_pc_, (0, 0, 0)) for v in wide_pc_)
        point = tuple(n + 700.0 * u for n, u in zip(wide_pc_, unit))  # 700 pc from the wide observer
        sun_pc = math.dist(point, (0, 0, 0))
        s = full.observer_fraction(sun_pc, point, (wide_pc_,), wide_pc=(wide_pc_,))
        self.assertAlmostEqual(s, full.taper_fraction(700.0), places=6)
        other = full.observer_fraction(sun_pc, point, (wide_pc_,))
        self.assertGreaterEqual(other, s)


if __name__ == "__main__":
    unittest.main()
