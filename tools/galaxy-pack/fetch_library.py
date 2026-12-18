#!/usr/bin/env python3
"""Fetches the Gaia DR4 selections of the catalogue library (resumable; rerun to continue).

    python3 tools/galaxy-pack/fetch_library.py [name ...]

The selections are the recipes in tools/galaxy-pack/recipes/. Results go to builds/Library/fetch/<name>/
(CSV parts and manifest.json); `galaxy-pack recipe` and scripts/release_library.sh pack them.
"""
import json
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gaia_fetch import PartitionedFetch  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "builds/Library/fetch"
RECIPES = Path(__file__).parent / "recipes"


def recipes() -> dict[str, dict]:
    return {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in sorted(RECIPES.glob("*.json"))}


def fetch(name: str) -> bool:
    recipe = recipes()[name]
    return PartitionedFetch(OUT / name, recipe["where"]).run(parts=recipe.get("parts", 64), workers=3)


if __name__ == "__main__":
    names = sys.argv[1:] or [n for n, r in recipes().items() if "where" in r]
    with ThreadPoolExecutor(len(names)) as pool:
        results = dict(zip(names, pool.map(fetch, names)))
    print(results)
    sys.exit(0 if all(results.values()) else 1)
