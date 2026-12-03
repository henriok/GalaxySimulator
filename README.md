# Galaxy Simulator

## Native Mac migration

The native application targets macOS 27 and Apple silicon. Its name is Galaxy Simulator and its bundle identifier is `se.wannheden.galaxysimulator`. Developer ID signing and notarization are planned for distribution; no signing identity has been configured yet.

The native app is an Xcode project at `mac/GalaxySimulator.xcodeproj`, with a SwiftUI window and an instanced Metal star renderer. It includes orbit/pan/zoom, animated flights to search results, click selection, star details, magnitude/distance/name/quality filters, Earth-magnitude brightness and collision-limited labels. Catalog loading and SQLite search run on a background actor. The existing web application remains a reference during migration.

Build and test locally (all build products and caches stay under the project's `builds/`):

```bash
bash scripts/build_mac.sh
bash scripts/test_mac.sh
CONFIGURATION=Release bash scripts/build_mac.sh
```

App output: `builds/DerivedData/Build/Products/Debug/Galaxy Simulator.app` (or `Release/`). These builds use ad-hoc development signing only; they are not notarized distribution artifacts. No installation into `/Applications` is performed. Shaders live in `mac/App/Stars.metal` and are compiled at build time into the app's `default.metallib`. This requires Xcode's Metal Toolchain component (`xcodebuild -downloadComponent MetalToolchain`).

Controls: drag to orbit, Shift-drag/right-drag to pan, scroll/pinch to zoom, click to inspect. Command-0 resets the camera, Command-L toggles names, Command-I toggles the inspector. The renderer uses high/low float position pairs relative to the double-precision camera target. Labels are capped at 120 and updated at 20 Hz. Rendering is currently SDR with additive blending; HDR/postprocessing and hover cards are not implemented yet.

The GPU smoke test renders the real catalog offscreen and verifies nonempty pixels, total exclusion by a magnitude filter, shader compilation, buffer alignment, camera projection and zoom bounds. It does not replace visual UI verification. On this Mac, screenshot verification is blocked by Screen Recording permission.

Build and validate the catalog from the existing local database:

```bash
python3 scripts/export_mac_catalog.py
python3 -m unittest discover -s scripts -p 'test_export_mac_catalog.py'
swift test --package-path mac --scratch-path builds/SwiftPackage
swift run --package-path mac --scratch-path builds/SwiftPackage -c release catalog-check mac/Catalog
```

If `data/stars.sqlite` is absent, generate it with the data pipeline below first. Python is only needed to prepare the catalog, not to read it in the native application. Tests currently expect the reference catalog of 118,375 stars.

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
