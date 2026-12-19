# Black-hole star pack

## Science (Gaia DR4, December 2026)

ESA/Gaia Data Release 4 added **23 new dormant stellar-mass black holes**, for **26** confirmed Gaia BHs in total (Mazeh et al., arXiv:[2612.04279](https://arxiv.org/abs/2612.04279)). Highlights:

| Name | Distance | \(M_\mathrm{BH}\) | Notes |
| --- | --- | --- | --- |
| **Gaia BH21** | ~650 ly (199 pc) | ~10.2 \(M_\odot\) | Closest known; white-dwarf companion (first confirmed BH+WD) |
| **Gaia BH15** | ~9 000 ly | ~37.4 \(M_\odot\) | Heaviest dormant stellar BH in the Milky Way |
| **Gaia BH4** | ~2 600 ly | ~9 \(M_\odot\) | Shortest period (~1.88 d); “X-ray binary in waiting” |
| Gaia BH1–3 | 480–590 pc | 8.7–31 \(M_\odot\) | Earlier Gaia discoveries (DR3 / pre-release DR4) |

All **26** solid Gaia candidates lie within **5 kpc** of the Sun in the DR4 catalogue.

**Companion stars:** every system is represented by its **visible companion** — the Gaia source Gaia measured wobbling on the sky — as `gaia-dr4-<source_id>`, with the companion’s colour, magnitude, distance, and \(m_1\) mass when known (e.g. Gaia BH21: white dwarf at 0.37 M☉, G≈18.3). The black hole itself is not a separate 3D point (it emits no light); masses \(m_2\) and orbits are in the inspector description until PlanetKit draws the compact object in system view.

The pack also lists **11** well-studied **X-ray binaries** within 5 kpc (Cyg X-1, V404 Cyg, A0620−00, MAXI J1820+070, …) using the **optical counterpart** as the Gaia star.

## Build

```bash
# Gaia table (once): fetched via ESA TAP → builds/BlackHoles/bh_two_body_orbit.csv
python3 tools/galaxy-pack/black_holes.py 2026.12.19 \
  -o builds/Library/packs/black-holes.gspack

scripts/release_library.sh builds/Library/packs/black-holes.gspack
# scripts/release_library.sh --publish …   # when ready to ship
```

## In the app

- Load **Stjärnbibliotek…** → *Svarta hål inom 5 kpc*.
- Inspector shows affiliation (vilande Gaia vs röntgen) and a Swedish description with mass and period.
- **Visa stjärnsystemet** opens the companion only (no forged exoplanets) until PlanetKit renders the BH ([PlanetKit #39](https://github.com/henriok/PlanetKit/issues/39)).

Affiliation colours: lilac = Gaia dormant, orange = X-ray.

## PlanetKit

Rendering proposal: shadow, optional accretion disk, weak lensing — tracked in the PlanetKit repository (see issue link above after publish).