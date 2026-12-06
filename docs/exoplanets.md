# Planet systems

The map marks 100 curated planet systems, not every known exoplanet host.

## Why a curated selection
The NASA Exoplanet Archive lists about 4,800 host stars, but a third of them lie in the Kepler field
(Cygnus/Lyra, 100-1000 pc). Showing all of them would paint one patch of sky. Within 100 pc the sample
comes mostly from all-sky radial-velocity and TESS surveys (1,095 hosts, 64 of them Kepler/K2), so the
selection stays inside the 100 pc core and ranks by interest.

## Score (`scripts/build_exoplanets.py`)
| Criterion | Points |
|---|---|
| Temperate rocky planet (0.2-2 x Earth insolation; radius <= 1.8 Earth, or mass <= 6 Earth without radius) | +6 |
| Otherwise a temperate planet | +3 |
| Three or more planets | +1, +0.5 per extra planet |
| Directly imaged planet | +2 |
| Host visible to the naked eye from Earth (V <= 6.5) | +2 |
| Nearness | +4 x exp(-d / 15 pc) |

Result (2026-12-06): 100 systems, 252 planets, 5 Kepler/K2. Top: TRAPPIST-1, GJ 667 C, GJ 1061,
Teegarden's Star, Wolf 1061, L 98-59, Proxima Centauri, Ross 128, HD 20794, tau Ceti.

## Linking
Hosts link to catalog stars by exact designation (Gaia DR3, then HIP, HD, host name; whitespace and
case normalised). A link is rejected if the catalog star is more than 2 arcmin from the archive position
(largest accepted: 1.1 arcmin, high proper motion). Distances come from the catalog (Gaia), not the
archive, because a few archive values are compiled from older sources (GJ 273: archive 5.92 pc,
Gaia 3.79 pc); the archive value is kept as `archive_distance_ly`.

Refresh: `python3 scripts/build_exoplanets.py --refresh`.
