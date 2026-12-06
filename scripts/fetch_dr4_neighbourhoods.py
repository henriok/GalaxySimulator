#!/usr/bin/env python3
"""Fetch DR4 sources in a sphere around each Koinon homeworld (dense local bubbles).

For every homeworld in NEIGHBOURHOODS the sphere of RADIUS_LY around its chart
position is approximated server-side by a sky cone plus a raw parallax window
(with margin for the bias correction and the cone/sphere mismatch). A cone that
hits the 60 s TAP limit is split into declination bands and retried. The
builder (build_catalog_v2_neighbourhoods.py) applies the exact cut on
bias-corrected positions. Writes only under builds/DR4Neighbourhoods/.

Parallax errors at 800-3300 ly are a large fraction of the sphere radius: the
selected stars are "real Gaia stars measured to be about here", not a complete
or exact neighbourhood.
"""
from __future__ import annotations

import argparse
import json
import math
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import homeworlds

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "builds/DR4Neighbourhoods"
HELPER = ROOT / "builds/DR4Probe/async_query.py"
RADIUS_LY = 50.0
MIN_SNR = 4.5  # loose server cut; the builder applies the exact (bias-corrected) S/N >= 5
MARGIN_LY = 5.0
PLX_MARGIN_MAS = 0.05

# key, chart name (star_chart.xlsx). The Sun already has the 100 pc core.
# Ak'dor lies 1 ly from Niva: the Niva sphere covers it, so it is not fetched separately.
NEIGHBOURHOODS = (
    ("niva", "Niva"), ("selyx3", "Selyx 3"), ("vitas", "Vitas"),
    ("torum", "Torum's star"), ("herisson", "Herisson's star"), ("kargavagga", "Karga Vagga"),
    ("talashan", "Tal'Ashan"),
)
COLUMNS = ("source_id, ra, dec, parallax, parallax_error, tentative_parallax_bias, pmra, pmdec, ruwe, "
           "astrometry_origin, unreliable_astrometry, phot_g_mean_mag, bp_rp, teff, ag")


def centres(path: Path = homeworlds.CHART) -> dict:
    """key -> ICRS light-year position of each homeworld, from the star chart."""
    chart = homeworlds.read_chart(path)
    return {key: homeworlds.chart_to_icrs(*chart[name]) for key, name in NEIGHBOURHOODS}


def cone(position, radius_ly: float = RADIUS_LY):
    """(ra, dec, cone radius deg, parallax lo, parallax hi) covering the sphere with margin."""
    x, y, z = position
    d = math.hypot(x, y, z)
    r = radius_ly + MARGIN_LY
    ra = math.degrees(math.atan2(y, x)) % 360
    dec = math.degrees(math.asin(z / d))
    angle = math.degrees(math.asin(min(r / d, 1.0)))
    near_pc, far_pc = (d - r) / homeworlds.LY_PER_PC, (d + r) / homeworlds.LY_PER_PC
    return ra, dec, angle, 1000 / far_pc - PLX_MARGIN_MAS, 1000 / near_pc + PLX_MARGIN_MAS


def query(spec, band=None) -> str:
    ra, dec, angle, lo, hi = spec
    where = (f"1 = CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', {ra:.5f}, {dec:.5f}, {angle:.5f})) "
             f"AND parallax BETWEEN {lo:.4f} AND {hi:.4f} AND parallax_over_error >= {MIN_SNR} "
             "AND unreliable_astrometry = 'false'")
    if band:
        where += f" AND dec >= {band[0]:.5f} AND dec < {band[1]:.5f}"
    return f"SELECT {COLUMNS} FROM gaiadr4.gaia_source WHERE {where}"


def csv(stem: Path) -> Path:
    """The helper appends .csv to the name (stems contain dots, so no with_suffix)."""
    return Path(str(stem) + ".csv")


def run(name: Path, adql: str) -> bool:
    result = subprocess.run([sys.executable, str(HELPER), str(name), adql],
                            capture_output=True, text=True, timeout=1800)
    return result.returncode == 0 and csv(name).exists()


def fetch(key: str, spec, folder: Path, depth: int = 0, band=None) -> list:
    """Fetch one cone (or declination band); split in two on failure, up to 5 levels."""
    ra, dec, angle, _, _ = spec
    band = band or (dec - angle - 0.001, dec + angle + 0.001)
    stem = folder / f"{key}_{band[0]:.4f}_{band[1]:.4f}"
    if csv(stem).exists() or run(stem, query(spec, band)):
        return [csv(stem)]
    if depth >= 5:
        raise RuntimeError(f"{key}: band {band} still fails after {depth} splits")
    middle = (band[0] + band[1]) / 2
    return (fetch(key, spec, folder, depth + 1, (band[0], middle))
            + fetch(key, spec, folder, depth + 1, (middle, band[1])))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--radius-ly", type=float, default=RADIUS_LY)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--print-query", help="print the query of one homeworld key and exit")
    args = parser.parse_args()
    positions = centres()
    specs = {key: cone(pos, args.radius_ly) for key, pos in positions.items()}
    if args.print_query:
        print(query(specs[args.print_query]))
        return
    args.output.mkdir(parents=True, exist_ok=True)

    def one(key):
        files = fetch(key, specs[key], args.output)
        rows = sum(path.read_text().count("\n") - 1 for path in files)
        print(key, "rows", rows, flush=True)
        return key, {"files": [p.name for p in files], "rows": rows, "cone": specs[key],
                     "centre_ly": positions[key]}

    with ThreadPoolExecutor(args.workers) as pool:
        manifest = dict(pool.map(one, specs))
    (args.output / "manifest.json").write_text(json.dumps(
        {"radius_ly": args.radius_ly, "min_snr_server": MIN_SNR, "homeworlds": manifest}, indent=1) + "\n")


if __name__ == "__main__":
    main()
