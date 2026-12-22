# Planet systems

Every host in the NASA Exoplanet Archive (`pscomppars`, any distance) that links to a catalog star gets
its known planets: 1,120 systems with 1,642 planets (2026-12-22, public catalog). The 100 best-scoring are
`featured`: named in the map and built at launch; the others are built when their system is opened.

## Why the catalog limits the Kepler field
The archive lists about 4,900 host stars, a third of them in the Kepler field (Cygnus/Lyra, 100-1000 pc).
The app's catalog keeps few faint distant stars, so about 3,760 hosts have no catalog star and stay out;
most linked systems lie within 100 pc (1,071), and only 62 are Kepler/K2. Rings mark every linked host.

## Score (`scripts/build_exoplanets.py`)
| Criterion | Points |
|---|---|
| Temperate rocky planet (0.2-2 x Earth insolation; radius <= 1.8 Earth, or mass <= 6 Earth without radius) | +6 |
| Otherwise a temperate planet | +3 |
| Three or more planets | +1, +0.5 per extra planet |
| Directly imaged planet | +2 |
| Host visible to the naked eye from Earth (V <= 6.5) | +2 |
| Nearness | +4 x exp(-d / 15 pc) |

Featured (2026-12-22): the same 100 systems as before, 252 planets. Top: TRAPPIST-1, GJ 667 C, GJ 1061,
Teegarden's Star, Wolf 1061, L 98-59, Proxima Centauri, Ross 128, HD 20794, tau Ceti.

## Linking
Hosts link to catalog stars by exact designation (Gaia DR3, then HIP, HD, host name; whitespace and
case normalised). A link is rejected if the catalog star is more than 2 arcmin from the archive position
(largest accepted: 1.1 arcmin, high proper motion). Distances come from the catalog (Gaia), not the
archive, because a few archive values are compiled from older sources (GJ 273: archive 5.92 pc,
Gaia 3.79 pc); the archive value is kept as `archive_distance_ly`.

Refresh: `python3 scripts/build_exoplanets.py --refresh`.
