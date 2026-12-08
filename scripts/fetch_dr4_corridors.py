#!/usr/bin/env python3
"""Fetch DR4 candidates for the Koinon trade corridors (scripts/corridors.py, docs section 17).

Each lane is covered by points along its axis; around every point nested spheres
(radii in units of the lane's widest local width) are fetched as sky cones with a
raw parallax window (fetch_dr4_neighbourhoods.cone/query/fetch: S/N >= 3.8,
unreliable_astrometry = false, row-cap and timeout splitting). Each sphere only asks
for stars brighter than the corridor limit at the previous radius + MAG_MARGIN.
Stars within 100 pc of the Sun are already in the core, so parallax is capped there.
The builder applies the exact rule. Writes only under builds/DR4Corridors/.
"""
from __future__ import annotations

import argparse
import json
import math
import re
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import corridors
import fetch_dr4_neighbourhoods as nb
import homeworlds

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "builds/DR4Corridors"
SHELLS_W = (1.25, 2.0, corridors.REACH_SIGMA)  # sphere radii in units of the widest local width
STEP_W = 1.5  # axis points every STEP_W nominal widths
MAG_MARGIN = 0.6
CORE_PLX = 10.3  # mas; nearer stars are all in core_100pc already


def lane_points(lane, positions):
    """(f, centre, widest local width) for points spaced about one width apart along the lane."""
    a, b = positions[lane[0]], positions[lane[1]]
    length = math.dist(a, b)
    step = STEP_W * corridors.SIGMA_LY * lane[2]
    n = max(2, int(math.ceil(length / step)) + 1)
    out = []
    for i in range(n):
        f = i / (n - 1)
        centre = tuple(ai + f * (bi - ai) for ai, bi in zip(a, b))
        lo, hi = max(0.0, f - 1 / (n - 1)), min(1.0, f + 1 / (n - 1))
        widest = max(corridors.width(lane, lo + (hi - lo) * k / 8) for k in range(9))
        out.append((f, centre, widest))
    return out


def shells(widest, half_step=0.0):
    """(radius ly, server M_G0 limit or None) nested spheres around one axis point. A star outside
    sphere k-1 can still be as close as sqrt(r_{k-1}^2 - half_step^2) to the axis, so the limit is
    taken there (with the widest local width, i.e. the faintest limit)."""
    out, inner = [], None
    for k in SHELLS_W:
        r = k * widest
        limit = None
        if inner is not None:
            u = math.sqrt(max(inner * inner - half_step * half_step, 0.0)) / widest
            limit = corridors.limits(1 - math.exp(-u * u / 2))[0] + MAG_MARGIN
        out.append((r, limit))
        inner = r
    return out


def cone(centre, r):
    """Sky cone + parallax window; parallax capped at the core edge (Sun end of the lanes)."""
    if math.hypot(*centre) <= r + nb.MARGIN_LY:
        # The sphere contains the Sun: use the whole sky out to its far edge.
        far_pc = (math.hypot(*centre) + r + nb.MARGIN_LY) / homeworlds.LY_PER_PC
        return 0.0, 0.0, 180.0, 1000 / far_pc - nb.PLX_MARGIN_MAS, CORE_PLX
    nb_spec = nb.cone(centre, r)
    return nb_spec[0], nb_spec[1], nb_spec[2], nb_spec[3], min(nb_spec[4], CORE_PLX)


def retry_band(key, spec, folder, limit, band, sectors=16):
    """Last resort for a dense band (Galactic Centre): split it into RA sectors, each also dec-split."""
    files = []
    width = 360.0 / sectors
    for k in range(sectors):
        lo, hi = k * width, (k + 1) * width
        sub = folder / f"{key}_r{spec[2]:.4f}_m{limit:.2f}_{band[0]:.4f}_{band[1]:.4f}_ra{lo:.0f}"
        adql = nb.query(spec, band, limit) + f" AND ra >= {lo:.3f} AND ra < {hi:.3f}"
        for attempt in range(3):
            if nb.csv(sub).exists() or nb.run(sub, adql):
                files.append(nb.csv(sub))
                break
        else:
            raise RuntimeError(f"{key}: RA sector {lo}-{hi} of band {band} fails")
    # Merged result under the band's own name, so nb.fetch treats the band as done.
    stem = folder / f"{key}_r{spec[2]:.4f}_m{limit:.2f}_{band[0]:.4f}_{band[1]:.4f}"
    lines = [files[0].read_text().splitlines()[0]]
    for path in files:
        lines += path.read_text().splitlines()[1:]
        path.rename(str(path) + ".part")
    nb.csv(stem).write_text("\n".join(lines) + "\n")
    return []


def plan(positions, lanes=corridors.LANES):
    jobs = []
    for lane in lanes:
        for i, (f, centre, widest) in enumerate(lane_points(lane, positions)):
            half_step = math.dist(positions[lane[0]], positions[lane[1]]) / max(len(lane_points(lane, positions)) - 1, 1) / 2
            for r, limit in shells(widest, half_step):
                spec = cone(centre, r)
                if spec[4] <= spec[3]:
                    continue  # entirely inside the core
                jobs.append((f"{corridors.lane_key(lane)}_{i:03d}", r, limit, spec))
    return jobs


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUT)
    parser.add_argument("--workers", type=int, default=6)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    positions = homeworlds.observers()
    jobs = plan(positions)
    print("jobs", len(jobs), flush=True)
    if args.dry_run:
        for key, r, limit, spec in jobs[:8]:
            print(key, round(r, 1), limit, [round(v, 3) for v in spec])
        return
    args.output.mkdir(parents=True, exist_ok=True)

    def one(job):
        key, r, limit, spec = job
        try:
            files = nb.fetch(key, spec, args.output, limit)
        except RuntimeError as error:
            files = None
            for _ in range(12):  # rescue one dense band at a time (Galactic Centre)
                band = re.search(r"band \(([-\d.e]+), ([-\d.e]+)\)", str(error))
                try:
                    if not band:
                        raise error
                    retry_band(key, spec, args.output, limit, (float(band[1]), float(band[2])))
                    files = nb.fetch(key, spec, args.output, limit)
                    break
                except RuntimeError as next_error:
                    error = next_error
            if files is None:
                print("FAILED", key, round(r, 1), error, flush=True)
                return {"key": key, "radius_ly": r, "abs_limit_server": limit, "cone": spec, "failed": str(error)}
        rows = sum(path.read_text().count("\n") - 1 for path in files)
        print(key, round(r, 1), limit, "rows", rows, "files", len(files), flush=True)
        return {"key": key, "radius_ly": r, "abs_limit_server": limit, "cone": spec,
                "files": [p.name for p in files], "rows": rows}

    with ThreadPoolExecutor(args.workers) as pool:
        results = list(pool.map(one, jobs))
    (args.output / "manifest.json").write_text(json.dumps(
        {"lanes": [list(l) for l in corridors.LANES], "sigma_ly": corridors.SIGMA_LY,
         "min_snr_server": nb.MIN_SNR, "jobs": results}, indent=1) + "\n")


if __name__ == "__main__":
    main()
