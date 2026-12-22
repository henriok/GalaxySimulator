#!/usr/bin/env python3
"""Links every known planet system to its catalog star; the 100 most interesting are marked as featured.

Source: NASA Exoplanet Archive, Planetary Systems Composite Parameters (pscomppars), one row per
planet, any distance. Every host that links to a catalog star (Gaia DR3, HIP, HD or host name) is written; the
catalog holds few faint distant stars, so the Kepler field (Cygnus/Lyra) does not dominate. `featured` marks the
LIMIT best-scoring systems, which the map names; the rest are rings without labels.

Interest score per host (documented in docs/exoplanets.md):
  +6  temperate rocky planet (insolation 0.2-2 S_earth, radius <= 1.8 R_earth, or mass <= 6 M_earth without radius)
  +3  otherwise a temperate planet
  +1  three or more planets, +0.5 per planet beyond three
  +2  a directly imaged planet
  +2  host visible to the naked eye from Earth (V <= 6.5)
  +4 * exp(-d / 15 pc)  nearness bonus
Ties break by distance. Writes data/exoplanets/systems.json.
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import math
import sqlite3
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data/exoplanets/pscomppars.csv"
OUT = ROOT / "data/exoplanets/systems.json"
CATALOG = ROOT / "mac/Catalog/metadata.sqlite"
TAP = "https://exoplanetarchive.ipac.caltech.edu/TAP/sync"
COLUMNS = ("hostname,sy_dist,disc_facility,discoverymethod,disc_year,pl_name,pl_rade,pl_bmasse,pl_eqt,"
           "pl_insol,pl_orbsmax,pl_orbper,sy_pnum,st_spectype,st_teff,gaia_dr3_id,hip_name,hd_name,ra,dec,sy_vmag")
# Hosts linked by designation at any distance; the alias scan is limited to the catalog itself.
MAX_PC = 1e6
LIMIT = 100
LY_PER_PC = 3.261563777


def fetch() -> str:
    query = f"select {COLUMNS} from pscomppars"
    url = TAP + "?" + urllib.parse.urlencode({"query": query, "format": "csv"})
    with urllib.request.urlopen(url, timeout=120) as response:
        text = response.read().decode("utf-8")
    if not text.startswith("hostname"):
        raise RuntimeError(f"Exoplanet Archive query failed: {text[:300]}")
    return text


def number(text: str | None) -> float | None:
    try:
        value = float(text)
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) else None


def is_temperate(planet: dict) -> bool:
    insol = number(planet["pl_insol"])
    return insol is not None and 0.2 <= insol <= 2.0


def is_rocky(planet: dict) -> bool:
    radius, mass = number(planet["pl_rade"]), number(planet["pl_bmasse"])
    return (radius is not None and radius <= 1.8) or (radius is None and mass is not None and mass <= 6)


def score(planets: list[dict]) -> tuple[float, list[str]]:
    value, reasons = 0.0, []
    temperate = [p for p in planets if is_temperate(p)]
    if any(is_rocky(p) for p in temperate):
        value += 6; reasons.append("tempererad stenplanet")
    elif temperate:
        value += 3; reasons.append("tempererad planet")
    if len(planets) >= 3:
        value += 1 + 0.5 * (len(planets) - 3); reasons.append(f"{len(planets)} planeter")
    if any(p["discoverymethod"] == "Imaging" for p in planets):
        value += 2; reasons.append("direktavbildad planet")
    vmag = number(planets[0]["sy_vmag"])
    if vmag is not None and vmag <= 6.5:
        value += 2; reasons.append("synlig med blotta ögat")
    value += 4 * math.exp(-(number(planets[0]["sy_dist"]) or 1e4) / 15)
    return value, reasons


def normalise(designation: str) -> str:
    return " ".join(designation.split()).casefold()


def alias_index(db: sqlite3.Connection, wanted: set[str]) -> dict[str, tuple[int, str]]:
    """Normalised alias -> (render index, star id) for the wanted designations, best priority first."""
    found: dict[str, tuple[int, int, str]] = {}
    for alias, index, priority, star_id in db.execute(
            "SELECT a.alias, a.render_index, a.priority, s.id FROM aliases a JOIN stars s ON s.render_index = a.render_index "
            "WHERE s.distance_ly <= ?", (MAX_PC * LY_PER_PC,)):
        key = normalise(alias)
        if key in wanted and (key not in found or priority < found[key][0]):
            found[key] = (priority, index, star_id)
    return {key: (index, star_id) for key, (_, index, star_id) in found.items()}


def link(aliases: dict[str, tuple[int, str]], planets: list[dict]) -> tuple[int, str, str] | None:
    """Catalog render index by exact designation: Gaia DR3, then HIP, HD, host name."""
    first = planets[0]
    for kind in ("gaia_dr3_id", "hip_name", "hd_name", "hostname"):
        hit = aliases.get(normalise(first[kind] or ""))
        if hit:
            return hit[0], hit[1], kind.split("_")[0]
    return None


def planet_record(p: dict) -> dict:
    keys = {"pl_rade": "radius_earth", "pl_bmasse": "mass_earth", "pl_eqt": "eq_temp_k", "pl_insol": "insolation_earth",
            "pl_orbsmax": "semi_major_axis_au", "pl_orbper": "period_days"}
    record = {"name": p["pl_name"], "method": p["discoverymethod"], "year": int(p["disc_year"]) if p["disc_year"] else None,
              "facility": p["disc_facility"], "temperate": is_temperate(p), "rocky": is_rocky(p)}
    record.update({new: number(p[old]) for old, new in keys.items()})
    return record


def build(raw: str, catalog: Path) -> dict:
    hosts: dict[str, list[dict]] = {}
    for row in csv.DictReader(io.StringIO(raw)):
        hosts.setdefault(row["hostname"], []).append(row)
    ranked = sorted(hosts, key=lambda h: (-score(hosts[h])[0], number(hosts[h][0]["sy_dist"]) or 1e9))
    db = sqlite3.connect(f"file:{catalog}?mode=ro", uri=True)
    wanted = {normalise(h[0][k]) for h in hosts.values() for k in ("gaia_dr3_id", "hip_name", "hd_name", "hostname") if h[0][k]}
    aliases = alias_index(db, wanted)
    systems, unlinked, owners = [], [], {}
    for host in ranked:
        planets = sorted(hosts[host], key=lambda p: number(p["pl_orbsmax"]) or number(p["pl_orbper"]) or 0)
        found = link(aliases, planets)
        if found is None:
            unlinked.append(host)
            continue
        index, star_id, via = found
        # Distance and sky position come from the catalog star (Gaia); the archive's sy_dist is kept for reference
        # because a few compilations are wrong (GJ 273: archive 5.92 pc, Gaia 3.79 pc).
        catalog_ly, ra, dec = db.execute("SELECT distance_ly, ra_deg, dec_deg FROM stars WHERE render_index = ?", (index,)).fetchone()
        if number(planets[0]["ra"]) is None or number(planets[0]["dec"]) is None:
            unlinked.append(f"{host} (no archive position)")
            continue
        separation = math.degrees(math.acos(min(1, math.sin(math.radians(dec)) * math.sin(math.radians(number(planets[0]["dec"])))
                                                 + math.cos(math.radians(dec)) * math.cos(math.radians(number(planets[0]["dec"])))
                                                 * math.cos(math.radians(ra - number(planets[0]["ra"])))))) * 60
        if separation > 2:
            unlinked.append(f"{host} (catalog star {separation:.1f} arcmin away)")
            continue
        if index in owners:
            # Two archive hosts on one catalog star (unresolved binary): keep the better-ranked one.
            unlinked.append(f"{host} (same star as {owners[index]})")
            continue
        owners[index] = host
        value, reasons = score(planets)
        systems.append({"rank": len(systems) + 1, "featured": len(systems) < LIMIT, "host": host, "render_index": index, "star_id": star_id, "linked_by": via,
                        "distance_ly": round(catalog_ly, 2),
                        "archive_distance_ly": round((number(planets[0]["sy_dist"]) or 0) * LY_PER_PC, 2), "separation_arcmin": round(separation, 3), "score": round(value, 2),
                        "reasons": reasons, "planets": [planet_record(p) for p in planets]})
    # Every linked host, also those outside the top list: the app must not invent planets around a star
    # with known planets that it does not show (PlanetForge skips these).
    known = sorted({found[1] for host in hosts if (found := link(aliases, hosts[host])) is not None})
    # Hosts missing from the catalog are counted, not listed (about 3,700, mostly faint Kepler and TESS stars).
    return {"schema_version": 1, "source": "NASA Exoplanet Archive pscomppars", "featured_limit": LIMIT,
            "candidates_within_limit": len(hosts), "unlinked_count": len(unlinked),
            "unlinked_skipped": [u for u in unlinked if "(" in u], "systems": systems,
            "known_hosts": known}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh", action="store_true", help="re-download the archive table")
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    args = parser.parse_args()
    if args.refresh or not RAW.exists():
        RAW.parent.mkdir(parents=True, exist_ok=True)
        RAW.write_text(fetch(), encoding="utf-8")
    data = build(RAW.read_text(encoding="utf-8"), args.catalog)
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    systems = data["systems"]
    featured = sum(s["featured"] for s in systems)
    kepler = sum(any("Kepler" in p["facility"] or "K2" in p["facility"] for p in s["planets"]) for s in systems)
    print(f"{len(systems)} systems, {featured} featured ({sum(len(s['planets']) for s in systems)} planets, {kepler} Kepler/K2) "
          f"from {data['candidates_within_limit']} hosts; {data['unlinked_count']} not in the catalog")


if __name__ == "__main__":
    main()
