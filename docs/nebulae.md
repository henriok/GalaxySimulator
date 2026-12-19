# Nebula catalog

Nebulae are not part of the app bundle (since 0.14.0). They ship as two downloadable library packs
(`.gspack` files with a `nebulae` table, see below), built by `tools/galaxy-pack/nebulae.py`:

| Pack | Coverage | Objects (2026-12-19) |
| --- | --- | --- |
| `nebulae` – Nebulosor | 4500 ly (1.38 kpc) from the Sun | 226: 31 emission, 12 reflection, 20 dark, 138 PN, 25 SNR |
| `nebulae-5kpc` – Nebulosor ut till 5 kpc | 16 300 ly (5 kpc) | 825: 277 emission, 12 reflection, 21 dark, 405 PN, 110 SNR |

Nebula ids are global, so the two packs can be loaded together: shared nebulae appear once, and a
nebula stays visible while any visible pack carries it (same layer rule as stars). The packs are
built from public sources only (`GALAXY_PUBLIC=1 --no-homeworlds`).

`scripts/fetch_nebulae.py` builds the catalogue JSON (`data/nebulae.json` is the 4500 ly source of
the standard pack and the smoke tests; `--radius-ly` widens the sphere). Raw VizieR/SIMBAD responses
are cached with sha256 provenance in `data/nebula_sources/` (distance-limited queries of wider builds
get a `-<pc>pc` suffix), so `--offline` reproduces the catalogue. A development build can still read a
JSON catalogue directly: `defaults write se.wannheden.galaxysimulator GSNebulaCatalog <path>`.

    python3 tools/galaxy-pack/nebulae.py [--offline]     # both packs into builds/Library/packs/
    scripts/release_library.sh --publish ...             # publish with the other library packs

### The `nebulae` table

Optional in any pack (a pack may also have only nebulae, `star_count` 0). Columns: `id`, `name`,
`type` (emission, reflection, dark, planetary, snr), `ra_deg`, `dec_deg`, `x_ly`/`y_ly`/`z_ly`
(ICRS Cartesian, as stars), `distance_ly`, `distance_err_ly`, `distance_source`, `distance_reliable`,
`size_x_ly`/`size_y_ly`/`size_z_ly` (full extents), `size_source`, `shell`, `seed`, `aliases` (JSON
array). Info keys `nebula_count` and `nebula_counts` (JSON per type). Library entries for nebula
packs require app 0.14.0.

## Wider coverage (nebulae-5kpc)

Beyond 4500 ly the wide pack adds WISE HII regions with known distances (Anderson et al. 2014,
J/ApJS/212/1, class K, distance error ≤ 35 %; size from the WISE radius). Sharpless and RCW names
become display names; a WISE region whose centre lies well inside an already listed HII region is
treated as part of it. Distances beyond a few thousand light-years are mostly kinematic and less
certain than the Gaia/maser distances of the standard pack.

## Private homeworld spheres (Koïnon data only)

## Coverage (2026-12-06)

| Sphere | Radius | Why |
| --- | --- | --- |
| Sun | 4500 ly (1.38 kpc) | Gaia cloud distances (Zucker et al. 2020) and maser/VLBI parallaxes are still good to ~10 % |
| Niva (1250 ly) | 2000 ly | Naked-eye range for an M42-like nebula; lies inside the solar sphere |
| Tal'Ashan (3326 ly) | 3500 ly | Takes in the Sagittarius-arm HII regions M16, M17 and NGC 6357 (2.7–3.5 kly from it) |

Karga Vagga (822 ly) is covered by the solar sphere. The farthest object is about 6500 ly from the Sun.
Every object carries `nearest_homeworld` (Niva or Tal'Ashan, distance in ly).

## Sources

* Curated literature lists `data/nebulae_curated.json`, `_extra.json` and `_far.json` (large HII
  regions, dark clouds, nearby SNRs). Distances: Zucker et al. 2020 cloud distances, VLBA/VERA maser
  parallaxes, Gaia cluster distances (Kuhn et al. 2019/2021). Each entry records distance source,
  uncertainty and size source. `ra_deg`/`dec_deg` are fallback centres when SIMBAD is unavailable.
* Planetary nebulae: González-Santamaría et al. 2021 and Chornay & Walton 2021 (Gaia EDR3 central
  stars). Beyond 2000 ly only PNe with a distance interval below ±20 % are kept.
* Supernova remnants: Ranasinghe & Leahy 2022 (J/ApJ/940/63) distances, measured values only (no
  lower limits), with Green 2019 (VII/284) angular sizes.
* HII regions: Foster & Brunt 2015 (J/AJ/150/147) spectrophotometric distances for Sharpless
  regions with relative error below 35 %, sized from Sharpless 1959 (VII/20) diameters.

Objects with error above 15 % (HII) or 25 % (SNR) are flagged `distance_reliable: false` and shown
with "Osäkert avstånd" in the inspector.

## Rendering cost

All 254 volumes go to the raymarcher only when they are on screen and project to at least
0.75 pixel (`visibleNebulae` in `NebulaRenderer.swift`); the selected nebula is always drawn.
From the default view 34 of 254 are drawn. Release on Apple M1 with another instance of the app
running: 47–53 fps, which is in line with earlier measurements of 52–60 fps (see
catalog-architecture.md).

## Caveats

* Kinematic SNR distances toward the Galactic centre are uncertain (often ±30–50 %).
* Depth and orientation of every nebula are modelled; sizes are projected extents.
* M17 SW is rendered as a dark cloud next to the Omega Nebula; real extinction maps are not used.
