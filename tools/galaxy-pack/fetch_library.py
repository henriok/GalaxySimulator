#!/usr/bin/env python3
"""Fetches the Gaia DR4 selections of the catalogue library (resumable; rerun to continue).

    python3 tools/galaxy-pack/fetch_library.py [name ...]

Results go to builds/Library/fetch/<name>/ (CSV parts and manifest.json).
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gaia_fetch import PartitionedFetch  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "builds/Library/fetch"
GOOD = "unreliable_astrometry = 'false'"
ABS_G = "phot_g_mean_mag + 5*LOG10(ABS(parallax)/100 + 0.000001)"

# name: (ADQL condition, initial partitions)
SELECTIONS = {
    # Everything Gaia measured within 100 pc (about 286,000 sources).
    "local-100pc": (f"parallax >= 10 AND {GOOD}", 64),
    # White dwarfs within 500 pc: blue and far below the main sequence (about 164,000).
    "white-dwarfs-500pc": (f"parallax >= 2 AND parallax_over_error >= 10 AND {GOOD} AND bp_rp < 0.8 "
                           f"AND {ABS_G} > 10 + 2.5*bp_rp", 32),
    # Red dwarfs within 1000 pc: M dwarfs (BP-RP >= 1.8 on the main sequence), a 2.8 % random sample (~500,000).
    "red-dwarfs-1kpc": (f"parallax >= 1 AND parallax_over_error >= 10 AND {GOOD} AND bp_rp >= 1.8 "
                        f"AND {ABS_G} >= 8.5 AND MOD(random_index, 1000) < 28", 64),
    # Representative stars to 5000 pc: a 0.45 % random sample of everything with a usable parallax (~1,000,000).
    "milky-way-5kpc": (f"parallax >= 0.2 AND parallax_over_error >= 5 AND {GOOD} "
                       f"AND MOD(random_index, 10000) < 45", 128),
    # Luminous giants and supergiants to 5000 pc (M_G0 < -1), the stars that map the spiral arms; 60 % of the
    # 1.57 million matches (~940,000).
    "giants-5kpc": (f"parallax >= 0.2 AND parallax_over_error >= 5 AND {GOOD} AND ag IS NOT NULL "
                    f"AND phot_g_mean_mag - ag + 5*LOG10(ABS(parallax)/100 + 0.000001) < -1 "
                    f"AND MOD(random_index, 100) < 60", 64),
}


def fetch(name: str) -> bool:
    where, parts = SELECTIONS[name]
    return PartitionedFetch(OUT / name, where).run(parts=parts, workers=3)


if __name__ == "__main__":
    names = sys.argv[1:] or list(SELECTIONS)
    with ThreadPoolExecutor(len(names)) as pool:
        results = dict(zip(names, pool.map(fetch, names)))
    print(results)
    sys.exit(0 if all(results.values()) else 1)
