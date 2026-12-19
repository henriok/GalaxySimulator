#!/usr/bin/env python3
"""Builds the Koïnon chart pack (koinon.gspack) from the private Koinon-data repo.

    tools/galaxy-pack/koinon_chart.py <version> [--koinon-data ../Koinon-data] [-o builds/Library/private/koinon.gspack]

Every star of the Koïnon star chart: the fictional stars ("koinon:<chart id>") and the real stars that belong to
the setting (Solen, α Centauri A/B, Tau Ceti), which keep their catalogue ids ("sun", "simbad-…", "gaia-dr4-…") so
the app merges them into the base catalogue's stars and only adds the Koïnon fields (affiliation, colony class,
homeworld, description). The Gaia stars along the trade corridors are the separate koinon-slice pack.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gspack import PackWriter, star_from_custom  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
COLONY_TITLES = {"Core world": "Kärnvärld", "I-planet": "I-planet"}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("version")
    parser.add_argument("--koinon-data", default=str(ROOT.parent / "Koinon-data"))
    parser.add_argument("-o", "--output", default=str(ROOT / "builds/Library/private/koinon.gspack"))
    args = parser.parse_args()

    chart = json.loads((Path(args.koinon_data) / "data/star_chart.json").read_text())
    writer = PackWriter(Path(args.output), {
        "id": "koinon", "version": args.version, "category": "Koïnon",
        "title": "Koïnon – stjärnkartan",
        "summary": "Koïnon-världens stjärnor: hemvärldarna, kolonierna och de riktiga stjärnor som hör dit.",
        "description": ("Alla stjärnor i Koïnon-kartan med tillhörighet, kolonityp och hemvärldar. Solen, α Centauri A/B "
                        "och Tau Ceti är de riktiga katalogstjärnorna och får här sina Koïnon-uppgifter. "
                        "Kombinera gärna med paketet Koïnon – handelsstråk och hemvärldar."),
        "source": "Koïnon-kartan (fiktiv) och riktiga katalogstjärnor",
        "affiliation_colors": json.dumps(chart.get("affiliation_colors", {}), ensure_ascii=False),
    })
    real = fictional = 0
    for entry in chart["stars"]:
        link = entry.get("catalog_link")
        x, y, z = entry["position_ly"]
        star = star_from_custom({
            "id": entry["id"], "catalog_id": link["id"] if link else None, "name": entry["name"],
            "catalog_name": entry.get("catalog_designation") or (None if link else f"Koïnon #{entry['chart_index']}"),
            "x_ly": x, "y_ly": y, "z_ly": z,
            "apparent_magnitude": entry.get("apparent_mag_from_sun"), "absolute_magnitude": entry.get("abs_mag_v"),
            "temperature_k": entry.get("teff_k"), "spectral_class": entry.get("spectral_class"),
            "color_hex": entry.get("color_hex"), "mass_solar": entry.get("mass_solar"),
            "luminosity_solar": entry.get("luminosity_solar"),
            "source": "catalog" if link else "fictional", "notes": entry.get("description"),
        }, "koinon")
        if link:
            star["id"] = link["id"]  # the catalogue id, so the app merges it with the base star
        if link and link["id"] == "sun":
            star.update(x_ly=0.0, y_ly=0.0, z_ly=0.0, distance_ly=0.0, apparent_magnitude=-26.74, absolute_magnitude=4.83)
        star.update(affiliation=entry.get("affiliation"), colony_class=entry.get("colony_class"),
                    homeworld=1 if entry.get("homeworld") else 0, description=entry.get("description"))
        aliases = [("Koïnon", 9)]
        if entry.get("affiliation"):
            aliases += [(part, 5) for part in entry["affiliation"].split("/")]
        if entry.get("colony_class"):
            aliases.append((COLONY_TITLES.get(entry["colony_class"], entry["colony_class"]), 6))
        if entry.get("homeworld"):
            aliases.append(("Hemvärld", 6))
        writer.add(star, aliases)
        real += bool(link)
        fictional += not link
    info = writer.close()
    print(f"koinon {args.version}: {fictional} fictional + {real} real stars, "
          f"{info['named_count']} named -> {args.output}")


if __name__ == "__main__":
    main()
