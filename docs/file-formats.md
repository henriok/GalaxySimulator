# File formats

Galaxy Simulator reads and writes two file formats. From version 1.0 both are covered by Semantic Versioning: a 1.x
app opens every file a 1.0 app could open, and a change that breaks that needs version 2.0.

Frozen samples live in `mac/Tests/Fixtures/` and are never regenerated. `FormatFixtureTests` and
`SystemFileFixtureTests` read them, and the smoke test runs the system file through the app's import and export. If
one of those tests fails, the change breaks the format; don't update the fixture.

## `.gspack`: star catalogue pack, format version 1

A pack is one SQLite 3 database, opened read-only. The header has `application_id` 1196643403 (`'GSPK'`) and
`user_version` 1. The writer and verifier are in `tools/galaxy-pack/gspack/format.py`, the reader in
`mac/Sources/GalaxyCatalog/StarPack.swift`. `tools/galaxy-pack/make_fixture.py` wrote the fixture `format-v1.gspack`.

### Tables

`info(key TEXT PRIMARY KEY, value TEXT NOT NULL)`, all values are text:

| Key | Required | Meaning |
| --- | --- | --- |
| `format` | yes | Always `gspack` |
| `format_version` | yes | Always `1` for this version |
| `id` | yes | 2–63 characters `a-z`, `0-9`, `-`; the same id in two packs means the same pack |
| `title`, `summary` | yes | Shown in the library |
| `version` | yes | The pack's own version; a newer version replaces the older pack |
| `star_count` | yes | Rows in `stars` (0 for a nebula-only pack) |
| `max_distance_ly` | yes | Farthest star or nebula |
| `description`, `author`, `license`, `source`, `category`, `created` | no | Shown in the library and preview |
| `named_count`, `spectral_counts` (JSON object letter → count) | no | Statistics |
| `nebula_count`, `nebula_counts` (JSON object type → count) | with nebulae | Rows in `nebulae` |
| `metadata_schema`, `metadata_count` | with annotations | Version and row count of `star_metadata` |
| `min_app_version` | no | Oldest app that shows the pack correctly |

`stars`: one row per star. The columns come in this order. Required ones are in bold. Positions are ICRS equatorial
coordinates in light years, with the Sun at the origin.

**`id`** (text, primary key), `name`, `catalog_name`, **`x_ly`**, **`y_ly`**, **`z_ly`**, **`distance_ly`**,
`ra_deg`, `dec_deg`, `parallax_mas`, `parallax_error_mas`, `apparent_magnitude`, `absolute_magnitude`, `bp_rp`,
`temperature_k`, `spectral_class`, **`color_hex`** (`#rrggbb`), `mass_solar`, `luminosity_solar`,
`extinction_ag_mag`, **`distance_reliable`** (0/1), `source`, `notes`.

After those come optional world-building columns, either all four or none: `affiliation`, `colony_class`,
`homeworld` (0/1) and `description`.

Star ids are global. Gaia stars are `gaia-dr4-<source_id>`, the same id the base catalogue uses, so overlapping packs
merge into one star. Other stars are `<pack id>:<local id>`.

`aliases(star_id TEXT NOT NULL, alias TEXT NOT NULL, priority INTEGER NOT NULL)`: extra searchable names. A lower
priority wins when the app picks a name to show.

`nebulae` is optional. It holds one row per nebula, in the same frame as the stars: `id`, `name`, `type`
(`emission`, `reflection`, `dark`, `planetary` or `snr`), `ra_deg`, `dec_deg`, `x_ly`, `y_ly`, `z_ly`,
`distance_ly`, `distance_err_ly`, `distance_source`, `distance_reliable`, `size_x_ly`, `size_y_ly`, `size_z_ly`
(full extents, > 0), `size_source`, `shell` (0/1), `seed` (0–2³²−1) and `aliases` (a JSON array).

`star_metadata(star_id, fields_json, render_flags)` and `metadata_aliases(star_id, alias, priority)` are optional.
They annotate stars that another layer already has, matched on the same id. The fields override the inspector fields
of that star.

### What may change in 1.x

- New optional `info` keys. Readers ignore keys they don't know.
- New optional tables. Readers ignore tables they don't know.
- New optional columns after the existing ones in `stars` or `nebulae`. Readers select columns by name and must not
  require the new ones.
- New `nebulae.type` values. Readers skip rows with a type they don't know, so `min_app_version` should be set.

### What never changes in version 1

- The names, order, types and meaning of the columns listed above, and the coordinate frame and units.
- The `format`/`format_version` check. A pack that needs a reader that understands more is a version 2 pack.
- Global star ids (`gaia-dr4-<source_id>`), which is how packs and the base catalogue merge.

## `.planetsystem`: star system

This is PlanetKit's shared system format (`PlanetSystemDocument`, `{"format": "planetgen.system", "version": N,
"system": {...}}`), and PlanetGen opens and edits the same files. PlanetKit owns the format and its versions. Each
file is written with the lowest version that can hold it: version 1 for flat systems, 2 with moons or pairs, 3 with a
black hole, and 4 with a neutron star, close binary, nebula, stellar wind, protoplanetary disk or comets.
Galaxy Simulator 1.x reads every version up to the one its PlanetKit supports, and 1.0 starts at version 4.

What Galaxy Simulator promises on top of PlanetKit:

- Moons are child bodies (`parentId`, `orbitKm`, full `spec`), not a list on the planet.
- A file opened in the app and exported again comes back unchanged, including fields the app doesn't show: pair
  bodies, barycentres, the star's pole, moon rotation and descriptions, and other apps' `extensions`.
- The app's own state lives under `extensions` with the prefix `galaxySimulator.` (`catalogId`, `starColor`,
  `renderIndex` on the system; `periodDays`, `atmosphereThickness`, `seaLevel` and `terrainSeed` on bodies). Other
  apps keep these keys and may ignore them.
- Sol's star id is `Sol`. Other stars use the catalogue id the app knows them by, and a file in the user's Systems
  folder (`~/Library/Application Support/Galaxy Simulator/Systems/`) replaces the system of the same star.
