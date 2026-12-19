#!/usr/bin/env python3
"""Builds the nearby black-hole pack from Gaia DR4 dormant-BH catalogue and known X-ray binaries.

    black_holes.py <version> [--gaia-table builds/BlackHoles/bh_two_body_orbit.csv] [-o builds/Library/packs/black-holes.gspack]

Each pack star *is* the visible companion (Gaia DR4 source when possible), with photometry and position from Gaia.
The unseen black hole is described in ``description`` (mass, period, eccentricity). World fields tag the system type;
``mass_solar`` is the companion mass \(m_1\) from Gaia orbit fitting when available.
Ids ``gaia-dr4-<source_id>`` merge with the base catalogue so the companion appears as a normal star in the galaxy view.

Source: Gaia Collaboration, Mazeh et al. 2026 (arXiv:2612.04279); ESA Gaia DR4 table gaiadr4.bh_two_body_orbit.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gspack import PackWriter, star_from_custom  # noqa: E402
from gspack.physics import LY_PER_PC  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
MAX_DISTANCE_PC = 5000
AFFILIATION_DORMANT = "Gaia DR4 (vilande)"
AFFILIATION_XRAY = "Röntgendubbelstjärna"
COLONY_DORMANT = "Dormant black hole"
COLONY_XRAY = "X-ray black hole"

# Dynamical masses and distances (kpc) for well-studied Galactic BH X-ray transients within 5 kpc.
# gaia_dr4_id is the optically bright companion when known (cone-matched or literature).
XRAY_BINARIES: list[dict] = [
    {
        "id": "xray-a0620", "name": "A0620−00 (V616 Mon)", "gaia_dr4_id": "3120187470173078912",
        "distance_pc": 1060, "bh_mass": 6.6, "period_days": 0.323, "companion": "K-dvärg (donor)",
        "notes": "Klassisk mjuk röntgendubbelstjärna; massfunktion från spektroskopi.",
    },
    {
        "id": "xray-xte1118", "name": "XTE J1118+480", "gaia_dr4_id": "789430622686522624",
        "distance_pc": 1800, "bh_mass": 7.6, "period_days": 0.170, "companion": "sentrinje med låg massa",
        "notes": "Mikrokvasar i hög galaktisk latitud; transient i mjuka röntgen.",
    },
    {
        "id": "xray-cyg-x1", "name": "Cyg X-1", "gaia_dr4_id": "2059383668236814720",
        "distance_pc": 2200, "bh_mass": 21.2, "period_days": 5.60, "companion": "HDE 226868 (O9.7 Iab)",
        "notes": "Första kända stjärnmasse-svarta hålet; persistent HMXB med accretionsskiva.",
    },
    {
        "id": "xray-v404", "name": "V404 Cyg", "gaia_dr4_id": "2056188590512831104",
        "distance_pc": 2390, "bh_mass": 9.0, "period_days": 6.47, "companion": "K-underjätte",
        "notes": "Berömd återkommande jettransient; radio och röntgen vid utbrott.",
    },
    {
        "id": "xray-grs1716", "name": "GRS 1716−249", "gaia_dr4_id": "4110729043182548352",
        "distance_pc": 2400, "bh_mass": 6.0, "period_days": None, "companion": "okänd donor",
        "notes": "Transient LMXB; avstånd från dynamik och absorption.",
    },
    {
        "id": "xray-xte1650", "name": "XTE J1650−500", "gaia_dr4_id": "5937585960793874944",
        "distance_pc": 2600, "bh_mass": 5.7, "period_days": 0.321, "companion": "sentrinje",
        "notes": "Ultrakompakt bana; en av de minsta kända skiv-transienterna.",
    },
    {
        "id": "xray-gs2000", "name": "GS 2000+251", "gaia_dr4_id": "1831901790535903616",
        "distance_pc": 2700, "bh_mass": 7.2, "period_days": 0.344, "companion": "K-dvärg",
        "notes": "Nova Muscae 1991; välstuderad skiva under utbrott.",
    },
    {
        "id": "xray-gro0422", "name": "GRO J0422+32", "gaia_dr4_id": "172571515370917504",
        "distance_pc": 2750, "bh_mass": 4.0, "period_days": 0.212, "companion": "sentrinje",
        "notes": "Troligen en av de lättaste dynamiskt bekräftade stjärnmasse-svarta hålen.",
    },
    {
        "id": "xray-maxi1820", "name": "MAXI J1820+070", "gaia_dr4_id": "4477898994044899456",
        "distance_pc": 2960, "bh_mass": 7.0, "period_days": 0.685, "companion": "sentrinje",
        "notes": "Bright 2018-utbrott; jet och precessing skiva, benchmark för relativitetstester.",
    },
    {
        "id": "xray-gro1655", "name": "GRO J1655−40", "gaia_dr4_id": "5972969821227356288",
        "distance_pc": 3200, "bh_mass": 6.6, "period_days": 2.62, "companion": "F/G-stjärna",
        "notes": "\"Den lilla gula skatan\"; superluminala jetar vid utbrott.",
    },
    {
        "id": "xray-xte1550", "name": "XTE J1550−564", "gaia_dr4_id": "5883999749865656832",
        "distance_pc": 4400, "bh_mass": 9.1, "period_days": 1.54, "companion": "sentrinje",
        "notes": "Första tydliga skev supernova-efterglöd associerad till BH-system.",
    },
]


def corrected_parallax_mas(row: dict) -> float | None:
    parallax = float(row["parallax"]) if row.get("parallax") else None
    if parallax is None:
        return None
    bias = float(row["tentative_parallax_bias"] or 0)
    corrected = parallax - bias
    return corrected if corrected > 0 else None


def companion_hint(notes: str, m1: float | None, subtype: str) -> str:
    notes = (notes or "").strip()
    if "White Dwarf" in notes:
        return "vit dvärg"
    if "sdB" in notes:
        return "heliumstjärna (sdB)"
    if "long period variable" in notes.lower():
        return "röd jätte (LPV)"
    if m1 is not None and m1 < 0.5:
        return "lågmassig följeslagare"
    if m1 is not None and m1 > 1.5:
        return "massiv följeslagare"
    return subtype or "följeslagare"


def dormant_description(name: str, m_bh: float, m_star: float | None, period_d: float | None,
                        eccentricity: float | None, companion: str) -> str:
    parts = [f"Vilande stjärnmasse-svart hål ({m_bh:.1f} M☉)"]
    if m_star is not None:
        parts.append(f"med {companion} ({m_star:.2f} M☉)")
    else:
        parts.append(f"med {companion}")
    if period_d is not None:
        parts.append(f"P = {period_d:.2f} d")
    if eccentricity is not None:
        parts.append(f"e = {eccentricity:.3f}")
    parts.append(f"Upptäckt med Gaia DR4 ({name}).")
    return " ".join(parts)


def xray_description(entry: dict) -> str:
    period = entry.get("period_days")
    mass = entry["bh_mass"]
    comp = entry.get("companion", "följeslagare")
    base = f"Stjärnmasse-svart hål (~{mass:g} M☉) i röntgendubbelstjärna med {comp}."
    if period is not None:
        base += f" Omloppsperiod {period:.3f} dygn."
    if entry.get("notes"):
        base += f" {entry['notes']}"
    return base


def dormant_star(row: dict) -> tuple[dict, list[tuple[str, int]]]:
    parallax = corrected_parallax_mas(row)
    if parallax is None:
        raise ValueError("no parallax")
    distance_ly = 1000 / parallax * LY_PER_PC
    source_id = str(row["source_id"]).strip()
    name = (row.get("gaia_black_hole_name") or "").strip() or row["gaia_black_hole_candidate_id"]
    m_bh = float(row["m2"])
    m_star = float(row["m1"]) if row.get("m1") else None
    period = float(row["period"]) if row.get("period") else None
    ecc = float(row["eccentricity"]) if row.get("eccentricity") else None
    companion = companion_hint(row.get("notes") or "", m_star, row.get("subtype") or "")
    star = star_from_custom({
        "gaia_dr4_id": source_id,
        "name": name,
        "catalog_name": f"Gaia DR4 {source_id}",
        "ra_deg": float(row["ra"]), "dec_deg": float(row["dec"]),
        "distance_ly": distance_ly,
        "mass_solar": m_star,
        "apparent_magnitude": float(row["phot_g_mean_mag"]) if row.get("phot_g_mean_mag") else None,
        "absolute_magnitude": float(row["abs_g_mag"]) if row.get("abs_g_mag") else None,
        "bp_rp": float(row["bp_rp"]) if row.get("bp_rp") else None,
        "distance_reliable": 1 if float(row.get("parallax_error") or 0) / parallax < 0.2 else 0,
        "source": "gaia_dr4",
        "notes": "Synlig följeslagare till ett vilande svart hål (Gaia Collaboration, Mazeh et al. 2026).",
        "affiliation": AFFILIATION_DORMANT,
        "colony_class": COLONY_DORMANT,
        "description": dormant_description(name, m_bh, m_star, period, ecc, companion),
    }, "black-holes")
    star["parallax_mas"] = parallax
    if row.get("parallax_error"):
        star["parallax_error_mas"] = float(row["parallax_error"])
    if row.get("ag"):
        star["extinction_ag_mag"] = float(row["ag"])
    aliases = [(name, 0), ("svart hål", 8), (companion.title(), 4)]
    if "BH21" in name:
        aliases.append(("närmaste kända svarta hålet", 3))
    if "BH15" in name:
        aliases.append(("tungaste stjärnmasse-svarta hålet i Vintergatan", 3))
    if "BH3" in name and "BH30" not in name:
        aliases.append(("Gaia BH3", 1))
    return star, aliases


def xray_star(entry: dict, gaia_row: dict | None) -> tuple[dict, list[tuple[str, int]]]:
    gaia = str(entry.get("gaia_dr4_id") or "").strip()
    if not gaia or gaia_row is None:
        raise ValueError(f"{entry['id']} needs a Gaia DR4 companion position")
    star = apply_gaia_row({
        "name": entry["name"],
        "distance_ly": entry["distance_pc"] * LY_PER_PC,
        "source": "literature",
        "notes": entry.get("notes"),
        "affiliation": AFFILIATION_XRAY,
        "colony_class": COLONY_XRAY,
        "description": xray_description(entry),
    }, gaia_row)
    aliases = [(entry["name"], 0), ("röntgendubbelstjärna", 6), ("svart hål", 8)]
    return star, aliases


def fetch_gaia_positions(gaia_ids: list[str], cache: Path) -> dict[str, dict]:
    """One TAP query for companion positions (build-time only)."""
    if not gaia_ids:
        return {}
    if cache.exists() and cache.stat().st_mtime > Path(__file__).stat().st_mtime:
        return json.loads(cache.read_text())
    from gaia_fetch import query  # noqa: WPS433

    rows: dict[str, dict] = {}
    chunk_dir = cache.parent / "xray_gaia_chunks"
    chunk_dir.mkdir(parents=True, exist_ok=True)
    for index in range(0, len(gaia_ids), 4):
        chunk = gaia_ids[index:index + 4]
        id_list = ",".join(chunk)
        out = chunk_dir / f"chunk_{index}.csv"
        query(
            f"SELECT source_id, ra, dec, phot_g_mean_mag, bp_rp, parallax, parallax_error, teff "
            f"FROM gaiadr4.gaia_source WHERE source_id IN ({id_list})",
            out,
        )
        for row in csv.DictReader(out.open()):
            rows[row["source_id"]] = row
    cache.write_text(json.dumps(rows, indent=2))
    return rows


def apply_gaia_row(star: dict, row: dict) -> dict:
    enriched = star_from_custom({
        "gaia_dr4_id": row["source_id"],
        "name": star.get("name"),
        "ra_deg": float(row["ra"]), "dec_deg": float(row["dec"]),
        "distance_ly": star["distance_ly"],
        "apparent_magnitude": float(row["phot_g_mean_mag"]) if row.get("phot_g_mean_mag") else None,
        "bp_rp": float(row["bp_rp"]) if row.get("bp_rp") else None,
        "temperature_k": float(row["teff"]) if row.get("teff") else None,
        "source": star.get("source"),
        "notes": star.get("notes"),
        "affiliation": star.get("affiliation"),
        "colony_class": star.get("colony_class"),
        "description": star.get("description"),
    }, "black-holes")
    if row.get("parallax") and float(row["parallax"]) > 0:
        enriched["parallax_mas"] = float(row["parallax"])
        enriched["parallax_error_mas"] = float(row["parallax_error"]) if row.get("parallax_error") else None
    return enriched


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("version")
    parser.add_argument("--gaia-table", type=Path, default=ROOT / "builds/BlackHoles/bh_two_body_orbit.csv")
    parser.add_argument("-o", "--output", type=Path, default=ROOT / "builds/Library/packs/black-holes.gspack")
    args = parser.parse_args()

    writer = PackWriter(args.output, {
        "id": "black-holes",
        "version": args.version,
        "category": "Exotiska objekt",
        "title": "Svarta hål inom 5 kpc",
        "summary": "Gaia DR4:s 26 vilande svarta hål och närliggande röntgendubbelstjärnor – annoterade följeslagare.",
        "description": (
            "Dr Becky och Gaia Collaboration (2 dec 2026) tillkännagav 23 nya vilande stjärnmasse-svarta hål. "
            "Gaia BH21 vid ~650 ljusår (199 pc) är det närmaste kända – med en vit dvärg som följeslagare. "
            "Paketet märker varje synlig följeslagare (Gaia-källa) med massa, bana och typ. "
            "Kompletteras med klassiska röntgendubbelstjärnor inom samma radie (Cyg X-1, V404 Cyg, A0620−00 m.fl.). "
            "Stjärnsystem-vyn ritar det svarta hålet med PlanetKit: beräknad gravitationslinsning, och accretionsskiva "
            "för röntgendubbelstjärnorna."
        ),
        "source": "Gaia DR4 gaiadr4.bh_two_body_orbit (Mazeh et al. 2026); BlackCAT / dynamiska massor för röntgensystem",
        "license": "Gaia DR4 CC BY-SA 3.0 IGO (ESA/Gaia/DPAC)",
        "affiliation_colors": json.dumps({
            AFFILIATION_DORMANT: "#8b7fd4",
            AFFILIATION_XRAY: "#f2845c",
        }, ensure_ascii=False),
    })

    seen_ids: set[str] = set()
    dormant = 0
    for row in csv.DictReader(args.gaia_table.open()):
        if row.get("confidence_level") != "1":
            continue
        parallax = corrected_parallax_mas(row)
        if parallax is None or 1000 / parallax > MAX_DISTANCE_PC:
            continue
        star, aliases = dormant_star(row)
        if star["id"] in seen_ids:
            continue
        seen_ids.add(star["id"])
        dormant += writer.add(star, aliases)

    gaia_ids = [e["gaia_dr4_id"] for e in XRAY_BINARIES if e.get("gaia_dr4_id")]
    positions = fetch_gaia_positions(gaia_ids, args.gaia_table.parent / "xray_gaia_cache.json")
    xray = 0
    for entry in XRAY_BINARIES:
        row = positions.get(entry.get("gaia_dr4_id", ""))
        star, aliases = xray_star(entry, row)
        if star["id"] in seen_ids:
            continue
        seen_ids.add(star["id"])
        xray += writer.add(star, aliases)

    info = writer.close()
    print(
        f"black-holes {args.version}: {info['star_count']} stars "
        f"({dormant} Gaia dormant + {xray} X-ray), "
        f"max {float(info['max_distance_ly']):,.0f} ly -> {args.output}"
    )


if __name__ == "__main__":
    main()