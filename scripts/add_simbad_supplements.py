#!/usr/bin/env python3
"""Add curated SIMBAD stars that Gaia DR3 nearest-source sampling misses."""

from __future__ import annotations

import csv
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
    "HD 239960",
]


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
    request = urllib.request.Request(
        SIMBAD_TAP_SYNC,
        data=payload,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=90) as response:
        return list(csv.DictReader(io.StringIO(response.read().decode("utf-8"))))


def existing_alias_map(connection: sqlite3.Connection) -> dict[str, str]:
    return {
        row["alias"]: row["star_id"]
        for row in connection.execute("SELECT star_id, alias FROM star_aliases").fetchall()
    }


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
    common_name = choose_common_name(group.get("main_id"), aliases)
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


def main() -> int:
    connection = connect_db()
    simbad_rows = query_simbad(SUPPLEMENT_IDENTIFIERS)
    grouped = group_simbad_rows(simbad_rows)
    aliases_to_star_id = existing_alias_map(connection)
    now = datetime.now(timezone.utc).isoformat()
    added = 0
    skipped = 0
    report_rows = []

    with connection:
        for oid, group in grouped.items():
            aliases: set[str] = set(group["aliases"])
            target_star_id = f"simbad-{oid}"
            existing_star_ids = {aliases_to_star_id[alias] for alias in aliases if alias in aliases_to_star_id}
            if existing_star_ids and existing_star_ids != {target_star_id}:
                skipped += 1
                report_rows.append(
                    {
                        "oid": oid,
                        "main_id": group.get("main_id"),
                        "status": "skipped_existing_alias",
                        "existing_star_ids": sorted(existing_star_ids),
                    }
                )
                continue
            star = build_star(oid, group, now)
            if not star:
                skipped += 1
                report_rows.append({"oid": oid, "main_id": group.get("main_id"), "status": "skipped_incomplete"})
                continue
            upsert_star(connection, star)
            for alias in aliases:
                connection.execute(
                    """
                    INSERT INTO star_aliases (star_id, alias, source, priority, updated_at)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(star_id, alias) DO UPDATE SET
                      source=excluded.source,
                      priority=excluded.priority,
                      updated_at=excluded.updated_at
                    """,
                    (star["id"], alias, "simbad_supplement", alias_priority(alias), now),
                )
            added += 1
            report_rows.append(
                {
                    "id": star["id"],
                    "main_id": group.get("main_id"),
                    "common_name": star["common_name"],
                    "constellation_name": star["constellation_name"],
                    "distance_ly": star["distance_ly"],
                    "apparent_magnitude": star["apparent_magnitude"],
                    "spectral_class": star["spectral_class"],
                    "status": "upserted",
                }
            )

    REPORT_PATH.write_text(
        json.dumps({"generated_at": now, "upserted": added, "skipped": skipped, "objects": report_rows}, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(f"Upserted {added} SIMBAD supplements; skipped {skipped} already-present or incomplete objects.")
    print(f"Wrote supplement report to {REPORT_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
