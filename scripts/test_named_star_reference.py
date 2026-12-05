"""Validate WGSN reference parsing without network access."""
import json
import unittest
from pathlib import Path
from fetch_named_star_reference import parse_reference


class ReferenceTests(unittest.TestCase):
    def test_snapshot_has_unique_named_hip_identities(self):
        reference = json.loads((Path(__file__).resolve().parents[1] / "data/named_stars_reference.json").read_text())
        stars = reference["stars"]
        self.assertEqual(len(stars), 30)
        self.assertEqual(len({s["identifier"] for s in stars}), 30)
        self.assertEqual(next(s["identifier"] for s in stars if s["name"] == "Rigel"), "HIP 24436")
        self.assertIn("exopla.net", reference["source"])

    def test_schema_drift_is_rejected(self):
        with self.assertRaises(ValueError):
            parse_reference('<table id="table_1"><tr><th>Changed</th></tr></table>')

    def test_component_suffix_is_preserved(self):
        headers = ["proper names", "NEC+", "Designation", "HIP", "Bayer ID"] + ["x"] * 12
        row = ["Example", "1", "HR 1", "123B", "α Ori", "", "", "", "", "", "2026/01/01", "", "", "1", "2", "3", ""]
        html = '<table id="table_1">' + ''.join('<tr>' + ''.join('<td>' + c + '</td>' for c in r) + '</tr>' for r in [headers, row]) + '</table>'
        self.assertEqual(parse_reference(html, 1)[0]["identifier"], "HIP 123B")


if __name__ == "__main__":
    unittest.main()
