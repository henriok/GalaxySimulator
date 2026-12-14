#!/usr/bin/env python3
"""Observer and world-building configuration for the catalog pipeline.

The public repository only knows the Sun. The homeworld observers, the trade
corridors, the homeworld neighbourhoods and the extra nebula spheres come from
the private Koïnon data (henriok/Koinon-data, data/pipeline.json), found via
KOINON_DATA or ../Koinon-data next to this repository. Without it every
pipeline stage builds the public, Sun-centred catalog.

Chart frame (private): positions in the author's star chart are converted to the
catalog frame (equatorial ICRS Cartesian light-years, like x_ly/y_ly/z_ly) with
heliocentric Galactic X_GC = -(x - sun_x), Y_rot = z, Z_NGP = y and
ICRS = A_G^T * galactic, A_G the Hipparcos ICRS->Galactic matrix.
"""
from __future__ import annotations

import json
import math
import os
import re
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KOINON_DATA = Path(os.environ.get("KOINON_DATA", ROOT.parent / "Koinon-data"))
CONFIG_PATH = KOINON_DATA / "data/pipeline.json"
NAKED_EYE_LIMIT = 6.5
LY_PER_PC = 3.261563777

# Hipparcos ICRS -> Galactic rotation (ESA 1997, vol. 1, sect. 1.5.3).
A_G = ((-0.0548755604162154, -0.8734370902348850, -0.4838350155487132),
       (0.4941094278755837, -0.4448296299600112, 0.7469822444972189),
       (-0.8676661490190047, -0.1980763734312015, 0.4559837761750669))

SUN_OBSERVER = ("sun", "Solen/Jorden", None, (0.0, 0.0, 0.0))


def _load_config() -> dict:
    if os.environ.get("GALAXY_PUBLIC") == "1" or not CONFIG_PATH.exists():
        return {}
    return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))


CONFIG = _load_config()
PRIVATE = bool(CONFIG)
CHART = Path(CONFIG.get("chart", "/nonexistent/star_chart.xlsx"))
SUN_CHART = tuple(CONFIG.get("sun_chart", (0.0, 0.0, 0.0)))
# key, Swedish label, chart name, expected ICRS ly (asserted to 0.1 ly against the chart).
OBSERVERS = tuple((o["key"], o["label"], o["chart_name"], tuple(o["position_ly"]))
                  for o in CONFIG.get("observers", ())) or (SUN_OBSERVER,)
LABELS = {key: label for key, label, _, _ in OBSERVERS}
# Homeworlds with the Sun's full outer sphere; corridor lanes (hub a, hub b, width factor);
# neighbourhood bubbles (key, chart name); nebula coverage spheres name -> (position ly, radius ly).
WIDE_OBSERVERS = tuple(CONFIG.get("wide_observers", ()))
LANES = tuple(tuple(lane) for lane in CONFIG.get("lanes", ()))
NEIGHBOURHOODS = tuple(tuple(n) for n in CONFIG.get("neighbourhoods", ()))
NEBULA_SPHERES = {s["name"]: (tuple(s["position_ly"]), s["radius_ly"]) for s in CONFIG.get("nebula_spheres", ())}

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


def chart_to_icrs(x: float, y: float, z: float, sun_chart: tuple = None) -> tuple:
    sun_chart = SUN_CHART if sun_chart is None else sun_chart
    galactic = (-(x - sun_chart[0]), z, y)
    return tuple(sum(A_G[j][i] * galactic[j] for j in range(3)) for i in range(3))


def observers(path: Path = None, tolerance_ly: float = 0.1) -> dict:
    """key -> ICRS ly position. With the chart available, positions are read from it and
    checked against OBSERVERS; otherwise the configured positions are used."""
    path = CHART if path is None else path
    if len(OBSERVERS) == 1 or not path.exists():
        return {key: expected for key, _, _, expected in OBSERVERS}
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
    """Configured observer positions (the Sun first)."""
    return [expected for _, _, _, expected in OBSERVERS]


def apparent_from(abs_mag: float, star_ly: tuple, observer_ly: tuple) -> float:
    """m_k = M_G0 + 5 log10(d_k / 10 pc); no extinction along the observer path."""
    d_pc = max(math.dist(star_ly, observer_ly) / LY_PER_PC, 1e-6)
    return abs_mag + 5 * math.log10(d_pc / 10)


if __name__ == "__main__":
    print("private" if PRIVATE else "public (Sun only)")
    for key, pos in observers().items():
        print(key, [round(v, 2) for v in pos], round(math.hypot(*pos), 1), "ly")
