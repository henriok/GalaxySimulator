#!/usr/bin/env python3
"""Builds the Koinon world-building layer from the author's star chart.

Input: star_chart.xlsx (stdlib only, no openpyxl). Output: data/koinon/star_chart.json
with every chart star converted to the app's frame (equatorial ICRS Cartesian
light-years, same as x_ly/y_ly/z_ly in metadata.sqlite).

Chart frame (docs/koinon-layer-plan.md): origin at Niva, the Sun at chart
(1250, 0, 0); +x from the Galactic Centre outwards through Niva to the Sun,
y = above/below the Galactic plane, z = along Galactic rotation.
Heliocentric Galactic: X_GC = -(x - 1250), Y_rot = z, Z_NGP = y, then
ICRS = A_G^T * galactic with A_G the Hipparcos ICRS->Galactic matrix.

The four real stars (Sun, alpha Cen A/B, tau Ceti) are linked to catalog
objects by designation (HD number or the Sun), never by position; the
position check only guards against a broken coordinate transform.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import sqlite3
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHART = Path("/Users/henrik/Library/CloudStorage/OneDrive-iO/SciFi-värld/Värld/star_chart.xlsx")
OUT = ROOT / "data/koinon/star_chart.json"
CATALOG = ROOT / "mac/Catalog/metadata.sqlite"
SUN_CHART = (1250.0, 0.0, 0.0)
LY_PER_PC = 3.261563777

# Hipparcos ICRS -> Galactic rotation (ESA 1997, vol. 1, sect. 1.5.3).
A_G = ((-0.0548755604162154, -0.8734370902348850, -0.4838350155487132),
       (0.4941094278755837, -0.4448296299600112, 0.7469822444972189),
       (-0.8676661490190047, -0.1980763734312015, 0.4559837761750669))

# Species homeworlds named by the author (2026-12-06). Not the same as colony class
# "Core world", which also covers regional capitals.
HOMEWORLDS = ("Niva", "Ak'dor", "Selyx 3", "Vitas", "Torum's star", "Herisson's star",
              "Karga Vagga", "Solen", "Tal'Ashan")

# Real stars in the chart: chart name -> catalog designation used for linking.
REAL_STARS = {"Solen": "sun", "Alfa Centauri A": "HD 128620", "Alfa Centauri B": "HD 128621",
              "Tau Ceti": "HD 10700"}

COLUMNS = {"A": "chart_index", "B": "x", "C": "y", "D": "z", "E": "d", "F": "author_color",
           "G": "spectral_class", "H": "mass_solar", "I": "luminosity_solar", "J": "abs_mag_v",
           "K": "name", "L": "catalog_name", "M": "colony_class", "N": "affiliation", "O": "description"}
_NS = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}

# Main-sequence effective temperature per spectral subtype (Pecaut & Mamajek 2013, V).
TEFF_V = {"O": (41000, 31500), "B": (31500, 10700), "A": (9700, 7400), "F": (7220, 6000),
          "G": (5920, 5340), "K": (5280, 3940), "M": (3850, 2400)}


def teff_for(spectral_class: str | None) -> float | None:
    """Coarse Teff from 'G2V'-style classes: linear within the letter between subtypes 0 and 9."""
    match = re.match(r"\s*([OBAFGKM])(\d(?:\.\d)?)?", spectral_class or "")
    if not match:
        return None
    hot, cool = TEFF_V[match.group(1)]
    subtype = float(match.group(2) or 5)
    return hot + (cool - hot) * subtype / 9.5


def blackbody_hex(teff: float) -> str:
    """sRGB hex for a blackbody (Helland's fit to the CIE 1964 Planckian locus), white-balanced to ~6500 K."""
    t = teff / 100
    red = 255 if t <= 66 else 329.698727446 * (t - 60) ** -0.1332047592
    green = 99.4708025861 * math.log(t) - 161.1195681661 if t <= 66 else 288.1221695283 * (t - 60) ** -0.0755148492
    blue = 255 if t >= 66 else (0 if t <= 19 else 138.5177312231 * math.log(t - 10) - 305.0447927307)
    return "#" + "".join(f"{int(max(0, min(255, c))):02X}" for c in (red, green, blue))


def chart_to_icrs(x: float, y: float, z: float) -> tuple:
    galactic = (-(x - SUN_CHART[0]), z, y)
    return tuple(sum(A_G[j][i] * galactic[j] for j in range(3)) for i in range(3))


def read_rows(path: Path) -> list[dict]:
    """Data rows of sheet1 with named columns (header row and the legend table are skipped)."""
    with zipfile.ZipFile(path) as archive:
        shared = []
        if "xl/sharedStrings.xml" in archive.namelist():
            root = ET.fromstring(archive.read("xl/sharedStrings.xml"))
            shared = ["".join(t.text or "" for t in si.iter(f"{{{_NS['m']}}}t")) for si in root]
        sheet = ET.fromstring(archive.read("xl/worksheets/sheet1.xml"))
    rows = []
    for row in sheet.find("m:sheetData", _NS):
        cells = {}
        for cell in row:
            column = re.match(r"[A-Z]+", cell.get("r")).group()
            if column not in COLUMNS:
                continue
            value = cell.find("m:v", _NS)
            text = "".join(t.text or "" for t in cell.iter(f"{{{_NS['m']}}}t"))
            raw = (shared[int(value.text)] if cell.get("t") == "s" else value.text) if value is not None else text
            if raw not in (None, ""):
                cells[COLUMNS[column]] = raw.strip()
        if cells.get("name") and cells.get("x") not in (None, "x"):
            rows.append(cells)
    return rows


def number(text: str | None) -> float | None:
    try:
        value = float(text)
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) else None


def link_real(db: sqlite3.Connection, designation: str) -> dict:
    """Catalog object for a designation by exact alias (or the Sun's id); never by position."""
    if designation == "sun":
        row = db.execute("SELECT render_index, id, x_ly, y_ly, z_ly FROM stars WHERE id = 'sun'").fetchone()
    else:
        # SIMBAD pads designations ("HD  10700"); compare with collapsed whitespace.
        row = db.execute("SELECT s.render_index, s.id, s.x_ly, s.y_ly, s.z_ly FROM stars s JOIN aliases a "
                         "ON a.render_index = s.render_index WHERE a.alias = ? OR "
                         "REPLACE(REPLACE(REPLACE(a.alias, '   ', ' '), '  ', ' '), '  ', ' ') = ?",
                         (designation, designation)).fetchone()
    if row is None:
        raise ValueError(f"Real Koinon star {designation} not in catalog")
    return {"render_index": row[0], "id": row[1], "position_ly": row[2:5]}


def build(chart: Path = CHART, catalog: Path = CATALOG) -> dict:
    rows = read_rows(chart)
    db = sqlite3.connect(f"file:{catalog}?mode=ro", uri=True)
    stars, seen = [], set()
    for row in rows:
        name = row["name"]
        if name in seen:
            raise ValueError(f"Duplicate chart name: {name}")
        seen.add(name)
        x, y, z = (float(row[k]) for k in "xyz")
        position = chart_to_icrs(x, y, z)
        distance_ly = math.hypot(*position)
        abs_mag = number(row.get("abs_mag_v"))
        teff = teff_for(row.get("spectral_class"))
        star = {
            "id": f"koinon-{int(float(row['chart_index'])):03d}",
            "name": name,
            "chart_index": int(float(row["chart_index"])),
            "chart_ly": [x, y, z],
            "distance_from_niva_ly": math.hypot(x, y, z),
            "position_ly": [round(v, 4) for v in position],
            "distance_ly": round(distance_ly, 4),
            "spectral_class": row.get("spectral_class"),
            "teff_k": round(teff) if teff else None,
            "color_hex": blackbody_hex(teff) if teff else (row.get("author_color") or "#FFFFFF"),
            "author_color": row.get("author_color"),
            "mass_solar": number(row.get("mass_solar")),
            "luminosity_solar": number(row.get("luminosity_solar")),
            "abs_mag_v": abs_mag,
            "apparent_mag_from_sun": (round(abs_mag + 5 * math.log10(distance_ly / LY_PER_PC / 10), 3)
                                      if abs_mag is not None and distance_ly > 0.01 else None),
            "colony_class": row.get("colony_class"),
            "affiliation": row.get("affiliation"),
            "description": row.get("description"),
            "homeworld": name in HOMEWORLDS,
            "catalog_designation": REAL_STARS.get(name) or row.get("catalog_name"),
            "catalog_link": None,
        }
        if name in REAL_STARS:
            link = link_real(db, REAL_STARS[name])
            offset = math.dist(position, link["position_ly"])
            # Chart coordinates are rounded to 0.01 ly; a larger offset means a broken transform.
            if offset > 0.5:
                raise ValueError(f"{name}: chart position is {offset:.2f} ly from catalog object {link['id']}")
            star["catalog_link"] = {"id": link["id"], "render_index": link["render_index"], "offset_ly": round(offset, 4)}
        stars.append(star)
    missing = set(HOMEWORLDS) - seen
    if missing or len(stars) != 356 or sum(s["catalog_link"] is not None for s in stars) != len(REAL_STARS):
        raise ValueError(f"Unexpected chart content: {len(stars)} stars, missing homeworlds {missing}")
    return {
        "schema_version": 1,
        "source": str(chart.name),
        "coordinate_system": "ICRS equatorial Cartesian, heliocentric (same as catalog x_ly/y_ly/z_ly)",
        "position_unit": "ly",
        "transform": "chart origin Niva, Sun at chart (1250,0,0); X_GC=-(x-1250), Y_rot=z, Z_NGP=y; ICRS = A_G^T galactic",
        "color": "blackbody sRGB from main-sequence Teff of the spectral class (Pecaut & Mamajek); author colour kept as author_color",
        "stars": stars,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chart", type=Path, default=CHART)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args()
    data = build(args.chart, args.catalog)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    stars = data["stars"]
    print(f"{len(stars)} Koinon stars, {sum(s['homeworld'] for s in stars)} homeworlds, "
          f"{sum(s['catalog_link'] is not None for s in stars)} linked -> {args.out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
