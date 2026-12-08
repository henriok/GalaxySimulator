#!/usr/bin/env python3
"""Adapter: v2 catalog (builds/CatalogV2/full) -> Mac export format.

Produces an intermediate SQLite with the v1 'stars' and 'star_aliases' tables
that scripts/export_mac_catalog.py already exports (stars.bin +
metadata.sqlite + manifest.json), so the mac/App readers stay compatible.
Adds the v2 provenance columns (layer, selection, gaia_dr4_id, ...).
Validates the result before mac/Catalog is replaced.
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import sqlite3
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

import export_mac_catalog as exporter
import homeworlds
from homeworlds import OBSERVERS
from fetch_gaia_dr3 import (color_for_spectral_class, estimate_luminosity, estimate_mass,
                            estimate_spectral_class)

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "builds/CatalogV2/corridors/catalog.sqlite"
LEGACY = ROOT / "data/stars.sqlite"
REQUIRED_NAMES = ("Sirius", "Canopus", "Rigel", "Deneb", "Betelgeuse", "Polaris", "Vega",
                  "Proxima Centauri", "Barnard's Star", "Mizar", "Castor", "Acrux")
LY_PER_PC = 3.261563777
OBSERVER_KEYS = tuple(key for key, _, _, _ in OBSERVERS)
SOURCE_TYPES = {"core_100pc": "gaia_dr4_core", "outer_luminous": "gaia_dr4_outer",
                "homeworld_sky": "gaia_dr4_homeworld", "homeworld_neighbourhood": "gaia_dr4_neighbourhood",
                "corridor": "gaia_dr4_corridor"}


def constellations(coords):
    """IAU constellation per (ra, dec), or None when astropy is unavailable."""
    try:
        from astropy import units as u
        from astropy.coordinates import SkyCoord, get_constellation
    except Exception:
        return None
    if not coords:
        return []
    ra, dec = zip(*coords)
    names = get_constellation(SkyCoord(ra=list(ra) * u.deg, dec=list(dec) * u.deg, frame="icrs"))
    return [str(n).replace("Ophiucus", "Ophiuchus") for n in names]


def sun_magnitudes() -> tuple:
    """The Sun as seen from each observer (M_G = 4.67, G-band); -26.74 (V) from Earth."""
    try:
        positions = homeworlds.observers()
    except Exception:
        return tuple(-26.74 if k == "sun" else None for k in OBSERVER_KEYS)
    return tuple(-26.74 if k == "sun" else homeworlds.apparent_from(4.67, (0.0, 0.0, 0.0), positions[k])
                 for k in OBSERVER_KEYS)


def legacy_lookup(legacy: Path):
    """Existing SIMBAD enrichment (aliases, spectral class, names) keyed by the
    v1 star id (gaia-dr3-<id> or simbad-<oid>); reused only via identifiers."""
    if not legacy.exists():
        return {}, {}
    with sqlite3.connect(f"{legacy.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        stars = {r["id"]: dict(r) for r in db.execute(
            "SELECT id, common_name, constellation_name, constellation_name_source, constellation, spectral_class, "
            "spectral_class_source FROM stars")}
        aliases = {}
        for r in db.execute("SELECT star_id, alias, priority FROM star_aliases"):
            aliases.setdefault(r["star_id"], []).append((r["alias"], r["priority"]))
    return stars, aliases


def adapt(source: Path, target: Path, legacy: Path = LEGACY) -> dict:
    """Write the v1-shaped intermediate database from the v2 build."""
    now = datetime.now(timezone.utc).isoformat()
    legacy_stars, legacy_aliases = legacy_lookup(legacy)
    with sqlite3.connect(f"{source.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        objects = db.execute("SELECT * FROM objects ORDER BY object_id").fetchall()
        ids = {}
        for r in db.execute("SELECT object_id, scheme, value, source FROM identifiers"):
            ids.setdefault(r["object_id"], []).append((r["scheme"], r["value"], r["source"]))
    names = constellations([(o["ra_deg"], o["dec_deg"]) for o in objects])
    target.unlink(missing_ok=True)
    out = sqlite3.connect(target)
    out.execute("""CREATE TABLE stars (id TEXT PRIMARY KEY, source_id TEXT, gaia_dr4_id TEXT, common_name TEXT,
        catalog_name TEXT, has_established_name INTEGER, ra_deg REAL, dec_deg REAL, parallax_mas REAL,
        distance_pc REAL, distance_ly REAL, x_ly REAL, y_ly REAL, z_ly REAL, apparent_magnitude REAL,
        absolute_magnitude REAL, bp_rp REAL, temperature_k REAL, spectral_class TEXT, spectral_class_source TEXT,
        constellation TEXT, constellation_source TEXT, mass_solar REAL, mass_source TEXT, luminosity_solar REAL,
        luminosity_source TEXT, color_hex TEXT, color_source TEXT, updated_at TEXT, constellation_name TEXT,
        constellation_name_source TEXT, parallax_error_mas REAL, parallax_over_error REAL, distance_source TEXT,
        distance_quality TEXT, distance_reliable INTEGER, layer TEXT, selection TEXT, extinction_ag_mag REAL,
        parallax_bias_mas REAL, bias_correction TEXT, astrometry_origin TEXT, source_type TEXT""" + "".join(
        f", apparent_mag_{key} REAL" for key in OBSERVER_KEYS) + ", visible_from TEXT)")
    out.execute("CREATE TABLE star_aliases (star_id TEXT, alias TEXT, priority INTEGER, PRIMARY KEY (star_id, alias))")
    stats = {"objects": 0, "legacy_enriched": 0}
    rows, aliases = [], []
    for i, o in enumerate(objects):
        oid = o["object_id"]
        idmap = {}
        for scheme, value, _ in ids.get(oid, []):
            idmap.setdefault(scheme, []).append(value)
        dr3 = (idmap.get("gaia_dr3") or [None])[0]
        legacy_id = ("simbad-" + oid[4:]) if oid.startswith("lit-") else (f"gaia-dr3-{dr3}" if dr3 else None)
        old = legacy_stars.get(legacy_id, {}) if legacy_id else {}
        stats["legacy_enriched"] += bool(old)
        wgsn = (idmap.get("wgsn_name") or [None])[0]
        common = wgsn or old.get("common_name")
        dr4 = o["gaia_dr4_id"]
        catalog = f"Gaia DR4 {dr4}" if dr4 else (
            "; ".join(sorted(set(idmap.get("hip", [])))) or "Literature " + oid)
        if dr4 is None and legacy_aliases.get(legacy_id):
            picked = [a for a, _ in sorted(legacy_aliases[legacy_id], key=lambda a: a[1])
                      if a.startswith(("* ", "HIP "))][:2]
            if picked:
                catalog = "SIMBAD " + "; ".join(picked)
        pc, ly = o["distance_pc"], o["distance_ly"]
        g = o["phot_g_mean_mag"]
        abs_g = o["abs_g_mag"] if o["abs_g_mag"] is not None else (
            g - 5 * math.log10(pc / 10) if g is not None and pc > 0 else None)
        if old.get("spectral_class_source") == "simbad" and old.get("spectral_class"):
            spectral, spectral_source = old["spectral_class"], "simbad"
        else:
            spectral, spectral_source = estimate_spectral_class(o["bp_rp"], o["teff_k"])
            spectral_source = spectral_source and spectral_source.replace("gaia_", "gaia_dr4_")
        color, color_source = color_for_spectral_class(spectral)
        luminosity, luminosity_source = estimate_luminosity(None, abs_g)
        mass, mass_source = estimate_mass(luminosity)
        plx, err = o["parallax_used_mas"], o["parallax_error_mas"]
        snr = plx / err if plx and err else None
        literature = dr4 is None
        # v1 semantics: literature (SIMBAD) parallaxes of very bright stars carry no
        # reliable error, so they stay flagged "uncertain distance" in the app.
        reliable = 0 if literature else int(o["distance_quality"] in ("high", "medium"))
        distance_source = "simbad_parallax" if literature else o["distance_method"]
        quality = "unknown_parallax_error" if literature else o["distance_quality"]
        constellation = names[i] if names is not None else old.get("constellation")
        source_type = "simbad_supplement" if literature else SOURCE_TYPES[o["layer"]]
        keys = o.keys()
        sky = tuple(o[f"apparent_mag_{k}"] if f"apparent_mag_{k}" in keys else None for k in OBSERVER_KEYS)
        visible_from = o["visible_from"] if "visible_from" in keys else None
        rows.append((("simbad-" + oid[4:]) if oid.startswith("lit-") else oid, dr3 or dr4, dr4, common, catalog,
                     int(bool(common)), o["ra_deg"], o["dec_deg"], plx, pc, ly,
                     o["x_ly"], o["y_ly"], o["z_ly"], g, abs_g, o["bp_rp"], o["teff_k"], spectral, spectral_source,
                     constellation, "astropy_iau_boundaries" if names is not None else old.get("constellation") and "legacy",
                     mass, mass_source, luminosity, luminosity_source, color, color_source, now,
                     old.get("constellation_name"), old.get("constellation_name_source"), err, snr,
                     distance_source, quality, reliable, o["layer"], o["selection"], o["ag_mag"],
                     o["parallax_bias_mas"], o["bias_correction"], o["astrometry_origin"], source_type,
                     *sky, visible_from))
        export_id = ("simbad-" + oid[4:]) if oid.startswith("lit-") else oid
        seen = set()
        def add(alias, priority):
            if alias and alias not in seen:
                seen.add(alias)
                aliases.append((export_id, alias, priority))
        if wgsn:
            add(wgsn, 0)
        for value in idmap.get("hip", []):
            add(value, 10)
        if dr4:
            add(f"Gaia DR4 {dr4}", 40)
        if dr3:
            add(f"Gaia DR3 {dr3}", 41)
        for alias, priority in legacy_aliases.get(legacy_id, []) if legacy_id else []:
            add(alias, priority)
        stats["objects"] += 1
    sun = ("sun", None, None, "Solen", "Sol", 1, None, None, None, 0.0, 0.0, 0.0, 0.0, 0.0, -26.74, 4.83, 0.82,
           5772.0, "G2V", "standard_solar_reference", None, None, 1.0, "standard_solar_reference", 1.0,
           "standard_solar_reference", "#fff4d6", "spectral_class", now, None, None, None, None, "solar_reference",
           "reference", 1, "core_100pc", "solar_reference", None, None, "not_applicable", None, "solar_reference",
           *sun_magnitudes(), "sun")
    rows.append(sun)
    aliases += [("sun", "Sun", 0), ("sun", "Sol", 0), ("sun", "Solen", 0)]
    out.executemany(f"INSERT INTO stars VALUES ({','.join('?' * len(sun))})", rows)
    out.executemany("INSERT INTO star_aliases VALUES (?,?,?)", aliases)
    out.commit()
    out.close()
    stats["objects"] += 1
    return stats


def validate(directory: Path, expected: int) -> dict:
    """Checks before mac/Catalog is replaced: counts, finite values, unique ids, named stars."""
    manifest = json.loads((directory / "manifest.json").read_text())
    data = (directory / "stars.bin").read_bytes()
    problems = []
    if manifest["totalStars"] != expected:
        problems.append(f"count {manifest['totalStars']} != {expected}")
    if len(data) != exporter.HEADER.size + expected * exporter.RECORD.size:
        problems.append("binary length")
    for index in range(expected):
        x, y, z, distance, magnitude, _, flags, render, extinction = exporter.RECORD.unpack_from(
            data, exporter.HEADER.size + index * exporter.RECORD.size)
        if (not all(map(math.isfinite, (x, y, z, distance, extinction))) or render != index
                or not 0 <= extinction < 50 or flags & ~31):
            problems.append(f"record {index}")
            break
    with sqlite3.connect(f"{(directory / 'metadata.sqlite').resolve().as_uri()}?mode=ro", uri=True) as db:
        count, unique = db.execute("SELECT COUNT(*), COUNT(DISTINCT id) FROM stars").fetchone()
        if count != expected or unique != expected:
            problems.append(f"metadata ids {count}/{unique}")
        names = {}
        for name in REQUIRED_NAMES:
            hit = db.execute("SELECT s.id, s.distance_ly, s.source_type FROM stars s WHERE common_name = ? "
                             "COLLATE NOCASE OR EXISTS (SELECT 1 FROM aliases a WHERE a.render_index = "
                             "s.render_index AND a.alias = ? COLLATE NOCASE) ORDER BY common_name = ? DESC LIMIT 1",
                             (name, "NAME " + name, name)).fetchone()
            names[name] = hit
            if hit is None:
                problems.append("missing " + name)
        layers = dict(db.execute("SELECT layer, COUNT(*) FROM stars GROUP BY 1").fetchall())
        types = dict(db.execute("SELECT source_type, COUNT(*) FROM stars GROUP BY 1").fetchall())
        bad = db.execute("SELECT COUNT(*) FROM stars WHERE distance_ly IS NULL OR distance_ly < 0 "
                         "OR x_ly IS NULL OR color_hex IS NULL").fetchone()[0]
        if bad:
            problems.append(f"{bad} rows with missing geometry")
    return {"problems": problems, "named": names, "layers": layers, "source_types": types}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--legacy", type=Path, default=LEGACY)
    parser.add_argument("--output", type=Path, default=ROOT / "mac/Catalog")
    parser.add_argument("--dry-run", action="store_true", help="validate only; keep mac/Catalog")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=ROOT / "builds") as temporary:
        work = Path(temporary)
        stats = adapt(args.source, work / "adapted.sqlite", args.legacy)
        staged = work / "export"
        exporter.export_catalog(work / "adapted.sqlite", staged)
        report = validate(staged, stats["objects"])
        report["adapt"] = stats
        report["files"] = {p.name: p.stat().st_size for p in staged.iterdir()}
        print(json.dumps(report, indent=2, ensure_ascii=False, default=str))
        if report["problems"]:
            sys.exit("Validation failed; mac/Catalog left unchanged")
        if not args.dry_run:
            args.output.mkdir(parents=True, exist_ok=True)
            # Manifest last: an interrupted copy fails the app's checksum validation.
            for name in ("stars.bin", "metadata.sqlite", "manifest.json"):
                shutil.copyfile(staged / name, args.output / (name + ".tmp"))
            for name in ("stars.bin", "metadata.sqlite", "manifest.json"):
                (args.output / (name + ".tmp")).replace(args.output / name)
            print("Replaced", args.output)


if __name__ == "__main__":
    main()
