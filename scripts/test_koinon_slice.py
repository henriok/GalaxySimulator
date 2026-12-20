"""Regression fixtures for the lossless, additive Koïnon catalogue conversion."""
import importlib.util
import json
from pathlib import Path
import sqlite3
import struct
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[1] / "tools/galaxy-pack"
sys.path.insert(0, str(TOOLS))
from gspack import PackWriter, verify

spec = importlib.util.spec_from_file_location("koinon_slice", TOOLS / "koinon_slice.py")
slice_tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(slice_tool)


class SliceTests(unittest.TestCase):
    def test_all_fields_nulls_aliases_flags_and_existing_rows(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "source"
            source.mkdir()
            rows = []
            for index, sid in enumerate(["sun", "gaia-dr4-111111", "gaia-dr4-222222", "gaia-dr4-333333"]):
                rows.append(dict(render_index=index, id=sid, common_name=None, constellation_name=None,
                                 x_ly=float(index), y_ly=0.0, z_ly=0.0, distance_ly=float(index),
                                 color_hex="#fff4d6", distance_reliable=1, source_type="gaia_dr4",
                                 future_field="not guessed", apparent_mag_niva=5.123456789012345,
                                 selection="_keep_exoplanet_", nullable_field=None))
            with sqlite3.connect(source / "metadata.sqlite") as db:
                columns = list(rows[0])
                db.execute("CREATE TABLE stars (" + ",".join('"' + key + '"' for key in columns) + ")")
                db.executemany("INSERT INTO stars VALUES (" + ",".join("?" for _ in columns) + ")",
                               [list(row.values()) for row in rows])
                db.execute("CREATE TABLE aliases (render_index INTEGER, alias TEXT, priority INTEGER)")
                db.executemany("INSERT INTO aliases VALUES (?,?,?)", [(i, "Original alias", 7) for i in range(4)])
            with (source / "stars.bin").open("wb") as stream:
                stream.write(slice_tool.HEADER.pack(b"GALAXY01", 1, 48, 4))
                for i in range(4):
                    stream.write(slice_tool.RECORD.pack(i, 0, 0, i, 5, 0, 17, i, 0))
            paths = []
            for name, index in [("original", 1), ("starter", 0), ("companion", 2)]:
                path = root / (name + ".gspack")
                writer = PackWriter(path, dict(id=name, title=name, summary="test", version="1"))
                star = dict(rows[index])
                star["x_ly"] = 99.0
                writer.add(star, [("Old alias", 1)])
                writer.close()
                paths.append(path)
            output = root / "output.gspack"
            report = slice_tool.rebuild(source, paths[0], paths[1], [paths[2]], output, "2")
            self.assertEqual(report["added_render_rows"], 1)
            self.assertEqual(report["metadata_only_annotations"], 2)
            self.assertEqual(report["missing_after"], 0)
            self.assertEqual(verify(paths[0])["star_count"], "1", "original remains untouched")
            with sqlite3.connect(output) as db:
                self.assertEqual(db.execute("SELECT x_ly FROM stars WHERE id = ?", (rows[1]["id"],)).fetchone()[0], 99.0)
                data, flags = db.execute("SELECT fields_json, render_flags FROM star_metadata WHERE star_id = ?",
                                         (rows[0]["id"],)).fetchone()
                self.assertEqual(json.loads(data), rows[0])
                self.assertEqual(flags, 17)
            with self.assertRaises(ValueError):
                slice_tool.rebuild(source, paths[0], paths[1], [paths[2]], paths[0], "2")


if __name__ == "__main__":
    unittest.main()
