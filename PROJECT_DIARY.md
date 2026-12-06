# Projektdagbok: Gaia 3D-stjärnkarta

Senast uppdaterad: 2026-12-05

## Native Mac migration

- Target: macOS 27, Apple silicon, Galaxy Simulator, `se.wannheden.galaxysimulator`.
- Repository: https://github.com/henriok/GalaxySimulator (existing web source retained as migration reference).
- Native catalog export and validated Swift reader implemented; 118,375 stars, 5.7 MB render data and 105 MB metadata. Generated catalogs are not committed.
- Xcode app implements a SwiftUI window, Metal rendering, orbit/pan/zoom, filters, search/fly-to, click inspection and collision-limited labels.
- All app builds use project-local `builds/DerivedData`; command-line test builds use `builds/SmokeTests` and `builds/SwiftPackage`. Never build in `/tmp`.
- Debug and Release builds pass. Metal offscreen smoke test passes on Apple M1; visual window verification is blocked by Screen Recording permission.
- No web server or runtime Python dependency. Developer ID signing/notarization deferred; only ad-hoc development signing configured.
- User verified rotation, zoom, fly-to, search (except missing Deneb), point selection and the information panel.
- Added Deneb / Alfa Cygni as a SIMBAD supplement, with Alpha Cygni/α Cygni search aliases; native catalog now has 118,376 stars. SIMBAD's parallax-derived distance remains explicitly uncertain, not a definitive literature estimate. Import falls back to the Harvard mirror when the Strasbourg service is unavailable.
- Visible labels now share drawing/picking layout; clicking a name selects without flying. A delayed hover card shows name, distance from the Sun and a quality warning without changing selection.
- User verified label clicks and hover. Clarified the status text to “Metal-rendering · lokal katalog”.
- First named-star identity pass: exact catalog-alias matching, collision detection, read-only audit, canonical names and English Bayer aliases. Added Betelgeuse, Antares, Canopus and Polaris as uncertain-distance SIMBAD supplements; catalog now has 118,380 stars. Rigel is deferred because an unidentified Gaia object lies about 9.5 arcseconds away; no identity was inferred from proximity. Coordinate checks use a conservative 10-arcsecond review threshold and do not yet propagate epochs/proper motions.
- Rigel review resolved: Gaia DR3 3206991473643150464 is Beta Orionis B, not Rigel/Beta Orionis A. Narrow, alias-validated distinct-component exception recorded with SIMBAD/WGSN sources; Rigel inserted separately without changing the companion.
- WGSN reference expanded to the 30 brightest entries with HIP identities from the official table, including snapshot provenance and coordinate checks. All 30 names resolve, 15 new supplements added; catalog now has 118,395 stars. Canonical Rigil Kentaurus spelling corrected while retaining the prior spelling as an alias and component labels intact.
- Remaining: broader WGSN coverage, epoch/proper-motion-aware checks, HDR/glow refinement, larger-catalog performance and distribution preparation. Ideas: pairwise 3D distances, catalog-neighborhood exploration and nebulae as a separate object type.
- Nebula layer (0.2.0, build 2): `scripts/fetch_nebulae.py` builds `data/nebulae.json` (82 objects ≤ 2000 ly: 8 emission, 11 reflection, 15 dark, 42 PN, 6 SNR) from a curated literature list (Zucker et al. 2020 cloud distances etc.), González-Santamaría et al. 2021 and Chornay & Walton 2021 Gaia CSPN distances (merged by PN G designation), and SIMBAD coordinates; raw responses cached with sha256 in `data/nebula_sources/`. Rendered by a separate ray-marched Metal pass (ellipsoids with 3D fbm, limb-brightened shells, absorbing dark clouds), with its own toggle, type filters, brightness slider, labels, hover, search and inspector. Orientation, depth and internal structure are modelled, not measured. North America/Pelican (~2600 ly) and Cygnus Loop (~2400 ly) are outside the radius.


## Syfte

Bygga en 3D-stjärnkarta i webben som kan roteras, zoomas, filtreras och sökas. Projektdata och databas ska ligga i `Galaxy simulator/`; nginx får bara statiska webbassets under `/opt/homebrew/var/www/gaia-starmap/`.

## Nuvarande läge

- Webbapp: statisk Three.js-app i `web/`.
- Lokal databas: `data/stars.sqlite`.
- Deployment: `scripts/deploy_nginx.sh`.
- Dataexport: `web/data/manifest.json`, chunkar i `web/data/chunks/`, samt fallback `web/data/stars.json`.
- Nuvarande datamängd: 100 000 närmaste Gaia DR3-källor plus alla Gaia-källor med `phot_g_mean_mag <= 7` och positiv parallax, plus Solen och 13 SIMBAD-supplement.
- Senaste export hade 118 375 stjärnor i 24 chunks.

## Viktiga beslut

- Gaia DR3 är primärkälla för positioner, parallax och fotometri.
- SIMBAD används för namn, alias, spektralklass och kuraterade supplement.
- Solen är en lokal specialpost, inte en Gaia-källa.
- Trivialnamn prioriteras i etiketter, men om stjärnbildsnamn också finns visas båda, t.ex. `Ran / Epsilon Eridani`.
- Etiketter ska bara visas för trivialnamn eller stjärnbildsnamn, aldrig falla tillbaka till Gaia-id/katalognamn.
- Hover får visa katalog- och aliasdata mer utförligt.
- Frontend ska skala genom chunks och Web Worker-filtrering. Nästa större skalningssteg bör vara binärt format/typed arrays.

## Saker vi lärde oss

- `Epsilon Eridani` har IAU-trivialnamnet `Ran`.
- `Alfa Centauri C` visas som `Proxima Centauri / Alfa Centauri C`.
- `Alfa Centauri A/B`, `Sirius A`, `Procyon`, `Vega`, `Altair`, `Arcturus` m.fl. behövde SIMBAD-supplement eftersom Gaia-standardurvalet kan missa ljusstarka/täta objekt.
- SIMBAD-alias som `* alf Cen C` normaliseras till läsbara stjärnbildsnamn som `Alfa Centauri C`.
- Flamsteed-alias som `*  61 Cyg A` behöver också normaliseras; det är implementerat.

## Datakvalitet och varningar

- Avstånd räknas just nu naivt som `1000 / parallax_mas`.
- Det fungerar hyggligt för närliggande stjärnor med bra parallax, men blir dåligt för avlägsna ljusstarka stjärnor, superjättar och variabler.
- Exempel: `W Cephei` (`V* W Cep`, Gaia DR3 `2008330491486269440`) fick ca 118 538 ljusår med Gaia-parallax `0.0275 mas`, men Wikipedia anger `2427 pc`, alltså ca 7 916 ljusår.
- Slutsats: inför parallaxkvalitet och/eller externa distans-override för kända problemobjekt.

## Nästa bra åtgärder

1. Lägg till kolumner för `distance_source`, `distance_quality` och gärna `parallax_error_mas` om Gaia-queryn utökas.
2. Lägg in distans-override för W Cephei: `2427 pc` / ca `7916 ly`, med källa noterad.
3. Visa en varning i hover när distansen kommer från osäker parallax.
4. Överväg att filtrera bort eller tona ned objekt med mycket osäker parallax i global vy.
5. Byt JSON-chunks mot binära typed arrays innan datamängden går mot miljontals stjärnor.
6. Behåll metadata separat från renderdata: renderdata för GPU/worker, metadata för hover/sök.

## Viktiga filer

- `scripts/fetch_gaia_dr3.py`: hämtar Gaia-data och bygger SQLite-rader.
- `scripts/enrich_catalogs.py`: SIMBAD-berikning och stjärnbildsberäkning.
- `scripts/add_simbad_supplements.py`: kuraterade SIMBAD-stjärnor som saknas i Gaia-urvalet.
- `scripts/export_web_data.py`: exporterar manifest, chunks, fallback-JSON och rapport.
- `web/main.js`: Three.js UI, sök, filter, etiketter och worker-integration.
- `web/filterWorker.js`: filtrerar synliga stjärnor i worker.
- `web/data/report.json`: sammanfattar exporten.
- `data/simbad_supplements_report.json`: rapport för supplementstjärnor.
