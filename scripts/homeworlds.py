#!/usr/bin/env python3
"""Observer configuration for naked-eye visibility (Koinon homeworlds).

Single place for observers: add a new homeworld by appending to OBSERVERS
(key, Swedish label, chart name in star_chart.xlsx, expected ICRS position).
Positions are read from the world-building star chart and converted to the
catalog frame (equatorial ICRS Cartesian light-years, like x_ly/y_ly/z_ly).

Chart frame: origin at Niva, the Sun at chart (1250, 0, 0). Heliocentric
Galactic: X_GC = -(x - 1250), Y_rot = z, Z_NGP = y; ICRS = A_G^T * galactic
with A_G the Hipparcos ICRS->Galactic matrix.
"""
from __future__ import annotations

import math
import re
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

CHART = Path("/Users/henrik/Library/CloudStorage/OneDrive-iO/SciFi-värld/Värld/star_chart.xlsx")
SUN_CHART = (1250.0, 0.0, 0.0)
NAKED_EYE_LIMIT = 6.5
LY_PER_PC = 3.261563777

# Hipparcos ICRS -> Galactic rotation (ESA 1997, vol. 1, sect. 1.5.3).
A_G = ((-0.0548755604162154, -0.8734370902348850, -0.4838350155487132),
       (0.4941094278755837, -0.4448296299600112, 0.7469822444972189),
       (-0.8676661490190047, -0.1980763734312015, 0.4559837761750669))

# key, Swedish label, chart name, expected ICRS ly (verified 2026-12-06; asserted to 0.1 ly).
OBSERVERS = (
    ("sun", "Solen/Jorden", None, (0.0, 0.0, 0.0)),
    ("niva", "Niva", "Niva", (-68.59, -1091.80, -604.79)),
    ("talashan", "Tal'Ashan", "Tal'Ashan", (452.19, -2691.21, -1901.73)),
    ("kargavagga", "Karga Vagga", "Karga Vagga", (-7.92, -771.85, 282.51)),
)
LABELS = {key: label for key, label, _, _ in OBSERVERS}

_NS = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}


def read_chart(path: Path = CHART) -> dict:
    """name -> (x, y, z) chart coordinates from sheet1 (stdlib only)."""
    with zipfile.ZipFile(path) as archive:
        shared = []
        if "xl/sharedStrings.xml" in archive.namelist():
            root = ET.fromstring(archive.read("xl/sharedStrings.xml"))
            shared = ["".join(t.text or "" for t in si.iter(f"{{{_NS['m']}}}t")) for si in root]
        sheet = ET.fromstring(archive.read("xl/worksheets/sheet1.xml"))
    out = {}
    for row in sheet.find("m:sheetData", _NS):
        cells = {}
        for cell in row:
            column = re.match(r"[A-Z]+", cell.get("r")).group()
            value = cell.find("m:v", _NS)
            text = "".join(t.text or "" for t in cell.iter(f"{{{_NS['m']}}}t"))
            if value is not None:
                cells[column] = shared[int(value.text)] if cell.get("t") == "s" else value.text
            elif text:
                cells[column] = text
        name = (cells.get("K") or "").strip()
        try:
            out[name] = tuple(float(cells[c]) for c in "BCD")
        except (KeyError, TypeError, ValueError):
            continue
    return out


def chart_to_icrs(x: float, y: float, z: float) -> tuple:
    galactic = (-(x - SUN_CHART[0]), z, y)
    return tuple(sum(A_G[j][i] * galactic[j] for j in range(3)) for i in range(3))


def observers(path: Path = CHART, tolerance_ly: float = 0.1) -> dict:
    """key -> ICRS ly position, read from the chart and checked against OBSERVERS."""
    chart = read_chart(path)
    result = {}
    for key, _, name, expected in OBSERVERS:
        position = (0.0, 0.0, 0.0) if name is None else chart_to_icrs(*chart[name])
        error = math.dist(position, expected)
        if error > tolerance_ly:
            raise ValueError(f"{key}: chart position {position} differs from expected {expected} by {error:.3f} ly")
        result[key] = position
    return result


def expected_positions() -> list:
    """Observer positions, read from the chart (asserted against OBSERVERS)."""
    return list(observers().values())


def apparent_from(abs_mag: float, star_ly: tuple, observer_ly: tuple) -> float:
    """m_k = M_G0 + 5 log10(d_k / 10 pc); no extinction along the observer path."""
    d_pc = max(math.dist(star_ly, observer_ly) / LY_PER_PC, 1e-6)
    return abs_mag + 5 * math.log10(d_pc / 10)


if __name__ == "__main__":
    for key, pos in observers().items():
        print(key, [round(v, 2) for v in pos], round(math.hypot(*pos), 1), "ly")
