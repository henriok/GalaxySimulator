#!/usr/bin/env python3
"""Fetch nearby stars from ESA Gaia DR3 and store them in a local SQLite DB."""

from __future__ import annotations

import csv
import io
import json
import math
import sqlite3
import sys
import urllib.parse
import urllib.request
from urllib.error import HTTPError
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
DB_PATH = ROOT / "data" / "stars.sqlite"
OVERRIDES_PATH = ROOT / "data" / "catalog_overrides.json"
DISTANCE_OVERRIDES_PATH = ROOT / "data" / "distance_overrides.json"
GAIA_TAP_SYNC = "https://gea.esac.esa.int/tap-server/tap/sync"
LIMIT = 100000
BRIGHT_MAG_LIMIT = 7.0
PARSEC_TO_LY = 3.261563777
SUN_ABS_G_MAG = 4.83

GAIA_COLUMNS = """
  source_id,
  ra,
  dec,
  parallax,
  parallax_error,
  phot_g_mean_mag,
  bp_rp,
  teff_gspphot
"""

NEAREST_GAIA_QUERY = f"""
SELECT TOP {LIMIT}
{GAIA_COLUMNS}
FROM gaiadr3.gaia_source
WHERE parallax IS NOT NULL
  AND parallax > 0
  AND phot_g_mean_mag IS NOT NULL
ORDER BY parallax DESC
"""

BRIGHT_GAIA_QUERY = f"""
SELECT
{GAIA_COLUMNS}
FROM gaiadr3.gaia_source
WHERE parallax IS NOT NULL
  AND parallax > 0
  AND phot_g_mean_mag IS NOT NULL
  AND phot_g_mean_mag <= {BRIGHT_MAG_LIMIT}
"""


def optional_float(row: dict[str, str], key: str) -> float | None:
    value = row.get(key)
    if value is None or value == "":
        return None
    try:
        parsed = float(value)
    except ValueError:
        return None
    if not math.isfinite(parsed):
        return None
    return parsed


def estimate_spectral_class(bp_rp: float | None, temperature_k: float | None) -> tuple[str | None, str | None]:
    if temperature_k:
        temp = temperature_k
        source = "estimated_from_gaia_teff"
    elif bp_rp is not None:
        # Ballesteros-style color-to-temperature approximation for a broad UI hint.
        temp = 4600 * ((1 / (0.92 * bp_rp + 1.7)) + (1 / (0.92 * bp_rp + 0.62)))
        source = "estimated_from_gaia_bp_rp"
    else:
        return None, None

    if temp >= 30000:
        spectral = "O"
    elif temp >= 10000:
        spectral = "B"
    elif temp >= 7500:
        spectral = "A"
    elif temp >= 6000:
        spectral = "F"
    elif temp >= 5200:
        spectral = "G"
    elif temp >= 3700:
        spectral = "K"
    else:
        spectral = "M"
    return spectral, source


def color_for_spectral_class(spectral_class: str | None) -> tuple[str, str]:
    if not spectral_class:
        return "#d7e7ff", "default"
    letter = spectral_class.strip().upper()[:1]
    colors = {
        "O": "#9bb7ff",
        "B": "#aabfff",
        "A": "#cad7ff",
        "F": "#f8f7ff",
        "G": "#fff4d6",
        "K": "#ffd2a1",
        "M": "#ffad7a",
    }
    return colors.get(letter, "#d7e7ff"), "spectral_class"


def absolute_magnitude(apparent_mag: float | None, distance_pc: float | None) -> float | None:
    if apparent_mag is None or distance_pc is None or distance_pc <= 0:
        return None
    return apparent_mag - 5 * math.log10(distance_pc / 10)


def estimate_luminosity(
    gaia_luminosity: float | None,
    abs_mag: float | None,
) -> tuple[float | None, str | None]:
    if gaia_luminosity and gaia_luminosity > 0:
        return gaia_luminosity, "gaia_dr3_gspphot"
    if abs_mag is None:
        return None, None
    return 10 ** ((SUN_ABS_G_MAG - abs_mag) / 2.5), "estimated_from_absolute_g_magnitude"


def estimate_mass(luminosity_solar: float | None) -> tuple[float | None, str | None]:
    if luminosity_solar is None or luminosity_solar <= 0:
        return None, None
    # Main-sequence approximation. This is intentionally left blank for extremes.
    if luminosity_solar < 0.0001 or luminosity_solar > 100000:
        return None, None
    if luminosity_solar < 0.033:
        mass = (luminosity_solar / 0.23) ** (1 / 2.3)
    else:
        mass = luminosity_solar ** (1 / 3.5)
    return mass, "estimated_main_sequence_mass_luminosity"


def spherical_to_cartesian(ra_deg: float, dec_deg: float, distance_ly: float) -> tuple[float, float, float]:
    ra = math.radians(ra_deg)
    dec = math.radians(dec_deg)
    cos_dec = math.cos(dec)
    return (
        distance_ly * cos_dec * math.cos(ra),
        distance_ly * cos_dec * math.sin(ra),
        distance_ly * math.sin(dec),
    )


def load_overrides() -> dict[str, dict[str, Any]]:
    if not OVERRIDES_PATH.exists():
        return {}
    with OVERRIDES_PATH.open("r", encoding="utf-8") as handle:
        raw = json.load(handle)
    return {str(item["source_id"]): item for item in raw.get("stars", []) if item.get("source_id")}


def load_distance_overrides() -> dict[str, dict[str, Any]]:
    if not DISTANCE_OVERRIDES_PATH.exists():
        return {}
    with DISTANCE_OVERRIDES_PATH.open("r", encoding="utf-8") as handle:
        raw = json.load(handle)
    return {str(item["source_id"]): item for item in raw.get("stars", []) if item.get("source_id")}


def apply_overrides(star: dict[str, Any], overrides: dict[str, dict[str, Any]]) -> dict[str, Any]:
    override = overrides.get(str(star["source_id"]))
    if not override:
        return star
    for key, value in override.items():
        if key == "source_id":
            continue
        star[key] = value
    return star


def fetch_gaia_csv(query: str) -> str:
    payload = urllib.parse.urlencode(
        {
            "REQUEST": "doQuery",
            "LANG": "ADQL",
            "FORMAT": "csv",
            "QUERY": query,
        }
    ).encode("utf-8")
    request = urllib.request.Request(
        GAIA_TAP_SYNC,
        data=payload,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read().decode("utf-8")


def ensure_columns(connection: sqlite3.Connection) -> None:
    existing_columns = {row[1] for row in connection.execute("PRAGMA table_info(stars)").fetchall()}
    columns = {
        "parallax_error_mas": "REAL",
        "parallax_over_error": "REAL",
        "distance_source": "TEXT",
        "distance_quality": "TEXT",
        "distance_reliable": "INTEGER NOT NULL DEFAULT 0",
    }
    for column_name, column_type in columns.items():
        if column_name not in existing_columns:
            connection.execute(f"ALTER TABLE stars ADD COLUMN {column_name} {column_type}")


def connect_db() -> sqlite3.Connection:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(DB_PATH)
    connection.execute("PRAGMA journal_mode=WAL")
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS stars (
          id TEXT PRIMARY KEY,
          source_id TEXT UNIQUE,
          common_name TEXT,
          catalog_name TEXT NOT NULL,
          has_established_name INTEGER NOT NULL DEFAULT 0,
          ra_deg REAL,
          dec_deg REAL,
          parallax_mas REAL,
          parallax_error_mas REAL,
          parallax_over_error REAL,
          distance_pc REAL,
          distance_ly REAL NOT NULL,
          distance_source TEXT,
          distance_quality TEXT,
          distance_reliable INTEGER NOT NULL DEFAULT 0,
          x_ly REAL NOT NULL,
          y_ly REAL NOT NULL,
          z_ly REAL NOT NULL,
          apparent_magnitude REAL,
          absolute_magnitude REAL,
          bp_rp REAL,
          temperature_k REAL,
          spectral_class TEXT,
          spectral_class_source TEXT,
          constellation_name TEXT,
          constellation_name_source TEXT,
          constellation TEXT,
          constellation_source TEXT,
          mass_solar REAL,
          mass_source TEXT,
          luminosity_solar REAL,
          luminosity_source TEXT,
          color_hex TEXT NOT NULL,
          color_source TEXT NOT NULL,
          raw_json TEXT,
          updated_at TEXT NOT NULL
        )
        """
    )
    ensure_columns(connection)
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS import_runs (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          source TEXT NOT NULL,
          query TEXT,
          fetched_at TEXT NOT NULL,
          row_count INTEGER NOT NULL
        )
        """
    )
    return connection


def parallax_quality(parallax: float | None, parallax_error: float | None) -> tuple[float | None, str, int]:
    if parallax is None or parallax <= 0 or parallax_error is None or parallax_error <= 0:
        return None, "unknown_parallax_error", 0
    parallax_over_error = parallax / parallax_error
    if parallax_over_error >= 10:
        return parallax_over_error, "high_parallax_snr", 1
    if parallax_over_error >= 5:
        return parallax_over_error, "medium_parallax_snr", 1
    return parallax_over_error, "low_parallax_snr", 0


def build_sun_row(now: str) -> dict[str, Any]:
    return {
        "id": "sun",
        "source_id": None,
        "common_name": "Solen",
        "catalog_name": "Sol",
        "has_established_name": 1,
        "ra_deg": None,
        "dec_deg": None,
        "parallax_mas": None,
        "parallax_error_mas": None,
        "parallax_over_error": None,
        "distance_pc": 0.0,
        "distance_ly": 0.0,
        "distance_source": "solar_reference",
        "distance_quality": "reference",
        "distance_reliable": 1,
        "x_ly": 0.0,
        "y_ly": 0.0,
        "z_ly": 0.0,
        "apparent_magnitude": -26.74,
        "absolute_magnitude": SUN_ABS_G_MAG,
        "bp_rp": 0.82,
        "temperature_k": 5772.0,
        "spectral_class": "G2V",
        "spectral_class_source": "standard_solar_reference",
        "constellation_name": None,
        "constellation_name_source": None,
        "constellation": None,
        "constellation_source": None,
        "mass_solar": 1.0,
        "mass_source": "standard_solar_reference",
        "luminosity_solar": 1.0,
        "luminosity_source": "standard_solar_reference",
        "color_hex": "#fff4d6",
        "color_source": "spectral_class",
        "raw_json": json.dumps({"note": "Solar reference row, not a Gaia DR3 source."}, ensure_ascii=False),
        "updated_at": now,
    }


def build_star(
    row: dict[str, str],
    overrides: dict[str, dict[str, Any]],
    distance_overrides: dict[str, dict[str, Any]],
    now: str,
) -> dict[str, Any] | None:
    source_id = row["source_id"]
    ra = optional_float(row, "ra")
    dec = optional_float(row, "dec")
    parallax = optional_float(row, "parallax")
    parallax_error = optional_float(row, "parallax_error")
    apparent_mag = optional_float(row, "phot_g_mean_mag")
    if ra is None or dec is None or parallax is None or parallax <= 0:
        return None

    distance_pc = 1000 / parallax
    distance_source = "gaia_dr3_parallax"
    parallax_over_error, distance_quality, distance_reliable = parallax_quality(parallax, parallax_error)
    distance_override = distance_overrides.get(str(source_id))
    if distance_override:
        override_distance_pc = distance_override.get("distance_pc")
        if isinstance(override_distance_pc, (int, float)) and override_distance_pc > 0:
            distance_pc = float(override_distance_pc)
            distance_source = str(distance_override.get("source", "external_distance_override"))
            distance_quality = str(distance_override.get("quality", "external_override"))
            distance_reliable = 1
    distance_ly = distance_pc * PARSEC_TO_LY
    x_ly, y_ly, z_ly = spherical_to_cartesian(ra, dec, distance_ly)
    bp_rp = optional_float(row, "bp_rp")
    temperature = optional_float(row, "teff_gspphot")
    spectral, spectral_source = estimate_spectral_class(bp_rp, temperature)
    color, color_source = color_for_spectral_class(spectral)
    abs_mag = absolute_magnitude(apparent_mag, distance_pc)
    luminosity, luminosity_source = estimate_luminosity(optional_float(row, "luminosity_gspphot"), abs_mag)
    mass, mass_source = estimate_mass(luminosity)

    star = {
        "id": f"gaia-dr3-{source_id}",
        "source_id": source_id,
        "common_name": None,
        "catalog_name": f"Gaia DR3 {source_id}",
        "has_established_name": 0,
        "ra_deg": ra,
        "dec_deg": dec,
        "parallax_mas": parallax,
        "parallax_error_mas": parallax_error,
        "parallax_over_error": parallax_over_error,
        "distance_pc": distance_pc,
        "distance_ly": distance_ly,
        "distance_source": distance_source,
        "distance_quality": distance_quality,
        "distance_reliable": distance_reliable,
        "x_ly": x_ly,
        "y_ly": y_ly,
        "z_ly": z_ly,
        "apparent_magnitude": apparent_mag,
        "absolute_magnitude": abs_mag,
        "bp_rp": bp_rp,
        "temperature_k": temperature,
        "spectral_class": spectral,
        "spectral_class_source": spectral_source,
        "constellation_name": None,
        "constellation_name_source": None,
        "constellation": None,
        "constellation_source": None,
        "mass_solar": mass,
        "mass_source": mass_source,
        "luminosity_solar": luminosity,
        "luminosity_source": luminosity_source,
        "color_hex": color,
        "color_source": color_source,
        "raw_json": json.dumps(row, ensure_ascii=False),
        "updated_at": now,
    }
    return apply_overrides(star, overrides)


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
    now = datetime.now(timezone.utc).isoformat()
    overrides = load_overrides()
    distance_overrides = load_distance_overrides()
    print("Fetching Gaia DR3 nearest-star sample...")
    try:
        nearest_csv_text = fetch_gaia_csv(NEAREST_GAIA_QUERY)
        print(f"Fetching Gaia DR3 bright-star supplement (G <= {BRIGHT_MAG_LIMIT:g})...")
        bright_csv_text = fetch_gaia_csv(BRIGHT_GAIA_QUERY)
    except HTTPError as exc:
        error_body = exc.read().decode("utf-8", errors="replace")
        print(f"Could not fetch Gaia DR3 data: HTTP {exc.code}\n{error_body}", file=sys.stderr)
        return 1
    except Exception as exc:
        print(f"Could not fetch Gaia DR3 data: {exc}", file=sys.stderr)
        return 1

    nearest_rows = list(csv.DictReader(io.StringIO(nearest_csv_text)))
    bright_rows = list(csv.DictReader(io.StringIO(bright_csv_text)))
    rows_by_source_id: dict[str, dict[str, str]] = {}
    for row in nearest_rows + bright_rows:
        rows_by_source_id[row["source_id"]] = row
    rows = list(rows_by_source_id.values())
    if not rows:
        print("Gaia DR3 query returned no rows.", file=sys.stderr)
        return 1

    connection = connect_db()
    with connection:
        upsert_star(connection, build_sun_row(now))
        imported = 1
        for row in rows:
            star = build_star(row, overrides, distance_overrides, now)
            if star is None:
                continue
            upsert_star(connection, star)
            imported += 1
        connection.execute(
            "INSERT INTO import_runs (source, query, fetched_at, row_count) VALUES (?, ?, ?, ?)",
            (
                "gaia_dr3_nearest_plus_bright",
                json.dumps(
                    {
                        "nearest_query": NEAREST_GAIA_QUERY.strip(),
                        "bright_query": BRIGHT_GAIA_QUERY.strip(),
                        "nearest_rows": len(nearest_rows),
                        "bright_rows": len(bright_rows),
                    },
                    ensure_ascii=False,
                ),
                now,
                imported,
            ),
        )

    print(
        f"Stored {imported} stars in {DB_PATH} "
        f"({len(nearest_rows)} nearest rows, {len(bright_rows)} bright rows, {len(rows)} unique Gaia sources)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
