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

## Description, not texture

No planet uses an image of its surface. Jorden is a deliberately coarse "passing spaceship survey" with about 12 continents built from 50 or so soft blobs, 7 mountain ranges as polylines, 12 biome regions and ice caps. It is written from memory as rough coordinates, not traced from a map. Geography comes from:

* `TerrainModel` (`PlanetTerrain.swift`): height = blob union with smooth falloff + fBm value noise (seeded) + ridge noise along the range polylines + craters. A coastline noise term keeps the blob outlines from looking circular.
* `buildPlanetMesh` (`PlanetMesh.swift`): an icosphere (subdivision 6 in orbit, 7 close up), displaced by the height and coloured per vertex by height, latitude and biome (ocean depth, beaches, lowland, forest, desert, tundra, mountains, snow, ice). The work runs in parallel on background threads and is cached per planet (`PlanetMeshCache`).
* `Worlds.metal`: lighting (diffuse, terminator, ocean specular, night side), a cloud shell from procedural shader noise, atmosphere rim scattering, procedural gas-giant bands and storms, ring ringlets and gaps, and analytic shadows (the planet shadow on the rings, the ring shadow on the planet, moon and planet sphere shadows). Procedural noise in a shader is a function, not a texture.

## Scale ("ej skalenligt")

`SchematicScale`: the orbital radius is `3 + 4·log2(1 + a/a_innermost)` star radii, and the planet radius is `0.32·R⊕^0.36`. The order and the contrast survive, the empty space does not. The system view says so in its footer.

## Surface sky

`horizonMatrix` builds ICRS → local (east, up, north) from the planet's pole (Jorden: dec +90, so Polaris sits at the observer's latitude), the spin angle `2π·t/rotation_hours`, and the observer's latitude and longitude. The star's direction comes from the schematic orbit position. Its altitude drives `daylightFactor` (−18° to +6°), which sets the sky colour (zenith and horizon from the atmosphere colour, twilight glow, Mie glow around the star) and `skyMagnitudeLimit` (6.5 mag at night, the Moon and planets only by day). Catalog stars (`RenderStar`) are drawn from their directions relative to the host star, with apparent magnitudes from that star, extinction near the horizon and slight twinkle. A faint procedural Milky Way band follows the galactic plane.

## Testing

* `scripts/test_validate_systems.py`: schema validator.
* `mac/SmokeTests/main.swift` → `worldSmoke`: decoding (Solen, eight planets, Saturnus' rings), deterministic terrain (Siberia is land, the Pacific is ocean, 50–85 % ocean), mesh indices, the lat/lon round trip, Polaris' altitude from Göteborg at several spin angles, the Kepler perihelion, launch-argument parsing, determinism of the generated systems, and that all world shaders compile.
* Screenshots: `-GSInitialView system:sol | planet:sol/earth | surface:sol/earth` (and `-GSInitialDays 0.5` to shift the clock) open a level directly. See `builds/views-*-v090.png`.
