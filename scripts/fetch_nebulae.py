#!/usr/bin/env python3
"""Build data/nebulae.json: nebulae within 2000 ly of the Sun.

Sources:
  * Curated literature list (data/nebulae_curated*.json) for large or irregular objects.
  * Gonzalez-Santamaria et al. 2021 (J/A+A/656/A51/tablea2): Gaia EDR3 central-star
    distances and mean angular radii of planetary nebulae.
  * Chornay & Walton 2021 (J/A+A/656/A110/tablea1): Bayesian CSPN distances and HASH radii,
    used to fill PNe missing from the first table (merged by PN G designation, never by position).
  * SIMBAD TAP: coordinates for curated objects (by exact identifier).

Raw responses are cached in data/nebula_sources/ with sha256 provenance so the build can be
reproduced offline (--offline).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / "data" / "nebula_sources"
OUTPUT = ROOT / "data" / "nebulae.json"
CURATED = [ROOT / "data" / "nebulae_curated.json", ROOT / "data" / "nebulae_curated_extra.json"]
PARSEC_TO_LY = 3.261563777
MAX_LY = 2000.0
MAX_PC = MAX_LY / PARSEC_TO_LY
TYPES = ("emission", "reflection", "dark", "planetary", "snr")
VIZIER = ["https://vizier.cfa.harvard.edu/viz-bin/asu-tsv", "https://vizier.cds.unistra.fr/viz-bin/asu-tsv"]
SIMBAD = ["https://simbad.cds.unistra.fr/simbad/sim-tap/sync", "https://simbad.cfa.harvard.edu/simbad/sim-tap/sync"]


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def fetch(name: str, urls: list[str], offline: bool) -> tuple[bytes, dict[str, Any]]:
    """Return cached bytes, refreshing from the first working mirror unless offline."""
    path = CACHE / name
    if not offline:
        for url in urls:
            for attempt in range(3):
                try:
                    with urllib.request.urlopen(url, timeout=120) as response:
                        data = response.read()
                    # CDS outage pages are HTML with HTTP 200; reject them.
                    if data.lstrip().startswith(b"<!doctype") or b"QUERY_STATUS\" value=\"ERROR" in data:
                        raise ValueError("error page")
                    CACHE.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(data)
                    return data, {"file": name, "url": url, "sha256": sha256(data),
                                  "retrieved": datetime.now(timezone.utc).isoformat()}
                except Exception as error:  # noqa: BLE001 - network failures fall through to mirrors
                    print(f"  {url[:70]}… attempt {attempt + 1}: {error}", file=sys.stderr)
                    time.sleep(2)
    if not path.exists():
        raise SystemExit(f"No cached copy of {name} and no mirror responded")
    data = path.read_bytes()
    return data, {"file": name, "url": "cache", "sha256": sha256(data)}


def vizier_url(base: str, source: str, columns: list[str], constraints: dict[str, str]) -> str:
    query = {"-source": source, "-out.max": "unlimited", "-out": ",".join(columns), **constraints}
    return base + "?" + urllib.parse.urlencode(query)


def parse_tsv(data: bytes) -> list[dict[str, str]]:
    """Parse VizieR ASU-TSV: header row, units row, dashes row, then data."""
    lines = [line for line in data.decode("utf-8", "replace").splitlines() if line and not line.startswith("#")]
    if len(lines) < 3:
        return []
    header = [column.strip() for column in lines[0].split("\t")]
    rows = []
    for line in lines[3:]:
        values = line.split("\t")
        rows.append({key: (values[i].strip() if i < len(values) else "") for i, key in enumerate(header)})
    return rows


def parse_csv(data: bytes) -> list[dict[str, str]]:
    import csv
    import io
    return list(csv.DictReader(io.StringIO(data.decode("utf-8", "replace"))))


def number(value: Any) -> float | None:
    try:
        result = float(value)
    except (TypeError, ValueError):
        return None
    return result if math.isfinite(result) else None


def physical_size_ly(distance_pc: float, angular_arcmin: float) -> float:
    """Full physical extent for an angular diameter: 2 d tan(theta / 2)."""
    return 2 * distance_pc * PARSEC_TO_LY * math.tan(math.radians(angular_arcmin / 60) / 2)


def equatorial_cartesian(ra_deg: float, dec_deg: float, distance_ly: float) -> list[float]:
    """Same axis convention as scripts/fetch_gaia_dr3.py spherical_to_cartesian."""
    ra, dec = math.radians(ra_deg), math.radians(dec_deg)
    return [round(distance_ly * math.cos(dec) * math.cos(ra), 4),
            round(distance_ly * math.cos(dec) * math.sin(ra), 4),
            round(distance_ly * math.sin(dec), 4)]


def seed(identifier: str) -> int:
    """Deterministic per-object seed for orientation and noise."""
    return int(hashlib.sha256(identifier.encode()).hexdigest()[:8], 16)


def normalize_png(value: str) -> str:
    """Normalize 'PN G036.1-57.1' and ' 036.1-57.1' to 'PN G036.1-57.1'."""
    value = value.strip()
    if value.startswith("PN G"):
        value = value[4:]
    return "PN G" + value.strip()


# Well-known Swedish names for PNe that only have catalogue designations in the source tables.
PN_NAMES = {"NGC 7293": "Helixnebulosan", "NGC 6853": "Hantelnebulosan (M27)", "NGC 6720": "Ringnebulosan (M57)",
            "NGC 246": "Skalbaggenebulosan (NGC 246)", "NGC 3132": "Åttanebulosan (NGC 3132)",
            "NGC 1360": "Robins ägg (NGC 1360)", "NGC 1514": "Kristallbollnebulosan (NGC 1514)",
            "NGC 7008": "Fosternebulosan (NGC 7008)"}
PN_ALIASES = {"NGC 6853": ["M 27", "Dumbbell Nebula"], "NGC 6720": ["M 57", "Ring Nebula"],
              "NGC 7293": ["Helix Nebula", "Caldwell 63"], "NGC 246": ["Caldwell 56", "Skull Nebula"]}


def curated_objects(coordinates: dict[str, tuple[float, float]]) -> list[dict[str, Any]]:
    objects = []
    for path in CURATED:
        for entry in json.loads(path.read_text())["objects"]:
            coords = coordinates.get(entry["simbad"])
            if coords is None:
                print(f"  skip {entry['id']}: no SIMBAD coordinates for {entry['simbad']!r}", file=sys.stderr)
                continue
            distance_pc = float(entry["distance_pc"])
            if "major_ly" in entry:
                major, minor = float(entry["major_ly"]), float(entry["minor_ly"])
            else:
                major = physical_size_ly(distance_pc, float(entry["angular_major_arcmin"]))
                minor = physical_size_ly(distance_pc, float(entry["angular_minor_arcmin"]))
            depth = float(entry.get("thickness_ly", math.sqrt(major * minor)))
            err = float(entry.get("distance_err_pc", 0))
            reliable = bool(entry.get("reliable", err <= 0.15 * distance_pc))
            objects.append(make_object(
                entry["id"], entry["name"], entry["type"], coords, distance_pc, err,
                entry["distance_source"], reliable, (major, minor, depth), entry["size_source"],
                bool(entry.get("shell", entry["type"] in ("planetary", "snr"))),
                [entry["simbad"], *entry["designations"]], "curated"))
    return objects


def make_object(identifier: str, name: str, kind: str, coords: tuple[float, float], distance_pc: float,
                err_pc: float, distance_source: str, reliable: bool, size: tuple[float, float, float],
                size_source: str, shell: bool, aliases: list[str], origin: str) -> dict[str, Any]:
    assert kind in TYPES, kind
    distance_ly = distance_pc * PARSEC_TO_LY
    unique = []
    for alias in aliases:
        alias = " ".join(alias.replace("NAME ", "").split())
        if alias and alias not in unique and alias != name:
            unique.append(alias)
    return {
        "id": identifier, "name": name, "type": kind,
        "ra_deg": round(coords[0], 5), "dec_deg": round(coords[1], 5),
        "distance_ly": round(distance_ly, 2), "distance_err_ly": round(err_pc * PARSEC_TO_LY, 2),
        "distance_source": distance_source, "distance_reliable": reliable,
        "size_ly": [round(max(value, 0.05), 3) for value in size], "size_source": size_source,
        "shell": shell, "position_ly": equatorial_cartesian(coords[0], coords[1], distance_ly),
        "seed": seed(identifier), "aliases": unique, "origin": origin,
    }


def planetary_nebulae(gs_rows: list[dict[str, str]], gs_names: list[dict[str, str]],
                      cw_rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    """Merge GS2021 and CW2021 by normalized PN G designation; GS2021 wins when both exist."""
    names = {normalize_png(row["PNG"]): row for row in gs_names if row.get("PNG")}
    chornay = {normalize_png(row["PNG"]): row for row in cw_rows if row.get("PNG")}
    result: dict[str, dict[str, Any]] = {}
    for row in gs_rows:
        png = normalize_png(row["PNG"])
        dist, low, high = number(row.get("Dist")), number(row.get("b_Dist")), number(row.get("B_Dist"))
        meta = names.get(png, {})
        other = chornay.get(png, {})
        ra, dec = number(other.get("pnRAdeg")) or number(meta.get("RA_ICRS")), number(other.get("pnDEdeg")) or number(meta.get("DE_ICRS"))
        if dist is None or dist > MAX_PC or ra is None or dec is None:
            continue
        radius_arcsec = number(row.get("Radang")) or number(other.get("pnRad"))
        size_source = "González-Santamaría et al. 2021 (Radang)" if number(row.get("Radang")) else "HASH via Chornay & Walton 2021"
        plx, eplx = number(row.get("Plx")), number(row.get("e_Plx"))
        reliable = meta.get("Group", "A") == "A" and plx is not None and eplx is not None and eplx < 0.2 * plx
        result[png] = pn_object(png, (meta.get("OName") or other.get("Name") or "").strip(), (ra, dec), dist,
                                low, high, "González-Santamaría et al. 2021 (Gaia EDR3 CSPN, 2021A&A...656A..51G)",
                                reliable, radius_arcsec, size_source)
    for png, row in chornay.items():
        dist, low, high = number(row.get("rcomb")), number(row.get("b_rcomb")), number(row.get("B_rcomb"))
        ra, dec = number(row.get("pnRAdeg")), number(row.get("pnDEdeg"))
        if png in result or dist is None or dist > MAX_PC or ra is None or dec is None:
            continue
        rel = number(row.get("Rel")) or 0
        if rel < 0.5:
            continue
        reliable = rel >= 0.9 and row.get("pnStat") == "T" and high is not None and low is not None and (high - low) < 0.4 * dist
        result[png] = pn_object(png, row.get("Name", "").strip(), (ra, dec), dist, low, high,
                                "Chornay & Walton 2021 (Gaia EDR3 CSPN, 2021A&A...656A.110C)",
                                reliable, number(row.get("pnRad")), "HASH via Chornay & Walton 2021")
    return list(result.values())


def normalize_pn_name(value: str) -> str:
    """GS2021 omits spaces ('NGC7293', 'Abell19', 'Sh2-216'); restore HASH-style spacing."""
    import re
    value = " ".join(value.split())
    prefix = r"^(NGC|IC|Abell|Sh|WPS|Fr|HaWe|PuWe|IsWe|WeDe|MWP|TK|LoTr|Kn|Alves)(\d)"
    return re.sub(prefix, r"\1 \2", value, count=1)


def pn_object(png: str, common: str, coords: tuple[float, float], dist: float, low: float | None,
              high: float | None, source: str, reliable: bool, radius_arcsec: float | None,
              size_source: str) -> dict[str, Any]:
    common = normalize_pn_name(common)
    if radius_arcsec:
        diameter = physical_size_ly(dist, 2 * radius_arcsec / 60)
    else:
        diameter, size_source = 1.0, "antagen (vinkelradie saknas)"
    err = ((high - low) / 2) if low is not None and high is not None else 0.1 * dist
    name = PN_NAMES.get(common, common or png)
    # PNe are modelled as slightly prolate shells; minor/depth follow from the mean radius.
    return make_object(png.lower().replace(" ", "-"), name, "planetary", coords, dist, err, source, reliable,
                       (diameter, diameter * 0.9, diameter * 0.95), size_source, True,
                       [common, png, *PN_ALIASES.get(common, [])], "catalogue")


def identifier_key(value: str) -> str:
    """SIMBAD pads identifiers ('SH  2-27'); compare case- and whitespace-insensitively."""
    return " ".join(value.upper().split())


def simbad_coordinates(identifiers: list[str], offline: bool) -> tuple[dict[str, tuple[float, float]], dict[str, Any]]:
    quoted = ",".join("'" + identifier.replace("'", "''") + "'" for identifier in sorted(set(identifiers)))
    query = ("SELECT i.id, b.main_id, b.ra, b.dec FROM ident AS i JOIN basic AS b ON b.oid = i.oidref "
             f"WHERE i.id IN ({quoted})")
    params = urllib.parse.urlencode({"REQUEST": "doQuery", "LANG": "ADQL", "FORMAT": "csv", "QUERY": query})
    data, provenance = fetch("simbad_curated.csv", [url + "?" + params for url in SIMBAD], offline)
    found = {}
    for row in parse_csv(data):
        ra, dec = number(row.get("ra")), number(row.get("dec"))
        if ra is not None and dec is not None:
            found[identifier_key(row["id"])] = (ra, dec)
    return {identifier: found[identifier_key(identifier)] for identifier in identifiers
            if identifier_key(identifier) in found}, provenance


def build(offline: bool) -> dict[str, Any]:
    sources = []
    gs, provenance = fetch("gs2021_tablea2.tsv", [vizier_url(base, "J/A+A/656/A51/tablea2",
        ["PNG", "Plx", "e_Plx", "Dist", "b_Dist", "B_Dist", "Radang", "Radphys", "Morph"], {"Dist": f"<{MAX_PC:.0f}"})
        for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A51/tablea2", "reference": "González-Santamaría et al. 2021, A&A 656, A51"})
    gs_names, provenance = fetch("gs2021_tablea1.tsv", [vizier_url(base, "J/A+A/656/A51/tablea1",
        ["PNG", "OName", "GaiaEDR3", "Group", "RA_ICRS", "DE_ICRS"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A51/tablea1", "reference": "González-Santamaría et al. 2021, A&A 656, A51"})
    cw, provenance = fetch("cw2021_tablea1.tsv", [vizier_url(base, "J/A+A/656/A110/tablea1",
        ["PNG", "Name", "Rel", "pnRAdeg", "pnDEdeg", "pnRad", "pnStat", "rcomb", "b_rcomb", "B_rcomb"],
        {"rcomb": f"<{MAX_PC:.0f}"}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A110/tablea1", "reference": "Chornay & Walton 2021, A&A 656, A110"})
    curated_ids = [entry["simbad"] for path in CURATED for entry in json.loads(path.read_text())["objects"]]
    coordinates, provenance = simbad_coordinates(curated_ids, offline)
    sources.append({**provenance, "catalogue": "SIMBAD basic/ident", "reference": "Wenger et al. 2000, A&AS 143, 9"})
    for path in CURATED:
        sources.append({"file": str(path.relative_to(ROOT)), "sha256": sha256(path.read_bytes()),
                        "catalogue": "curated literature list"})

    objects = curated_objects(coordinates)
    taken = {identifier_key(alias) for item in objects for alias in [item["name"], *item["aliases"]]}
    for item in planetary_nebulae(parse_tsv(gs), parse_tsv(gs_names), parse_tsv(cw)):
        if not any(identifier_key(alias) in taken for alias in item["aliases"]):
            objects.append(item)
    objects = [item for item in objects if item["distance_ly"] <= MAX_LY]
    objects.sort(key=lambda item: (TYPES.index(item["type"]), item["distance_ly"]))
    ids = [item["id"] for item in objects]
    assert len(ids) == len(set(ids)), "duplicate nebula ids"
    return {"schemaVersion": 1, "generatedAt": datetime.now(timezone.utc).isoformat(),
            "coordinateSystem": "equatorial-cartesian", "positionUnit": "light_year", "maxDistanceLy": MAX_LY,
            "counts": {kind: sum(item["type"] == kind for item in objects) for kind in TYPES},
            "sources": sources, "objects": objects}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true", help="use cached source files only")
    args = parser.parse_args()
    catalog = build(args.offline)
    OUTPUT.write_text(json.dumps(catalog, ensure_ascii=False, indent=1) + "\n")
    print(f"Wrote {len(catalog['objects'])} nebulae to {OUTPUT.relative_to(ROOT)}: {catalog['counts']}")


if __name__ == "__main__":
    main()
