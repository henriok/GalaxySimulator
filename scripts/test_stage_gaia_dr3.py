#!/usr/bin/env python3
"""Bounded offline tests for the isolated Gaia staging pipeline."""
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import stage_gaia_dr3 as pipeline


class StagingTests(unittest.TestCase):
    def setUp(self):
        pipeline.STAGING.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(prefix="fixture-", dir=pipeline.STAGING)
        self.folder = Path(self.temporary.name)
        self.patch = patch.object(pipeline, "STAGING", self.folder)
        self.patch.start()
        self.db = pipeline.connect_staging()

    def tearDown(self):
        self.db.close()
        self.patch.stop()
        self.temporary.cleanup()

    def row(self, source="9007199254740993", parallax="10.0"):
        return {"source_id": source, "ra": "120", "dec": "-40", "parallax": parallax,
                "parallax_key": parallax, "parallax_error": "1", "phot_g_mean_mag": "6",
                "bp_rp": "1", "teff_gspphot": "", "ruwe": "1.1", "duplicated_source": "false",
                "astrometric_params_solved": "31", "visibility_periods_used": "12",
                "astrometric_excess_noise": "0"}

    def table(self, rows, status="OK"):
        keys = list(self.row())
        text = '<VOTABLE><RESOURCE><INFO name="QUERY_STATUS" value="OK"/><TABLE>'
        text += ''.join(f'<FIELD name="{key}"/>' for key in keys)
        text += '<DATA><TABLEDATA>'
        for row in rows:
            text += '<TR>' + ''.join(f'<TD>{row.get(key, "")}</TD>' for key in keys) + '</TR>'
        text += f'</TABLEDATA></DATA></TABLE><INFO name="QUERY_STATUS" value="{status}"/></RESOURCE></VOTABLE>'
        path = self.folder / "fixture.xml"
        path.write_text(text)
        return path

    def test_exact_ids_ties_and_bright_dedup(self):
        rows = [self.row(), self.row("9007199254740994")]
        self.assertEqual(pipeline.ingest(self.db, "nearest", 1, self.table(rows), 2, {}), 2)
        result = self.db.execute("SELECT source_id,typeof(source_id),nearest_rank FROM objects ORDER BY nearest_rank").fetchall()
        self.assertEqual(result, [("9007199254740993", "text", 1), ("9007199254740994", "text", 2)])
        pipeline.ingest(self.db, "bright", 1, self.table(rows), 2, {})
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM objects").fetchone()[0], 2)
        self.assertEqual(self.db.execute("SELECT SUM(bright) FROM objects").fetchone()[0], 2)
        query = pipeline.make_query("nearest", 40000, ("1.2345678901234567", "9007199254740994"))
        self.assertIn("CAST('1.2345678901234567' AS DOUBLE)", query)
        self.assertIn("source_id > 9007199254740994", query)

    def test_overflow_rolls_back(self):
        with self.assertRaises(ValueError):
            pipeline.ingest(self.db, "nearest", 1, self.table([self.row()], "OVERFLOW"), 2, {})
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM objects").fetchone()[0], 0)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM pages").fetchone()[0], 0)

    def test_invalid_values_and_sort(self):
        for key, value in [("source_id", "9.007e15"), ("ra", "360"), ("dec", "91"),
                           ("parallax", "0"), ("phot_g_mean_mag", "nan"), ("ruwe", "inf")]:
            row = self.row()
            row[key] = value
            with self.assertRaises(ValueError, msg=key):
                pipeline.validate_row(row)
        with self.assertRaises(ValueError):
            pipeline.ingest(self.db, "nearest", 1, self.table([self.row(), self.row()]), 2, {})
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM objects").fetchone()[0], 0)

    def test_boundary_resume_and_short_page(self):
        pipeline.ingest(self.db, "nearest", 1, self.table([self.row()]), 2, {})
        cursor = pipeline.cursor_for(self.db, "nearest")
        self.assertEqual(cursor, ("10.0", "9007199254740993"))
        with self.assertRaises(ValueError):
            pipeline.ingest(self.db, "nearest", 2, self.table([self.row()]), 2, {})
        pipeline.ingest(self.db, "nearest", 2, self.table([self.row("9007199254740994")]), 2, {})
        self.assertEqual(self.db.execute("SELECT MAX(nearest_rank) FROM objects").fetchone()[0], 2)
        pipeline.ingest(self.db, "bright", 1, self.table([]), 2, {})
        self.assertTrue(pipeline.report(self.db, 2)["bright_complete"])
        self.assertTrue(pipeline.report(self.db, 2)["nearest_complete"])

    def test_quality_and_export(self):
        row = self.row()
        self.assertEqual(pipeline.validate_row(row)["distance_quality"], "high_parallax_snr")
        row["parallax_error"] = "3"
        self.assertEqual(pipeline.validate_row(row)["distance_reliable"], 0)
        pipeline.ingest(self.db, "nearest", 1, self.table([row]), 1, {})
        pipeline.save_json(self.folder / "config.json", {"target": 1})
        class Args:
            sizes = [1]
        pipeline.export(Args())
        exported = json.loads((self.folder / "nearest-1.jsonl").read_text())
        self.assertEqual(exported["source_id"], row["source_id"])
        self.assertEqual(json.loads((self.folder / "validation.json").read_text())["nearest_complete"], True)


if __name__ == "__main__":
    unittest.main()
