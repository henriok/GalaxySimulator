# Koïnon layer – agreed plan (2026-12-06)

Build after the v2 star catalog export (version 0.3.0) has landed, to avoid concurrent edits in `mac/App`.

## Source
- `/Users/henrik/Library/CloudStorage/OneDrive-iO/SciFi-värld/Värld/star_chart.xlsx` (read only; never write to it).
- One sheet, 356 stars. Columns: `#`, x, y, z, d (ly from Niva), color, spectral class, mass (M☉), luminocity (L☉), Mv, name, catalog name, colony class, affiliation, misc; a legend block in columns Q–R describes axes and colony classes.
- Import script snapshots the sheet to `data/koinon/star_chart.json` with sha256 and re-imports on demand. Parse xlsx with the standard library (zip + XML); openpyxl is not installed.

## Coordinates (verified)
- Chart origin = Niva. Sun at chart (1250, 0, 0); +x points from the Galactic Centre outwards through Niva to the Sun, y = above/below the Galactic plane, z = along Galactic rotation.
- Heliocentric Galactic: X(toward GC) = -(x - 1250), Y(rotation) = z, Z(NGP) = y. Then rotate Galactic → ICRS with the transpose of the Hipparcos ICRS→Galactic matrix, giving the app's equatorial Cartesian light-years.
- Check: α Cen A → 4.40 ly, RA 219.9°, Dec −60.8°; Tau Ceti → 11.9 ly, RA 26.2°, Dec −15.9°; Niva → 1250 ly, RA 266.4°, Dec −28.9°; Tal'Ashan → 3326 ly.

## Data semantics
- Mv = absolute visual magnitude; all rows satisfy Mv = 4.83 − 2.5 log10(L). Use it for brightness.
- Color from spectral class via temperature, same mapping as real stars; ignore the sheet's color column.
- Homeworlds: Niva, Ak'dor, Selyx 3, Vitas, Torum's star, Herisson's star, Karga Vagga, Solen, Tal'Ashan.

## User decisions
- Solen, Alfa Centauri A (HD 128620), Alfa Centauri B (HD 128621) and Tau Ceti (HD 10700) link to the real catalog stars (via HD id / sun id); Koïnon fields (affiliation, colony class, misc, homeworld) are attached to them, no duplicate objects.
- Real and fictional stars are shown together at equal strength (no dimming, no hiding).
- Own layer with its own toggle, search, labels, hover card, info panel (affiliation, colony class with description, homeworld flag, mass, luminosity, Mv); label color by affiliation; homeworlds highlighted; clearly marked as fictional.

## Later
- Sky from homeworlds: Koïnon stars + luminous real stars (Gaia distances at ~1250 ly are ±15–25 ly, so local real neighbours are not meaningful).
- Importance ranking (planets, proximity to homeworlds, brightness as seen from homeworlds, trade routes) as user-controlled weights; stars with known exoplanets always kept in the base catalog.

## Implemented (first version)
- `scripts/build_koinon.py` reads `star_chart.xlsx` (stdlib only) and writes `data/koinon/star_chart.json` (schema 1): ICRS position in ly, distance from the Sun and from Niva, Teff and blackbody colour from the spectral class (author colour kept as `author_color`), apparent magnitude from the Sun, colony class, affiliation, homeworld flag.
- Real stars link by designation (Sun, HD 128620, HD 128621, HD 10700; SIMBAD whitespace-padded aliases are normalised). The script fails if a linked chart position is more than 0.5 ly from its catalog star (measured: 0.005–0.035 ly).
- App: `mac/App/Koinon.swift` (model, search, filter); fictional stars are drawn through the star pipeline in a second instanced draw, ignoring the catalog filters; real chart stars are drawn and labelled once, by the star layer, and their inspector gains a Koïnon section.
- Homeworlds follow the author's list (9), not colony class "Core world" (14).
- Not yet: Koïnon importance ranking, trade routes, skies seen from homeworlds (catalog work in progress).
