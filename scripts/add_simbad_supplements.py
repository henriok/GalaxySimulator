#!/usr/bin/env python3
"""Add curated SIMBAD stars that Gaia DR3 nearest-source sampling misses."""

from __future__ import annotations

import argparse
import csv
import urllib.error
import io
import json
import math
import sqlite3
import sys
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
REPORT_PATH = ROOT / "data" / "simbad_supplements_report.json"

from enrich_catalogs import (  # noqa: E402
    SIMBAD_TAP_SYNC,
    alias_priority,
    choose_catalog_name,
    choose_common_name,
    choose_constellation_name,
    color_for_spectral_class,
    connect_db,
    format_constellation_designation,
)
from fetch_gaia_dr3 import (  # noqa: E402
    PARSEC_TO_LY,
    SUN_ABS_G_MAG,
    absolute_magnitude,
    estimate_luminosity,
    estimate_mass,
    parallax_quality,
    spherical_to_cartesian,
)

SUPPLEMENT_IDENTIFIERS = [
    "* alf Cen A",
    "* alf Cen B",
    "* alf CMa A",
    "* alf CMi A",
    "* alf CMi B",
    "* alf Aql",
    "* alf Lyr",
    "* alf Boo",
    "* bet Gem",
    "* bet Leo",
    "* alf PsA",
    "* alf Aur",
    "* alf Gem",
    "* alf Cyg",
    "* alf Ori",
    "* bet Ori",
    "* alf Sco",
    "* alf Car",
    "* alf UMi",
    "HD 239960",
]


# Canonical display names are explicit: SIMBAD may have several NAME aliases.
CURATED_NAMES = {
    "* alf Cyg": "Deneb",
    "* alf Ori": "Betelgeuse",
    "* bet Ori": "Rigel",
    "* alf Sco": "Antares",
    "* alf Car": "Canopus",
    "* alf UMi": "Polaris",
}
ENGLISH_GREEK_NAMES = {"Alfa": "Alpha", "Jota": "Iota", "My": "Mu", "Ny": "Nu", "Omikron": "Omicron", "Ypsilon": "Upsilon"}


def adql_quote(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def optional_float(value: str | None) -> float | None:
    if value is None or value == "":
        return None
    try:
        parsed = float(value)
    except ValueError:
        return None
    return parsed if math.isfinite(parsed) else None


def query_simbad(identifier_list: list[str]) -> list[dict[str, str]]:
    in_list = ", ".join(adql_quote(identifier) for identifier in identifier_list)
    query = f"""
    SELECT
      matched.id AS matched_id,
      basic.oid,
      basic.main_id,
      basic.ra,
      basic.dec,
      basic.plx_value,
      basic.sp_type,
      flux.filter AS flux_filter,
      flux.flux AS flux_value,
      alias.id AS alias_id
    FROM ident AS matched
    JOIN basic ON matched.oidref = basic.oid
    LEFT JOIN flux AS flux ON flux.oidref = basic.oid
    JOIN ident AS alias ON alias.oidref = basic.oid
    WHERE matched.id IN ({in_list})
    """
    payload = urllib.parse.urlencode(
        {
            "REQUEST": "doQuery",
            "LANG": "ADQL",
            "FORMAT": "csv",
            "QUERY": query,
        }
    ).encode("utf-8")
    endpoints = [SIMBAD_TAP_SYNC, "https://simbad.cfa.harvard.edu/simbad/sim-tap/sync"]
    for index, endpoint in enumerate(endpoints):
        request = urllib.request.Request(
            endpoint, data=payload,
            headers={"Content-Type": "application/x-www-form-urlencoded"}, method="POST",
        )
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                return list(csv.DictReader(io.StringIO(response.read().decode("utf-8"))))
        except urllib.error.URLError:
            if index == len(endpoints) - 1:
                raise
    return []


def existing_alias_map(connection: sqlite3.Connection) -> dict[str, set[str]]:
    result: dict[str, set[str]] = {}
    for row in connection.execute("SELECT star_id, alias FROM star_aliases"):
        result.setdefault(row["alias"], set()).add(row["star_id"])
    for row in connection.execute("SELECT id, source_id FROM stars WHERE source_id IS NOT NULL"):
        result.setdefault("Gaia DR3 " + str(row["source_id"]), set()).add(row["id"])
    return result


def resolve_identity(group: dict[str, Any], aliases_to_stars: dict[str, set[str]], target_id: str) -> tuple[str, str | None, list[str]]:
    # Common names never establish identity; catalog aliases must agree on one object.
    aliases = set(group["aliases"]) | set(group["matched_ids"])
    strong = {alias for alias in aliases if alias.startswith(("Gaia DR3 ", "HIP ", "HD ", "GJ ", "Gl ", "* "))}
    matches = sorted({star_id for alias in strong for star_id in aliases_to_stars.get(alias, set())})
    if len(matches) > 1:
        return "ambiguous_identity", None, matches
    if matches:
        return ("existing_supplement" if matches[0] == target_id else "verified_catalog_identity"), matches[0], matches
    return "new_supplement", target_id, []


def group_simbad_rows(rows: list[dict[str, str]]) -> dict[str, dict[str, Any]]:
    grouped: dict[str, dict[str, Any]] = {}
    for row in rows:
        oid = row["oid"]
        group = grouped.setdefault(
            oid,
            {
                "matched_ids": set(),
                "main_id": row.get("main_id"),
                "ra": row.get("ra"),
                "dec": row.get("dec"),
                "plx_value": row.get("plx_value"),
                "sp_type": row.get("sp_type"),
                "v_mag": None,
                "g_mag": None,
                "aliases": set(),
            },
        )
        group["matched_ids"].add(row["matched_id"])
        if row.get("alias_id"):
            group["aliases"].add(row["alias_id"])
        flux_filter = row.get("flux_filter")
        flux_value = row.get("flux_value")
        if flux_filter == "V" and flux_value:
            group["v_mag"] = flux_value
        elif flux_filter == "G" and flux_value:
            group["g_mag"] = flux_value
    for group in grouped.values():
        names = {CURATED_NAMES[identifier] for identifier in group["matched_ids"] if identifier in CURATED_NAMES}
        if len(names) == 1:
            group["canonical_name"] = names.pop()
            group["aliases"].add("NAME " + group["canonical_name"])
        for identifier in set(group["matched_ids"]) | {group.get("main_id") or ""}:
            designation = format_constellation_designation(identifier)
            if designation:
                name = designation[0]
                first, _, rest = name.partition(" ")
                group["aliases"].add(name)
                group["aliases"].add(ENGLISH_GREEK_NAMES.get(first, first) + " " + rest)
        if "* alf Cyg" in group["matched_ids"]:
            group["aliases"].add("α Cygni")
    return grouped


def build_star(oid: str, group: dict[str, Any], now: str) -> dict[str, Any] | None:
    ra = optional_float(group.get("ra"))
    dec = optional_float(group.get("dec"))
    parallax = optional_float(group.get("plx_value"))
    if ra is None or dec is None or parallax is None or parallax <= 0:
        return None

    aliases: set[str] = set(group["aliases"])
    if group.get("main_id"):
        aliases.add(group["main_id"])
    common_name = group.get("canonical_name") or choose_common_name(group.get("main_id"), aliases)
    specific_designations = [
        formatted
        for identifier in [*sorted(group["matched_ids"]), group.get("main_id")]
        if identifier and (formatted := format_constellation_designation(identifier))
    ]
    specific_designations.sort(
        key=lambda item: (
            0 if len(item[0].split()[-1]) <= 3 and item[0].split()[-1].isalnum() else 1,
            len(item[0]),
            item[0],
        )
    )
    if specific_designations:
        constellation_name, constellation_name_source = specific_designations[0]
    else:
        constellation_name, constellation_name_source = choose_constellation_name(aliases)
    catalog_name = choose_catalog_name(f"SIMBAD {group.get('main_id') or oid}", aliases)
    spectral_class = group.get("sp_type") or None
    color_hex, color_source = color_for_spectral_class(spectral_class)

    distance_pc = 1000 / parallax
    parallax_over_error, distance_quality, distance_reliable = parallax_quality(parallax, None)
    distance_ly = distance_pc * PARSEC_TO_LY
    x_ly, y_ly, z_ly = spherical_to_cartesian(ra, dec, distance_ly)
    apparent_magnitude = optional_float(group.get("v_mag"))
    magnitude_source = "simbad_v_magnitude"
    if apparent_magnitude is None:
        apparent_magnitude = optional_float(group.get("g_mag"))
        magnitude_source = "simbad_g_magnitude"
    abs_mag = absolute_magnitude(apparent_magnitude, distance_pc)
    luminosity, luminosity_source = estimate_luminosity(None, abs_mag)
    mass, mass_source = estimate_mass(luminosity)

    return {
        "id": f"simbad-{oid}",
        "source_id": None,
        "common_name": common_name,
        "catalog_name": catalog_name,
        "has_established_name": 1 if common_name else 0,
        "ra_deg": ra,
        "dec_deg": dec,
        "parallax_mas": parallax,
        "parallax_error_mas": None,
        "parallax_over_error": parallax_over_error,
        "distance_pc": distance_pc,
        "distance_ly": distance_ly,
        "distance_source": "simbad_parallax",
        "distance_quality": distance_quality,
        "distance_reliable": distance_reliable,
        "x_ly": x_ly,
        "y_ly": y_ly,
        "z_ly": z_ly,
        "apparent_magnitude": apparent_magnitude,
        "absolute_magnitude": abs_mag,
        "bp_rp": None,
        "temperature_k": None,
        "spectral_class": spectral_class,
        "spectral_class_source": "simbad" if spectral_class else None,
        "constellation_name": constellation_name,
        "constellation_name_source": constellation_name_source,
        "constellation": None,
        "constellation_source": None,
        "mass_solar": mass,
        "mass_source": mass_source,
        "luminosity_solar": luminosity,
        "luminosity_source": luminosity_source,
        "color_hex": color_hex,
        "color_source": color_source,
        "raw_json": json.dumps(
            {
                "source": "simbad_supplement",
                "oid": oid,
                "main_id": group.get("main_id"),
                "matched_ids": sorted(group["matched_ids"]),
                "magnitude_source": magnitude_source if apparent_magnitude is not None else None,
            },
            ensure_ascii=False,
        ),
        "updated_at": now,
    }


def upsert_star(connection: sqlite3.Connection, star: dict[str, Any]) -> None:
    columns = list(star.keys())
    placeholders = ", ".join("?" for _ in columns)
    updates = ", ".join(f"{column}=excluded.{column}" for column in columns if column != "id")
    connection.execute(
        f"""
        INSERT INTO stars ({", ".join(columns)})
        VALUES ({placeholders})
        ON CONFLICT(id) DO UPDATE SET {updates}
        """,
        [star[column] for column in columns],
    )


def reviewed_distinct_candidate(connection, oid, group, candidate, reviews):
    for review in reviews:
        if review["primary_oid"] != oid or review["candidate_id"] != candidate["id"]:
            continue
        if review.get("decision") != "distinct_components" or candidate["angular_separation_arcsec"] > review["max_separation_arcsec"]:
            continue
        primary_aliases = set(group["aliases"]) | set(group["matched_ids"])
        candidate_aliases = {row[0] for row in connection.execute("SELECT alias FROM star_aliases WHERE star_id = ?", (candidate["id"],))}
        if set(review["primary_aliases"]) <= primary_aliases and set(review["candidate_aliases"]) <= candidate_aliases:
            return review
    return None


def apply_group(connection: sqlite3.Connection, oid: str, group: dict[str, Any], now: str,
                aliases_to_stars: dict[str, set[str]], dry_run: bool = False, reviews=()) -> dict[str, Any]:
    target_id = f"simbad-{oid}"
    status, star_id, matches = resolve_identity(group, aliases_to_stars, target_id)
    report = {"oid": oid, "main_id": group.get("main_id"), "matched_ids": sorted(group["matched_ids"]),
              "identity_status": status, "existing_star_ids": matches,
              "gaia_aliases": sorted(a for a in group["aliases"] if a.startswith("Gaia DR3 "))}
    if group.get("reference_source"):
        report["reference_source"] = group["reference_source"]
        report["reference_identity"] = group["reference_identity"]
        report["reference_name"] = group["canonical_name"]
        ra, dec = optional_float(group.get("ra")), optional_float(group.get("dec"))
        if ra is None or dec is None:
            return dict(report, status="skipped_missing_coordinates")
        a1, d1, a2, d2 = map(math.radians, (ra, dec, group["reference_ra"], group["reference_dec"]))
        angle = math.degrees(math.acos(max(-1, min(1, math.sin(d1) * math.sin(d2) + math.cos(d1) * math.cos(d2) * math.cos(a1 - a2))))) * 3600
        report["reference_separation_arcsec"] = angle
        if angle > 10:
            return dict(report, status="skipped_reference_coordinate_conflict")
    if status == "ambiguous_identity":
        return dict(report, status="skipped_ambiguous_identity")
    star = build_star(oid, group, now)
    if star is None:
        return dict(report, status="skipped_incomplete")
    if status == "new_supplement":
        candidates = []
        for row in connection.execute("SELECT id, ra_deg, dec_deg FROM stars WHERE ra_deg IS NOT NULL AND ABS(dec_deg - ?) <= ?",
                                      (star["dec_deg"], 10 / 3600)):
            a1, d1, a2, d2 = map(math.radians, (row["ra_deg"], row["dec_deg"], star["ra_deg"], star["dec_deg"]))
            angle = math.degrees(math.acos(max(-1, min(1, math.sin(d1) * math.sin(d2) + math.cos(d1) * math.cos(d2) * math.cos(a1 - a2))))) * 3600
            if angle <= 10:
                candidates.append({"id": row["id"], "angular_separation_arcsec": angle})
        unresolved = []
        approved = []
        for candidate in candidates:
            review = reviewed_distinct_candidate(connection, oid, group, candidate, reviews)
            if review:
                approved.append(dict(candidate, sources=review["sources"], decision="distinct_components"))
            else:
                unresolved.append(candidate)
        if unresolved:
            # Proximity is only a review flag, never permission to merge identities.
            return dict(report, status="skipped_positional_candidate", positional_candidates=unresolved)
        if approved:
            report["reviewed_distinct_components"] = approved
    if status == "verified_catalog_identity":
        existing = connection.execute("SELECT * FROM stars WHERE id = ?", (star_id,)).fetchone()
        # A catalog cross-reference is necessary but not sufficient when components disagree.
        ra, dec = existing["ra_deg"], existing["dec_deg"]
        if ra is None or dec is None:
            return dict(report, status="skipped_missing_coordinates")
        a1, d1, a2, d2 = map(math.radians, (ra, dec, star["ra_deg"], star["dec_deg"]))
        angle = math.degrees(math.acos(max(-1, min(1, math.sin(d1) * math.sin(d2) + math.cos(d1) * math.cos(d2) * math.cos(a1 - a2))))) * 3600
        report["angular_separation_arcsec"] = angle
        if angle > 10:
            return dict(report, status="skipped_coordinate_conflict")
        canonical = group.get("canonical_name")
        if canonical and existing["common_name"] and existing["common_name"] != canonical:
            return dict(report, status="skipped_name_conflict")
        if not dry_run:
            connection.execute("""
                UPDATE stars SET common_name = COALESCE(?, common_name),
                  has_established_name = CASE WHEN ? IS NULL THEN has_established_name ELSE 1 END,
                  constellation_name = COALESCE(?, constellation_name),
                  constellation_name_source = COALESCE(?, constellation_name_source)
                WHERE id = ?
                """, (star["common_name"], star["common_name"], star["constellation_name"], star["constellation_name_source"], star_id))
        report["status"] = "matched_existing"
        star["distance_ly"] = existing["distance_ly"]
    else:
        if status == "existing_supplement":
            existing = connection.execute("SELECT * FROM stars WHERE id = ?", (star_id,)).fetchone()
            # A name-reference refresh must not erase a previously resolved component suffix.
            if existing["constellation_name"]:
                star["constellation_name"] = existing["constellation_name"]
                star["constellation_name_source"] = existing["constellation_name_source"]
        if not dry_run:
            upsert_star(connection, star)
        report["status"] = "upserted"
    aliases = set(group["aliases"]) | set(group["matched_ids"])
    if group.get("main_id"):
        aliases.add(group["main_id"])
    if not dry_run:
        for alias in sorted(aliases):
            connection.execute("""
                INSERT INTO star_aliases (star_id, alias, source, priority, updated_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(star_id, alias) DO UPDATE SET source=excluded.source,
                  priority=excluded.priority, updated_at=excluded.updated_at
                """, (star_id, alias, "simbad_supplement", alias_priority(alias), now))
    # Also reserve aliases in dry runs, so conflicts within the batch are detected.
    for alias in aliases:
        aliases_to_stars.setdefault(alias, set()).add(star_id)
    return dict(report, id=star_id, common_name=star["common_name"], constellation_name=star["constellation_name"],
                distance_ly=star["distance_ly"], apparent_magnitude=star["apparent_magnitude"], spectral_class=star["spectral_class"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--identifier", action="append", help="Update only this curated SIMBAD identifier (repeatable).")
    parser.add_argument("--dry-run", action="store_true", help="Read-only identity audit; do not modify the database or report.")
    parser.add_argument("--named-reference", action="store_true", help="Use the checked-in bounded WGSN bright-name reference.")
    arguments = parser.parse_args()
    reference = None
    if arguments.named_reference:
        reference = json.loads((ROOT / "data/named_stars_reference.json").read_text(encoding="utf-8"))
        if arguments.identifier:
            parser.error("--named-reference cannot be combined with --identifier")
    identifiers = [star["identifier"] for star in reference["stars"]] if reference else arguments.identifier or SUPPLEMENT_IDENTIFIERS
    if not reference and any(identifier not in SUPPLEMENT_IDENTIFIERS for identifier in identifiers):
        parser.error("Identifiers must belong to the curated supplement list.")
    if arguments.dry_run:
        from enrich_catalogs import DB_PATH
        connection = sqlite3.connect(f"{DB_PATH.resolve().as_uri()}?mode=ro", uri=True)
        connection.row_factory = sqlite3.Row
    else:
        connection = connect_db()
    simbad_rows = query_simbad(identifiers)
    grouped = group_simbad_rows(simbad_rows)
    if reference:
        by_identifier = {star["identifier"]: star for star in reference["stars"]}
        for group in grouped.values():
            entries = [by_identifier[i] for i in group["matched_ids"]]
            if len({entry["name"] for entry in entries}) != 1:
                raise ValueError("Multiple WGSN names resolve to one SIMBAD object; review components first")
            entry = entries[0]
            group["canonical_name"] = entry["name"]
            group["aliases"].add("NAME " + entry["name"])
            group["reference_source"] = reference["source"]
            group["reference_identity"] = entry["identifier"]
            group["reference_ra"] = entry["ra_deg"]
            group["reference_dec"] = entry["dec_deg"]
    reviews = json.loads((ROOT / "data/named_star_component_reviews.json").read_text(encoding="utf-8"))["reviews"]
    aliases_to_star_id = existing_alias_map(connection)
    now = datetime.now(timezone.utc).isoformat()
    added = 0
    skipped = 0
    report_rows = []

    with connection:
        for oid, group in sorted(grouped.items()):
            report_rows.append(apply_group(connection, oid, group, now, aliases_to_star_id, arguments.dry_run, reviews))
    found = {identifier for group in grouped.values() for identifier in group["matched_ids"]}
    for identifier in identifiers:
        if identifier not in found:
            report_rows.append({"main_id": identifier, "matched_ids": [identifier], "status": "skipped_not_found"})
    if arguments.dry_run:
        print(json.dumps({"dry_run": True, "objects": report_rows}, ensure_ascii=False, indent=2))
        return 0

    report_path = ROOT / "data/named_stars_report.json" if reference else REPORT_PATH
    if arguments.identifier and report_path.exists():
        previous = json.loads(REPORT_PATH.read_text(encoding="utf-8"))
        updated_names = {row.get("main_id") for row in report_rows}
        report_rows = [row for row in previous.get("objects", []) if row.get("main_id") not in updated_names] + report_rows
    added = sum(row["status"] == "upserted" for row in report_rows)
    matched = sum(row["status"] == "matched_existing" for row in report_rows)
    skipped = len(report_rows) - added - matched
    report_path.write_text(
        json.dumps({"generated_at": now, "reference_source": reference["source"] if reference else None,
                    "upserted": added, "matched_existing": matched, "skipped": skipped, "objects": report_rows}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(f"Upserted {added} SIMBAD supplements; skipped {skipped} already-present or incomplete objects.")
    print(f"Wrote identity report to {report_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
