#!/usr/bin/env python3
"""Enrich local Gaia stars with SIMBAD identifiers and IAU constellations."""

from __future__ import annotations

import csv
import io
import re
import sqlite3
import sys
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
LOCAL_DEPS = ROOT / ".python-deps"
if LOCAL_DEPS.exists():
    sys.path.insert(0, str(LOCAL_DEPS))

DB_PATH = ROOT / "data" / "stars.sqlite"
SIMBAD_TAP_SYNC = "https://simbad.cds.unistra.fr/simbad/sim-tap/sync"
CHUNK_SIZE = 80
SIMBAD_ENRICH_NEAREST_LIMIT = 1000
SIMBAD_ENRICH_BRIGHT_MAG_LIMIT = 7.0
CONSTELLATION_NAME_FIXES = {
    "Ophiucus": "Ophiuchus",
}
GREEK_BAYER_NAMES = {
    "alf": "Alfa",
    "bet": "Beta",
    "gam": "Gamma",
    "del": "Delta",
    "eps": "Epsilon",
    "zet": "Zeta",
    "eta": "Eta",
    "the": "Theta",
    "iot": "Jota",
    "kap": "Kappa",
    "lam": "Lambda",
    "mu.": "My",
    "nu.": "Ny",
    "ksi": "Xi",
    "omi": "Omikron",
    "pi.": "Pi",
    "rho": "Rho",
    "sig": "Sigma",
    "tau": "Tau",
    "ups": "Ypsilon",
    "phi": "Phi",
    "chi": "Chi",
    "psi": "Psi",
    "ome": "Omega",
}
CONSTELLATION_GENITIVES = {
    "And": "Andromedae",
    "Ant": "Antliae",
    "Aps": "Apodis",
    "Aqr": "Aquarii",
    "Aql": "Aquilae",
    "Ara": "Arae",
    "Ari": "Arietis",
    "Aur": "Aurigae",
    "Boo": "Bootis",
    "Cae": "Caeli",
    "Cam": "Camelopardalis",
    "Cnc": "Cancri",
    "CVn": "Canum Venaticorum",
    "CMa": "Canis Majoris",
    "CMi": "Canis Minoris",
    "Cap": "Capricorni",
    "Car": "Carinae",
    "Cas": "Cassiopeiae",
    "Cen": "Centauri",
    "Cep": "Cephei",
    "Cet": "Ceti",
    "Cha": "Chamaeleontis",
    "Cir": "Circini",
    "Col": "Columbae",
    "Com": "Comae Berenices",
    "CrA": "Coronae Australis",
    "CrB": "Coronae Borealis",
    "Crv": "Corvi",
    "Crt": "Crateris",
    "Cru": "Crucis",
    "Cyg": "Cygni",
    "Del": "Delphini",
    "Dor": "Doradus",
    "Dra": "Draconis",
    "Equ": "Equulei",
    "Eri": "Eridani",
    "For": "Fornacis",
    "Gem": "Geminorum",
    "Gru": "Gruis",
    "Her": "Herculis",
    "Hor": "Horologii",
    "Hya": "Hydrae",
    "Hyi": "Hydri",
    "Ind": "Indi",
    "Lac": "Lacertae",
    "Leo": "Leonis",
    "LMi": "Leonis Minoris",
    "Lep": "Leporis",
    "Lib": "Librae",
    "Lup": "Lupi",
    "Lyn": "Lyncis",
    "Lyr": "Lyrae",
    "Men": "Mensae",
    "Mic": "Microscopii",
    "Mon": "Monocerotis",
    "Mus": "Muscae",
    "Nor": "Normae",
    "Oct": "Octantis",
    "Oph": "Ophiuchi",
    "Ori": "Orionis",
    "Pav": "Pavonis",
    "Peg": "Pegasi",
    "Per": "Persei",
    "Phe": "Phoenicis",
    "Pic": "Pictoris",
    "Psc": "Piscium",
    "PsA": "Piscis Austrini",
    "Pup": "Puppis",
    "Pyx": "Pyxidis",
    "Ret": "Reticuli",
    "Sge": "Sagittae",
    "Sgr": "Sagittarii",
    "Sco": "Scorpii",
    "Scl": "Sculptoris",
    "Sct": "Scuti",
    "Ser": "Serpentis",
    "Sex": "Sextantis",
    "Tau": "Tauri",
    "Tel": "Telescopii",
    "Tri": "Trianguli",
    "TrA": "Trianguli Australis",
    "Tuc": "Tucanae",
    "UMa": "Ursae Majoris",
    "UMi": "Ursae Minoris",
    "Vel": "Velorum",
    "Vir": "Virginis",
    "Vol": "Volantis",
    "Vul": "Vulpeculae",
}
BAYER_ALIAS_RE = re.compile(r"^(?:\*\s*)?([a-z]{2,3}\.?)(?:\d*)\s+([A-Z][A-Za-z]{2})(?:\s+([A-Z][A-Za-z0-9]*))?$")
FLAMSTEED_ALIAS_RE = re.compile(r"^(?:\*\s*)?(\d{1,3})\s+([A-Z][A-Za-z]{2})(?:\s+([A-Z][A-Za-z0-9]*))?$")


def connect_db() -> sqlite3.Connection:
    if not DB_PATH.exists():
        raise SystemExit(f"Database not found: {DB_PATH}. Run scripts/fetch_gaia_dr3.py first.")
    connection = sqlite3.connect(DB_PATH)
    connection.row_factory = sqlite3.Row
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS star_aliases (
          star_id TEXT NOT NULL,
          alias TEXT NOT NULL,
          source TEXT NOT NULL,
          priority INTEGER NOT NULL DEFAULT 100,
          updated_at TEXT NOT NULL,
          PRIMARY KEY (star_id, alias),
          FOREIGN KEY (star_id) REFERENCES stars(id)
        )
        """
    )
    existing_columns = {
        row["name"] for row in connection.execute("PRAGMA table_info(stars)").fetchall()
    }
    for column_name in ("constellation_name", "constellation_name_source"):
        if column_name not in existing_columns:
            connection.execute(f"ALTER TABLE stars ADD COLUMN {column_name} TEXT")
    return connection


def adql_quote(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def query_simbad_for_source_ids(source_ids: list[str]) -> list[dict[str, str]]:
    in_list = ", ".join(adql_quote(f"Gaia DR3 {source_id}") for source_id in source_ids)
    query = f"""
    SELECT
      gaia.id AS matched_id,
      basic.main_id,
      basic.sp_type,
      basic.otype_txt,
      alias.id AS alias_id
    FROM ident AS gaia
    JOIN basic ON gaia.oidref = basic.oid
    JOIN ident AS alias ON alias.oidref = basic.oid
    WHERE gaia.id IN ({in_list})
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
        text = response.read().decode("utf-8")
    return list(csv.DictReader(io.StringIO(text)))


def alias_priority(alias: str) -> int:
    if alias.startswith("NAME "):
        return 1
    if alias.startswith("HIP "):
        return 10
    if alias.startswith("HD "):
        return 20
    if alias.startswith("GJ ") or alias.startswith("Gl "):
        return 30
    if alias.startswith("Gaia DR3 "):
        return 90
    return 60


def clean_common_name(identifier: str | None) -> str | None:
    if not identifier:
        return None
    if identifier.startswith("NAME "):
        return identifier.removeprefix("NAME ").strip()
    return None


def choose_common_name(main_id: str | None, aliases: set[str]) -> str | None:
    from_main = clean_common_name(main_id)
    if from_main:
        return from_main
    names = sorted(
        (clean_common_name(alias) for alias in aliases if clean_common_name(alias)),
        key=lambda value: (len(value or ""), value or ""),
    )
    return names[0] if names else None


def choose_catalog_name(current: str, aliases: set[str]) -> str:
    base_name = current.split(";", 1)[0]
    for prefix in ("HIP ", "HD ", "GJ ", "Gl "):
        matching = sorted(alias for alias in aliases if alias.startswith(prefix))
        if matching:
            return f"{base_name}; {matching[0]}"
    return base_name


def format_constellation_designation(alias: str) -> tuple[str, str] | None:
    bayer_match = BAYER_ALIAS_RE.match(alias)
    if bayer_match:
        greek_key, constellation_abbr, suffix = bayer_match.groups()
        greek_name = GREEK_BAYER_NAMES.get(greek_key)
        genitive = CONSTELLATION_GENITIVES.get(constellation_abbr)
        if greek_name and genitive:
            parts = [greek_name, genitive]
            if suffix:
                parts.append(suffix)
            return " ".join(parts), "simbad_bayer_designation"

    flamsteed_match = FLAMSTEED_ALIAS_RE.match(alias)
    if flamsteed_match:
        number, constellation_abbr, suffix = flamsteed_match.groups()
        genitive = CONSTELLATION_GENITIVES.get(constellation_abbr)
        if genitive:
            parts = [number, genitive]
            if suffix:
                parts.append(suffix)
            return " ".join(parts), "simbad_flamsteed_designation"

    return None


def choose_constellation_name(aliases: set[str]) -> tuple[str | None, str | None]:
    candidates = [formatted for alias in aliases if (formatted := format_constellation_designation(alias))]
    if not candidates:
        return None, None
    candidates.sort(key=lambda item: (0 if item[1] == "simbad_bayer_designation" else 1, len(item[0]), item[0]))
    return candidates[0]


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


def update_simbad(connection: sqlite3.Connection) -> int:
    nearest_rows = connection.execute(
        """
        SELECT id, source_id, catalog_name
        FROM stars
        WHERE source_id IS NOT NULL
        ORDER BY distance_ly
        LIMIT ?
        """
        ,
        (SIMBAD_ENRICH_NEAREST_LIMIT,),
    ).fetchall()
    bright_rows = connection.execute(
        """
        SELECT id, source_id, catalog_name
        FROM stars
        WHERE source_id IS NOT NULL
          AND apparent_magnitude IS NOT NULL
          AND apparent_magnitude <= ?
        ORDER BY apparent_magnitude ASC
        """,
        (SIMBAD_ENRICH_BRIGHT_MAG_LIMIT,),
    ).fetchall()
    rows_by_id = {row["id"]: row for row in [*nearest_rows, *bright_rows]}
    rows = list(rows_by_id.values())
    print(
        "SIMBAD enrichment target: "
        f"{len(rows)} unique stars "
        f"({len(nearest_rows)} nearest, {len(bright_rows)} bright G<={SIMBAD_ENRICH_BRIGHT_MAG_LIMIT:g})"
    )
    by_source_id = {str(row["source_id"]): row for row in rows}
    source_ids = list(by_source_id.keys())
    now = datetime.now(timezone.utc).isoformat()
    matched = 0

    for start in range(0, len(source_ids), CHUNK_SIZE):
        chunk = source_ids[start : start + CHUNK_SIZE]
        simbad_rows = query_simbad_for_source_ids(chunk)
        grouped: dict[str, dict[str, Any]] = {}
        for simbad_row in simbad_rows:
            source_id = simbad_row["matched_id"].removeprefix("Gaia DR3 ")
            group = grouped.setdefault(
                source_id,
                {
                    "main_id": simbad_row.get("main_id"),
                    "sp_type": simbad_row.get("sp_type"),
                    "aliases": set(),
                },
            )
            if simbad_row.get("alias_id"):
                group["aliases"].add(simbad_row["alias_id"])

        with connection:
            for source_id, group in grouped.items():
                star = by_source_id.get(source_id)
                if not star:
                    continue
                star_id = star["id"]
                aliases: set[str] = set(group["aliases"])
                if group.get("main_id"):
                    aliases.add(group["main_id"])
                common_name = choose_common_name(group.get("main_id"), aliases)
                catalog_name = choose_catalog_name(star["catalog_name"], aliases)
                constellation_name, constellation_name_source = choose_constellation_name(aliases)
                spectral_class = group.get("sp_type") or None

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
                        (star_id, alias, "simbad", alias_priority(alias), now),
                    )

                if spectral_class:
                    color_hex, color_source = color_for_spectral_class(spectral_class)
                    connection.execute(
                        """
                        UPDATE stars
                        SET common_name = COALESCE(?, common_name),
                            has_established_name = CASE WHEN ? IS NULL THEN has_established_name ELSE 1 END,
                            catalog_name = ?,
                            constellation_name = COALESCE(?, constellation_name),
                            constellation_name_source = COALESCE(?, constellation_name_source),
                            spectral_class = ?,
                            spectral_class_source = 'simbad',
                            color_hex = ?,
                            color_source = ?
                        WHERE id = ?
                        """,
                        (
                            common_name,
                            common_name,
                            catalog_name,
                            constellation_name,
                            constellation_name_source,
                            spectral_class,
                            color_hex,
                            color_source,
                            star_id,
                        ),
                    )
                else:
                    connection.execute(
                        """
                        UPDATE stars
                        SET common_name = COALESCE(?, common_name),
                            has_established_name = CASE WHEN ? IS NULL THEN has_established_name ELSE 1 END,
                            catalog_name = ?,
                            constellation_name = COALESCE(?, constellation_name),
                            constellation_name_source = COALESCE(?, constellation_name_source)
                        WHERE id = ?
                        """,
                        (common_name, common_name, catalog_name, constellation_name, constellation_name_source, star_id),
                    )
                matched += 1
        print(f"SIMBAD chunk {start // CHUNK_SIZE + 1}: matched {len(grouped)} objects")

    return matched


def update_constellations(connection: sqlite3.Connection) -> int:
    try:
        from astropy import units as u
        from astropy.coordinates import SkyCoord, get_constellation
    except Exception as exc:
        print(f"Skipping constellation enrichment; astropy is not available: {exc}", file=sys.stderr)
        return 0

    rows = connection.execute(
        """
        SELECT id, ra_deg, dec_deg
        FROM stars
        WHERE ra_deg IS NOT NULL AND dec_deg IS NOT NULL
        """
    ).fetchall()
    updated = 0
    with connection:
        for row in rows:
            coord = SkyCoord(ra=row["ra_deg"] * u.deg, dec=row["dec_deg"] * u.deg, frame="icrs")
            constellation = get_constellation(coord, short_name=False)
            constellation = CONSTELLATION_NAME_FIXES.get(constellation, constellation)
            connection.execute(
                """
                UPDATE stars
                SET constellation = ?,
                    constellation_source = 'astropy_iau_boundaries'
                WHERE id = ?
                """,
                (constellation, row["id"]),
            )
            updated += 1
    return updated


def main() -> int:
    connection = connect_db()
    simbad_matches = update_simbad(connection)
    constellation_updates = update_constellations(connection)
    print(f"Updated {simbad_matches} SIMBAD matches and {constellation_updates} constellations.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
