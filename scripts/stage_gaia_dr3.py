#!/usr/bin/env python3
"""Resumable public Gaia TAP staging; never opens the application's catalog.

Run: python3 scripts/stage_gaia_dr3.py run
Resume with the same command. Export: ... export --sizes 250000 500000 1000000
All generated files stay under ignored builds/GaiaStaging. No overrides are used.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sqlite3
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

import fetch_gaia_dr3 as transforms

ROOT = Path(__file__).resolve().parents[1]
STAGING = ROOT / "builds/GaiaStaging"
ENDPOINT = "https://gea.esac.esa.int/tap-server/tap"
COLUMNS = ("source_id, ra, dec, parallax, parallax_error, phot_g_mean_mag, "
           "bp_rp, teff_gspphot, ruwe, astrometric_params_solved, duplicated_source, "
           "visibility_periods_used, astrometric_excess_noise, "
           "CAST(parallax AS VARCHAR) AS parallax_key")
BASE = ("parallax > 0 AND phot_g_mean_mag IS NOT NULL "
        "AND ra >= 0 AND ra < 360 AND dec >= -90 AND dec <= 90")


def now():
    return datetime.now(timezone.utc).isoformat()


def save_json(path, data):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    temporary.replace(path)


def request(url, parameters=None, timeout=120):
    payload = None if parameters is None else urllib.parse.urlencode(parameters).encode()
    req = urllib.request.Request(url, data=payload, headers={"User-Agent": "GalaxySimulator-GaiaStaging/1"})
    return urllib.request.urlopen(req, timeout=timeout)


def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def votable_rows(path):
    """Read TABLEDATA without converting source identifiers through floating point."""
    fields = []
    statuses = []
    count = 0
    for _, element in ET.iterparse(path, events=("end",)):
        tag = local_name(element.tag)
        if tag == "FIELD":
            fields.append(element.attrib["name"])
        elif tag == "INFO" and element.attrib.get("name") == "QUERY_STATUS":
            statuses.append(element.attrib.get("value"))
            if statuses[-1] != "OK":
                raise ValueError("TAP result is not complete: " + str(statuses[-1]) + " " + str(element.text))
        elif tag == "TR":
            values = [child.text or "" for child in element]
            if len(values) != len(fields):
                raise ValueError("Malformed VOTable row")
            count += 1
            yield dict(zip(fields, values))
            element.clear()
    if not statuses or statuses[-1] != "OK":
        raise ValueError("Missing final TAP QUERY_STATUS")
    if not fields or not count:
        # Empty tables are valid exhaustion evidence, but missing fields are not.
        if not fields:
            raise ValueError("Missing VOTable fields / unsupported binary serialization")


def validate_row(row):
    source = row.get("source_id", "")
    if not re.fullmatch(r"[1-9][0-9]{0,18}", source) or int(source) > 9223372036854775807:
        raise ValueError("Invalid exact source_id: " + source)
    for key in ("ra", "dec", "parallax", "phot_g_mean_mag"):
        if transforms.optional_float(row, key) is None:
            raise ValueError("Missing or nonfinite required value: " + key)
    if not (0 <= float(row["ra"]) < 360 and -90 <= float(row["dec"]) <= 90 and float(row["parallax"]) > 0):
        raise ValueError("Invalid coordinates or parallax")
    for key, value in row.items():
        if key not in {"source_id", "duplicated_source"} and value:
            if not math.isfinite(float(value)):
                raise ValueError("Nonfinite raw value: " + key)
    if row.get("duplicated_source", "").lower() not in {"", "true", "false", "t", "f", "1", "0"}:
        raise ValueError("Invalid duplicated_source flag")
    for name in ("astrometric_params_solved", "visibility_periods_used"):
        if row.get(name) and (not row[name].isdigit() or int(row[name]) < 0):
            raise ValueError("Invalid integer quality flag: " + name)
    if row.get("astrometric_params_solved") and int(row["astrometric_params_solved"]) not in {3, 31, 95}:
        raise ValueError("Unknown Gaia astrometric solution flag")
    key = row.get("parallax_key", row["parallax"])
    if not re.fullmatch(r"[+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?", key):
        raise ValueError("Unsafe parallax cursor")
    if float(key) != float(row["parallax"]):
        raise ValueError("Parallax cursor differs from data")
    star = transforms.build_star(row, {}, {}, "gaia-dr3-staging")
    if star is None:
        raise ValueError("Existing transformation rejected row")
    for name, value in star.items():
        if isinstance(value, float) and not math.isfinite(value):
            raise ValueError("Nonfinite transformed value: " + name)
    radius = math.sqrt(sum(star[key] ** 2 for key in ("x_ly", "y_ly", "z_ly")))
    if not math.isclose(radius, star["distance_ly"], rel_tol=1e-12):
        raise ValueError("Cartesian radius validation failed")
    return star


def connect_staging():
    STAGING.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(STAGING / "staging.sqlite")
    db.execute("PRAGMA journal_mode=WAL")
    db.executescript("""
        CREATE TABLE IF NOT EXISTS objects (
          source_id TEXT PRIMARY KEY CHECK(typeof(source_id)='text'),
          parallax REAL NOT NULL, distance_ly REAL NOT NULL,
          nearest_rank INTEGER UNIQUE, bright INTEGER NOT NULL,
          quality TEXT NOT NULL, reliable INTEGER NOT NULL,
          raw_json TEXT NOT NULL, star_json TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS pages (
          kind TEXT NOT NULL, page INTEGER NOT NULL, rows INTEGER NOT NULL,
          cursor_parallax TEXT, cursor_source TEXT, provenance TEXT NOT NULL,
          PRIMARY KEY(kind,page));
        CREATE INDEX IF NOT EXISTS objects_sort ON objects(parallax DESC, length(source_id), source_id);
        CREATE VIEW IF NOT EXISTS nearest_250k AS SELECT * FROM objects WHERE nearest_rank <= 250000;
        CREATE VIEW IF NOT EXISTS nearest_500k AS SELECT * FROM objects WHERE nearest_rank <= 500000;
        CREATE VIEW IF NOT EXISTS nearest_1m AS SELECT * FROM objects WHERE nearest_rank <= 1000000;
    """)
    return db


def cursor_for(db, kind):
    row = db.execute("SELECT cursor_parallax,cursor_source FROM pages WHERE kind=? AND rows>0 ORDER BY page DESC LIMIT 1", (kind,)).fetchone()
    return row


def make_query(kind, size, cursor=None):
    condition = BASE
    if kind == "bright":
        condition += " AND phot_g_mean_mag <= 7.0"
    else:
        # A conservative indexed floor avoids sorting the entire billion-row catalog.
        # Completion at the target proves lower-parallax rows cannot enter the sample.
        condition += " AND parallax >= 2.0"
    if cursor and cursor[0]:
        parallax, source = cursor
        # PostgreSQL's textual DOUBLE representation is round-trippable; do not format it anew.
        if not re.fullmatch(r"[0-9.eE+\-]+", parallax) or not source.isdigit():
            raise ValueError("Invalid saved cursor")
        literal = f"CAST('{parallax}' AS DOUBLE)"
        condition += f" AND parallax <= {literal} AND (parallax < {literal} OR (parallax = {literal} AND source_id > {source}))"
    return f"SELECT TOP {size} {COLUMNS} FROM gaiadr3.gaia_source WHERE {condition} ORDER BY parallax DESC, source_id ASC"


def ingest(db, kind, page, path, expected_max, provenance):
    rank = db.execute("SELECT COUNT(*) FROM objects WHERE nearest_rank IS NOT NULL").fetchone()[0]
    last = cursor_for(db, kind)
    previous = (-float(last[0]), int(last[1])) if last and last[0] else None
    count = 0
    cursor = None
    with db:
        for row in votable_rows(path):
            star = validate_row(row)
            ordering = (-float(row["parallax"]), int(row["source_id"]))
            if previous is not None and ordering <= previous:
                raise ValueError("Unstable sort, duplicate, or repeated pagination boundary")
            previous = ordering
            count += 1
            if count > expected_max:
                raise ValueError("TAP returned more than TOP requested")
            cursor = (row["parallax_key"], row["source_id"])
            raw = json.dumps(row, allow_nan=False, separators=(",", ":"))
            transformed = json.dumps(star, allow_nan=False, separators=(",", ":"))
            db.execute("""INSERT INTO objects VALUES (?,?,?,?,?,?,?,?,?)
                ON CONFLICT(source_id) DO UPDATE SET bright=MAX(objects.bright,excluded.bright)""",
                (row["source_id"], float(row["parallax"]), star["distance_ly"],
                 rank + count if kind == "nearest" else None, int(kind == "bright"),
                 star["distance_quality"], star["distance_reliable"], raw, transformed))
        db.execute("INSERT INTO pages VALUES (?,?,?,?,?,?)", (kind, page, count,
                   cursor[0] if cursor else None, cursor[1] if cursor else None,
                   json.dumps(provenance)))
    return count


def fetch_page(kind, page, query, size, wait_seconds):
    folder = STAGING / kind
    folder.mkdir(exist_ok=True)
    state_path = folder / f"page-{page:04d}.json"
    result_path = folder / f"page-{page:04d}.xml"
    if state_path.exists():
        state = json.loads(state_path.read_text())
        if state.get("phase") in {"ERROR", "ABORTED"}:
            archive = folder / f"page-{page:04d}-failed-{time.time_ns()}.json"
            state_path.replace(archive)
        elif state["query"] != query:
            raise ValueError("Saved query differs; retain the same target/page-size on resume")
    if not state_path.exists():
        state = {"query": query, "endpoint": ENDPOINT, "maxrec": size + 1,
                 "format": "votable_plain", "created_at": now(), "kind": kind, "page": page}
        # MAXREC exceeds TOP, so an OVERFLOW is always a failure, never success.
        with request(ENDPOINT + "/async", {"REQUEST": "doQuery", "LANG": "ADQL",
                     "FORMAT": "votable_plain", "QUERY": query, "MAXREC": size + 1}) as response:
            state["job_url"] = response.url.rstrip("/")
        if "/async/" not in state["job_url"]:
            raise ValueError("TAP did not return a UWS job URL")
        save_json(state_path, state)
    if result_path.exists() and state.get("sha256"):
        if hashlib.sha256(result_path.read_bytes()).hexdigest() != state["sha256"]:
            raise ValueError("Downloaded result hash mismatch")
        return result_path, state
    deadline = time.monotonic() + wait_seconds
    while True:
        with request(state["job_url"] + "/phase") as response:
            phase = response.read().decode().strip()
        state["phase"] = phase
        state["checked_at"] = now()
        save_json(state_path, state)
        print(f"{kind} page {page}: {phase}", flush=True)
        if phase == "COMPLETED":
            break
        if phase in {"ERROR", "ABORTED"}:
            with request(state["job_url"] + "/error") as response:
                error = response.read().decode()
            (folder / f"page-{page:04d}-error.xml").write_text(error)
            raise RuntimeError(f"TAP {phase}; see saved error. Job retained for diagnosis.")
        if phase == "PENDING":
            with request(state["job_url"] + "/phase", {"PHASE": "RUN"}):
                pass
        if time.monotonic() >= deadline:
            raise TimeoutError("Job still running; resume with the same command before 36-hour retention expires")
        time.sleep(10)
    with request(state["job_url"] + "/results") as response:
        results = ET.fromstring(response.read())
    links = [node.attrib.get("{http://www.w3.org/1999/xlink}href") for node in results.iter() if local_name(node.tag) == "result"]
    if len(links) != 1 or not links[0]:
        raise ValueError("Expected exactly one UWS result")
    # ESA currently advertises a duplicated /results/results/ path (HTTP 400).
    # The standard UWS result-id endpoint is authoritative and works.
    result_ids = [node.attrib["id"] for node in results.iter() if local_name(node.tag) == "result"]
    result_url = state["job_url"] + "/results/" + urllib.parse.quote(result_ids[0], safe="")
    temporary = result_path.with_suffix(".part")
    digest = hashlib.sha256()
    with request(result_url, timeout=300) as response, temporary.open("wb") as target:
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
            target.write(chunk)
    temporary.replace(result_path)
    state.update({"sha256": digest.hexdigest(), "bytes": result_path.stat().st_size,
                  "downloaded_at": now(), "result_url": result_url})
    save_json(state_path, state)
    return result_path, state


def report(db, target):
    nearest = db.execute("SELECT COUNT(*) FROM objects WHERE nearest_rank IS NOT NULL").fetchone()[0]
    bright = db.execute("SELECT COALESCE(SUM(rows),0) FROM pages WHERE kind='bright'").fetchone()[0]
    exhausted = db.execute("SELECT rows FROM pages WHERE kind='bright' ORDER BY page DESC LIMIT 1").fetchone()
    info = {"generated_at": now(), "target_nearest": target, "nearest_rows": nearest,
            "nearest_complete": nearest == target, "bright_rows": bright,
            "bright_complete": bool(exhausted and exhausted[0] == 0),
            "unique_rows": db.execute("SELECT COUNT(*) FROM objects").fetchone()[0],
            "bright_only_rows": db.execute("SELECT COUNT(*) FROM objects WHERE nearest_rank IS NULL").fetchone()[0],
            "quality_counts": dict(db.execute("SELECT quality,COUNT(*) FROM objects GROUP BY quality")),
            "quality_flag_counts": {
                name: dict(db.execute(f"SELECT COALESCE(json_extract(raw_json,'$.{name}'),'missing'),COUNT(*) FROM objects GROUP BY 1"))
                for name in ("astrometric_params_solved", "duplicated_source")},
            "nearest_parallax_range_mas": list(db.execute("SELECT MIN(parallax),MAX(parallax) FROM objects WHERE nearest_rank IS NOT NULL").fetchone()),
            "nearest_selection_floor_mas": 2.0,
            "subset_rows": {str(size): db.execute("SELECT COUNT(*) FROM objects WHERE nearest_rank <= ?", (size,)).fetchone()[0] for size in (250000, 500000, 1000000)},
            "transform_script_sha256": hashlib.sha256(Path(transforms.__file__).read_bytes()).hexdigest(),
            "coordinate_system": "equatorial-cartesian", "distance_unit": "light_year",
            "selection": "nearest by positive observed parallax, not a reliable physical-distance ranking",
            "overrides_applied": False, "active_catalog_modified": False,
            "validation": "Every ingested row: exact TEXT ID, required and optional finite numbers, coordinates, transformation, radius, strict page ordering, QUERY_STATUS OK, TOP bound; transaction rollback on failure",
            "sqlite_integrity": db.execute("PRAGMA quick_check").fetchone()[0]}
    existing_path = STAGING / "validation.json"
    if existing_path.exists():
        existing = json.loads(existing_path.read_text())
        if (existing.get("unique_rows") == info["unique_rows"]
                and existing.get("nearest_rows") == info["nearest_rows"]
                and existing.get("transform_script_sha256") == info["transform_script_sha256"]
                and existing.get("independent_audit")):
            info["independent_audit"] = existing["independent_audit"]
    save_json(existing_path, info)
    return info


def run(args):
    if not 1 <= args.page_size < 50000:
        raise ValueError("Public TAP hard limit is 50000; page size must be below it")
    db = connect_staging()
    config_path = STAGING / "config.json"
    config = {"target": args.target, "page_size": args.page_size, "endpoint": ENDPOINT}
    if config_path.exists() and json.loads(config_path.read_text()) != config:
        raise ValueError("Cannot change immutable run configuration")
    save_json(config_path, config)
    with request(ENDPOINT + "/capabilities") as response:
        (STAGING / "tap-capabilities.xml").write_bytes(response.read())
    try:
        for kind in ("nearest", "bright"):
            while True:
                previous = db.execute("SELECT page,rows FROM pages WHERE kind=? ORDER BY page DESC LIMIT 1", (kind,)).fetchone()
                done = db.execute("SELECT COUNT(*) FROM objects WHERE nearest_rank IS NOT NULL").fetchone()[0]
                if kind == "nearest" and done >= args.target:
                    break
                if previous and previous[1] == 0:
                    if kind == "nearest":
                        raise ValueError("Gaia exhausted before target")
                    break
                page = previous[0] + 1 if previous else 1
                size = min(args.page_size, args.target - done) if kind == "nearest" else args.page_size
                query = make_query(kind, size, cursor_for(db, kind))
                path, state = fetch_page(kind, page, query, size, args.wait_seconds)
                count = ingest(db, kind, page, path, size, state)
                info = report(db, args.target)
                print(f"Committed {kind} page {page}: {count}; nearest={info['nearest_rows']}, unique={info['unique_rows']}", flush=True)
        print(json.dumps(report(db, args.target), indent=2), flush=True)
    except Exception as error:
        info = report(db, args.target)
        save_json(STAGING / "last-error.json", {"at": now(), "error": str(error), "validated_nearest": info["nearest_rows"], "resume": "python3 scripts/stage_gaia_dr3.py run"})
        raise
    finally:
        db.close()


def audit(args):
    """Revalidate the stored dataset and provenance independently of download state."""
    db = connect_staging()
    config = json.loads((STAGING / "config.json").read_text())
    counts = Counter()
    previous = None
    rank = 0
    for source, parallax, saved_rank, raw, transformed in db.execute(
            "SELECT source_id,parallax,nearest_rank,raw_json,star_json FROM objects "
            "ORDER BY parallax DESC,length(source_id),source_id"):
        row = json.loads(raw)
        star = validate_row(row)
        if source != row["source_id"] or not isinstance(source, str) or parallax != float(row["parallax"]):
            raise ValueError("Stored source identity or parallax differs from raw provenance")
        if star != json.loads(transformed):
            raise ValueError("Stored transformation differs from reusable pipeline")
        ordering = (-parallax, int(source))
        if previous is not None and ordering <= previous:
            raise ValueError("Stored sort is not strict")
        previous = ordering
        if saved_rank is not None:
            rank += 1
            if saved_rank != rank:
                raise ValueError("Nearest ranks are not contiguous in stable sort")
        counts[star["distance_quality"]] += 1
    for kind, page, count, provenance in db.execute("SELECT kind,page,rows,provenance FROM pages ORDER BY kind,page"):
        state = json.loads(provenance)
        path = STAGING / kind / f"page-{page:04d}.xml"
        if hashlib.sha256(path.read_bytes()).hexdigest() != state["sha256"]:
            raise ValueError("Raw page SHA256 mismatch")
        if sum(1 for _ in votable_rows(path)) != count:
            raise ValueError("Raw page row-count mismatch")
    if db.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
        raise ValueError("SQLite integrity_check failed")
    info = report(db, config["target"])
    info["independent_audit"] = {"completed_at": now(), "rows": sum(counts.values()),
                                 "raw_page_hashes_and_counts_verified": True,
                                 "stored_transformations_and_rank_continuity_verified": True}
    save_json(STAGING / "validation.json", info)
    print(json.dumps(info, indent=2), flush=True)
    db.close()


def export(args):
    db = connect_staging()
    config = json.loads((STAGING / "config.json").read_text())
    info = report(db, config["target"])
    for size in args.sizes:
        if size <= 0 or size > info["nearest_rows"]:
            raise ValueError(f"Cannot export {size}: only {info['nearest_rows']} validated nearest rows")
        path = STAGING / f"nearest-{size}.jsonl"
        temporary = path.with_suffix(".part")
        digest = hashlib.sha256()
        count = 0
        with temporary.open("wb") as stream:
            for (star,) in db.execute("SELECT star_json FROM objects WHERE nearest_rank <= ? ORDER BY nearest_rank", (size,)):
                line = (star + "\n").encode()
                stream.write(line)
                digest.update(line)
                count += 1
        if count != size:
            raise ValueError("Subset count mismatch")
        temporary.replace(path)
        save_json(path.with_suffix(".manifest.json"), {"rows": count, "sha256": digest.hexdigest(), "order": "parallax DESC, numeric source_id ASC", "bright_included": False, "raw_json_included": True, "source": "staging.sqlite", "parent_nearest_complete": info["nearest_complete"]})
        print(f"Exported {count}: {path}")
    db.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    runner = commands.add_parser("run")
    runner.add_argument("--target", type=int, default=1000000)
    runner.add_argument("--page-size", type=int, default=40000)
    runner.add_argument("--wait-seconds", type=int, default=3600)
    commands.add_parser("audit")
    exporter = commands.add_parser("export")
    exporter.add_argument("--sizes", type=int, nargs="+", default=[250000, 500000, 1000000])
    args = parser.parse_args()
    if args.command == "run":
        run(args)
    elif args.command == "audit":
        audit(args)
    else:
        export(args)


if __name__ == "__main__":
    main()
