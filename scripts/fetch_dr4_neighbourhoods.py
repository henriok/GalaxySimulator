#!/usr/bin/env python3
"""Fetch DR4 candidates for the tapered bubbles around each Koinon homeworld.

For every homeworld in NEIGHBOURHOODS the sphere of RADIUS_LY (the bubble's
outer edge, where the density has faded into the outer field) around its chart
position is approximated server-side by a sky cone plus a raw parallax window
(with margin for the bias correction and the cone/sphere mismatch). A cone that
hits the 60 s TAP limit is split into declination bands and retried. The
builder (build_catalog_v2_neighbourhoods.py) applies the exact distance-tapered
cut on bias-corrected positions. Writes only under builds/DR4Bubbles/.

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
OUT = ROOT / "builds/DR4Bubbles100pc"
HELPER = ROOT / "builds/DR4Probe/async_query.py"
# Same radii as Earth's 'Jämn täthet' core: edge = 100 pc, full density inside 30 ly (the slider default).
RADIUS_LY = 326.156
# Inside FULL_LY every star passing the quality cut is kept; the M_G0 limit then fades
# logarithmically from FAINT_LIMIT to the outer field's EDGE_LIMIT at RADIUS_LY.
FULL_LY = 30.0
FAINT_LIMIT = 16.0
EDGE_LIMIT = 0.5
# Nested fetch spheres (ly); see shells(). MAG_MARGIN covers bias correction and missing A_G.
SHELL_RADII_LY = (40.0, 60.0, 90.0, 120.0, 160.0, 210.0, 270.0)
MAG_MARGIN = 0.6
ROW_CAP = 50000  # ESA TAP async result limit: a capped result is truncated and must be split
MIN_SNR = 3.8  # loose server cut; the builder applies the exact (bias-corrected) S/N taper 5 -> 10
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


def shells(radius_ly: float = RADIUS_LY, full_ly: float = FULL_LY):
    """(sphere radius, server M_G0 limit or None) for nested spheres around a homeworld.

    The taper limit falls outward, so sphere k only needs stars brighter than the
    limit at its inner radius (the radius of sphere k-1), plus a margin for the
    bias correction and missing A_G. Inner spheres have no magnitude cut."""
    radii = [r for r in SHELL_RADII_LY if r < radius_ly] + [radius_ly]
    out, inner = [], None
    for r in radii:
        limit = None if inner is None or inner <= full_ly else taper_limit(inner, full_ly, radius_ly) + MAG_MARGIN
        out.append((r, limit))
        inner = r
    return out


def taper_limit(distance_ly: float, full_ly: float = FULL_LY, edge_ly: float = RADIUS_LY) -> float:
    """Absolute-magnitude limit of the taper: 16 inside full_ly, falling logarithmically to +0.5 at edge_ly."""
    if distance_ly <= full_ly:
        return FAINT_LIMIT
    t = min(math.log(distance_ly / full_ly) / math.log(edge_ly / full_ly), 1.0)
    return FAINT_LIMIT + (EDGE_LIMIT - FAINT_LIMIT) * t


def query(spec, band=None, limit=None) -> str:
    ra, dec, angle, lo, hi = spec
    where = (f"1 = CONTAINS(POINT('ICRS', ra, dec), CIRCLE('ICRS', {ra:.5f}, {dec:.5f}, {angle:.5f})) "
             f"AND parallax BETWEEN {lo:.4f} AND {hi:.4f} AND parallax_over_error >= {MIN_SNR} "
             "AND unreliable_astrometry = 'false'")
    if band:
        where += f" AND dec >= {band[0]:.5f} AND dec < {band[1]:.5f}"
    if limit is not None:
        # M_G0 + 10 = G - A_G + 5 log10(parallax mas); ABS guards LOG10 if evaluated early (no COALESCE in ADQL).
        mag = "phot_g_mean_mag{} + 5*LOG10(ABS(parallax) + 0.000001) < " + f"{limit + 10:.3f}"
        where += f" AND ((ag IS NOT NULL AND {mag.format(' - ag')}) OR (ag IS NULL AND {mag.format('')}))"
    return f"SELECT {COLUMNS} FROM gaiadr4.gaia_source WHERE {where}"


def csv(stem: Path) -> Path:
    """The helper appends .csv to the name (stems contain dots, so no with_suffix)."""
    return Path(str(stem) + ".csv")


def run(name: Path, adql: str) -> bool:
    result = subprocess.run([sys.executable, str(HELPER), str(name), adql],
                            capture_output=True, text=True, timeout=1800)
    if result.returncode != 0 or not csv(name).exists():
        return False
    if csv(name).read_text().count("\n") - 1 >= ROW_CAP:
        csv(name).rename(Path(str(name) + ".capped"))
        return False
    return True


def fetch(key: str, spec, folder: Path, limit=None, depth: int = 0, band=None) -> list:
    """Fetch one cone (or declination band); split in two on timeout or row cap, up to 8 levels."""
    ra, dec, angle, _, _ = spec
    band = band or (dec - angle - 0.001, dec + angle + 0.001)
    tag = "all" if limit is None else f"m{limit:.2f}"
    stem = folder / f"{key}_r{spec[2]:.4f}_{tag}_{band[0]:.4f}_{band[1]:.4f}"
    if csv(stem).exists() or run(stem, query(spec, band, limit)):
        return [csv(stem)]
    if depth >= 8:
        raise RuntimeError(f"{key}: band {band} still fails after {depth} splits")
    middle = (band[0] + band[1]) / 2
    return (fetch(key, spec, folder, limit, depth + 1, (band[0], middle))
            + fetch(key, spec, folder, limit, depth + 1, (middle, band[1])))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--radius-ly", type=float, default=RADIUS_LY)
    parser.add_argument("--workers", type=int, default=6)
    parser.add_argument("--only", nargs="*", help="homeworld keys to fetch (default all)")
    parser.add_argument("--print-query", help="print the queries of one homeworld key and exit")
    args = parser.parse_args()
    positions = centres()
    plan = {key: shells(args.radius_ly) for key in positions}
    if args.print_query:
        for r, limit in plan[args.print_query]:
            print(query(cone(positions[args.print_query], r), limit=limit))
        return
    args.output.mkdir(parents=True, exist_ok=True)
    jobs = [(key, r, limit) for key in (args.only or positions) for r, limit in plan[key]]

    def one(job):
        key, r, limit = job
        spec = cone(positions[key], r)
        files = fetch(key, spec, args.output, limit)
        rows = sum(path.read_text().count("\n") - 1 for path in files)
        print(key, r, limit, "rows", rows, "files", len(files), flush=True)
        return job, {"files": [p.name for p in files], "rows": rows, "cone": spec}

    with ThreadPoolExecutor(args.workers) as pool:
        results = list(pool.map(one, jobs))
    manifest = {key: {"centre_ly": positions[key], "shells": []} for key in positions}
    for (key, r, limit), entry in results:
        manifest[key]["shells"].append({"radius_ly": r, "abs_limit_server": limit, **entry})
    (args.output / "manifest.json").write_text(json.dumps(
        {"radius_ly": args.radius_ly, "full_ly": FULL_LY, "min_snr_server": MIN_SNR, "homeworlds": manifest},
        indent=1) + "\n")


if __name__ == "__main__":
    main()
