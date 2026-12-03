# Gaia 3D-stjarnkarta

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
