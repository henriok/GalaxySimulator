"""Regression tests for curated Deneb import and SIMBAD failover."""

import io
import sqlite3
import unittest
import urllib.error
from unittest.mock import patch
from add_simbad_supplements import build_star, group_simbad_rows, query_simbad, SUPPLEMENT_IDENTIFIERS, resolve_identity, existing_alias_map, apply_group


class SupplementTests(unittest.TestCase):
    def test_deneb_identity_and_uncertain_parallax(self):
        self.assertIn("* alf Cyg", SUPPLEMENT_IDENTIFIERS)
        rows = [dict(oid="deneb", matched_id="* alf Cyg", main_id="* alf Cyg",
                     ra="310.35798", dec="45.28034", plx_value="2.31", sp_type="A2Ia",
                     flux_filter="V", flux_value="1.25", alias_id=alias)
                for alias in ["NAME Deneb", "* alf Cyg", "HD 197345", "HIP 102098"]]
        group = group_simbad_rows(rows)["deneb"]
        self.assertIn("Alpha Cygni", group["aliases"])
        star = build_star("deneb", group, "test")
        self.assertEqual(star["common_name"], "Deneb")
        self.assertEqual(star["constellation_name"], "Alfa Cygni")
        self.assertEqual(star["distance_reliable"], 0)
        self.assertEqual(star["distance_source"], "simbad_parallax")
        self.assertAlmostEqual(star["distance_ly"], 1411.961, delta=1)

    def group(self):
        rows = [dict(oid="polaris", matched_id="* alf UMi", main_id="* alf UMi",
                     ra="37.95456", dec="89.26411", plx_value="7.54", sp_type="F8Ib",
                     flux_filter="V", flux_value="2.02", alias_id=alias)
                for alias in ["NAME Lodestar", "NAME Polaris", "HIP 11767", "Gaia DR3 123"]]
        return group_simbad_rows(rows)["polaris"]

    def database(self):
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.row_factory = sqlite3.Row
        db.execute("CREATE TABLE stars (id TEXT PRIMARY KEY, source_id TEXT, ra_deg REAL, dec_deg REAL, common_name TEXT, has_established_name INTEGER, constellation_name TEXT, constellation_name_source TEXT, distance_ly REAL)")
        db.execute("CREATE TABLE star_aliases (star_id TEXT, alias TEXT, source TEXT, priority INTEGER, updated_at TEXT, PRIMARY KEY(star_id, alias))")
        db.execute("INSERT INTO stars VALUES ('gaia-dr3-123', '123', 37.95456, 89.26411, NULL, 0, NULL, NULL, 999)")
        return db

    def test_names_do_not_establish_identity(self):
        self.assertEqual(resolve_identity(self.group(), {"NAME Polaris": {"wrong"}}, "simbad-polaris")[0], "new_supplement")

    def test_conflicting_catalog_aliases_are_rejected(self):
        result = resolve_identity(self.group(), {"HIP 11767": {"a", "b"}}, "simbad-polaris")
        self.assertEqual(result[0], "ambiguous_identity")
        self.assertIsNone(result[1])

    def test_gaia_source_identity_without_enrichment_alias(self):
        db = self.database()
        index = existing_alias_map(db)
        self.assertEqual(index["Gaia DR3 123"], {"gaia-dr3-123"})
        report = apply_group(db, "polaris", self.group(), "test", index)
        self.assertEqual(report["status"], "matched_existing")
        row = db.execute("SELECT * FROM stars").fetchone()
        self.assertEqual(row["common_name"], "Polaris")
        self.assertEqual(row["distance_ly"], 999)
        self.assertEqual(db.execute("SELECT COUNT(*) FROM stars").fetchone()[0], 1)
        self.assertEqual(db.execute("SELECT COUNT(*) FROM star_aliases WHERE alias = 'Alpha Ursae Minoris'").fetchone()[0], 1)

    def test_dry_run_does_not_write(self):
        db = self.database()
        report = apply_group(db, "polaris", self.group(), "test", existing_alias_map(db), True)
        self.assertEqual(report["status"], "matched_existing")
        self.assertIsNone(db.execute("SELECT common_name FROM stars").fetchone()[0])
        self.assertEqual(db.execute("SELECT COUNT(*) FROM star_aliases").fetchone()[0], 0)

    def test_coordinate_conflict_is_not_merged(self):
        db = self.database()
        db.execute("UPDATE stars SET dec_deg = 0")
        report = apply_group(db, "polaris", self.group(), "test", existing_alias_map(db))
        self.assertEqual(report["status"], "skipped_coordinate_conflict")
        self.assertIsNone(db.execute("SELECT common_name FROM stars").fetchone()[0])

    def test_nearby_unidentified_object_requires_review(self):
        db = self.database()
        group = self.group()
        group["aliases"].remove("Gaia DR3 123")
        report = apply_group(db, "polaris", group, "test", existing_alias_map(db))
        self.assertEqual(report["status"], "skipped_positional_candidate")
        self.assertEqual(report["positional_candidates"][0]["id"], "gaia-dr3-123")
        self.assertEqual(db.execute("SELECT COUNT(*) FROM stars").fetchone()[0], 1)

    def test_reviewed_distinct_components_are_not_merged(self):
        db = self.database()
        group = self.group()
        group["aliases"].remove("Gaia DR3 123")
        db.execute("INSERT INTO star_aliases VALUES ('gaia-dr3-123', '* alf UMi B', 'test', 1, 'test')")
        review = {"primary_oid": "polaris", "primary_aliases": ["* alf UMi"],
                  "candidate_id": "gaia-dr3-123", "candidate_aliases": ["* alf UMi B"],
                  "max_separation_arcsec": 12, "decision": "distinct_components", "sources": ["test"]}
        # Dry-run proves the new identity is retained instead of naming the candidate.
        report = apply_group(db, "polaris", group, "test", existing_alias_map(db), True, [review])
        self.assertEqual(report["status"], "upserted")
        self.assertEqual(report["id"], "simbad-polaris")
        self.assertEqual(report["reviewed_distinct_components"][0]["id"], "gaia-dr3-123")
        self.assertIsNone(db.execute("SELECT common_name FROM stars").fetchone()[0])
        review["candidate_aliases"] = ["wrong component"]
        report = apply_group(db, "polaris", group, "test", existing_alias_map(db), True, [review])
        self.assertEqual(report["status"], "skipped_positional_candidate")

    def test_reference_coordinate_conflict_stops_import(self):
        db = self.database()
        group = self.group()
        group.update(reference_source="test", reference_identity="HIP 11767", reference_ra=37.95456, reference_dec=0)
        report = apply_group(db, "polaris", group, "test", existing_alias_map(db))
        self.assertEqual(report["status"], "skipped_reference_coordinate_conflict")
        self.assertIsNone(db.execute("SELECT common_name FROM stars").fetchone()[0])

    def test_canonical_name_does_not_pick_shortest_alias(self):
        self.assertEqual(build_star("polaris", self.group(), "test")["common_name"], "Polaris")

    def test_simbad_mirror_on_unavailable_primary(self):
        response = io.BytesIO(b"oid,main_id\n1,* alf Cyg\n")
        failure = urllib.error.HTTPError("https://example.invalid", 404, "Not Found", {}, None)
        with patch("urllib.request.urlopen", side_effect=[failure, response]) as fetch:
            self.assertEqual(query_simbad(["* alf Cyg"])[0]["main_id"], "* alf Cyg")
            self.assertIn("simbad.cfa.harvard.edu", fetch.call_args_list[1].args[0].full_url)

    def test_both_endpoints_failing_is_not_an_empty_catalog(self):
        with patch("urllib.request.urlopen", side_effect=urllib.error.URLError("offline")):
            with self.assertRaises(urllib.error.URLError):
                query_simbad(["* alf Cyg"])


if __name__ == "__main__":
    unittest.main()
