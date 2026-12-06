#!/usr/bin/env python3
"""Link WGSN (IAU) star names to SIMBAD, Gaia DR3 and Gaia DR4 identities.

Implements the identity rule in docs/catalog-architecture.md section 9.
Inputs are the read-only NamesProbe audit files; outputs are
builds/CatalogV2/names/name_links.json and the review queue
data/named_star_identity_review_queue.json. Queue entries are never
auto-approved: reviewed decisions come from data/named_star_identity_reviews.json
and apply only while NEC+ id, fingerprint and reason match.
Never matches by position.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMES = ROOT / "builds/NamesProbe"
OUTPUT = ROOT / "builds/CatalogV2/names"
QUEUE = ROOT / "data/named_star_identity_review_queue.json"
REVIEWS = ROOT / "data/named_star_identity_reviews.json"

# Rule 6: known WGSN table errors (the HR number points to another star).
TABLE_ERRORS = {"Anunitu", "Zibbatu"}
FINGERPRINT_FIELDS = ("name", "designation", "hip", "hd", "component", "bayer", "simbad_spelling")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fingerprint(record: dict) -> str:
    payload = json.dumps({key: record.get(key) for key in FINGERPRINT_FIELDS}, sort_keys=True, ensure_ascii=False)
    return hashlib.sha256(payload.encode()).hexdigest()[:16]


def resolve_dr4(dr3_id: str, neighbours: dict) -> tuple[str | None, str]:
    """Rule 4: same source_id, or exactly one probable match; nothing else."""
    rows = neighbours.get(dr3_id, [])
    if not rows:
        return None, "dr4_no_neighbourhood_row"
    if any(row["source_id"] == dr3_id for row in rows):
        return dr3_id, "same_source_id"
    probable = [row["source_id"] for row in rows if row["probable_match"] == "true"]
    if len(probable) == 1:
        return probable[0], "unique_probable_neighbour"
    return None, "dr4_ambiguous" if probable else "dr4_no_probable_match"


def review_reason(record: dict) -> str | None:
    """Rule 6: disagreements that require an approved decision before linking."""
    if record["name"] in TABLE_ERRORS:
        return "wgsn_designation_points_to_other_star"
    if not record["key_oids"]:
        return "no_simbad_object_for_keys"
    if record["final"] == "agree_component_ambiguity":
        return "system_component_ambiguity"
    if len(record["key_oids"]) > 1:
        return "designation_keys_disagree"
    if record["final"] == "component_level_mismatch":
        return "name_on_related_object"
    if record.get("dr3_only_on_child"):
        return "gaia_id_only_on_component"
    return None


def load_queue(path: Path) -> dict:
    if not path.exists():
        return {}
    return {entry["nec"]: entry for entry in json.loads(path.read_text())["entries"]}


def queue_entry(record: dict, reason: str, previous: dict | None) -> dict:
    entry = {
        "nec": record["nec"], "name": record["name"], "reason": reason,
        "wgsn": {key: record.get(key) for key in ("designation", "hip", "hd", "component", "bayer", "adopted")},
        "simbad_key_oids": record["key_oids"], "simbad_identity": record.get("identity_main_id"),
        "gaia_dr3_on_object": record.get("dr3"),
        "gaia_dr3_on_components": [{"main_id": c["main_id"], "oid": c["oid"], "gaia_dr3": c.get("dr3")}
                                   for c in record.get("children", []) if c.get("dr3")],
        "fingerprint": fingerprint(record),
        "status": "pending", "decision": None, "reviewed_at": None, "sources": [], "note": "",
    }
    # Keep a human decision only while the WGSN entry and the reason are unchanged (rule 7).
    if previous and previous.get("fingerprint") == entry["fingerprint"] and previous.get("reason") == reason:
        for key in ("status", "decision", "reviewed_at", "sources", "note"):
            entry[key] = previous[key]
    return entry


def approved(entry: dict | None) -> bool:
    return bool(entry and entry["status"] == "approved" and isinstance(entry.get("decision"), dict)
                and entry["decision"].get("simbad_oid"))


def load_reviews(path: Path) -> dict:
    """Reviewed decisions keyed by NEC+ id (data/named_star_identity_reviews.json)."""
    if not path.exists():
        return {}
    return {review["nec"]: review for review in json.loads(path.read_text())["reviews"]}


def matching_review(record: dict, reason: str, reviews: dict) -> dict | None:
    """Rule 7: a review applies only while NEC+ id, WGSN fingerprint and reason are unchanged."""
    review = reviews.get(record["nec"])
    if review and review.get("fingerprint") == fingerprint(record) and review.get("reason") == reason:
        return review
    return None


def reviewed_link(record: dict, review: dict) -> dict:
    """Apply an approved review: exact SIMBAD object, Gaia ids as reviewed (None = no Gaia id)."""
    link = make_link(record, "linked_reviewed", review["simbad_oid"], review.get("gaia_dr3"),
                     review.get("gaia_dr4"), "reviewed")
    link["simbad_main_id"] = review.get("simbad_main_id")
    link["astrometry"] = review.get("astrometry")
    return link


def deferred_entry(record: dict, reason: str, previous: dict | None, review: dict) -> dict:
    entry = queue_entry(record, reason, previous)
    entry.update(status="deferred", reviewed_at=review.get("reviewed_at"), sources=review.get("sources", []),
                 note=review.get("note", ""), defer_reason=review.get("defer_reason"))
    return entry


def link_names(records: list[dict], neighbours: dict, queue: dict, previous_links: dict,
               reviews: dict | None = None) -> tuple[list, list]:
    reviews = reviews or {}
    links, review = [], []
    for record in sorted(records, key=lambda r: int(r["nec"])):
        reason = review_reason(record)
        dr3 = record.get("dr3")
        old = previous_links.get(record["nec"])
        if not reason and old and old["status"] != "review_required" and old["fingerprint"] != fingerprint(record):
            reason = "wgsn_entry_changed"
        decision = None
        if reason:
            reviewed = matching_review(record, reason, reviews)
            if reviewed and reviewed["decision"] == "approved":
                links.append(reviewed_link(record, reviewed))
                continue
            if reviewed:
                review.append(deferred_entry(record, reason, queue.get(record["nec"]), reviewed))
                links.append(make_link(record, "review_deferred", None, None, None, reason))
                continue
            entry = queue_entry(record, reason, queue.get(record["nec"]))
            review.append(entry)
            if not approved(entry):
                links.append(make_link(record, "review_required", None, None, None, reason))
                continue
            decision = entry["decision"]
            dr3 = decision.get("gaia_dr3")
        oid = decision["simbad_oid"] if decision else record["identity_oid"]
        dr4, dr4_rule = (resolve_dr4(dr3, neighbours) if dr3 else (None, "no_gaia_id"))
        if dr3 and dr4 is None:
            reviewed = None if decision else matching_review(record, dr4_rule, reviews)
            if reviewed and reviewed["decision"] == "approved":
                links.append(reviewed_link(record, reviewed))
                continue
            if reviewed:
                review.append(deferred_entry(record, dr4_rule, queue.get(record["nec"]), reviewed))
                links.append(make_link(record, "review_deferred", oid, dr3, None, dr4_rule))
                continue
            entry = queue_entry(record, dr4_rule, queue.get(record["nec"]))
            if not approved(entry) or not entry["decision"].get("gaia_dr4"):
                review.append(entry)
                links.append(make_link(record, "review_required", oid, dr3, None, dr4_rule))
                continue
            dr4, dr4_rule = entry["decision"]["gaia_dr4"], "reviewed"
        if decision:
            status = "linked_reviewed"
        elif record["final"] == "name_missing":
            status = "name_not_in_simbad"
        elif not dr3:
            status = "linked_no_gaia"
        else:
            status = "linked"
        links.append(make_link(record, status, oid, dr3, dr4, dr4_rule))
    return links, review


def make_link(record, status, oid, dr3, dr4, rule):
    return {"nec": record["nec"], "name": record["name"], "status": status, "simbad_oid": oid,
            "simbad_main_id": record.get("identity_main_id") if oid else None,
            "hip": record.get("hip"), "component": record.get("component"),
            "gaia_dr3": dr3, "gaia_dr4": dr4, "rule": rule,
            "name_in_simbad": record["final"] not in ("name_missing",),
            "name_spelling_variant": record["final"] == "name_case_or_spelling_variant",
            "fingerprint": fingerprint(record)}


def run(names: Path = NAMES, output: Path = OUTPUT, queue_path: Path = QUEUE, reviews_path: Path = REVIEWS) -> dict:
    records = json.loads((names / "simbad_crosscheck_final.json").read_text())
    neighbours = defaultdict(list)
    for row in csv.DictReader((names / "dr4_neigh.csv").open()):
        neighbours[row["dr3_source_id"]].append(row)
    output.mkdir(parents=True, exist_ok=True)
    links_path = output / "name_links.json"
    previous = {}
    if links_path.exists():
        previous = {link["nec"]: link for link in json.loads(links_path.read_text())["links"]}
    links, review = link_names(records, neighbours, load_queue(queue_path), previous, load_reviews(reviews_path))
    counts = dict(sorted(Counter(link["status"] for link in links).items()))
    provenance = {"name_authority": "https://exopla.net/star-names/modern-iau-star-names/",
                  "exopla_table_sha256": sha256(names / "exopla_table.json"),
                  "simbad_crosscheck_sha256": sha256(names / "simbad_crosscheck_final.json"),
                  "dr4_neighbourhood_sha256": sha256(names / "dr4_neigh.csv"),
                  "identity_reviews_sha256": sha256(reviews_path) if reviews_path.exists() else None}
    links_path.write_text(json.dumps({"provenance": provenance, "counts": counts, "links": links},
                                     indent=1, ensure_ascii=False) + "\n")
    queue_path.write_text(json.dumps({
        "description": "Identity review queue for WGSN names: only pending and deferred items. Approved "
                       "decisions live in data/named_star_identity_reviews.json (keyed by nec+fingerprint+reason); "
                       "nothing is approved automatically.",
        "provenance": provenance, "entries": review}, indent=1, ensure_ascii=False) + "\n")
    return {"names": len(links), "statuses": counts, "review_queue": len(review),
            "review_reasons": dict(Counter(entry["reason"] for entry in review))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--names", type=Path, default=NAMES)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--queue", type=Path, default=QUEUE)
    parser.add_argument("--reviews", type=Path, default=REVIEWS)
    args = parser.parse_args()
    print(json.dumps(run(args.names, args.output, args.queue, args.reviews), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
