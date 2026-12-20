#!/usr/bin/env python3
"""galaxy-pack: create, inspect and verify Galaxy Simulator star catalogue packs (.gspack).

Examples
  # Your own (for example fictional) stars from JSON or CSV:
  galaxy-pack create my-stars.json -o "Mina stjärnor.gspack" --id my-stars --title "Mina stjärnor"

  # Straight from Gaia DR4 with an ADQL condition (resumable; downloads via ESA TAP):
  galaxy-pack gaia --where "parallax >= 20 AND unreliable_astrometry = 'false'" \
      --id local-50pc --title "Allt inom 50 pc" -o local-50pc.gspack

  # From a recipe file (see tools/galaxy-pack/recipes/):
  galaxy-pack recipe tools/galaxy-pack/recipes/white-dwarfs-500pc.json -o out/

  galaxy-pack info  some.gspack
  galaxy-pack verify some.gspack

Only the Python standard library is needed.
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from gspack import SUN_ALIASES, PackWriter, read_info, star_from_custom, star_from_gaia, sun_star, verify  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


def load_entries(path: Path) -> tuple[list[dict], dict]:
    """Stars and optional pack info from JSON ({"pack": {...}, "stars": [...]} or a plain list) or CSV."""
    if path.suffix.lower() == ".csv":
        with open(path, newline="", encoding="utf-8") as f:
            return list(csv.DictReader(f)), {}
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, list):
        return data, {}
    return data.get("stars", []), data.get("pack", {})


def pack_info(args, defaults: dict) -> dict:
    info = dict(defaults)
    for key in ("id", "title", "summary", "version", "author", "license", "source", "category", "description"):
        value = getattr(args, key, None)
        if value:
            info[key] = value
    info.setdefault("version", "1")
    info.setdefault("summary", info.get("title", ""))
    # Affiliation label colours ({"Velari": "#7fb2ff"}) are stored as JSON text in the info table.
    if isinstance(info.get("affiliation_colors"), dict):
        info["affiliation_colors"] = json.dumps(info["affiliation_colors"], ensure_ascii=False)
    return info


def finish(writer: PackWriter, output: Path) -> None:
    info = writer.close()
    size = output.stat().st_size
    print(f"Wrote {output} — {info['star_count']} stars, out to {float(info['max_distance_ly']):,.0f} ly, "
          f"{size / 1e6:.1f} MB")


def cmd_create(args) -> None:
    entries, defaults = load_entries(args.input)
    info = pack_info(args, defaults)
    info.setdefault("source", "custom")
    writer = PackWriter(args.output, info)
    for entry in entries:
        star = star_from_custom(entry, info["id"])
        aliases = [(a, 20) for a in entry.get("aliases", [])] if isinstance(entry.get("aliases"), list) else []
        if star.get("name"):
            aliases.insert(0, (star["name"], 0))
        writer.add(star, aliases)
    finish(writer, args.output)


def gaia_rows(folders: list[Path]):
    for folder in folders:
        manifest = folder / "manifest.json"
        names = sorted(json.loads(manifest.read_text())["parts"]) if manifest.exists() else None
        files = [folder / f"{n}.csv" for n in names] if names is not None else sorted(folder.glob("*.csv"))
        for path in files:
            with open(path, newline="") as f:
                yield from csv.DictReader(f)


def write_gaia(output: Path, info: dict, folders: list[Path], min_snr: float, limit: int | None,
               include_sun: bool = False) -> None:
    writer = PackWriter(output, {**info, "source": info.get("source", "Gaia DR4 (ESA/Gaia/DPAC)")})
    # Gaia never observes the Sun; selections that cover it (recipe "include_sun") get it explicitly.
    if include_sun:
        writer.add(sun_star(), SUN_ALIASES)
    rows = gaia_rows(folders)
    if limit:
        # Keep the brightest N when a selection is too large.
        candidates = sorted(rows, key=lambda r: float(r.get("phot_g_mean_mag") or 99))[:limit]
        rows = iter(candidates)
    for row in rows:
        star = star_from_gaia(row, min_snr=min_snr)
        if star:
            writer.add(star)
    finish(writer, output)


def cmd_gaia(args) -> None:
    from gaia_fetch import PartitionedFetch
    info = pack_info(args, {})
    cache = args.cache or ROOT / "builds/Library/fetch" / info["id"]
    if not PartitionedFetch(cache, args.where).run(parts=args.parts, workers=args.workers):
        raise SystemExit("The Gaia fetch is incomplete; run the same command again to continue.")
    write_gaia(args.output, info, [cache], args.min_snr, args.limit)


def cmd_from_csv(args) -> None:
    write_gaia(args.output, pack_info(args, {}), args.folders, args.min_snr, args.limit)


def cmd_from_catalog(args) -> None:
    """Packs rows of a Galaxy Simulator metadata.sqlite (the app's catalogue format) selected by --where."""
    import sqlite3
    info = pack_info(args, {})
    writer = PackWriter(args.output, info)
    with sqlite3.connect(f"{args.database.resolve().as_uri()}?mode=ro", uri=True) as db:
        db.row_factory = sqlite3.Row
        aliases: dict[int, list] = {}
        if args.aliases:
            for r in db.execute("SELECT render_index, alias, priority FROM aliases"):
                aliases.setdefault(r[0], []).append((r[1], r[2]))
        for row in db.execute(f"SELECT * FROM stars WHERE {args.where} ORDER BY distance_ly"):
            if row["x_ly"] is None or row["distance_ly"] is None:
                continue
            gaia = (row["id"] or "").startswith("gaia-dr4-")
            star = {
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
                "source": "gaia_dr4" if gaia else (row["source_type"] if "source_type" in row.keys() else None),
            }
            extra = [] if gaia else aliases.get(row["render_index"], [])
            writer.add(star, extra)
    finish(writer, args.output)


def cmd_recipe(args) -> None:
    recipe = json.loads(args.recipe.read_text(encoding="utf-8"))
    info = recipe["pack"]
    output = args.output / f"{info['id']}.gspack" if args.output.suffix != ".gspack" else args.output
    if "stars" in recipe:
        args.input, args.output = args.recipe, output
        return cmd_create(args)
    from gaia_fetch import PartitionedFetch
    cache = ROOT / "builds/Library/fetch" / info["id"]
    if not PartitionedFetch(cache, recipe["where"]).run(parts=recipe.get("parts", 64), workers=args.workers):
        raise SystemExit("The Gaia fetch is incomplete; run the same command again to continue.")
    write_gaia(output, info, [cache], recipe.get("min_snr", 5), recipe.get("limit"), recipe.get("include_sun", False))


def cmd_info(args) -> None:
    for path in args.packs:
        info = read_info(path)
        print(f"{path}:")
        width = max(map(len, info))
        for key, value in info.items():
            print(f"  {key.ljust(width)}  {value}")


def cmd_verify(args) -> None:
    failed = False
    for path in args.packs:
        try:
            info = verify(path)
            print(f"OK   {path} ({info['star_count']} stars)")
        except Exception as error:  # noqa: BLE001
            failed = True
            print(f"FAIL {path}: {error}")
    sys.exit(1 if failed else 0)


def main() -> None:
    parser = argparse.ArgumentParser(prog="galaxy-pack", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    def meta(p):
        p.add_argument("--id", help="short id, a-z 0-9 and '-' (e.g. my-stars)")
        p.add_argument("--title"), p.add_argument("--summary"), p.add_argument("--description")
        p.add_argument("--version"), p.add_argument("--author"), p.add_argument("--license")
        p.add_argument("--category"), p.add_argument("--source")

    p = sub.add_parser("create", help="pack your own stars from JSON or CSV")
    p.add_argument("input", type=Path), p.add_argument("-o", "--output", type=Path, required=True)
    meta(p), p.set_defaults(func=cmd_create)

    p = sub.add_parser("gaia", help="fetch a Gaia DR4 selection (ADQL condition) and pack it")
    p.add_argument("--where", required=True), p.add_argument("-o", "--output", type=Path, required=True)
    p.add_argument("--cache", type=Path), p.add_argument("--parts", type=int, default=64)
    p.add_argument("--workers", type=int, default=3), p.add_argument("--min-snr", type=float, default=5)
    p.add_argument("--limit", type=int, help="keep only the N brightest")
    meta(p), p.set_defaults(func=cmd_gaia)

    p = sub.add_parser("from-csv", help="pack Gaia gaia_source CSV files already on disk")
    p.add_argument("folders", type=Path, nargs="+"), p.add_argument("-o", "--output", type=Path, required=True)
    p.add_argument("--min-snr", type=float, default=5), p.add_argument("--limit", type=int)
    meta(p), p.set_defaults(func=cmd_from_csv)

    p = sub.add_parser("from-catalog", help="pack a selection of a Galaxy Simulator catalogue database")
    p.add_argument("database", type=Path), p.add_argument("--where", default="1")
    p.add_argument("--aliases", action="store_true", help="copy aliases of non-Gaia stars")
    p.add_argument("-o", "--output", type=Path, required=True)
    meta(p), p.set_defaults(func=cmd_from_catalog)

    p = sub.add_parser("recipe", help="build a pack from a recipe JSON file")
    p.add_argument("recipe", type=Path), p.add_argument("-o", "--output", type=Path, default=ROOT / "builds/Library/packs")
    p.add_argument("--workers", type=int, default=3), p.set_defaults(func=cmd_recipe)

    p = sub.add_parser("info", help="show pack information")
    p.add_argument("packs", type=Path, nargs="+"), p.set_defaults(func=cmd_info)
    p = sub.add_parser("verify", help="check that packs are valid")
    p.add_argument("packs", type=Path, nargs="+"), p.set_defaults(func=cmd_verify)

    args = parser.parse_args()
    if args.command in ("gaia", "from-csv", "from-catalog") and not (args.id and args.title):
        parser.error("--id and --title are required")
    args.func(args)


if __name__ == "__main__":
    main()
