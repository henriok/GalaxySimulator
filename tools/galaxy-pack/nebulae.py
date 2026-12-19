#!/usr/bin/env python3
"""Nebula packs: turn a nebula catalogue (scripts/fetch_nebulae.py output) into a .gspack with only nebulae.

    python3 tools/galaxy-pack/nebulae.py                    # both library packs into builds/Library/packs/
    python3 tools/galaxy-pack/nebulae.py catalog.json -o out.gspack --id my-nebulae --title "Mina nebulosor"

The library has two packs, both built from public sources only (GALAXY_PUBLIC=1, no private homeworld spheres):
  * nebulae        the standard set within 4,500 ly of the Sun (what the app used to bundle)
  * nebulae-5kpc   everything out to 5 kpc (16,300 ly), adding WISE HII regions (Anderson et al. 2014)
Nebula ids are global, so the two packs merge without duplicates when both are loaded.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gspack import PackWriter, verify  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "builds/Nebulae"
KIND_TITLES = {"emission": "emissionsnebulosor", "reflection": "reflexionsnebulosor", "dark": "mörka moln",
               "planetary": "planetariska nebulosor", "snr": "supernovarester"}
PACKS = {
    "nebulae": {
        "radius_ly": 4500, "title": "Nebulosor",
        "summary": "Kända nebulosor inom 4 500 ljusår från Solen: Orion, Helix, Vela, Kolsäcken med flera.",
        "description": ("Emissions- och reflexionsnebulosor, mörka moln, planetariska nebulosor och supernovarester "
                        "med uppmätta avstånd (Gaia, maserparallaxer, spektrofotometri) inom 4 500 ljusår (1,4 kpc). "
                        "Samma nebulosor som tidigare följde med appen."),
    },
    "nebulae-5kpc": {
        "radius_ly": 16308, "title": "Nebulosor ut till 5 kpc",
        "summary": "Över 800 nebulosor ut till 16 300 ljusår: Örnnebulosan, Omega, W3, NGC 7538 och hundratals HII-regioner.",
        "description": ("Grundpaketets nebulosor plus allt med kända avstånd ut till 5 kpc: HII-regioner från WISE-katalogen "
                        "(Anderson et al. 2014), Sharpless-regioner (Foster & Brunt 2015), supernovarester "
                        "(Ranasinghe & Leahy 2022) och planetariska nebulosor med Gaia-avstånd. Avstånden bortom "
                        "några tusen ljusår är ofta kinematiska och osäkrare (10–35 %). Kan laddas in tillsammans "
                        "med grundpaketet."),
    },
}


def pack(catalog: dict, output: Path, info: dict) -> dict:
    writer = PackWriter(output, info)
    for item in catalog["objects"]:
        x, y, z = item["position_ly"]
        sx, sy, sz = item["size_ly"]
        writer.add_nebula({
            "id": item["id"], "name": item["name"], "type": item["type"],
            "ra_deg": item["ra_deg"], "dec_deg": item["dec_deg"], "x_ly": x, "y_ly": y, "z_ly": z,
            "distance_ly": item["distance_ly"], "distance_err_ly": item["distance_err_ly"],
            "distance_source": item["distance_source"], "distance_reliable": item["distance_reliable"],
            "size_x_ly": sx, "size_y_ly": sy, "size_z_ly": sz, "size_source": item["size_source"],
            "shell": item["shell"], "seed": item["seed"], "aliases": item["aliases"],
        })
    result = writer.close()
    verify(output)
    return result


def counts_text(counts: dict) -> str:
    return ", ".join(f"{n} {KIND_TITLES[k]}" for k, n in counts.items() if n)


def build_library(offline: bool) -> None:
    BUILD.mkdir(parents=True, exist_ok=True)
    out = ROOT / "builds/Library/packs"
    out.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "GALAXY_PUBLIC": "1"}
    for pack_id, spec in PACKS.items():
        source = BUILD / f"{pack_id}.json"
        command = [sys.executable, str(ROOT / "scripts/fetch_nebulae.py"), "--no-homeworlds",
                   "--radius-ly", str(spec["radius_ly"]), "--output", str(source)]
        subprocess.run(command + (["--offline"] if offline else []), check=True, env=env)
        catalog = json.loads(source.read_text())
        info = {"id": pack_id, "title": spec["title"], "summary": spec["summary"],
                "description": f"{spec['description']} Innehåll: {counts_text(catalog['counts'])}.",
                "version": date.today().strftime("%Y.%m.%d"), "author": "Galaxy Simulator",
                "category": "Nebulosor", "license": "CC BY 4.0 (källkatalogerna via CDS VizieR/SIMBAD)",
                "source": "; ".join(sorted({s["reference"] for s in catalog["sources"] if s.get("reference")}))}
        result = pack(catalog, out / f"{pack_id}.gspack", info)
        print(f"{pack_id}: {result['nebula_count']} nebulae, out to {float(result['max_distance_ly']):,.0f} ly")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path, nargs="?", help="a nebula catalogue JSON (default: build the library packs)")
    parser.add_argument("-o", "--output", type=Path)
    parser.add_argument("--id"), parser.add_argument("--title"), parser.add_argument("--summary", default="")
    parser.add_argument("--version", default=date.today().strftime("%Y.%m.%d"))
    parser.add_argument("--offline", action="store_true", help="use only cached source tables")
    args = parser.parse_args()
    if args.catalog is None:
        build_library(args.offline)
        return
    if not (args.output and args.id and args.title):
        parser.error("--output, --id and --title are required with a catalogue file")
    result = pack(json.loads(args.catalog.read_text()), args.output,
                  {"id": args.id, "title": args.title, "summary": args.summary or args.title, "version": args.version,
                   "category": "Nebulosor"})
    print(f"{args.output}: {result['nebula_count']} nebulae")


if __name__ == "__main__":
    main()
