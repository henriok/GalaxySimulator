"""Regression tests for the native catalog export."""

import hashlib
import json
import math
import sqlite3
import struct
import tempfile
import unittest
from pathlib import Path
from export_mac_catalog import export_catalog, HEADER, RECORD, ROOT


class ExportTests(unittest.TestCase):
    def test_real_catalog_matches_source(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            manifest = export_catalog(ROOT / "data/stars.sqlite", output)
            data = (output / "stars.bin").read_bytes()
            self.assertEqual(HEADER.unpack_from(data), (b"GALAXY01", 1, 48, manifest["totalStars"]))
            with sqlite3.connect(f"{(ROOT / 'data/stars.sqlite').as_uri()}?mode=ro", uri=True) as source:
                source.row_factory = sqlite3.Row
                rows = source.execute("SELECT * FROM stars ORDER BY distance_ly, id").fetchall()
            with sqlite3.connect(output / "metadata.sqlite") as metadata:
                self.assertEqual(metadata.execute("PRAGMA quick_check").fetchone()[0], "ok")
                self.assertEqual(metadata.execute("SELECT COUNT(*) FROM stars").fetchone()[0], len(rows))
                for index, row in enumerate(rows):
                    record = RECORD.unpack_from(data, HEADER.size + index * RECORD.size)
                    self.assertEqual(record[:3], tuple(row[key] for key in ("x_ly", "y_ly", "z_ly")))
                    self.assertAlmostEqual(record[3], row["distance_ly"], delta=max(0.001, row["distance_ly"] * 1e-7))
                    self.assertEqual(record[7], index)
                    self.assertEqual(record[6] & 1, bool(row["distance_reliable"]))
                    if row["apparent_magnitude"] is None:
                        self.assertTrue(math.isnan(record[4]))
                    else:
                        self.assertAlmostEqual(record[4], row["apparent_magnitude"], places=5)
                    if index in (0, len(rows) // 2, len(rows) - 1):
                        self.assertEqual(metadata.execute("SELECT id, source_id FROM stars WHERE render_index = ?", (index,)).fetchone(), (row["id"], row["source_id"]))
            for name, info in manifest["files"].items():
                content = (output / name).read_bytes()
                self.assertEqual(info["sha256"], hashlib.sha256(content).hexdigest())
                self.assertEqual(info["bytes"], len(content))

    def test_missing_source_does_not_create_database(self):
        with tempfile.TemporaryDirectory() as temporary:
            missing = Path(temporary) / "missing.sqlite"
            with self.assertRaises(sqlite3.OperationalError):
                export_catalog(missing, Path(temporary) / "output")
            self.assertFalse(missing.exists())


if __name__ == "__main__":
    unittest.main()
