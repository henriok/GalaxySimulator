#!/usr/bin/env python3
"""Export a versioned, offline catalog for the native Mac application."""

import argparse
import hashlib
import json
import math
import sqlite3
import struct
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# x, y, z, distance, apparent magnitude, rgba, flags, render index, Earth-line extinction A_G (0 if unknown).
RECORD = struct.Struct("<dddffIIIf")
HEADER = struct.Struct("<8sIIQ")
MAGIC = b"GALAXY01"


def export_catalog(source: Path, output: Path) -> dict:
    # Publish the manifest last; an interrupted replacement fails validation.
    output.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(f"{source.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        rows = db.execute("SELECT * FROM stars ORDER BY distance_ly, id").fetchall()
        aliases = db.execute(
            "SELECT star_id, alias, priority FROM star_aliases ORDER BY star_id, priority, alias"
        ).fetchall()
    if not rows:
        raise ValueError("The source catalog is empty")

    with tempfile.TemporaryDirectory(dir=output.parent) as temporary:
        staging = Path(temporary)
        binary = staging / "stars.bin"
        metadata = staging / "metadata.sqlite"
        columns = [key for key in rows[0].keys() if key not in ("raw_json", "source_type")]
        with binary.open("wb") as stream, sqlite3.connect(metadata) as target:
            stream.write(HEADER.pack(MAGIC, 1, RECORD.size, len(rows)))
            # Keep IDs as text: Gaia source identifiers exceed precise floating-point range.
            definitions = []
            for column in columns:
                if column in {"has_established_name", "distance_reliable"}:
                    kind = "INTEGER"
                elif column.endswith(("_ly", "_pc", "_deg", "_mas")) or column.startswith("apparent_mag_") or column in {
                    "parallax_over_error", "apparent_magnitude", "absolute_magnitude",
                    "bp_rp", "temperature_k", "mass_solar", "luminosity_solar", "extinction_ag_mag",
                }:
                    kind = "REAL"
                else:
                    kind = "TEXT"
                definitions.append(f'"{column}" {kind}')
            target.execute(
                "CREATE TABLE stars (render_index INTEGER PRIMARY KEY, "
                + ", ".join(definitions) + ", source_type TEXT NOT NULL)"
            )
            target.execute("CREATE UNIQUE INDEX stars_id ON stars(id)")
            target.execute("CREATE INDEX stars_common_name ON stars(common_name COLLATE NOCASE)")
            target.execute("CREATE INDEX stars_catalog_name ON stars(catalog_name COLLATE NOCASE)")
            target.execute("CREATE TABLE aliases (render_index INTEGER NOT NULL, alias TEXT NOT NULL, priority INTEGER NOT NULL)")
            target.execute("CREATE INDEX aliases_name ON aliases(alias COLLATE NOCASE)")
            target.execute("CREATE INDEX aliases_star ON aliases(render_index, priority)")
            indices = {row["id"]: index for index, row in enumerate(rows)}
            target.executemany("INSERT INTO aliases VALUES (?, ?, ?)",
                               [(indices[a["star_id"]], a["alias"], a["priority"]) for a in aliases])
            placeholders = ",".join("?" for _ in range(len(columns) + 2))
            for index, row in enumerate(rows):
                values = [row[key] for key in ("x_ly", "y_ly", "z_ly", "distance_ly")]
                if not all(value is not None and math.isfinite(value) for value in values) or values[3] < 0:
                    raise ValueError(f"Invalid coordinates or distance: {row['id']}")
                magnitude = row["apparent_magnitude"]
                if magnitude is not None and not math.isfinite(magnitude):
                    raise ValueError(f"Invalid magnitude: {row['id']}")
                color = row["color_hex"]
                if len(color) != 7 or not color.startswith("#"):
                    raise ValueError(f"Invalid color: {row['id']}")
                rgb = int(color[1:], 16)
                # Color bytes are R, G, B, A; flags: reliable, labelable, common name, Sun, always kept by
                # 'Jämn täthet' (exoplanet host, Koinon link or corridor member; v0.8.0).
                rgba = ((rgb >> 16) & 255) | (((rgb >> 8) & 255) << 8) | ((rgb & 255) << 16) | (255 << 24)
                flags = (int(bool(row["distance_reliable"]))
                         | (int(bool(row["common_name"] or row["constellation_name"])) << 1)
                         | (int(bool(row["common_name"])) << 2)
                         | (int(row["id"] == "sun") << 3)
                         | (int("_keep_" in (row["selection"] or "") if "selection" in row.keys() else 0) << 4))
                extinction = row["extinction_ag_mag"] if "extinction_ag_mag" in row.keys() else None
                if extinction is None or not math.isfinite(extinction) or extinction < 0:
                    extinction = 0.0
                stream.write(RECORD.pack(*values, magnitude if magnitude is not None else math.nan,
                                         rgba, flags, index, extinction))
                source_type = row["source_type"] if "source_type" in row.keys() and row["source_type"] else (
                    "solar_reference" if row["id"] == "sun" else (
                        "simbad_supplement" if row["id"].startswith("simbad-") else "gaia_dr3"))
                target.execute(f"INSERT INTO stars VALUES ({placeholders})",
                               [index, *[row[key] for key in columns], source_type])
            target.execute("PRAGMA user_version = 1")
        files = {}
        for path in (binary, metadata):
            files[path.name] = {"bytes": path.stat().st_size,
                                "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
        manifest = {
            "schemaVersion": 1, "generatedAt": datetime.now(timezone.utc).isoformat(),
            "totalStars": len(rows), "recordBytes": RECORD.size,
            "coordinateSystem": "equatorial-cartesian", "positionUnit": "light_year",
            "files": files,
        }
        (staging / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        for name in ("stars.bin", "metadata.sqlite", "manifest.json"):
            (staging / name).replace(output / name)
    return manifest


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, default=ROOT / "data/stars.sqlite")
    parser.add_argument("--output", type=Path, default=ROOT / "mac/Catalog")
    args = parser.parse_args()
    manifest = export_catalog(args.database, args.output)
    print(f"Exported {manifest['totalStars']} stars to {args.output}")
    for name, info in manifest["files"].items():
        print(f"  {name}: {info['bytes']:,} bytes")


if __name__ == "__main__":
    main()
