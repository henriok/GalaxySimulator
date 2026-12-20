# galaxy-pack – star catalogue packs for Galaxy Simulator

A star pack is a single `.gspack` file (a SQLite database with a fixed layout) that Galaxy Simulator opens
directly: double-click it, drag it onto the app, or use **Stjärnbibliotek… → Öppna fil…** (⇧⌘B). Several packs can
be loaded at once; stars that appear in more than one pack (same Gaia DR4 source id or same star id) are drawn
once, and every pack is a layer you can switch on and off in the sidebar without losing shared stars.
Finder shows a pack icon and Quick Look (space bar) shows a summary and a top-down map.

Only Python 3 (standard library) is needed.

```bash
alias galaxy-pack="python3 tools/galaxy-pack/galaxy_pack.py"
```

## Your own stars (for example fictional ones)

Write JSON (see [`examples/fictional.json`](examples/fictional.json)) or CSV with one star per row:

```json
{
  "pack": {"id": "my-stars", "title": "Mina stjärnor", "summary": "En liten egen katalog.", "version": "1"},
  "stars": [
    {"id": "aurora", "name": "Aurora", "ra_deg": 120.5, "dec_deg": 22.1, "distance_ly": 42,
     "spectral_class": "G5V", "absolute_magnitude": 5.1}
  ]
}
```

```bash
galaxy-pack create my-stars.json -o my-stars.gspack
```

Per star:

| Field | Meaning |
| --- | --- |
| `id` or `name` | required; unique within the pack |
| position | `x_ly`/`y_ly`/`z_ly` (light years, ICRS equatorial, Sun at origin), **or** `ra_deg`/`dec_deg` with `distance_ly` or `distance_pc` |
| brightness | `apparent_magnitude` or `absolute_magnitude` (the other is derived) |
| colour | `spectral_class`, `temperature_k`, `bp_rp` or `color_hex` (whatever is given; the rest is estimated) |
| optional | `mass_solar`, `luminosity_solar`, `notes`, `aliases` (list), `catalog_name`, `gaia_dr4_id`, `catalog_id` |
| world | `affiliation`, `colony_class`, `homeworld` (true/false), `description` |

Set `gaia_dr4_id` when a star is a real Gaia star: it then merges with the same star in other packs.
Set `catalog_id` to the app's id of a real catalogue star (for example `sun`, `simbad-3396054`) to annotate that star
instead of adding a new one.

The world fields turn a pack into a world-building layer: the app shows them in the inspector, labels homeworlds and
affiliated stars (Visa världsnamn, ⇧⌘L), lists homeworlds in the sidebar, and uses homeworlds as extra centres for
"Jämn täthet". Label colours per affiliation go in the pack info: `"pack": {"affiliation_colors": {"Velari": "#7fb2ff"}}`.
The Koïnon chart pack (`koinon_chart.py`, from the private Koinon-data repo) is built this way.

## From Gaia DR4

Any ADQL condition on `gaiadr4.gaia_source`. The download goes through ESA's TAP service in resumable
pieces (cached in `builds/Library/fetch/<id>/`); interrupt and run the same command again to continue.

```bash
galaxy-pack gaia --id local-50pc --title "Allt inom 50 pc" \
  --where "parallax >= 20 AND unreliable_astrometry = 'false'" -o local-50pc.gspack
```

The library's own selections are recipes in [`recipes/`](recipes/):

```bash
galaxy-pack recipe tools/galaxy-pack/recipes/white-dwarfs-500pc.json -o white-dwarfs-500pc.gspack
```

Gaia cannot observe the Sun. A recipe whose selection covers it (everything within 100 pc, the Milky Way sample)
sets `"include_sun": true` to add it as the star `sun`, which merges with the base catalogue's Sun; `naked_eye.py`
always adds it.

Gaia CSV files you already have (`source_id, ra, dec, parallax, parallax_error, phot_g_mean_mag, bp_rp, ag, teff`
columns): `galaxy-pack from-csv folder/ --id … --title … -o out.gspack`.

## From a Galaxy Simulator catalogue

```bash
galaxy-pack from-catalog path/to/catalog/metadata.sqlite --where "distance_ly < 50" --aliases \
  --id near-50ly --title "Inom 50 ljusår" -o near-50ly.gspack
```

## Inspect and check

```bash
galaxy-pack info  some.gspack
galaxy-pack verify some.gspack
```

## Black holes (Gaia DR4)

`black_holes.py` builds a small annotated pack from `builds/BlackHoles/bh_two_body_orbit.csv` (ESA TAP table `gaiadr4.bh_two_body_orbit`) plus literature X-ray binaries. See `docs/black-holes-pack.md`.

```bash
python3 tools/galaxy-pack/black_holes.py 2026.12.19 -o builds/Library/packs/black-holes.gspack
```

## Nebulae

Packs can carry nebulae too (an optional `nebulae` table; a pack may hold only nebulae). `nebulae.py` builds the
library's two nebula packs from `scripts/fetch_nebulae.py`, or packs your own nebula catalogue JSON (same fields
as `data/nebulae.json`). See `docs/nebulae.md`.

```bash
python3 tools/galaxy-pack/nebulae.py --offline        # nebulae + nebulae-5kpc into builds/Library/packs/
python3 tools/galaxy-pack/nebulae.py my-nebulae.json -o my-nebulae.gspack --id my-nebulae --title "Mina nebulosor"
```

## The library

The naked-eye pack is not a Gaia recipe: Gaia saturates on the brightest stars and ESA's TAP service cannot
select on magnitude within its time limit. `naked_eye.py` takes the base catalogue's stars brighter than 6.5 and
adds the Hipparcos stars from [HYG v4.1](https://codeberg.org/astronexus/hyg) (CC BY-SA 4.0) that it lacks:

```bash
curl -LO https://raw.githubusercontent.com/astronexus/HYG-Database/main/hyg/CURRENT/hygdata_v41.csv
python3 tools/galaxy-pack/naked_eye.py builds/CatalogPublic/metadata.sqlite hygdata_v41.csv \
  -o builds/Library/packs/naked-eye.gspack --version 2026.12.18
```

`scripts/release_library.sh` packs every recipe whose fetch is complete, archives each pack (lzfse Apple Archive),
and with `--publish` uploads them to the GitHub release `library-<date>` and the index `library.json` to
`library-latest`, which the app reads. Extra pack files can be given on the command line.

| Pack | Stars | Download |
| --- | ---: | ---: |
| Synligt för blotta ögat – ner till magnitud 6.5 | 11,481 | 2 MB |
| Vita dvärgar inom 500 pc | 163,925 | 22 MB |
| Solgrannskapet – allt inom 100 pc | 286,347 | 42 MB |
| Koïnon – handelsstråk och hemvärldar | 351,208 | 52 MB |
| Röda dvärgar inom 1000 pc (2.8 % sample) | 509,719 | 74 MB |
| Ljusstarka jättar ut till 5000 pc | 943,350 | 136 MB |
| Vintergatan ut till 5000 pc (0.45 % sample) | 988,767 | 143 MB |
| Exempel: påhittade stjärnor | 3 | 2 kB |
| Nebulosor (226 nebulosor, 4500 ly) | 0 | 60 kB |
| Nebulosor ut till 5 kpc (825 nebulosor) | 0 | 150 kB |

## File format (version 1)

SQLite 3, `PRAGMA application_id = 1196643403` ('GSPK'), `user_version = 1`.

- `info(key, value)`: `format` = `gspack`, `format_version`, `id`, `title`, `summary`, `version`, `star_count`,
  `max_distance_ly`, `spectral_counts` (JSON) and optional `description`, `category`, `author`, `license`, `source`,
  `affiliation_colors` (JSON object, affiliation -> `#rrggbb`).
- `stars`: `id` (primary key; `gaia-dr4-<source_id>` for Gaia stars), `name`, `catalog_name`, `x_ly`, `y_ly`, `z_ly`,
  `distance_ly`, `ra_deg`, `dec_deg`, `parallax_mas`, `parallax_error_mas`, `apparent_magnitude`,
  `absolute_magnitude`, `bp_rp`, `temperature_k`, `spectral_class`, `color_hex`, `mass_solar`, `luminosity_solar`,
  `extinction_ag_mag`, `distance_reliable`, `source`, `notes`; optionally followed by the world columns `affiliation`,
  `colony_class`, `homeworld` (1/0), `description` (readers must not require them).
- `aliases(star_id, alias, priority)`: extra searchable names.
- `nebulae` (optional, app 0.14.0+): `id`, `name`, `type` (emission, reflection, dark, planetary, snr), `ra_deg`,
  `dec_deg`, `x_ly`, `y_ly`, `z_ly`, `distance_ly`, `distance_err_ly`, `distance_source`, `distance_reliable`,
  `size_x_ly`, `size_y_ly`, `size_z_ly` (full extents), `size_source`, `shell`, `seed`, `aliases` (JSON array).
  Info keys `nebula_count` and `nebula_counts` (JSON per type).

Gaia stars leave `catalog_name` empty; the app shows "Gaia DR4 <source_id>".
Gaia DR4 data: ESA/Gaia/DPAC, CC BY-SA 3.0 IGO.
