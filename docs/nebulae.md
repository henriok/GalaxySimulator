# Nebula catalog

`scripts/fetch_nebulae.py` builds `data/nebulae.json` (copied to `mac/Catalog/nebulae.json` by the
build and test scripts). Raw VizieR/SIMBAD responses are cached with sha256 provenance in
`data/nebula_sources/`, so `--offline` reproduces the catalog.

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
