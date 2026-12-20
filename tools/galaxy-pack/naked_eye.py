#!/usr/bin/env python3
"""Builds the naked-eye pack: every catalogued star brighter than magnitude 6.5 as seen from Earth.

Sources, in order:
  1. The Galaxy Simulator base catalogue (Gaia DR4 + reviewed SIMBAD supplement), stars with G <= 6.5.
  2. HYG v4.1 (Hipparcos, Yale Bright Star, Gliese; CC BY-SA 4.0) for stars with V <= 6.5 that the base
     catalogue lacks. Very bright stars saturate Gaia, so many of them are missing from a Gaia-only selection.

A HYG star counts as present when the base catalogue has its HIP number, or a star within 1.5 arcmin whose
magnitude differs by less than 1.5. HYG stars without a usable parallax (distance 100000 pc) are skipped.

Usage: naked_eye.py CATALOG.sqlite HYG.csv -o naked-eye.gspack [--limit 6.5]
"""
from __future__ import annotations

import argparse
import collections
import csv
import math
import re
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gspack import SUN_ALIASES, PackWriter, star_from_custom, sun_star  # noqa: E402
from gspack.physics import LY_PER_PC  # noqa: E402

GREEK = {"Alp": "Alfa", "Bet": "Beta", "Gam": "Gamma", "Del": "Delta", "Eps": "Epsilon", "Zet": "Zeta",
         "Eta": "Eta", "The": "Theta", "Iot": "Jota", "Kap": "Kappa", "Lam": "Lambda", "Mu": "My", "Nu": "Ny",
         "Xi": "Xi", "Omi": "Omikron", "Pi": "Pi", "Rho": "Rho", "Sig": "Sigma", "Tau": "Tau", "Ups": "Ypsilon",
         "Phi": "Phi", "Chi": "Chi", "Psi": "Psi", "Ome": "Omega"}


def genitives() -> dict[str, str]:
    """Constellation genitives from scripts/enrich_catalogs.py, so names match the base catalogue."""
    import ast
    source = (Path(__file__).resolve().parents[2] / "scripts/enrich_catalogs.py").read_text()
    for node in ast.parse(source).body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "CONSTELLATION_GENITIVES":
            return ast.literal_eval(node.value)
    return {}


def designation(row: dict, genitive: dict[str, str]) -> str | None:
    """'Alfa Crucis', 'Beta-1 Cygni' or '61 Cygni' from HYG bayer/flam/con."""
    con = genitive.get(row["con"])
    if not con:
        return None
    if row["bayer"]:
        letter, _, number = row["bayer"].partition("-")
        greek = GREEK.get(letter)
        if greek:
            return f"{greek}{'-' + number if number else ''} {con}"
    return f"{row['flam']} {con}" if row["flam"] else None


def base_index(db: sqlite3.Connection, limit: float):
    """HIP numbers and a 1-degree position grid of base stars, for matching HYG rows."""
    hip: dict[int, int] = {}
    # Base stars without a magnitude (Acrux in the base catalogue) are invisible in the app; let HYG supply them.
    for index, alias in db.execute("SELECT a.render_index, a.alias FROM aliases a JOIN stars s USING (render_index) "
                                   "WHERE a.alias LIKE 'HIP %' AND s.apparent_magnitude IS NOT NULL"):
        match = re.fullmatch(r"HIP\s+(\d+)", alias.strip())
        if match:
            hip.setdefault(int(match.group(1)), index)
    cells = collections.defaultdict(list)
    for row in db.execute("SELECT ra_deg, dec_deg, apparent_magnitude FROM stars "
                          "WHERE ra_deg IS NOT NULL AND apparent_magnitude <= ?", (limit + 2.5,)):
        cells[(int(row[0]) % 360, int(row[1] + 90))].append(row)
    return hip, cells


def present(row: dict, hip: dict, cells: dict) -> bool:
    if row["hip"] and int(row["hip"]) in hip:
        return True
    ra, dec, mag = float(row["ra"]) * 15, float(row["dec"]), float(row["mag"])
    s1, c1 = math.sin(math.radians(dec)), math.cos(math.radians(dec))
    for dra in (-1, 0, 1):
        for ddec in (-1, 0, 1):
            for bra, bdec, bmag in cells.get(((int(ra) + dra) % 360, int(dec + 90) + ddec), ()):
                cosine = s1 * math.sin(math.radians(bdec)) + c1 * math.cos(math.radians(bdec)) * math.cos(math.radians(ra - bra))
                if math.degrees(math.acos(max(-1, min(1, cosine)))) * 60 < 1.5 and abs(bmag - mag) < 1.5:
                    return True
    return False


def base_star(row: sqlite3.Row) -> dict:
    gaia = (row["id"] or "").startswith("gaia-dr4-")
    return {
        "id": row["id"], "name": row["common_name"] or None,
        "catalog_name": None if gaia else row["catalog_name"],
        "x_ly": row["x_ly"], "y_ly": row["y_ly"], "z_ly": row["z_ly"], "distance_ly": row["distance_ly"],
        "ra_deg": row["ra_deg"], "dec_deg": row["dec_deg"], "parallax_mas": row["parallax_mas"],
        "parallax_error_mas": row["parallax_error_mas"], "apparent_magnitude": row["apparent_magnitude"],
        "absolute_magnitude": row["absolute_magnitude"], "bp_rp": row["bp_rp"],
        "temperature_k": row["temperature_k"], "spectral_class": row["spectral_class"],
        "color_hex": row["color_hex"] or "#d7e7ff", "mass_solar": row["mass_solar"],
        "luminosity_solar": row["luminosity_solar"], "extinction_ag_mag": row["extinction_ag_mag"],
        "distance_reliable": int(bool(row["distance_reliable"])),
        "source": "gaia_dr4" if gaia else row["source_type"],
    }


def hyg_star(row: dict, genitive: dict[str, str]) -> tuple[dict, list[tuple[str, int]]] | None:
    distance_pc = float(row["dist"])
    if not 0 < distance_pc < 100000:
        return None
    name = designation(row, genitive)
    catalog = f"HIP {row['hip']}" if row["hip"] else f"HR {row['hr']}" if row["hr"] else f"HYG {row['id']}"
    star = star_from_custom({
        "id": f"hyg-{row['id']}", "name": row["proper"] or None, "catalog_name": catalog,
        "ra_deg": float(row["ra"]) * 15, "dec_deg": float(row["dec"]), "distance_pc": distance_pc,
        "apparent_magnitude": float(row["mag"]), "spectral_class": row["spect"] or None,
        "source": "hyg_v41", "notes": "Hipparcos via HYG v4.1 (V magnitude); not in the Gaia DR4 base catalogue.",
    }, "naked-eye")
    star["parallax_mas"] = 1000 / distance_pc
    aliases = [(a, p) for a, p in (
        (row["proper"], 0), (name, 5), (f"HIP {row['hip']}" if row["hip"] else "", 10),
        (f"HD {row['hd']}" if row["hd"] else "", 20), (f"HR {row['hr']}" if row["hr"] else "", 20),
        (f"Gliese {row['gl']}" if row["gl"] else "", 30)) if a]
    return star, aliases


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("hyg", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--limit", type=float, default=6.5)
    parser.add_argument("--version", default="1")
    args = parser.parse_args()
    limit = args.limit
    writer = PackWriter(args.output, {
        "id": "naked-eye", "title": f"Synligt för blotta ögat – ner till magnitud {limit:g}",
        "summary": f"Alla kartlagda stjärnor ljusare än magnitud {limit:g} sett från Jorden.",
        "description": ("Natthimlen som den ser ut från en mörk plats på Jorden: varje katalogiserad stjärna ner till "
                        f"magnitud {limit:g}, lite under gränsen för blotta ögat. Gaia DR4 och granskade SIMBAD-data "
                        "från grundkatalogen, kompletterade med Hipparcos-stjärnor (HYG v4.1) som är för ljusa för Gaia."),
        "category": "Närområdet", "version": args.version,
        "source": "Gaia DR4 (ESA/Gaia/DPAC); SIMBAD (CDS); HYG v4.1 (astronexus, Hipparcos/Yale/Gliese)",
        "license": "CC BY-SA 4.0 (HYG v4.1); Gaia DR4 CC BY-SA 3.0 IGO (ESA/Gaia/DPAC)",
    })
    genitive = genitives()
    with sqlite3.connect(f"{args.catalog.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        aliases = collections.defaultdict(list)
        for index, alias, priority in db.execute("SELECT render_index, alias, priority FROM aliases"):
            if priority < 60:
                aliases[index].append((alias, priority))
        # The Sun first: the brightest star in Earth's sky (the base catalogue's row is skipped below).
        base = writer.add(sun_star(), SUN_ALIASES)
        for row in db.execute("SELECT * FROM stars WHERE apparent_magnitude <= ? AND id != 'sun' "
                              "AND x_ly IS NOT NULL ORDER BY apparent_magnitude", (limit,)):
            gaia = row["id"].startswith("gaia-dr4-")
            names = [] if gaia else list(aliases.get(row["render_index"], []))
            if row["constellation_name"]:
                names.append((row["constellation_name"], 5))
            base += writer.add(base_star(row), names)
        hip, cells = base_index(db, limit)
    added = skipped = 0
    with open(args.hyg, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            if row["id"] == "0" or not row["mag"] or float(row["mag"]) > limit or present(row, hip, cells):
                continue
            made = hyg_star(row, genitive)
            if made is None:
                skipped += 1
                continue
            added += writer.add(*made)
    info = writer.close()
    print(f"{args.output}: {info['star_count']} stars ({base} base, {added} HYG; {skipped} HYG without distance), "
          f"out to {float(info['max_distance_ly']):,.0f} ly, {args.output.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
