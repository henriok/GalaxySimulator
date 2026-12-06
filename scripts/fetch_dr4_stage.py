#!/usr/bin/env python3
"""Resumable, partitioned ESA TAP fetch for the <=100 pc DR4 staging build.

Each dataset is split into source_id ranges (HEALPix order). A partition that
fails or hits the 60 s TAP limit is split in two and retried. Finished
partitions are CSV files plus a manifest entry (rows, sha256), so reruns skip
them. Writes only under builds/DR4Stage100/. No server-side joins.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STAGE = ROOT / "builds/DR4Stage100"
HELPER = ROOT / "builds/DR4Probe/async_query.py"
MAX_ID = 6917529027641081856
MIN_PLX = 9.9  # 1% margin around 100 pc; the builder applies the exact cut.
ROW_CAP = 50000  # ESA TAP async result limit

DATASETS = {
    "gaia": ("SELECT source_id, ra, dec, parallax, parallax_error, tentative_parallax_bias, pmra, pmdec, ruwe, "
             "astrometry_origin, unreliable_astrometry, phot_g_mean_mag, bp_rp, teff "
             "FROM gaiadr4.gaia_source WHERE {range} AND parallax >= {plx} AND unreliable_astrometry = 'false'"),
    "nss_acc": ("SELECT source_id, solution_type, ra, dec, parallax, parallax_error, pmra, pmdec "
                "FROM gaiadr4.nss_acceleration_astro WHERE {range} AND parallax >= {plx}"),
    "nss_orb": ("SELECT source_id, solution_type, ra, dec, parallax, parallax_error, pmra, pmdec "
                "FROM gaiadr4.nss_two_body_orbit WHERE {range} AND parallax >= {plx}"),
    "nss_mult": ("SELECT source_id, solution_type, ra, dec, parallax, parallax_error, pmra, pmdec "
                 "FROM gaiadr4.nss_multiple_orbits WHERE {range} AND parallax >= {plx}"),
    "pairs": ("SELECT source_id, source_id_secondary, solution_type, parallax, parallax_error, separation, "
              "ra_primary, dec_primary, ra_diff, dec_diff, pmra_primary, pmdec_primary, pmra_diff, pmdec_diff, "
              "ra_barycentre, dec_barycentre FROM gaiadr4.nss_resolved_pair WHERE {range} AND parallax >= {plx}"),
    "gcns": ("SELECT source_id AS dr3_id, ra, dec, parallax, parallax_error, dist_16, dist_50, dist_84, gcns_prob, "
             "phot_g_mean_mag FROM external.gaiaedr3_gcns_main_1 WHERE {range}"),
}
START_PARTS = {"gaia": 64, "nss_acc": 8, "nss_orb": 8, "nss_mult": 2, "pairs": 8, "gcns": 8}

# Point lookups by id list (no server-side joins). {ids} is a comma list.
GAIA_COLUMNS = DATASETS["gaia"].split(" FROM ")[0]
LOOKUPS = {
    "gaia_by_id": GAIA_COLUMNS + " FROM gaiadr4.gaia_source WHERE source_id IN ({ids})",
    "neighbourhood": "SELECT source_id, dr3_source_id, angular_distance, probable_match "
                     "FROM gaiadr4.dr3_neighbourhood WHERE dr3_source_id IN ({ids})",
}
LOOKUP_CHUNK = 400


def lookup(name: str, ids: list, stage: Path, workers: int) -> bool:
    folder = stage / name
    folder.mkdir(parents=True, exist_ok=True)
    manifest_path = folder / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
    chunks = [ids[i:i + LOOKUP_CHUNK] for i in range(0, len(ids), LOOKUP_CHUNK)]

    def one(chunk):
        key = hashlib.sha256(",".join(chunk).encode()).hexdigest()[:16]
        if key in manifest:
            return key, manifest[key]
        query = LOOKUPS[name].format(ids=",".join(chunk))
        for _ in range(3):
            result = subprocess.run([sys.executable, str(HELPER), str(folder / key), query],
                                    capture_output=True, text=True, timeout=900)
            path = folder / f"{key}.csv"
            if result.returncode == 0 and path.exists():
                return key, {"rows": path.read_text().count("\n") - 1, "ids": len(chunk), "sha256": sha256(path)}
        return key, None

    failed = 0
    with ThreadPoolExecutor(workers) as pool:
        for key, entry in pool.map(one, chunks):
            if entry is None:
                failed += 1
                continue
            manifest[key] = entry
            manifest_path.write_text(json.dumps(manifest, indent=1, sort_keys=True) + "\n")
    print(name, "chunks", len(chunks), "failed", failed, "rows", sum(v["rows"] for v in manifest.values()), flush=True)
    return failed == 0


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class Fetcher:
    def __init__(self, dataset: str, stage: Path):
        self.dataset, self.dir = dataset, stage / dataset
        self.dir.mkdir(parents=True, exist_ok=True)
        self.manifest_path = self.dir / "manifest.json"
        self.manifest = json.loads(self.manifest_path.read_text()) if self.manifest_path.exists() else {}

    def save(self):
        self.manifest_path.write_text(json.dumps(self.manifest, indent=1, sort_keys=True) + "\n")

    def query(self, lo: int, hi: int) -> str:
        column = "source_id"
        return DATASETS[self.dataset].format(range=f"{column} >= {lo} AND {column} < {hi}", plx=MIN_PLX)

    def run_one(self, lo: int, hi: int, depth: int = 0) -> list:
        key = f"{lo}_{hi}"
        if key in self.manifest:
            return [key]
        name = self.dir / key
        result = subprocess.run([sys.executable, str(HELPER), str(name), self.query(lo, hi)],
                                capture_output=True, text=True, timeout=900)
        csv_path = name.with_suffix(".csv")
        rows = csv_path.read_text().count("\n") - 1 if result.returncode == 0 and csv_path.exists() else -1
        if rows >= ROW_CAP:  # ESA async results silently truncate at 50,000 rows: split instead
            csv_path.rename(csv_path.with_suffix(".capped"))
            rows = -1
        if rows >= 0:
            self.manifest[key] = {"rows": rows, "sha256": sha256(csv_path),
                                  "query": self.query(lo, hi)}
            return [key]
        if depth >= 12 or hi - lo < 2:
            print(self.dataset, key, "FAILED", result.stderr[-200:], flush=True)
            return []
        mid = (lo + hi) // 2
        return self.run_one(lo, mid, depth + 1) + self.run_one(mid, hi, depth + 1)

    def run(self, parts: int, workers: int) -> bool:
        step = MAX_ID // parts + 1
        ranges = [(i * step, min((i + 1) * step, MAX_ID + 1)) for i in range(parts)]
        with ThreadPoolExecutor(workers) as pool:
            for keys in pool.map(lambda r: self.run_one(*r), ranges):
                self.save()
                print(self.dataset, "done", keys[-1] if keys else "-", len(self.manifest), flush=True)
        self.save()
        return self.complete(parts)

    def complete(self, parts: int) -> bool:
        """Complete when finished partitions tile [0, MAX_ID] without gaps."""
        spans = sorted(tuple(map(int, key.split("_"))) for key in self.manifest)
        edge = 0
        for lo, hi in spans:
            if lo > edge:
                return False
            edge = max(edge, hi)
        return edge > MAX_ID


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("datasets", nargs="*", default=list(DATASETS))
    parser.add_argument("--stage", type=Path, default=STAGE)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--lookup", nargs=2, metavar=("NAME", "IDFILE"),
                        help="id lookup: NAME in LOOKUPS, IDFILE has one id per line")
    args = parser.parse_args()
    if args.lookup:
        name, id_file = args.lookup
        ids = sorted({line.strip() for line in Path(id_file).read_text().split() if line.strip()}, key=int)
        sys.exit(0 if lookup(name, ids, args.stage, args.workers) else 1)
    status = {}
    for dataset in args.datasets:
        fetcher = Fetcher(dataset, args.stage)
        status[dataset] = fetcher.run(START_PARTS[dataset], args.workers)
        print(dataset, "complete" if status[dataset] else "INCOMPLETE",
              sum(v["rows"] for v in fetcher.manifest.values()), "rows", flush=True)
    sys.exit(0 if all(status.values()) else 1)


if __name__ == "__main__":
    main()
