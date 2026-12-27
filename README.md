# Galaxy Simulator

## Galaxy Simulator 1.0

The native Mac app uses PlanetKit 1.0 for planet and special-object rendering. Download signed, notarized releases from [GitHub Releases](https://github.com/henriok/GalaxySimulator/releases/latest), or use the app's update command. Open the built-in Help for illustrated controls and object descriptions. `.planetsystem` files can be exchanged with PlanetGen; `.gspack` files add star catalogues.

### Known limitations in 1.0

- Initial shader compilation can delay the first visit to a view; warm-run performance tests do not establish cold-cache performance.
- VoiceOver, keyboard-only navigation and Reduce Motion support have not completed the planned accessibility audit.
- Some authored content remains Swedish. English localization and provenance labels still need final review, including publication references for special-object models.
- Clean-user installation and an end-to-end Sparkle upgrade from 0.19 have not been manually verified. Automated catalogue recovery, format and rendering tests cover those components but not the whole installation workflow.
- The optional performance overlay uses a 16.7 ms target. Automatic quality is not a guarantee that every view meets that target on every Mac.

## Native Mac application

Galaxy Simulator requires **macOS 27 or later and Apple silicon**. Its bundle identifier is `se.wannheden.galaxysimulator`. Published release builds are Developer ID signed and notarized; local development builds use ad-hoc signing.

The app includes a starter star catalogue, so first launch works without an internet connection. The full catalogue is downloaded separately. Downloads are checked for size and SHA-256 before installation, and each extracted catalogue file is verified. A failed verification leaves the previous catalogue in place; older versions are kept until the new catalogue has loaded successfully. Interrupted catalogue downloads can resume when the server supplies valid resume data.

The native app is an Xcode project at `mac/GalaxySimulator.xcodeproj`, with a SwiftUI window and an instanced Metal star renderer. It includes orbit/pan/zoom, animated flights to search results, click selection, star details, magnitude/distance/name/quality filters, Earth-magnitude brightness and collision-limited labels. Catalog loading and SQLite search run on a background actor. The existing web application remains a reference during migration.

Build and test locally (all build products and caches stay under the project's `builds/`):

```bash
bash scripts/build_mac.sh
bash scripts/test_mac.sh
CONFIGURATION=Release bash scripts/build_mac.sh
```

App output: `builds/DerivedData/Build/Products/Debug/Galaxy Simulator.app` (or `Release/`). These builds use ad-hoc development signing only; they are not notarized distribution artifacts. No installation into `/Applications` is performed. Shaders live in `mac/App/Stars.metal` and are compiled at build time into the app's `default.metallib`. This requires Xcode's Metal Toolchain component (`xcodebuild -downloadComponent MetalToolchain`).

Controls: drag to orbit, Shift-drag/right-drag to pan, scroll/pinch to zoom, click to inspect. Command-0 resets the camera, Command-L toggles names, Command-I toggles the inspector. The renderer uses high/low float position pairs relative to the double-precision camera target. Labels are capped at 120 and updated at 20 Hz. Visible names are clickable and select the same star as clicking its point. Hovering over a point or name shows a compact card after a short delay, without changing selection. Rendering is currently SDR with additive blending; HDR/postprocessing is not implemented yet.

The GPU smoke test renders the real catalog offscreen and verifies nonempty pixels, total exclusion by a magnitude filter, shader compilation, buffer alignment, camera projection and zoom bounds. It does not replace visual UI verification. On this Mac, screenshot verification is blocked by Screen Recording permission.

Build and validate the catalog from the existing local database:

```bash
python3 scripts/export_mac_catalog.py
python3 -m unittest discover -s scripts -p 'test_export_mac_catalog.py'
swift test --package-path mac --scratch-path builds/SwiftPackage
swift run --package-path mac --scratch-path builds/SwiftPackage -c release catalog-check mac/Catalog
```

If `data/stars.sqlite` is absent, generate it with the data pipeline below first. Python is only needed to prepare the catalog, not to read it in the native application. Tests currently expect the reference catalog of 118,395 stars, including the 30-star bright WGSN reference sample plus Polaris and existing supplements. Update an existing catalog with `python3 scripts/add_simbad_supplements.py --identifier '* alf Cyg'`, then rerun the native export before building. Deneb is searchable by English `Alpha Cygni`, `α Cygni`, HIP 102098 and HD 197345 as well. Its SIMBAD parallax-derived distance is explicitly marked uncertain; this is not a definitive literature distance.

### Named-star identity safeguards

Run `python3 scripts/add_simbad_supplements.py --dry-run` for a read-only audit of the curated list. Omit `--dry-run` to apply reviewed imports, or repeat `--identifier` to limit the batch. Re-export the native catalog before building.

- Canonical names for the new curated targets are explicit; alternate SIMBAD names and English Bayer spellings remain searchable aliases.
- Existing objects are matched by exact catalog identities, never by common names or nearest-position selection. Conflicting identities, names or coordinates are reported and skipped. The 10-arcsecond coordinate check is a conservative review threshold, not an epoch/proper-motion-aware match.
- Matching an existing catalog object enriches names and aliases without replacing its coordinates or distance. Objects without a verified match can become separate SIMBAD supplements, with uncertain parallax distances clearly flagged.
- Nearby objects within 10 arcseconds block automatic supplement insertion pending review. Rigel's candidate (Gaia DR3 3206991473643150464, about 9.5 arcseconds away) is verified as Beta Orionis B, distinct from Rigel / Beta Orionis A. A narrow exception in `data/named_star_component_reviews.json` permits separate insertion only while the exact primary/candidate aliases and separation still agree. It never permits merging or changing the companion's data.
- `data/simbad_supplements_report.json` records curated import decisions. `data/named_stars_reference.json` snapshots the 30 brightest entries with HIP identities in the official WGSN table, with source URL, retrieval date and source checksum. This is a bounded reference sample, not the complete IAU name catalog.
- Run `python3 scripts/add_simbad_supplements.py --named-reference --dry-run` to audit the WGSN sample; omit `--dry-run` to import it and then re-export the native catalog. Its decisions go to `data/named_stars_report.json`. All 30 names currently resolve; 15 supplements were added to the previous catalog. Existing component labels such as Alfa Centauri A and Sirius A are retained.
- Refresh the reference deliberately with `python3 scripts/fetch_named_star_reference.py`; changes in table structure, duplicate selected HIP identities or conflicting names resolving to one SIMBAD object stop the import. WGSN coordinates are checked conservatively against SIMBAD; epoch/proper-motion-aware matching and comprehensive duplicate exclusion remain future work.

### Native catalog format, version 1

`mac/Catalog/` is generated and ignored by Git. Copy the complete directory as one catalog; do not mix files from different exports.

- `manifest.json`: schema version, record count, coordinate system, units, byte lengths and SHA-256 checksums.
- `stars.bin`: little-endian, 24-byte header followed by 48-byte records. Header: eight ASCII bytes `GALAXY01`, UInt32 version, UInt32 record size, UInt64 count. Record: three Float64 equatorial Cartesian coordinates in light years; Float32 distance and magnitude; UInt32 RGBA color, flags, render index and reserved zero. A missing magnitude is encoded as NaN. Flags identify reliable distance, a labelable name, a common name and the Sun. Color bytes are R, G, B, A. Coordinates remain in source orientation; a future renderer must apply the web mapping `(x, z, -y)` explicitly.
- `metadata.sqlite`: read-only details and aliases keyed by render index, with SQLite schema version 1. Gaia identifiers remain strings, never floating-point numbers. Raw source JSON is excluded. Alias indexes support lookup by star and by name; substring matching still requires scans.

The reader checks checksums, binary headers, all records, SQLite integrity and metadata index coverage before exposing the catalog. SQLite operations are serialized; the catalog is deliberately not declared Sendable. A future app should create and access it on a background actor, returning Sendable value snapshots to the UI.

## Existing web application

En isolerad webbapp for en roterbar och zoombar 3D-karta over narbelagna stjarnor fran ESA Gaia DR3.

## Flode

```bash
python3 scripts/fetch_gaia_dr3.py
python3 -m pip install --target .python-deps -r requirements.txt
python3 scripts/enrich_catalogs.py
python3 scripts/add_simbad_supplements.py
python3 scripts/export_web_data.py
python3 -m http.server 5173 --directory web
```

Oppna sedan `http://127.0.0.1:5173/`.

Importen hamtar de 100000 narmaste Gaia DR3-posterna med positiv parallax plus alla Gaia-stjarnor med `phot_g_mean_mag <= 7` och positiv parallax, lagger till Solen som lokal referensrad, sparar allt i `data/stars.sqlite`, berikar via SIMBAD och IAU-konstellationsgranser, lagger till kuraterade SIMBAD-supplement for ljusstarka stjarnor som Gaia-urvalet missar, och exporterar webbdatan till `web/data/stars.json`.

Webbappen laser i forsta hand `web/data/manifest.json` och chunkar under `web/data/chunks/`. `stars.json` finns kvar som fallback och enkel felsokningsfil.

## Data- och kvalitetsprincip

Databasen ar kallan. Frontenden laser bara en optimerad export.

For falt som Gaia DR3 inte direkt ger galler:

- externa katalogmatchningar kan laggas i `data/catalog_overrides.json`
- SIMBAD-matchningar sparas i `star_aliases` och kan ge trivialnamn, stjarnbildsnamn/Bayer-Flamsteed-namn, HIP/HD/GJ-alias och spektralklass
- `scripts/add_simbad_supplements.py` kompletterar med ljusstarka/tata narstjarnor som saknas i standardurvalet
- `data/simbad_supplements_report.json` visar vilka supplement som lades till eller hoppades over
- `web/data/report.json` sammanfattar kallsammansattning, antal namn och chunkad export
- stjarnbild beraknas fran RA/Dec med Astropy/IAU-granser nar `astropy` finns installerat
- rimliga uppskattningar markeras med `*_source`
- falt lamnas tomma nar underlaget ar for svagt

I MVP:t uppskattas bland annat spektralklass fran Gaia-temperatur eller `bp_rp`, luminositet fran Gaia GSP-Phot eller absolut magnitud och massa fran en enkel huvudserie-relation nar det ar rimligt.

## Deployment

```bash
python3 scripts/fetch_gaia_dr3.py
python3 -m pip install --target .python-deps -r requirements.txt
python3 scripts/enrich_catalogs.py
python3 scripts/add_simbad_supplements.py
python3 scripts/export_web_data.py
scripts/deploy_nginx.sh
```

Deployment skriver enbart till:

```text
/opt/homebrew/var/www/gaia-starmap/
```

Det gor att befintliga sidor i nginx-roten, till exempel `/`, `/galaxy.html`, `/data/` och `/simulations/`, lamnas ororda.

## Skalning

`web/data/chunks/` och `filterWorker.js` ar forsta skalningssteget. Nar katalogen vaxer bor chunkarna bytas till ett binart format, men manifestet och worker-flodet kan behallas.
