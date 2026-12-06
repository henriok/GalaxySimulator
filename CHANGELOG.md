# Changelog

All notable changes to this project. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.3.2] - 2026-12-06 (5)

### Added
- Dense spheres of real Gaia stars, 50 light-years in radius, around the Koinon homeworlds Niva (with Ak'dor), Selyx 3, Vitas, Torum's star, Herisson's star, Karga Vagga and Tal'Ashan: about 11,000 new stars, in the same spirit as the dense neighbourhood around the Sun.
- The distances of these stars are uncertain by tens to hundreds of light-years; the information panel shows the layer "homeworld_neighbourhood" and the distance quality.

## [0.3.1] - 2026-12-06 (4)

### Added
- Stars visible to the naked eye from the Koinon homeworlds Niva, Tal'Ashan and Karga Vagga, in the same way as the stars visible from Earth: about 6,100 new real Gaia stars, including bright stars beyond 3000 light-years and fainter stars close to the homeworlds.
- The information panel shows "Synlig från" with each world the star is visible from and how bright it appears there.

## [0.3.0] - 2026-12-06 (3)

### Changed
- New star catalog based on Gaia DR4 and the Gaia Catalogue of Nearby Stars: every detected star within 100 parsecs (about 326 light-years), including faint red dwarfs and resolved binary components shown as separate stars.
- Beyond 100 parsecs, out to about 3000 light-years, the map shows only intrinsically bright stars with reliable distances, corrected for interstellar dust, so the Milky Way background is filled without millions of faint stars.
- Distances use the official DR4 parallax bias correction; the information panel shows which layer and distance method each star comes from.
- Bright stars that Gaia cannot measure (Sirius, Canopus, Rigel, Deneb, Betelgeuse, Polaris and others) stay in the map from reviewed literature data, so constellations are complete.
- About 533,000 stars in total (previously about 118,000).

## [0.2.0] - 2026-12-06 (2)

### Added
- Nebulae within 2000 light-years as a separate layer with its own toggle: emission and reflection nebulae, dark clouds, planetary nebulae and supernova remnants, each with its own colours.
- Nebulae are drawn at their physical size in light-years as 3D volumes; planetary nebulae and supernova remnants are spherical shells that look like rings from every direction, and dark clouds dim the stars behind them.
- Per-type filters and a brightness slider for the nebula layer.
- Nebula search, labels, hover card, information panel (type, distance, size, sources) and fly-to, working the same way as for stars.

## [0.1.0] - 2026-12-05 (1) (approximate)

### Added
- Native Mac app with Metal star rendering, search, filters, labels, hover card and information panel.

[Unreleased]: https://github.com/henriok/GalaxySimulator/compare/v0.3.1...HEAD
[0.3.1]: https://github.com/henriok/GalaxySimulator/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/henriok/GalaxySimulator/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/henriok/GalaxySimulator/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/henriok/GalaxySimulator/releases/tag/v0.1.0
