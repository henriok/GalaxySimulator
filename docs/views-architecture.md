# Views: galaxy, star system, planet, surface

The app has four nested views that you move between with zoom transitions instead of hard cuts:

| Level | Breadcrumb | Renderer | Enter | Leave |
|---|---|---|---|---|
| Galaxy | `Galax` | `StarRenderer` (`MetalView.swift`, unchanged) | start of the app | – |
| Star system | `Galax › Solsystemet` | `WorldRenderer.drawSystem` | double-click a star with a system, "Visa stjärnsystemet" in the star panel, ⇧⌘S for Solsystemet | Esc, ⌘↑, scroll out past the limit, the breadcrumb |
| Planet | `… › Jorden` | `WorldRenderer.drawPlanet` | click a planet → "Zooma in till <planet>", or double-click it | same |
| Surface | `… › Jorden › Ytan` | `WorldRenderer.drawSurface` | double-click a point on the globe, or "Stå på ytan" (lands on the point facing the camera) | same |

`WorldState` (`@Observable`, owned by `AppModel.world`) holds the level, the camera, the simulation clock (`days`, `speed`, `paused`), the observer on the surface and the transition state. `WorldScene` (an `MTKView`) sits on top of the galaxy `MetalScene` in `ContentView`. While a world level is shown, the galaxy view stops drawing (`active` binding), so the world views do not cost anything in the galaxy, and vice versa.

## Transitions ("steglöst")

`WorldState.go(to:app:)` runs one transition at a time in three stages:

1. **Outgoing zoom.** Going deeper, the outgoing camera flies towards the clicked object. Galaxy → system uses `AppModel`'s existing galaxy fly-to on the star. Going up, the outgoing camera pulls back.
2. **Cross-fade.** A black veil (`WorldState.fade`) rises over about 0.3 s and the renderer switches underneath it.
3. **Incoming settle.** The incoming camera starts from a matching close-up: the star tiny in the middle when coming from the galaxy, the globe filling the screen when coming down from orbit, or the sky straight above when landing. It then eases out to its rest pose while the veil drops.

Scrolling out past a camera's `maxRadius` (or past the widest field of view on the surface) goes up one level. Scrolling in past `minRadius` on a selected planet goes down one level.

## Data: `data/systems/*.json` (schema_version 1)

There is one file per described system. `scripts/build_mac.sh` and `scripts/test_mac.sh` copy the files into `mac/Catalog/systems/`, which is bundled with the rest of `mac/Catalog`. `scripts/validate_systems.py` checks the schema (and has unit tests).

```json
{ "schema_version": 1, "id": "sol", "name": "Solsystemet",
  "star": { "name": "Solen", "render_index": 0, "spectral_class": "G2V", "teff_k": 5772,
            "radius_solar": 1, "luminosity_solar": 1, "color": [1, 0.93, 0.82] },
  "planets": [ { "id": "earth", "name": "Jorden", "type": "rocky",
      "semi_major_axis_au": 1, "eccentricity": 0.017, "inclination_deg": 0, "period_days": 365.25,
      "radius_earth": 1, "mass_earth": 1, "axial_tilt_deg": 23.44, "rotation_hours": 23.934,
      "north_pole": { "ra_deg": 0, "dec_deg": 90 },
      "atmosphere": { "color": [0.35, 0.6, 1], "thickness": 0.6, "cloud_cover": 0.55 },
      "moons": [ { "name": "Månen", "radius_km": 1737, "distance_km": 384400 } ],
      "surface": { "seed": 42, "sea_level": 0, "roughness": 0.35, "craters": 0,
                   "ice_caps": { "lat": 68, "note": "…" },
                   "continents": [ { "name": "Eurasien", "elevation": 0.35, "blobs": [[52, 15, 14], …], "note": "…" } ],
                   "ranges": [ { "name": "Himalaya", "points": [[28, 75], [29, 95]], "height": 1, "width_deg": 4, "note": "…" } ],
                   "regions": [ { "name": "Sahara", "biome": "desert", "lat": 23, "lon": 12, "extent_deg": 16 } ] } } ] }
```

* `type` is `rocky`, `gas_giant`, `ice_giant` or `dwarf`. Gas and ice giants use `bands` (count, colours, turbulence, `storms` with lat/lon/size/colour/note) instead of `surface`. `rings` gives inner and outer radii in planet radii, colour, opacity and gaps.
* `blobs` are `[lat, lon, radius_deg]`. A continent is a union of soft blobs. A negative `elevation` carves basins and inland seas (Medelhavet, Hudson Bay).
* Every feature can carry a Swedish `note`. The planet panel shows these under "Rymdskeppets kartläggning".
* `render_index` ties the system to a catalog star, so double-clicking that star in the galaxy opens it.

### Generated systems

For the 100 curated exoplanet hosts (`data/exoplanets/systems.json`), `StarSystem.generated` (`GeneratedSystems.swift`) builds a schematic system from the archive values: semi-major axis, period, radius or mass, and equilibrium temperature. Everything the archive lacks (bands, atmosphere, a rough surface) is drawn from a SplitMix64 generator seeded by a stable hash of the planet name, so every host looks the same on every launch. A hand-written file in `data/systems/` with the same `render_index` replaces the generated system.

PlanetKit draws every planet with a FAB code (planet view, and summary maps in the system view). The app never builds a `PlanetSpec` itself: `RenderContractBridge` turns each planet into PlanetKit's `BodyFacts` and calls `RenderContract.spec` (PlanetKit 0.6.0, henriok/PlanetKit#18), so Galaxy Simulator, PlanetGen and PlanetKit render the same body the same way. Seeds are `PlanetSeed.derive(starId: <catalog id>, bodyId: <planet id>)` (Solen's id is `sun`), or PlanetForge's seed for forged planets. Bodies in PlanetKit's catalogue (Solsystemet) keep the catalogue's radius, tilt and rings. Axial tilt follows PlanetKit's convention (+tilt about the orbit-frame z axis) in the app's own frames too. Forged systems and the curated exoplanets' FAB codes come from PlanetKit's `PlanetForge` (moved there from this repository, output unchanged). The smoke tests check Solsystemet against PlanetKit's golden fixtures (`render-contract.json`); the package tests check the fixtures and the forge rules. `-GSBuiltInPlanets YES` switches back to the built-in renderer.

## Description, not texture

No planet uses an image of its surface. Jorden is a deliberately coarse "passing spaceship survey" with about 12 continents built from 50 or so soft blobs, 7 mountain ranges as polylines, 12 biome regions and ice caps. It is written from memory as rough coordinates, not traced from a map. Geography comes from:

* `TerrainModel` (`PlanetTerrain.swift`): height = blob union with smooth falloff + fBm value noise (seeded) + ridge noise along the range polylines + craters. A coastline noise term keeps the blob outlines from looking circular.
* `buildPlanetMesh` (`PlanetMesh.swift`): an icosphere (subdivision 6 in orbit, 7 close up), displaced by the height and coloured per vertex by height, latitude and biome (ocean depth, beaches, lowland, forest, desert, tundra, mountains, snow, ice). The work runs in parallel on background threads and is cached per planet (`PlanetMeshCache`).
* `Worlds.metal`: lighting (diffuse, terminator, ocean specular, night side), a cloud shell from procedural shader noise, atmosphere rim scattering, procedural gas-giant bands and storms, ring ringlets and gaps, and analytic shadows (the planet shadow on the rings, the ring shadow on the planet, moon and planet sphere shadows). Procedural noise in a shader is a function, not a texture.

## Scale ("ej skalenligt")

`SchematicScale`: the orbital radius is `3 + 4·log2(1 + a/a_innermost)` star radii, and the planet radius is `0.32·R⊕^0.36`. The order and the contrast survive, the empty space does not. The system view says so in its footer.

## Surface sky

`horizonMatrix` builds ICRS → local (east, up, north) from the planet's pole (Jorden: dec +90, so Polaris sits at the observer's latitude), the spin angle `2π·t/rotation_hours`, and the observer's latitude and longitude. The star's direction comes from the schematic orbit position. Its altitude drives `daylightFactor` (−18° to +6°), which sets the sky colour (zenith and horizon from the atmosphere colour, twilight glow, Mie glow around the star) and `skyMagnitudeLimit` (6.5 mag at night, the Moon and planets only by day). Catalog stars (`RenderStar`) are drawn from their directions as seen from the system's position, with apparent magnitudes from there (see "Sky from any position"), extinction near the horizon and slight twinkle. Stars behind the sun disc are hidden. A faint procedural Milky Way band follows the galactic plane, with its centre computed from the system position.

## Star physics (`StarPhysics.swift`)

The host star of every system gets real parameters. Solen is fixed (5772 K, 1 R☉, 1 L☉). For catalog hosts `StellarParameters.derive` reads `temperature_k`, `spectral_class`, `luminosity_solar`, `mass_solar` and the absolute magnitude from `metadata.sqlite` and derives the radius with Stefan–Boltzmann, `R/R☉ = √L · (5772/Teff)²`, clamped to 0.08–1500 R☉. Missing Teff falls back to the spectral class, and missing L to a main-sequence relation. Catalog luminosities come from Gaia G without a bolometric correction, so for cool dwarfs (Teff < 3900 K, dwarf class) the radius comes from a Teff calibration (Pecaut & Mamajek 2013) and L is recomputed as `R²·(Teff/5772)⁴`. TRAPPIST-1 gets 0.114 R☉ and 5.5·10⁻⁴ L☉, not the G-band 7.5·10⁻⁵ L☉. Generated equilibrium temperatures use this L.

* Colour: `blackbodyColor(teffK:)` (Tanner Helland fit, linear RGB), used for the corona, the planet light and the sun disc.
* Angular radius in the surface view: `θ = atan(R·0.00465047 AU / a)`. That gives Solen from Jorden 0.533° in diameter and TRAPPIST-1 from e 2.06°.
* Light: insolation `S = L/a²` scales the light intensity in the planet view, plus daylight brightness and sky colour in the surface view. A red dwarf gives a redder, dimmer day.
* System view: the star stays schematic but its size scales as `R^0.25` relative to Solen and it takes its blackbody colour.

## Sky from any position (`WorldSky.swift`)

`StarSystem.originLy` (a position in ly, galactocentric catalog frame) replaces the render index as the sky origin. For every catalog star with an absolute magnitude, `skyStars` computes the direction from the origin and `m = M_G0 + 5·log10(d/10 pc)`, the same extinction-free formula as the focus point. It cuts off at about 7 mag. Solen (M = 4.83) is added when the origin is more than 0.01 ly away, and the host star itself is excluded. Fictional Koïnon stars come from `koinon.json` (render index encoded as `-1 - i`). Directions are mapped into the world frame (`eclipticFrame` for every system), so the system, planet and surface views share one sky. `galacticDirections` gives the Milky Way band its centre from the origin (`GC − origin`, GC at 8178 pc toward l = b = 0) and the galactic north pole.

* Nebulae: `skyNebulae` gives direction and angular radius `atan(r/d)` from the origin. They are drawn as additive billboards (`skyNebulaVertex/Fragment`) with a shape per type, or darkening for dark nebulae, and they follow the galaxy view's nebula toggle and filter. In the surface view they only show at night.
* Labels and clicks: `SkyProjection` projects directions through the rotation-only view-projection. `pickSky` picks the closest star within a few points, weighted by brightness, or a nebula under the cursor. `skyLabels` places non-overlapping names (common names, m ≤ 3.5, plus Koïnon stars). The overlay has "Visa stjärnnamn", "Visa Koïnon-namn" and "Visa nebulosor". A click opens `SkyObjectCard` with class, distance from the system, apparent magnitude, distance from Solen, "Visa stjärnsystemet" and "Visa i galaxen".

## Systems for every star

`AppModel.ensureSystem(renderIndex:)` builds a system lazily when it is first requested. It uses a hand-written file, the exoplanet archive, or the star alone (`planets` empty, labelled "Inga kända planeter"). Planets are never invented. Koïnon stars linked to a catalog star use that star, and fictional ones (e.g. Niva) are built from `koinon.json` (`ensureSystem(koinon:)`). This works from the star panel, a double-click in the galaxy, ⇧⌘S, the sky card and the launch arguments `system:star:<index>` and `system:koinon:<id>`.

## Testing

* `scripts/test_validate_systems.py`: schema validator.
* `mac/SmokeTests/main.swift` → `worldSmoke`: decoding (Solen, eight planets, Saturnus' rings), deterministic terrain (Siberia is land, the Pacific is ocean, 50–85 % ocean), mesh indices, the lat/lon round trip, Polaris' altitude from Göteborg at several spin angles, the Kepler perihelion, launch-argument parsing, determinism of the generated systems, and that all world shaders compile.
* Screenshots: `-GSInitialView system:sol | planet:sol/earth | surface:sol/earth | system:star:<index> | system:koinon:<id>` (and `-GSInitialDays 0.5` to shift the clock, `-GSLookAtStar YES` to face the star in the surface view) open a level directly. `scripts/capture_view.sh` launches and captures the window. See `builds/views-*-v091.png`.
* `mac/SmokeTests/SkySmoke.swift`: the radius from L and Teff, Solen from Jorden at 0.533°, TRAPPIST-1 from e at 2.06°, a planetless star gives an empty system with the right Teff, Sirius at −1.46 from Solen, Solen at 0.48 from α Cen, Polaris near the north celestial pole, the galactic centre direction, the Niva system, and nebula angular size against distance.
