import json
import math
import unittest
from pathlib import Path

import fetch_nebulae as fn

ROOT = Path(__file__).resolve().parents[1]


class NebulaCatalogTests(unittest.TestCase):
    def test_physical_size(self):
        # 1 degree at 1000 ly is about 17.45 ly.
        self.assertAlmostEqual(fn.physical_size_ly(1000 / fn.PARSEC_TO_LY, 60), 17.4537, places=3)

    def test_axis_convention_matches_star_pipeline(self):
        x, y, z = fn.equatorial_cartesian(90, 0, 100)
        self.assertAlmostEqual(x, 0, places=3); self.assertAlmostEqual(y, 100, places=3); self.assertAlmostEqual(z, 0)
        self.assertAlmostEqual(fn.equatorial_cartesian(0, 90, 50)[2], 50)

    def test_png_and_name_normalization(self):
        self.assertEqual(fn.normalize_png(" 036.1-57.1"), "PN G036.1-57.1")
        self.assertEqual(fn.normalize_png("PN G036.1-57.1 "), "PN G036.1-57.1")
        self.assertEqual(fn.normalize_pn_name("NGC7293"), "NGC 7293")
        self.assertEqual(fn.normalize_pn_name("Abell19"), "Abell 19")
        self.assertEqual(fn.normalize_pn_name("K 1-6"), "K 1-6")

    def test_merge_by_designation_not_position(self):
        gs = [{"PNG": "PN G001.0+01.0", "Plx": "5", "e_Plx": "0.1", "Dist": "200", "b_Dist": "190", "B_Dist": "210", "Radang": "60"}]
        names = [{"PNG": "PN G001.0+01.0", "OName": "Test1", "Group": "A", "RA_ICRS": "10", "DE_ICRS": "10"}]
        # Same position but a different designation must be kept as a separate object.
        cw = [{"PNG": " 002.0+02.0", "Name": "Other", "Rel": "0.99", "pnStat": "T", "pnRAdeg": "10", "pnDEdeg": "10",
               "pnRad": "30", "rcomb": "300", "b_rcomb": "290", "B_rcomb": "310"},
              {"PNG": " 001.0+01.0", "Name": "Test 1", "Rel": "0.99", "pnStat": "T", "pnRAdeg": "10", "pnDEdeg": "10",
               "pnRad": "30", "rcomb": "999", "b_rcomb": "990", "B_rcomb": "1010"}]
        result = {item["id"]: item for item in fn.planetary_nebulae(gs, names, cw)}
        self.assertEqual(set(result), {"pn-g001.0+01.0", "pn-g002.0+02.0"})
        self.assertAlmostEqual(result["pn-g001.0+01.0"]["distance_ly"], 200 * fn.PARSEC_TO_LY, places=1)

    def test_distance_cut_and_unreliable_match(self):
        far = [{"PNG": " 003.0+03.0", "Name": "Far", "Rel": "0.99", "pnStat": "T", "pnRAdeg": "1", "pnDEdeg": "1",
                "pnRad": "5", "rcomb": "2500", "b_rcomb": "2450", "B_rcomb": "2550"},
               {"PNG": " 004.0+04.0", "Name": "Weak", "Rel": "0.2", "pnStat": "T", "pnRAdeg": "1", "pnDEdeg": "1",
                "pnRad": "5", "rcomb": "100", "b_rcomb": "90", "B_rcomb": "110"}]
        self.assertEqual(fn.planetary_nebulae([], [], far), [])


class GeneratedCatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = fn._homeworlds.KOINON_DATA / "data/nebulae.json" if fn.HOMEWORLDS else ROOT / "data" / "nebulae.json"
        cls.catalog = json.loads(path.read_text())

    def test_schema_and_limits(self):
        objects = self.catalog["objects"]
        self.assertGreater(len(objects), 50)
        self.assertEqual(len({o["id"] for o in objects}), len(objects))
        for item in objects:
            self.assertIn(item["type"], fn.TYPES)
            self.assertLessEqual(item["distance_ly"], fn.MAX_LY)
            self.assertTrue(fn.in_coverage(item["position_ly"]), item["id"])
            if fn.HOMEWORLDS:
                self.assertIn(item["nearest_homeworld"]["name"], fn.HOMEWORLDS)
            else:
                self.assertIsNone(item["nearest_homeworld"])
            self.assertIsInstance(item["id"], str)
            self.assertTrue(all(value > 0 for value in item["size_ly"]))
            self.assertAlmostEqual(math.dist(item["position_ly"], (0, 0, 0)), item["distance_ly"], delta=0.1)
            for key in ("distance_source", "size_source"):
                self.assertTrue(item[key])
        for kind in fn.TYPES:
            self.assertGreater(self.catalog["counts"][kind], 0, kind)

    def test_well_known_objects(self):
        names = {o["name"]: o for o in self.catalog["objects"]}
        for name in ("Orionnebulosan", "Helixnebulosan", "Vela-supernovaresten", "Kolsäcken", "Hästhuvudnebulosan"):
            self.assertIn(name, names)
        self.assertTrue(names["Vela-supernovaresten"]["shell"])
        self.assertGreater(names["Barnards slinga"]["size_ly"][0], 100)

    @unittest.skipUnless(fn.HOMEWORLDS, "private homeworld spheres not configured")
    def test_homeworld_neighbourhoods(self):
        names = {o["name"]: o for o in self.catalog["objects"]}
        # Sagittarius-arm HII regions near Tal'Ashan, with realistic physical sizes.
        for name, near in (("Lagunnebulosan (M8)", 1500), ("Trifidnebulosan (M20)", 1500),
                           ("Omeganebulosan (M17)", 3500), ("Örnnebulosan (M16)", 3500)):
            item = names[name]
            self.assertLess(fn.nearest_homeworld(item["position_ly"])[1], near, name)
            self.assertGreater(item["size_ly"][0], 5, name)
        self.assertGreater(names["Lagunnebulosan (M8)"]["size_ly"][0], 80)
        self.assertEqual(names["Pipenebulosan"]["nearest_homeworld"]["name"], "Niva")
        far = [o for o in self.catalog["objects"] if o["distance_ly"] > fn.SUN_LY]
        self.assertTrue(far and all(fn.nearest_homeworld(o["position_ly"])[1] <= 3500 for o in far))

    def test_coverage_spheres(self):
        self.assertTrue(fn.in_coverage([0, 0, 4400]))
        if not fn.HOMEWORLDS:
            self.assertFalse(fn.in_coverage([0, 0, 4600]))
        for centre, radius in fn.HOMEWORLDS.values():
            self.assertTrue(fn.in_coverage([centre[0], centre[1] - 0.9 * radius, centre[2]]))

    def test_galactic_key(self):
        self.assertEqual(fn.galactic_key("G4.5+6.8"), (4.5, 6.8))
        self.assertEqual(fn.galactic_key("G004.5+06.8"), (4.5, 6.8))
        self.assertEqual(fn.galactic_key("SNR G263.9-03.3"), (263.9, -3.3))

    def test_provenance_recorded(self):
        for source in self.catalog["sources"]:
            self.assertEqual(len(source["sha256"]), 64)


if __name__ == "__main__":
    unittest.main()
