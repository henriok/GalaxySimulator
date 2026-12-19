#!/usr/bin/env python3
"""Build data/nebulae.json: nebulae within 4500 ly of the Sun (plus private homeworld spheres, if configured).

Sources:
  * Curated literature list (data/nebulae_curated*.json) for large or irregular objects.
  * Ranasinghe & Leahy 2022 (J/ApJ/940/63): SNR distances, with Green 2019 (VII/284) angular sizes.
  * Foster & Brunt 2015 (J/AJ/150/147): spectrophotometric Sharpless HII distances, with
    Sharpless 1959 (VII/20) diameters.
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
CURATED = [ROOT / "data" / "nebulae_curated.json", ROOT / "data" / "nebulae_curated_extra.json",
           ROOT / "data" / "nebulae_curated_far.json"]
PARSEC_TO_LY = 3.261563777
# Coverage: a heliocentric sphere plus optional spheres around homeworlds (homeworlds.NEBULA_SPHERES,
# private configuration). 4500 ly (1.38 kpc) is where Gaia cloud distances (Zucker et al. 2020)
# and maser/VLBI parallaxes are still good to ~10%.
SUN_LY = 4500.0
import homeworlds as _homeworlds
HOMEWORLDS = dict(_homeworlds.NEBULA_SPHERES)
MAX_LY = max([SUN_LY] + [math.dist(p, (0, 0, 0)) + r for p, r in HOMEWORLDS.values()])
MAX_PC = MAX_LY / PARSEC_TO_LY
DEFAULT_SUN_LY = SUN_LY


def configure(radius_ly: float, homeworlds: bool = True) -> None:
    """Sets the heliocentric coverage radius (and whether the private homeworld spheres apply)."""
    global SUN_LY, HOMEWORLDS, MAX_LY, MAX_PC
    SUN_LY = radius_ly
    HOMEWORLDS = dict(_homeworlds.NEBULA_SPHERES) if homeworlds else {}
    MAX_LY = max([SUN_LY] + [math.dist(p, (0, 0, 0)) + r for p, r in HOMEWORLDS.values()])
    MAX_PC = MAX_LY / PARSEC_TO_LY


def cache_name(name: str) -> str:
    """Distance-limited queries of a wider build are cached separately from the default 4500 ly ones."""
    if SUN_LY == DEFAULT_SUN_LY and HOMEWORLDS == dict(_homeworlds.NEBULA_SPHERES):
        return name
    stem, dot, suffix = name.rpartition(".")
    return f"{stem}-{MAX_PC:.0f}pc{dot}{suffix}"
# Beyond 2000 ly only keep catalogue PNe whose distance interval is tighter than this fraction.
FAR_PN_MAX_REL_ERR = 0.4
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


def in_coverage(position_ly: list[float]) -> bool:
    """Inside the solar sphere or within the coverage radius of a configured homeworld."""
    if math.dist(position_ly, (0, 0, 0)) <= SUN_LY:
        return True
    return any(math.dist(position_ly, centre) <= radius for centre, radius in HOMEWORLDS.values())


def nearest_homeworld(position_ly: list[float]) -> tuple[str, float] | None:
    if not HOMEWORLDS:
        return None
    name, (centre, _) = min(HOMEWORLDS.items(), key=lambda item: math.dist(position_ly, item[1][0]))
    return name, round(math.dist(position_ly, centre), 1)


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
            if coords is None and "ra_deg" in entry:
                # Fallback ICRS centre recorded in the curated file (SIMBAD/NED value).
                coords = (float(entry["ra_deg"]), float(entry["dec_deg"]))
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
        "nearest_homeworld": (lambda hit: dict(zip(("name", "distance_ly"), hit)) if hit else None)(
            nearest_homeworld(equatorial_cartesian(coords[0], coords[1], distance_ly))),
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


def galactic_key(designation: str) -> tuple[float, float] | None:
    """'G4.5+6.8', 'G004.5+06.8' and 'SNR G004.5+06.8' -> (4.5, 6.8)."""
    import re
    match = re.search(r"G\s*(\d+(?:\.\d+)?)\s*([+-]\s*\d+(?:\.\d+)?)", designation)
    return (round(float(match.group(1)), 1), round(float(match.group(2).replace(" ", "")), 1)) if match else None


def catalogue_snrs(rl_rows: list[dict[str, str]], green_rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    """Ranasinghe & Leahy 2022 SNR distances with Green (2019) angular sizes.

    Only measured distances are used (no lower limits); SNRs without a Green size are skipped.
    """
    green = {galactic_key(row["SNR"]): row for row in green_rows if galactic_key(row.get("SNR", ""))}
    result = []
    for row in rl_rows:
        key = galactic_key(row.get("SNR", ""))
        dist_kpc = number(row.get("Dist")) or number(row.get("Distl1"))
        ra, dec = number(row.get("_RA")), number(row.get("_DE"))
        size = green.get(key)
        if key is None or dist_kpc is None or ra is None or dec is None or size is None or row.get("l_Distl1", "").strip():
            continue
        major = number(size.get("MajDiam"))
        if major is None:
            continue
        minor = number(size.get("MinDiam")) or major
        dist = dist_kpc * 1000
        err = (number(row.get("e_Dist")) or number(row.get("e_Distl1")) or 0.3 * dist_kpc) * 1000
        designation = f"SNR G{key[0]:05.1f}{key[1]:+05.1f}"
        common = (size.get("Names") or "").strip()
        method = (row.get("Method") or "").strip() or "literature"
        result.append(make_object(
            designation.lower().replace(" ", "-"), common or designation, "snr", (ra, dec), dist, err,
            f"Ranasinghe & Leahy 2022 ({method}, 2022ApJ...940...63R)", err <= 0.25 * dist,
            (physical_size_ly(dist, major), physical_size_ly(dist, minor), physical_size_ly(dist, math.sqrt(major * minor))),
            "Green 2019 (VII/284)", True, [designation, common], "catalogue"))
    return result


def catalogue_hii(fb_rows: list[dict[str, str]], sharpless_rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    """Sharpless HII regions with Foster & Brunt 2015 spectrophotometric distances and Sharpless diameters."""
    import re
    diameters = {row["Sh2"].strip(): number(row.get("Diam")) for row in sharpless_rows if row.get("Sh2")}
    result = []
    for row in fb_rows:
        match = re.fullmatch(r"Sh2-(\d+)", (row.get("HII") or "").strip())
        dist_kpc, err_kpc = number(row.get("r")), number(row.get("dr"))
        ra, dec = number(row.get("_RA.icrs")), number(row.get("_DE.icrs"))
        if not match or dist_kpc is None or err_kpc is None or ra is None or dec is None:
            continue
        diameter = diameters.get(match.group(1))
        if not diameter or err_kpc > 0.35 * dist_kpc:
            continue
        dist, designation = dist_kpc * 1000, f"Sh 2-{match.group(1)}"
        size = physical_size_ly(dist, diameter)
        result.append(make_object(
            designation.lower().replace(" ", ""), designation, "emission", (ra, dec), dist, err_kpc * 1000,
            "Foster & Brunt 2015 (spectrophotometric, 2015AJ....150..147F)", err_kpc <= 0.15 * dist_kpc,
            (size, size * 0.8, size * 0.7), "Sharpless 1959 (VII/20)", False, [designation, f"Sh2-{match.group(1)}"],
            "catalogue"))
    return result


def catalogue_wise_hii(rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    """WISE HII regions (Anderson et al. 2014, class K: known distance) for wide builds.

    Only distances good to 35% are used; the WISE radius (arcsec) gives the physical size. Sharpless/RCW names
    from the HIIName column become the display name, so objects already present from other sources merge.
    """
    import re
    result = []
    for row in rows:
        dist_kpc, err_kpc = number(row.get("Dist")), number(row.get("e_Dist"))
        ra, dec, radius = number(row.get("_RA.icrs")), number(row.get("_DE.icrs")), number(row.get("Rad"))
        wise = (row.get("WISE") or "").strip()
        if (row.get("Cl") or "").strip() != "K" or None in (dist_kpc, ra, dec, radius) or not wise or radius <= 0:
            continue
        err_kpc = err_kpc if err_kpc is not None else 0.3 * dist_kpc
        if err_kpc > 0.35 * dist_kpc:
            continue
        names = [part.strip() for part in (row.get("HIIName") or "").split(";") if part.strip()]
        common = []
        for part in names:
            if match := re.fullmatch(r"S(\d+)", part):
                common.append(f"Sh 2-{match.group(1)}")
            elif not part.startswith("G"):
                common.append(re.sub(r"^(RCW|NGC|IC|W)(\d)", r"\1 \2", part))
        dist = dist_kpc * 1000
        size = physical_size_ly(dist, 2 * radius / 60)
        method = (row.get("Meth") or "").strip() or "kinematic"
        designation = f"WISE G{wise.lstrip('G')}"
        result.append(make_object(
            designation.lower().replace(" ", "-"), common[0] if common else designation, "emission", (ra, dec),
            dist, err_kpc * 1000, f"Anderson et al. 2014 ({method}, 2014ApJS..212....1A)", err_kpc <= 0.15 * dist_kpc,
            (size, size * 0.8, size * 0.7), "WISE radius (Anderson et al. 2014)", False,
            [*common[1:], designation, *(n for n in names if n.startswith("G"))], "catalogue"))
    return result


def identifier_key(value: str) -> str:
    """SIMBAD pads identifiers ('SH  2-27'); compare case- and whitespace-insensitively."""
    return " ".join(value.upper().split())


def merge_key(value: str) -> str:
    """Looser key for merging sources: 'M17', 'M 17' and 'Sh2-106', 'Sh 2-106' are the same object."""
    return "".join(value.upper().split())


def inside_existing(item: dict[str, Any], objects: list[dict[str, Any]]) -> bool:
    """A WISE region whose centre lies well inside an already listed HII region is part of it."""
    return any(other["type"] == "emission" and
               math.dist(item["position_ly"], other["position_ly"]) < 0.4 * max(other["size_ly"][0], item["size_ly"][0])
               for other in objects)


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
    gs, provenance = fetch(cache_name("gs2021_tablea2.tsv"), [vizier_url(base, "J/A+A/656/A51/tablea2",
        ["PNG", "Plx", "e_Plx", "Dist", "b_Dist", "B_Dist", "Radang", "Radphys", "Morph"], {"Dist": f"<{MAX_PC:.0f}"})
        for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A51/tablea2", "reference": "González-Santamaría et al. 2021, A&A 656, A51"})
    gs_names, provenance = fetch("gs2021_tablea1.tsv", [vizier_url(base, "J/A+A/656/A51/tablea1",
        ["PNG", "OName", "GaiaEDR3", "Group", "RA_ICRS", "DE_ICRS"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A51/tablea1", "reference": "González-Santamaría et al. 2021, A&A 656, A51"})
    cw, provenance = fetch(cache_name("cw2021_tablea1.tsv"), [vizier_url(base, "J/A+A/656/A110/tablea1",
        ["PNG", "Name", "Rel", "pnRAdeg", "pnDEdeg", "pnRad", "pnStat", "rcomb", "b_rcomb", "B_rcomb"],
        {"rcomb": f"<{MAX_PC:.0f}"}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/A+A/656/A110/tablea1", "reference": "Chornay & Walton 2021, A&A 656, A110"})
    curated_ids = [entry["simbad"] for path in CURATED for entry in json.loads(path.read_text())["objects"]]
    rl, provenance = fetch("rl2022_snr.tsv", [vizier_url(base, "J/ApJ/940/63",
        ["SNR", "l_Distl1", "Distl1", "e_Distl1", "Method", "Dist", "e_Dist", "_RA", "_DE"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/ApJ/940/63", "reference": "Ranasinghe & Leahy 2022, ApJ 940, 63"})
    green, provenance = fetch("green2019_snr.tsv", [vizier_url(base, "VII/284",
        ["SNR", "MajDiam", "MinDiam", "type", "Names"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "VII/284", "reference": "Green 2019, J. Astrophys. Astron. 40, 36"})
    fb, provenance = fetch("fb2015_hii.tsv", [vizier_url(base, "J/AJ/150/147",
        ["HII", "OName", "r", "dr", "_RA.icrs", "_DE.icrs"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "J/AJ/150/147", "reference": "Foster & Brunt 2015, AJ 150, 147"})
    sh2, provenance = fetch("sharpless1959.tsv", [vizier_url(base, "VII/20", ["Sh2", "Diam"], {}) for base in VIZIER], offline)
    sources.append({**provenance, "catalogue": "VII/20", "reference": "Sharpless 1959, ApJS 4, 257"})
    wise: list[dict[str, Any]] = []
    if SUN_LY > DEFAULT_SUN_LY:
        data, provenance = fetch(cache_name("anderson2014_wise_hii.tsv"), [vizier_url(base, "J/ApJS/212/1",
            ["WISE", "Cl", "Rad", "HIIName", "Dist", "e_Dist", "Meth", "_RA.icrs", "_DE.icrs"],
            {"Dist": f"<{MAX_PC / 1000:.2f}"}) for base in VIZIER], offline)
        sources.append({**provenance, "catalogue": "J/ApJS/212/1", "reference": "Anderson et al. 2014, ApJS 212, 1"})
        wise = catalogue_wise_hii(parse_tsv(data))
    coordinates, provenance = simbad_coordinates(curated_ids, offline)
    sources.append({**provenance, "catalogue": "SIMBAD basic/ident", "reference": "Wenger et al. 2000, A&AS 143, 9"})
    for path in CURATED:
        sources.append({"file": str(path.relative_to(ROOT)), "sha256": sha256(path.read_bytes()),
                        "catalogue": "curated literature list"})

    objects = curated_objects(coordinates)
    taken = {merge_key(alias) for item in objects for alias in [item["name"], *item["aliases"]]}
    for item in [*planetary_nebulae(parse_tsv(gs), parse_tsv(gs_names), parse_tsv(cw)),
                 *catalogue_snrs(parse_tsv(rl), parse_tsv(green)), *catalogue_hii(parse_tsv(fb), parse_tsv(sh2)),
                 *wise]:
        if any(merge_key(alias) in taken for alias in [item["name"], *item["aliases"]]):
            continue
        if item["distance_source"].startswith("Anderson") and inside_existing(item, objects):
            continue
        objects.append(item)
        taken.update(merge_key(alias) for alias in [item["name"], *item["aliases"]])
    objects = [item for item in objects if in_coverage(item["position_ly"]) and (
        item["type"] != "planetary" or item["distance_ly"] <= 2000
        or item["distance_err_ly"] <= FAR_PN_MAX_REL_ERR / 2 * item["distance_ly"])]
    objects.sort(key=lambda item: (TYPES.index(item["type"]), item["distance_ly"]))
    ids = [item["id"] for item in objects]
    assert len(ids) == len(set(ids)), "duplicate nebula ids"
    return {"schemaVersion": 1, "generatedAt": datetime.now(timezone.utc).isoformat(),
            "coordinateSystem": "equatorial-cartesian", "positionUnit": "light_year", "maxDistanceLy": round(MAX_LY, 1),
            "coverage": {"sunRadiusLy": SUN_LY,
                         "homeworlds": {name: {"position_ly": list(p), "radius_ly": r} for name, (p, r) in HOMEWORLDS.items()}},
            "counts": {kind: sum(item["type"] == kind for item in objects) for kind in TYPES},
            "sources": sources, "objects": objects}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true", help="use cached source files only")
    parser.add_argument("--output", type=Path, default=None,
                        help="default: data/nebulae.json (public) or Koinon-data/data/nebulae.json (private)")
    parser.add_argument("--radius-ly", type=float, default=DEFAULT_SUN_LY,
                        help=f"heliocentric coverage radius (default {DEFAULT_SUN_LY:.0f}); wider builds add WISE HII regions")
    parser.add_argument("--no-homeworlds", action="store_true", help="ignore the private homeworld spheres")
    args = parser.parse_args()
    configure(args.radius_ly, homeworlds=not args.no_homeworlds)
    output = args.output or (_homeworlds.KOINON_DATA / "data/nebulae.json" if HOMEWORLDS else OUTPUT)
    catalog = build(args.offline)
    output.write_text(json.dumps(catalog, ensure_ascii=False, indent=1) + "\n")
    print(f"Wrote {len(catalog['objects'])} nebulae to {output}: {catalog['counts']}")


if __name__ == "__main__":
    main()
