"""Resumable, partitioned Gaia DR4 fetch over ESA TAP (async jobs, 50,000-row result cap).

The sky is split into source_id ranges; a range that hits the row cap is split in two. Finished ranges are
recorded in manifest.json next to the CSV files, so an interrupted fetch continues where it stopped.
"""
from __future__ import annotations

import csv
import json
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TAP = "https://gea.esac.esa.int/tap-server/tap"
MAX_ID = 6917529027641081856
ROW_CAP = 50000
COLUMNS = ("source_id, ra, dec, parallax, parallax_error, pmra, pmdec, ruwe, phot_g_mean_mag, bp_rp, ag, teff, "
           "random_index")


def _call(url: str, params: dict | None = None, timeout: int = 120):
    data = None if params is None else urllib.parse.urlencode(params).encode()
    for attempt in range(6):
        try:
            request = urllib.request.Request(url, data=data, headers={"User-Agent": "galaxy-pack/1"})
            return urllib.request.urlopen(request, timeout=timeout)
        except urllib.error.HTTPError as error:
            if error.code < 500:
                raise
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            pass
        time.sleep(5 * (attempt + 1))
    raise RuntimeError("TAP unavailable: " + url)


def query(adql: str, target: Path, timeout: float = 1800) -> int:
    """Runs one async ADQL job and saves the CSV result; returns the row count."""
    with _call(TAP + "/async", {"REQUEST": "doQuery", "LANG": "ADQL", "FORMAT": "csv", "PHASE": "RUN",
                                "QUERY": adql}) as response:
        job = response.url.rstrip("/")
    started = time.time()
    while True:
        with _call(job + "/phase") as response:
            phase = response.read().decode().strip()
        if phase == "COMPLETED":
            break
        if phase in ("ERROR", "ABORTED"):
            with _call(job) as response:
                tree = ET.fromstring(response.read())
            message = " ".join(e.text or "" for e in tree.iter() if e.tag.endswith("message"))
            raise RuntimeError(f"TAP job {phase}: {message[:300]}")
        if time.time() - started > timeout:
            raise RuntimeError("TAP job timed out")
        time.sleep(3)
    partial = target.with_suffix(".part")
    with _call(job + "/results/result", timeout=600) as response, open(partial, "wb") as out:
        while block := response.read(1 << 20):
            out.write(block)
    partial.rename(target)
    with open(target, newline="") as f:
        return max(0, sum(1 for _ in f) - 1)


class PartitionedFetch:
    """`where` is an ADQL condition on gaiadr4.gaia_source (alias-free column names)."""

    def __init__(self, folder: Path, where: str, columns: str = COLUMNS):
        self.folder, self.where, self.columns = folder, where, columns
        folder.mkdir(parents=True, exist_ok=True)
        self.manifest_path = folder / "manifest.json"
        self.manifest = json.loads(self.manifest_path.read_text()) if self.manifest_path.exists() else {}
        if self.manifest.get("where", where) != where:
            raise SystemExit(f"{folder} was fetched with another selection; delete it first")
        self.manifest["where"] = where
        self.manifest.setdefault("parts", {})

    def _save(self):
        self.manifest_path.write_text(json.dumps(self.manifest, indent=1, sort_keys=True) + "\n")

    def _covered(self, lo: int, hi: int) -> bool:
        """True when finished parts (possibly from earlier splits) cover [lo, hi) without gaps."""
        spans = sorted(tuple(map(int, k.split("_"))) for k in self.manifest["parts"])
        position = lo
        for a, b in spans:
            if b <= position or a < lo:
                continue
            if a > position or b > hi:
                return False
            position = b
            if position >= hi:
                return True
        return position >= hi

    def _one(self, lo: int, hi: int, depth: int = 0) -> bool:
        key = f"{lo}_{hi}"
        if key in self.manifest["parts"] or self._covered(lo, hi):
            return True
        if any(lo <= a and b <= hi for a, b in (map(int, k.split("_")) for k in self.manifest["parts"])):
            # Partly fetched by an earlier split: continue with the halves.
            mid = (lo + hi) // 2
            return self._one(lo, mid, depth + 1) & self._one(mid, hi, depth + 1)
        adql = f"SELECT {self.columns} FROM gaiadr4.gaia_source WHERE source_id >= {lo} AND source_id < {hi} AND ({self.where})"
        target = self.folder / f"{key}.csv"
        try:
            rows = query(adql, target)
        except Exception as error:  # noqa: BLE001 - split on server-side limits, give up when deep
            rows = -1
            print("fetch", key, "failed:", str(error)[:160], flush=True)
        if rows >= ROW_CAP:
            target.unlink(missing_ok=True)
            rows = -1
        if rows >= 0:
            self.manifest["parts"][key] = rows
            self._save()
            return True
        if depth >= 14 or hi - lo < 2:
            return False
        mid = (lo + hi) // 2
        return self._one(lo, mid, depth + 1) & self._one(mid, hi, depth + 1)

    def run(self, parts: int = 64, workers: int = 4) -> bool:
        step = MAX_ID // parts + 1
        ranges = [(i * step, min((i + 1) * step, MAX_ID + 1)) for i in range(parts)]
        with ThreadPoolExecutor(workers) as pool:
            ok = all(pool.map(lambda r: self._one(*r), ranges))
        self._save()
        total = sum(self.manifest["parts"].values())
        print(f"fetch {self.folder.name}: {'complete' if ok else 'INCOMPLETE'}, {total} rows", flush=True)
        return ok

    def rows(self):
        for key in sorted(self.manifest["parts"]):
            with open(self.folder / f"{key}.csv", newline="") as f:
                yield from csv.DictReader(f)
