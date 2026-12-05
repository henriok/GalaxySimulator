#!/usr/bin/env python3
"""Offline tests for the WGSN name identity rule (docs/catalog-architecture.md section 9)."""
import csv
import json
import tempfile
import unittest
from pathlib import Path

import link_star_names as names


def record(**overrides):
    base = {"nec": "1", "name": "Testa", "designation": "HR 1", "hip": "10", "hd": None, "component": None,
            "bayer": "α Tst", "simbad_spelling": "Testa", "adopted": "2016-06-30", "final": "agree",
            "key_oids": [100], "identity_oid": 100, "identity_main_id": "* alf Tst",
            "dr3": "123", "dr3_only_on_child": False, "children": []}
    base.update(overrides)
    return base


NEIGHBOURS = {"123": [{"source_id": "123", "probable_match": "true"}],
              "200": [{"source_id": "201", "probable_match": "true"}],
              "300": [{"source_id": "301", "probable_match": "false"}],
              "400": [{"source_id": "401", "probable_match": "true"}, {"source_id": "402", "probable_match": "true"}]}


class LinkTests(unittest.TestCase):
    def link(self, rec, queue=None, previous=None):
        links, review = names.link_names([rec], NEIGHBOURS, queue or {}, previous or {})
        return links[0], review

    def test_dr4_rules(self):
        self.assertEqual(names.resolve_dr4("123", NEIGHBOURS), ("123", "same_source_id"))
        self.assertEqual(names.resolve_dr4("200", NEIGHBOURS), ("201", "unique_probable_neighbour"))
        self.assertEqual(names.resolve_dr4("300", NEIGHBOURS)[0], None)
        self.assertEqual(names.resolve_dr4("400", NEIGHBOURS), (None, "dr4_ambiguous"))
        self.assertEqual(names.resolve_dr4("999", NEIGHBOURS), (None, "dr4_no_neighbourhood_row"))

    def test_statuses(self):
        self.assertEqual(self.link(record())[0]["status"], "linked")
        self.assertEqual(self.link(record(final="name_missing"))[0]["status"], "name_not_in_simbad")
        bright, _ = self.link(record(dr3=None))
        self.assertEqual((bright["status"], bright["simbad_oid"]), ("linked_no_gaia", 100))

    def test_disagreements_go_to_review_and_are_not_linked(self):
        cases = [record(name="Anunitu"), record(final="agree_component_ambiguity", key_oids=[1, 2]),
                 record(key_oids=[]), record(dr3_only_on_child=True, dr3=None), record(dr3="300")]
        for rec in cases:
            link, review = self.link(rec)
            self.assertEqual(link["status"], "review_required", rec)
            self.assertIsNone(link["gaia_dr4"])
            self.assertEqual(review[0]["status"], "pending")

    def test_only_approved_decision_links(self):
        rec = record(final="agree_component_ambiguity", key_oids=[1, 2])
        _, review = self.link(rec)
        entry = dict(review[0], status="approved", decision={"simbad_oid": 2, "gaia_dr3": "200"})
        link, _ = self.link(rec, queue={"1": entry})
        self.assertEqual((link["status"], link["simbad_oid"], link["gaia_dr4"]), ("linked_reviewed", 2, "201"))
        # A decision is void if the WGSN entry changes (rule 7).
        link, review = self.link(dict(rec, hip="11"), queue={"1": entry})
        self.assertEqual((link["status"], review[0]["status"]), ("review_required", "pending"))

    def test_changed_existing_link_requires_review(self):
        first, _ = self.link(record())
        link, review = self.link(record(designation="HR 2"), previous={"1": first})
        self.assertEqual((link["status"], review[0]["reason"]), ("review_required", "wgsn_entry_changed"))
        unchanged, review = self.link(record(), previous={"1": first})
        self.assertEqual((unchanged["status"], review), ("linked", []))

    def test_run_writes_versioned_outputs(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            (base / "simbad_crosscheck_final.json").write_text(json.dumps([record(), record(nec="2", name="Anunitu")]))
            (base / "exopla_table.json").write_text("[]")
            with (base / "dr4_neigh.csv").open("w", newline="") as stream:
                writer = csv.DictWriter(stream, ["source_id", "dr3_source_id", "probable_match"])
                writer.writeheader()
                writer.writerow({"source_id": "123", "dr3_source_id": "123", "probable_match": "true"})
            result = names.run(base, base / "out", base / "queue.json")
            self.assertEqual(result["statuses"], {"linked": 1, "review_required": 1})
            queue = json.loads((base / "queue.json").read_text())
            self.assertEqual(len(queue["provenance"]["exopla_table_sha256"]), 64)
            self.assertTrue(all(entry["status"] == "pending" for entry in queue["entries"]))


if __name__ == "__main__":
    unittest.main()
