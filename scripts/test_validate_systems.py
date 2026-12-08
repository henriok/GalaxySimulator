import copy
import json
import unittest

from validate_systems import SYSTEMS, validate_system


class ValidateSystemsTests(unittest.TestCase):
    def setUp(self):
        self.sol = json.loads((SYSTEMS / "sol.json").read_text(encoding="utf-8"))

    def test_solar_system_is_valid(self):
        self.assertEqual(validate_system(self.sol, "sol.json"), [])
        names = [p["name"] for p in self.sol["planets"]]
        self.assertIn("Jorden", names)
        self.assertEqual(self.sol["star"]["name"], "Solen")

    def test_earth_is_described_not_textured(self):
        earth = next(p for p in self.sol["planets"] if p["id"] == "earth")
        surface = earth["surface"]
        self.assertGreaterEqual(len(surface["continents"]), 8)
        self.assertTrue(all(c["note"] for c in surface["continents"]))
        self.assertFalse(any("texture" in key for key in surface))

    def test_detects_errors(self):
        broken = copy.deepcopy(self.sol)
        broken["planets"][0]["type"] = "cheese"
        broken["planets"][2]["surface"]["continents"][0]["blobs"].append([120, 0, 5])
        broken["planets"].reverse()
        errors = validate_system(broken, "x")
        self.assertTrue(any("unknown type" in e for e in errors))
        self.assertTrue(any("latitude" in e for e in errors))
        self.assertTrue(any("ordered" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
