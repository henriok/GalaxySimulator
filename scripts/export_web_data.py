#!/usr/bin/env python3
"""Export the local SQLite star database to compact web data."""

from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
DB_PATH = ROOT / "data" / "stars.sqlite"
OUTPUT_PATH = ROOT / "web" / "data" / "stars.json"
MANIFEST_PATH = ROOT / "web" / "data" / "manifest.json"
REPORT_PATH = ROOT / "web" / "data" / "report.json"
CHUNKS_DIR = ROOT / "web" / "data" / "chunks"
CHUNK_SIZE = 5000


def rounded(value: Any, digits: int = 5) -> Any:
    if isinstance(value, float):
        return round(value, digits)
    return value


def main() -> int:
    if not DB_PATH.exists():
        raise SystemExit(f"Database not found: {DB_PATH}. Run npm run data:fetch first.")

    connection = sqlite3.connect(DB_PATH)
    connection.row_factory = sqlite3.Row
    rows = connection.execute(
        """
        SELECT
          id,
          source_id,
          common_name,
          catalog_name,
          has_established_name,
          ra_deg,
          dec_deg,
          parallax_mas,
          parallax_error_mas,
          parallax_over_error,
          distance_ly,
          distance_source,
          distance_quality,
          distance_reliable,
          x_ly,
          y_ly,
          z_ly,
          apparent_magnitude,
          absolute_magnitude,
          spectral_class,
          spectral_class_source,
          constellation_name,
          constellation_name_source,
          constellation,
          constellation_source,
          mass_solar,
          mass_source,
          luminosity_solar,
          luminosity_source,
          color_hex,
          color_source,
          raw_json
        FROM stars
        ORDER BY distance_ly ASC
        """
    ).fetchall()
    alias_table_exists = connection.execute(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'star_aliases'"
    ).fetchone()
    alias_rows = []
    if alias_table_exists:
        alias_rows = connection.execute(
            """
            SELECT star_id, alias
            FROM star_aliases
            ORDER BY star_id, priority ASC, alias ASC
            """
        ).fetchall()
    aliases_by_star: dict[str, list[str]] = {}
    for alias_row in alias_rows:
        aliases_by_star.setdefault(alias_row["star_id"], []).append(alias_row["alias"])

    stars = []
    for row in rows:
        item = {key: rounded(row[key]) for key in row.keys()}
        raw_json = item.pop("raw_json", None)
        if item["id"] == "sun":
            source_type = "solar_reference"
        elif item["id"].startswith("simbad-"):
            source_type = "simbad_supplement"
        else:
            source_type = "gaia_dr3"
        item["has_established_name"] = bool(item["has_established_name"])
        item["distance_reliable"] = bool(item["distance_reliable"])
        item["source_type"] = source_type
        item["aliases"] = aliases_by_star.get(row["id"], [])[:12]
        stars.append(item)

    chunks = [stars[index : index + CHUNK_SIZE] for index in range(0, len(stars), CHUNK_SIZE)]
    CHUNKS_DIR.mkdir(parents=True, exist_ok=True)
    for old_chunk in CHUNKS_DIR.glob("stars-*.json"):
        old_chunk.unlink()
    chunk_files = []
    for index, chunk in enumerate(chunks):
        chunk_path = CHUNKS_DIR / f"stars-{index:04d}.json"
        chunk_path.write_text(json.dumps({"stars": chunk}, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        chunk_files.append(f"chunks/{chunk_path.name}")

    source_counts: dict[str, int] = {}
    for star in stars:
        source_counts[star["source_type"]] = source_counts.get(star["source_type"], 0) + 1
    named_count = sum(1 for star in stars if star.get("common_name"))
    constellation_name_count = sum(1 for star in stars if star.get("constellation_name"))
    labelable_count = sum(1 for star in stars if star.get("common_name") or star.get("constellation_name"))
    reliable_distance_count = sum(1 for star in stars if star.get("distance_reliable"))
    max_distance = max((star["distance_ly"] for star in stars), default=0)
    generated_at = datetime.now(timezone.utc).isoformat()

    manifest = {
        "schemaVersion": 2,
        "generatedAt": generated_at,
        "totalStars": len(stars),
        "chunkSize": CHUNK_SIZE,
        "chunks": chunk_files,
        "fallback": "stars.json",
        "sourceCounts": source_counts,
        "namedCount": named_count,
        "constellationNameCount": constellation_name_count,
        "labelableCount": labelable_count,
        "reliableDistanceCount": reliable_distance_count,
        "maxDistanceLy": rounded(max_distance),
    }
    report = {
        **manifest,
        "notes": [
            "gaia_dr3 rows come from the nearest positive-parallax Gaia DR3 sample.",
            "simbad_supplement rows are curated bright/nearby objects missing from the Gaia sample.",
            "The frontend loads JSON chunks and filters in a Web Worker; stars.json remains a compatibility fallback.",
        ],
    }

    payload = {
        "schemaVersion": 2,
        "generatedAt": generated_at,
        "units": {
            "position": "light_year",
            "distance": "light_year",
            "mass": "solar_mass",
            "luminosity": "solar_luminosity",
            "apparentMagnitude": "Gaia G magnitude unless otherwise sourced",
        },
        "scaleNotes": "The web app now loads chunked JSON and filters in a Web Worker. A future binary format can reuse the same manifest/chunk loading path.",
        "manifest": manifest,
        "stars": stars,
    }

    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_PATH.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    MANIFEST_PATH.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    REPORT_PATH.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"Exported {len(stars)} stars to {OUTPUT_PATH} and {len(chunk_files)} chunks")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
