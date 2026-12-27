# Changelog

All notable changes to this project. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0] - 2026-12-28 (30)

### Known limitations
- Cold-start performance, the full accessibility audit, final English/provenance review, special-view quality comparisons and clean-user/Sparkle upgrade verification remain open. This release does not claim those checks are complete; see README and the tracked issues.

### Added
- Optional world-view performance overlay showing renderer and presented FPS, CPU time, peak GPU time and a 16.7 ms target. Automatic PlanetKit quality switches between balanced and battery after sustained load, with slower recovery to avoid oscillation.

### Fixed
- Development builds no longer show an installation prompt before the updater's development-location check, including Release profiling builds.

### Changed
- Updated PlanetKit to 1.0.0 with host-mode FPS accounting, including faster protoplanetary disk rendering, and migrated planet rendering to its unified quality setting, retaining balanced surface detail.

### Added
- Shared observation, model and invention labels in object panels, sky cards and Help. Archive planet data is distinguished from modeled surfaces, and invented planets are distinguished from their real host stars. Unknown catalogue sources and authored system files are not labeled as verified observations.
- Swedish and English language resources for menus, help text, astronomical object descriptions, dynamic information panels, catalogue download messages, public star-library descriptions and black-hole pack descriptions. Reviewed English terms keep constellation names and astronomical source labels accurate. Help screenshots can now be captured through macOS Launch Services. Localization is being completed ahead of 1.0; full visual verification and a final content review remain.

### Fixed
- Exporting a system opened from a `.planetsystem` file no longer drops things the app doesn't show, such as a moon's rotation and description, the star's pole, double-star bodies, or notes other apps saved in the file.

### Changed
- The star pack (`.gspack`) and system (`.planetsystem`) formats are documented in `docs/file-formats.md`, with sample files the tests must keep reading.

## [0.19.0] - 2026-12-26 (29)

### Added
- PlanetKit 0.28: new objects in the star close-up. Neutron stars and pulsars are ray-traced with light bending and sweeping beams (Vela, the Crab pulsar, SGR 1806−20, PSR J0437−4715, and PSR B1257+12 with its three pulsar planets). Close binaries are drawn on their Roche shapes with a mass-transfer stream (Algol, Spica, Sheliak, W UMa, AW UMa). Young stars show their planet-forming disks with gaps and jets (HL Tauri, TW Hydrae). Massive stars have their winds and dust envelopes (Betelgeuse, Antares, Rigel, Eta Carinae, WR 124, and WR 104 with its pinwheel). The gas around Eta Carinae, WR 124, the Crab pulsar and the central stars of the Ring, Helix, Cat's Eye and Butterfly nebulae and Cassiopeia A can be shown with "Visa gasen". The star panel explains each object.
- Comets in the Solar System: Halley, Hale–Bopp and a Kreutz sungrazer, with orbits and with ion and dust tails that grow near the Sun.
- A star pack, "Exotiska objekt" (16 stars), for the objects that no Gaia selection holds: the pulsars, Wolf–Rayet stars, Eta Carinae, HL Tau, TW Hya, W UMa and the nebulae's central stars.
- PlanetKit 0.29: Earth-like planets render faster from orbit, with no difference you can see up close. Ocean sun glint follows the wind, and clouds and cyclones move over the days. The nebula gas renders at a cheaper quality that looks almost the same.

### Fixed
- Close binaries (PlanetKit 0.29): the background stars no longer turn with the orbit. AW UMa lost its stray arcs. In β Lyrae the gas stream ends in a hot spot on the disk's rim. The light curve is computed in the background, so opening a close binary no longer stutters.
- System view: search hits are marked on the sky (rings, dashed below the visibility limit, and arrows at the edge for hits outside the view). Clicking a hit turns the camera towards it, where it used to leave for the galaxy view.
- System, planet and surface views: "Visa namn" (⌘L) shows the star names on the sky.

### Changed
- Development builds (`scripts/build_mac.sh`) use the public catalog like everyone else's copy, and remove an earlier pointer to the private Koinon catalog. `GALAXY_PRIVATE_CATALOG=1` opts back in.

## [0.18.1] - 2026-12-22 (28)

### Fixed
- Nebula descriptions, fact-checked: the Crab supernova of 1054 was recorded by Chinese and Japanese astronomers (not Arabic), and planetary nebulae come from stars of 1–8 solar masses, not only Sun-like ones. Notes on Antares, NGC 246, the Rosette, IC 4628 and HB9 no longer claim more than is known. Very large planetary nebulae no longer get an age of hundreds of thousands of years; the text says the size is unusual or uncertain instead. Names like "Pa 30" credit Dana Patchick only for his own Pa numbers.

## [0.18.0] - 2026-12-22 (27)

### Added
- Every known planet system whose star is in the catalog, not only 100: 1,120 systems with 1,642 planets from the NASA Exoplanet Archive, at any distance. Each host has a ring in the map; the 100 most interesting are still named there. Opening any of them shows its archive planets, where the app used to show the star alone.
- Invented star systems now get moons and belts. Gas and ice giants have a handful of major moons, up to five, never the full swarm of small ones. Their sizes come from a circumplanetary-disk mass budget of about 1/10,000 of the planet's mass, and they orbit outside the Roche zone and inside the stable part of the Hill sphere. Planets too close to their star keep no moons, since tides strip them. Rocky planets and dwarf planets sometimes have one large moon from a giant impact, like the Moon or Charon, and dwarf planets can also have small companions. Belts follow the snow line: an asteroid belt inside the first giant beyond it (with Kirkwood gaps), a Kuiper belt beyond the outermost planet, and dust disks around young A stars. Everything is seeded from the star, so a system looks the same every time, and its planets are unchanged.
- Every nebula has a description in its information panel and on its card in the system and planet skies. About 140 well-known nebulae (Orion, Hästhuvudet, Krabban, Helix, Kattögat, Cassiopeia A and more) have hand-written notes. The rest get a text built from their type, size, discovery catalogue and how long their light has travelled. The notes ship with the app and cover the nebula packs as well.
- Galaxy view: the magnitude slider has a notch at magnitude 6, the faintest stars the naked eye sees under a dark sky. The slider snaps there and the label says "blotta ögat".

### Fixed
- Search ranks a star whose designation matches exactly before its companions, so "del Cep" finds δ Cephei itself and not δ Cephei B. The Help page on variable stars now shows the cepheid.
- Help: the picture of Gaia BH3 is taken close up against the Milky Way, so the black hole's shadow and the lensed light around it are visible. A dormant black hole's system view also starts closer.

## [0.17.0] - 2026-12-22 (26)

### Added
- A Help window ("Hjälp > Galaxy Simulator-hjälp", ⌘?) with 17 illustrated pages on every view and object: galaxy, search and focus point, filters, nebulae, star packs and the library, star systems and habitable zones, planets and FAB codes, planet and surface views, star close-ups, variable stars, black holes, time, system files, shortcuts and data sources. `scripts/help_images.sh` re-renders its 18 screenshots from the public catalog and packs, and restores your own settings afterwards.
- Star systems as PlanetKit `.planetsystem` files, the format PlanetGen opens and edits (first part of #34). "Arkiv > Exportera stjärnsystem…" (⇧⌘E) saves the system shown, whether it is a survey, archive or invented system. Every planet keeps the look it has here, and moons are saved as their own bodies.
- "Arkiv > Öppna stjärnsystem…", or opening a `.planetsystem` file from Finder, installs the file in `~/Library/Application Support/Galaxy Simulator/Systems/` and shows the system. A file there replaces the app's own system for the same star. Everything about its bodies comes from the file: how they look, rotation, poles, descriptions and named geography.

### Changed
- Stars without a proper name are now shown by their best-known short designation instead of the Gaia DR4 number: proper/IAU name, then a star pack's own name, Bayer or Flamsteed (α Cen A, ο² Eri B, 61 Cyg B), HR, HD, HIP, GJ and other familiar catalogs, and only then Gaia DR4. Display only: generated systems, planets and star surfaces are still seeded by the catalog id and look exactly as before.
- Solsystemet is now a PlanetKit `.planetsystem` file (`data/systems/sol.planetsystem`), the same format PlanetGen edits, and the old JSON format is gone (#34). Planets now draw their surveyed look: the authored continents and ranges on Jorden, Mars, Venus and Pluto, Jupiter's and Saturn's own band colours and Saturn's ring colour. Orbits, periods and moons are unchanged.
- Archive and invented planets are now drawn with the look the app gives them: their generated continents, ice caps, atmosphere and band colours, the same as the surface view and the information panel show. Every planet draws from one stored PlanetKit spec, so an exported system opens in PlanetGen looking exactly as it does here.
- PlanetKit 0.18.2 (was 0.14.1): ice giants and Saturn no longer look like Jupiter. Giant storms now come from a shared list, and Pluto is brighter with its nitrogen heart. Earth-like planets seen from orbit draw about 10 % faster.
- `swift run --package-path mac system-convert <file.json>… --out <folder>` converts the old system files (`data/systems/*.json`) to `.planetsystem` using PlanetKit's `GalaxySimulatorLegacy`. Every converted file is checked to read back unchanged.

### Fixed
- The development build (`scripts/build_mac.sh`, Debug) no longer stutters for the first seconds of the system and planet views. It is now compiled with optimization, so PlanetKit builds Solsystemet's planet maps in about 0.2 s instead of 5 s. `GALAXY_UNOPTIMIZED=1` gives an unoptimized build for the debugger, and `GALAXY_LOG_FPS=1` also logs how long each planet map takes.

## [0.16.1] - 2026-12-20 (25)

### Fixed
- System view: with the habitable zone enabled, its planets are identified in the object list rather than with rings in the illustration.
- Moons can hide the star in the planet and surface views; the same occlusion rule applies to all displayed moons.
- Star close-up: the rendering explanation is in the help text instead of the information panel.
- Koïnon – handelsstråk och hemvärldar: restored the 1,668 stars missing from the original catalogue. All original star metadata, alternative names and rendering flags are preserved, including stars shared with the starter catalogue or Solgrannskapet; the separate Koïnon world chart is unchanged.

## [0.16.0] - 2026-12-20 (24)

### Added
- Pluto in Solsystemet: the dwarf planet on its real tilted, eccentric orbit, with Charon and the four small moons Styx, Nix, Kerberos and Hydra. PlanetKit renders it with the same seed as PlanetKit's Pluto–Charon sample and PlanetGen, and its surface has Sputnik Planitia (the heart), Cthulhu Macula and Tenzing Montes.
- Variable stars (PlanetKit 0.13): over 30 known variables pulsate or are eclipsed in the system view, among them Betelgeuse, Antares, Mira, δ Cephei, Polaris, η Aquilae, Algol, β Lyrae (Sheliak) and ε Aurigae. The star swells, shrinks and changes colour over its cycle; eclipsing binaries show their companion passing in front. The planets' light follows the star in the system, planet and surface views. The panel shows the kind, real period and amplitude, and a light curve with the current phase. One cycle takes 4–12 seconds, independent of the orbit clock.
- Asteroid belts and debris disks (PlanetKit 0.12): Solsystemet has the main belt with its Kirkwood gaps and the Kuiper belt; Vega, Fomalhaut, β Pictoris and ε Eridani have their observed disks. The particles move on Kepler orbits with the app's clock. "Visa bälten och stoftskivor" switches them off.
- Habitable zone: "Visa livszon" in the system view draws the zone where liquid water is possible (Kopparapu et al. 2014), warm to cool from the inner to the outer edge. Planets inside it get a green ring, and the planet panel says whether a planet is in the zone.
- Star close-up (PlanetKit 0.11): double-click the star in the system view, or "Zooma in till …" in its panel, to see its surface up close: granulation, sunspot groups in belts that follow the activity cycle, faculae, differential rotation, flares, prominences, chromosphere and corona. Hot stars have a smooth surface, giants a few huge convection cells, and red dwarfs frequent flares. Variable stars pulsate in step with the light curve in the panel, and eclipsing binaries show their companion. Drag to rotate, scroll down to the photosphere or out to go back.
- Star close-up styles (PlanetKit 0.14): "Filmisk" (default) with churning plasma, a burning limb, flame tongues riding in and out with the rotation and explosive flares; "Realistisk" keeps the physical telescope look. Prominences are now 3D loops anchored on the surface, glowing above the limb and dark filaments in front of the disc. The choice is remembered.
- System view: "Visa omloppsbanor" switches the orbit lines off.
- Search: "Utökad sökning (även avslagna paket)" also searches star packs that are loaded but switched off.

### Changed
- PlanetKit 0.14.1 (was 0.10.0). A star has the same colour in the system view and both close-up styles: G stars yellow-white, K orange, M red-orange, A/B white-blue.
- Search only looks in switched-on star packs, unless "Utökad sökning" is on.
- The nebula section in the sidebar, and "Visa nebulosor" in the sky views, only appear when a switched-on pack carries nebulae.
- Star library: Solen is in "Solgrannskapet – allt inom 100 pc", "Vintergatan ut till 5000 pc" and "Synligt för blotta ögat" (version 2026.12.20). Gaia cannot observe the Sun, so it was missing from packs built from Gaia alone.
- The world views' clock shows elapsed time from time index 0 ("0 år 0 mån 0 d 00:00") instead of a calendar date. The date was never a real one: the clock started at 1 January 2001 while the planets' starting positions are only approximate. A year is 365.25 days and a month a twelfth of a year.

### Fixed
- System view: eccentric orbits are compressed point by point instead of by their semi-major axis, so Pluto's orbit no longer cuts inside Uranus; it now only just dips inside Neptune's, as it really does.
- System view: orbit lines are computed once per system instead of every frame, which cuts the app's CPU use in Solsystemet by about two thirds.
- System view: no more choppy first seconds after opening a system. The hidden galaxy view no longer rebuilds its star buffer behind it, PlanetKit planets skip the terrain mesh their map replaces anyway, and planet maps are built one at a time at low priority.
- Galaxy view: moving the mouse over the galaxy with many star packs loaded no longer stalls the picture. Finding the star under the pointer is about five times faster and runs beside the drawing.

## [0.15.0] - 2026-12-20 (23)

### Added
- Black holes in the system view, rendered by PlanetKit 0.10: open the system for a star in the "Svarta hål inom 5 kpc" pack and the dark companion is drawn with computed gravitational lensing, shadow and photon ring. X-ray binaries (Cyg X-1, V404 Cyg, A0620−00 and others) have an accretion disk, brighter and bluer on the approaching side; tight low-mass systems show the donor star filling its Roche lobe and a gas stream. The visible star orbits the hole on its real eccentric orbit (Gaia BH3 e = 0.73), following the app's clock, and is lensed into arcs when it passes behind. The lensed background is the app's own sky from that system: Milky Way, nebulae and catalog stars, with star names and clicks as in other views. The disk and the companion can be switched off, and the panel shows the hole's mass, Schwarzschild radius, period and separation.

### Fixed
- Opening a view with many star packs loaded no longer freezes the app for minutes while nebula lighting is computed.

## [0.14.0] - 2026-12-19 (22)

### Added
- Star library: "Nebulosor ut till 5 kpc", 825 nebulae out to 16,300 light years, among them the Eagle and Omega nebulae, W3, NGC 7538 and hundreds of HII regions from the WISE catalogue (Anderson et al. 2014). It can be loaded together with the standard nebula pack; shared nebulae are shown once.
- Star packs can carry nebulae. Hiding a pack in the sidebar hides its nebulae too, and the library shows how many nebulae a pack has.

### Changed
- Nebulae no longer ship with the app. The standard set (226 nebulae within 4,500 light years) is the pack "Nebulosor" in the star library; without a nebula pack the nebula section points to the library.

## [0.13.0] - 2026-12-19 (21)

### Added
- Star library: a "Uppdatera" button (⌘R) fetches the list of star packs again, keeping the current list on screen while it loads. Reopening the window also fetches it again when the list is more than five minutes old.
- Star library: "Svarta hål inom 5 kpc", the 26 dormant black holes from Gaia DR4 (among them Gaia BH21, the closest known at about 650 light years, with a white dwarf companion) and 11 black-hole X-ray binaries such as Cygnus X-1 and V404 Cygni. Each system is shown as its visible companion star, with the black hole's mass, orbital period and companion type in the star panel; its system view shows no invented planets.
- Star library: "Koïnon – stjärnkartan", the Koïnon world as a downloadable star pack (356 stars). Solen, α Centauri A/B and Tau Ceti are the real catalogue stars and get their Koïnon affiliation, colony type and homeworld status in the star panel, without being drawn twice. Combine it with "Koïnon – handelsstråk och hemvärldar".
- Star packs can carry world-building fields (affiliation, colony type, homeworld, description) and affiliation colours, and can annotate a real catalogue star through `catalog_id` (galaxy-pack tool). Homeworlds are listed in the sidebar, labelled with "Visa världsnamn" (⇧⌘L) and used as extra centres for "Jämn täthet".

### Removed
- The "Tillägg…" Koïnon add-on, its own sidebar section and the separate Koïnon star layer. An installed add-on copy is removed on launch and the star library opens with a pointer to the Koïnon packs.

## [0.12.3] - 2026-12-19 (20)

### Added
- Star library: "Synligt för blotta ögat – ner till magnitud 6.5", every catalogued star brighter than magnitude 6.5 seen from Earth (11,481 stars). Bright stars that saturate Gaia, such as Acrux, Alioth, Dubhe and Mirfak, come from Hipparcos via HYG v4.1 (CC BY-SA 4.0), now credited in "Om data och källor".

## [0.12.2] - 2026-12-18 (19)

### Fixed
- With star packs loaded, an empty search box no longer lists (and marks with dashed rings) twenty arbitrary pack stars.

## [0.12.1] - 2026-12-18 (18)

### Added
- Started from outside the Applications folder (for example from Downloads), the app offers to move itself into /Applications and reopens from there (AppMoverKit 0.3.0). Automatic updates start only after that, and never from a disk image, a translocated or a read-only location; "Sök efter uppdateringar…" then explains why updates are unavailable.

## [0.12.0] - 2026-12-18 (17)

### Added
- Automatic app updates: the app checks for new versions once a day (it asks the first time) and "Sök efter uppdateringar…" in the app menu checks now. Updates are downloaded, checked against the release signature and installed with a restart.

### Changed
- PlanetKit 0.8.2: in the system view, moons and small bodies are sized relative to their planet, so Pluto, Charon and Pluto's small moons keep their size order and no longer overlap. Styx, Nix, Kerberos and Hydra are airless, cratered ice bodies instead of ocean worlds.

## [0.11.0] - 2026-12-17 (16)

### Added
- Star catalogue library: star packs are single `.gspack` files (SQLite, format in `tools/galaxy-pack/README.md`). "Stjärnbibliotek…" (⇧⌘B) lists the packs published on GitHub (`library-latest/library.json`) with description, star count, reach and size, downloads and verifies them, and loads several at once. Stars shared between packs (same Gaia DR4 source id or id) are drawn, listed and searched once; each loaded pack is a layer in the sidebar that can be switched off without losing stars that another visible layer also has. The star inspector shows which layers a star belongs to.
- Published packs: white dwarfs within 500 pc, everything within 100 pc, the Koïnon trade-route and homeworld slice, red dwarfs within 1000 pc, luminous giants to 5000 pc, a representative Milky Way sample to 5000 pc (about 1 million stars) and a three-star fictional example.
- `tools/galaxy-pack`: a standard-library Python tool to build packs from your own JSON/CSV stars (also fictional), from any Gaia DR4 ADQL selection (resumable download over ESA TAP), from recipes, or from a Galaxy Simulator catalogue; `info` and `verify` inspect packs. `scripts/release_library.sh` packs, archives and publishes the library.
- `.gspack` files have their own Finder icon, open the app on double-click or drop, and have a Quick Look preview (summary, spectral mix and a top-down star map).
- The Koïnon world is an optional add-on: "Tillägg…" in the app menu downloads the Koïnon pack (star chart, homeworlds, their nebulae and which stars are visible from the homeworlds, about 300 kB) from the `koinon-latest` release, and can update or remove it. Without it the app shows only the real sky, with Solen and the Solborna colonies; the Koïnon menu items and sidebar section appear only with the pack.
- `scripts/package_app.sh` builds and zips the public app and refuses when `scripts/check_public_bundle.sh` finds Koïnon content anywhere in the bundle (compiled code included). `scripts/release_koinon.sh` packages and publishes the pack.
- Surface view through PlanetKit for every planet with a FAB code: PlanetKit draws the ground under your feet, the air (blue day sky, twilight, haze towards the horizon) and the star's disc. The app's night sky (stars, Milky Way, nebulae, moons and planets) is drawn behind it in PlanetKit's camera, and PlanetKit dims it through the air. Which stars, moons and planets are visible follows PlanetKit's limiting magnitude for the star's altitude.
- You land where you looked from orbit, in PlanetKit's latitude/longitude, so the terrain under the camera is the terrain you stand on.

### Fixed
- The system, planet and surface views no longer stutter when star names are shown: the named stars of the sky are sorted once per sky, not on every redraw of the labels (which scanned the whole sky 20 times a second on the main thread).

### Added
- `GALAXY_LOG_FPS=1` also logs the world views' frame rate and longest frame gap.

### Changed
- Planets with a catalogue pole (Jorden towards Polaris) keep it in PlanetKit's planet and surface views: PlanetKit's world is turned about the ecliptic normal so its tilt points at the true pole, and the sky, the star and the moons follow.
- PlanetKit 0.7.0 (from 0.6.0): prograde orbits and correct J2000 positions for Sol in PlanetKit, the shared latitude/longitude convention, and the public surface-view API. The app's views are unchanged.
- PlanetKit 0.8.1 (from 0.7.0): planets and the star are rendered in HDR with bloom, so the star's glow is now PlanetKit's and a planet in front of the star also hides its glow (the app's own glow sprite is gone). Gas giants no longer get a bright spot at the poles.
- Solsystemet is `"Sol"` to PlanetKit, as in PlanetGen (PlanetKit no longer treats `"sun"` as Sol), so the Sol planets keep PlanetKit's catalogue look and seeds.
- The tests check PlanetKit's shared stellar model against its reference cases (`StellarFixtures`).

## [0.10.0] - 2026-12-15 (15)

### Added
- Planet view: the planet's moons and the star's glow are drawn with PlanetKit's planet. A moon behind the planet is covered by its surface and atmosphere, a moon in front is drawn whole.
- Surface view: the planet's own moons appear as discs at their true size and phase, and the other planets as points, when they are brighter than the sky allows (the Moon -12.7, Venus -4.5, Jupiter -2.6, Mars -2.0 at their brightest).
- Each world view (system, planet, surface) remembers its time speed and restores it when you come back.
- The app ships with a small starter catalog (11,738 stars: everything within 50 ly, every star visible to the naked eye, the named stars and the exoplanet hosts). The full catalog of 144,184 stars (58.5 MB) is downloaded from GitHub Releases. On first launch a sheet offers the download, and "Sök efter ny stjärnkatalog…" in the app menu checks for updates. Every download is checked for size and SHA-256 and has each file verified before it is installed.
- `scripts/release_catalog.sh` packages and publishes a catalog release (Apple Archive, `catalog-manifest.json`, the fixed `catalog-latest` release).
- `scripts/build_public_catalog.py` and `scripts/build_starter_catalog.py` build the public and the starter catalog from the full build.
- Every star without known planets now gets an invented but deterministic planetary system from PlanetKit's PlanetForge when you open it. Planets form from the star's temperature, mass and luminosity, and each one gets a FAB code (physical type, atmosphere, biology) and a look to match: oceans, continents, ice, desert, cloud bands and rings. The same star gives the same system on every machine. Life is rare: almost all planets are sterile, simple life is unusual, and complex biospheres are very rare. Managed biospheres (B:F) are never generated. The panels show the FAB code with each letter explained and mark the system as made up.
- Stars with confirmed exoplanets that are not among the app's 100 systems never get invented planets. `data/exoplanets/systems.json` now lists every linked host (`known_hosts`, 1,068 stars).
- "Om data och källor" in the app menu (and the "Källor" link in the sidebar) shows the licences and the attributions for Gaia, NASA Exoplanet Archive, SIMBAD and VizieR.
- An interrupted catalog download (cancelled, or the network dropped) continues where it stopped next time, instead of starting over. `scripts/check_catalog_download.sh` tests this against the published catalog.
- Launch arguments `planet:star:<index>/<planet>` and `surface:star:<index>/<planet>` open forged planets directly.
- Forged planets are now drawn by PlanetKit in the planet view: real terrain from plate tectonics, erosion, climate and biomes, with clouds, haze and atmosphere from the FAB code and seed. The star's colour, brightness and size on the sky come from the system. The app's own sky (stars, nebulae, the Milky Way) stays behind the planet. Solsystemet and the known exoplanets still use the built-in renderer. `defaults write se.wannheden.galaxysimulator GSBuiltInPlanets -bool YES` switches back to the built-in renderer.

### Changed
- PlanetKit 0.6.0. The app no longer builds planet specs itself: every planet goes through PlanetKit's shared render contract, so Galaxy Simulator, PlanetGen and PlanetKit render the same planet identically. The tests check Solsystemet against PlanetKit's reference values.
- The system generator (SystemForge) now lives in PlanetKit as PlanetForge, with identical output: every star keeps its planets.
- Axial tilt uses PlanetKit's direction in every view, so poles and seasons match PlanetKit and PlanetGen.
- The public catalog and repository leave out the private Koïnon world-building data: homeworld skies, bubbles, trade corridors, the sphere around Niva and the brightness seen from the homeworlds. Only Solen and the Solborna colonies (α Centauri A/B, Tau Ceti) remain. That data now lives in the private `Koinon-data` repository, and the app reads it when that repository is present.
- Koïnon links, planet hosts and system files now find their star by catalog id rather than render index, so they work with every catalog build.
- The sidebar says Gaia DR4 (it said DR3).

## [0.9.1] - 2026-12-09 (14)

### Added
- "Visa stjärnsystemet" now works for every star, including stars without known planets. These open as just the star, labelled "Inga kända planeter", and no planets are invented. Systems are built when you open them. This works from the star panel, a double-click in the galaxy, ⇧⌘S and Koïnon stars. Fictional Koïnon stars such as Niva get a system built from `koinon.json`.
- Star names in the sky of the system, planet and surface views: "Visa stjärnnamn" and "Visa Koïnon-namn" in the world overlay. Names don't overlap.
- Click a star in the sky to open a card with its name, spectral class, distance from the system, apparent magnitude from there, distance from Solen, "Visa stjärnsystemet" and "Visa i galaxen". Hovering highlights the star. Nebulae can also be clicked.
- Nebulae in the system and planet views, and in the surface sky at night, with the right direction and apparent size as seen from the system ("Visa nebulosor"). They follow the galaxy view's nebula filter.
- Launch arguments `system:star:<index>`, `system:koinon:<id>` and `-GSLookAtStar`, plus `scripts/capture_view.sh` for screenshots.

### Changed
- The host star gets its real spectral class, temperature, luminosity, radius and blackbody colour from the catalog. Generated systems no longer use 5000 K and 1 R☉. Cool dwarfs get their radius from a calibration because Gaia G misses most of their light. Equilibrium temperatures use the real luminosity.
- The star's size in the surface sky is physical: Solen from Jorden is 0.53°, and TRAPPIST-1 from planet e is 2.1°. The colour and brightness of daylight follow the star's temperature and the insolation, so a red dwarf gives a redder, dimmer day. In the planet view the light follows the same rules, and the star is drawn at its true angular size with a glow. In the system view the star has the right colour and a relative size.
- The starry sky in every world view is computed from the system's position. Apparent magnitudes use `M + 5·log10(d/10 pc)` for every catalog star with an absolute magnitude, the same formula as the focus point. Solen (M = 4.83) shows in other systems' skies, and the host star is left out of its own. The Milky Way band points to the galactic centre as seen from the system.

### Fixed
- The angular size of the star in the surface view was `0.0047·R/√a` and is now `atan(R·0.00465 AU/a)`.
- Typo "mininepunus" → "mini-Neptunus".
## [0.9.0] - 2026-12-09 (13)

### Added
- Four nested views with smooth zoom transitions: Galax › stjärnsystem › planet › Ytan. Double-click a star that has a system (or choose "Visa stjärnsystemet" in the star panel, ⇧⌘S for Solsystemet). Click or double-click a planet to zoom in, then double-click a point on the globe (or choose "Stå på ytan") to stand there. Esc, ⌘↑, scrolling out or the breadcrumb goes back up one level.
- Star system view: the star with a glowing corona, the planets on animated elliptical orbits with orbit lines, moons, names, and controls for time speed (1 min/s to 1 år/s). Distances are logarithmically compressed and sizes greatly enlarged, and the view is labelled "Ej skalenligt". Click a planet for a Swedish info panel.
- Planet view in 3D with no textures. Geography is built from a description, a "rymdskeppets kartläggning" with continents as soft blobs, mountain ranges as polylines, biome regions, ice caps and craters, plus seeded noise, all shaded and lit in Metal. It has a cloud shell, an atmosphere rim, an ocean glint, a night side, gas giants with procedural bands and storms (Stora röda fläcken), and Saturnus' rings with the planet's shadow on them.
- Surface view: stand on the planet (Jorden: Göteborg by default) and look at the real catalog stars from that system, with apparent magnitudes from its star. The sky turns from day through twilight to night with the star's altitude, the planet turns with its axial tilt (Jordens pole at dec +90), and a faint Milky Way is shown. Drag to look around, scroll to change the field of view, and the compass and the Sun's altitude are shown.
- `data/systems/sol.json`: Solen and Merkurius–Neptunus with the Moon and major moons. Jorden is a coarse narrative survey with Swedish notes per feature. `scripts/validate_systems.py` checks the schema.
- Schematic systems generated automatically for the 100 exoplanet hosts (e.g. TRAPPIST-1), deterministic from the archive values.
- Hidden launch arguments `-GSInitialView system:sol | planet:sol/earth | surface:sol/earth` and `-GSInitialDays` for screenshots and tests. See `docs/views-architecture.md`.

## [0.8.0] - 2026-12-07 (12)

### Added
- Trade corridors, a new star layer: diffuse trade lanes Sun–Niva, Karga Vagga–Niva and Tal'Ashan–Niva, and a narrower, less established lane Karga Vagga–Sun. Each lane is densest along its axis and fades softly and raggedly outward (no tube, no hard edge), and its width swells and narrows along the way. About 83,600 new stars, including red dwarfs along the lanes. Lanes are defined as data in `scripts/corridors.py`.
- A 1,000 pc sphere of bright stars around Niva, built the same way as around the Sun: full to 600 pc from Niva, fading out to 1,400 pc. About 50,000 more bright background stars.

### Changed
- The faint stars around Earth are removed from the catalog: the "Jämn täthet" rule at 30 ly is now built in (about 308,000 faint dwarfs between 30 and 326 ly removed). Everything within 30 ly, named stars, naked-eye stars, all exoplanet hosts, Koïnon stars and the stars of the trade corridors are kept. The catalog has about 364,000 stars (was 538,000).
- "Jämn täthet" is now "Jämn täthet (extra gles kärna)" with a 0–30 ly slider; smaller values thin the core further. Turning it off no longer brings back the removed stars.

## [0.7.0] - 2026-12-06 (11)

### Added
- A focus point. "Flyg till stjärnan" (also for Koïnon stars and from search) makes that star the focus point, shown in the sidebar as "Fokuspunkt: <name>" with a "Fokus på Solen" button; "Återställ kamera" also returns the focus to the Sun.
- With a focus other than the Sun, the information panels and hover cards for stars, Koïnon stars and nebulae show "Avstånd från <focus>" in orange, and the distance from the Sun stays as a separate row.
- Stars and Koïnon stars show "Synlighet från <focus>": the apparent magnitude from the focus point and whether it is visible to the naked eye (6.5 mag or brighter). It uses the same formula as the homeworld skies, M_G0 + 5 log10(d/10 pc), without extinction along the focus line; the Sun uses M = 4.83. The focus star itself is marked "Fokuspunkt".
- The "Jordsynlighet" switch becomes "Synlighet från <focus>" and dims the stars as seen from the focus point.

### Fixed
- The Sun is treated as a Koïnon homeworld everywhere: it gets its Koïnon homeworld label at the catalog Sun (no duplicate marker), its hover card shows the Koïnon affiliation, Koïnon search marks it, and "Närmaste hemvärld" for nebulae now considers all nine homeworlds, the Sun included (previously only Niva and Tal'Ashan).
- "Solen" and "Jorden" are always written with a capital letter in the app ("från Solen", "Magnitud från Jorden", "Jordens instrålning").

## [0.6.2] - 2026-12-06 (10)

### Fixed
- The strange hard edge just beyond Tal'Ashan is gone. The stars that are bright enough to see with the naked eye from Niva, Tal'Ashan and Karga Vagga were never fetched beyond about 4,600 light-years from the Sun, because of an error in the query, so the sky of Tal'Ashan stopped in a wall about 1,300 light-years behind it. They are now all there: about 19,400 naked-eye stars from Tal'Ashan (was 12,000), 19,100 from Niva and 16,500 from Karga Vagga.
- The field of bright background stars now surrounds every homeworld, not only the Sun, and fades out smoothly up to about 2,600 light-years from the nearest homeworld, so the horizon reaches further behind Tal'Ashan without a sharp edge. The catalog grows to about 538,000 stars.

### Added
- The nebula layer now reaches much further: all nebulae with a published distance within 4,500 light-years of the Sun, within 2,000 light-years of Niva and within 3,500 light-years of Tal'Ashan (Karga Vagga lies inside the Sun's sphere). It grows from 82 to 254 nebulae: 35 emission and 12 reflection nebulae, 21 dark clouds, 159 planetary nebulae and 27 supernova remnants.
- The big star-forming regions of the Sagittarius arm around Tal'Ashan, at their real size in light-years: the Lagoon (M8), Trifid (M20), Omega (M17) and Eagle (M16) nebulae, the Cat's Paw (NGC 6334), the Lobster (NGC 6357), the Prawn (IC 4628), NGC 6188 and Sh 2-54, plus the Rosette, the Cone, the Elephant's Trunk and the dark clouds Vela C, Circinus, Norma, Ara, LDN 291 and M17 SW.
- More supernova remnants with measured distances (Ranasinghe & Leahy 2022), such as the Cygnus Loop, S147, W28, RCW 114, the Monoceros Nebula and RX J1713.7-3946, and Sharpless HII regions with spectrophotometric distances (Foster & Brunt 2015).
- The nebula information panel shows the nearest homeworld (Niva or Tal'Ashan) and the distance to it.

### Changed
- Nebulae outside the view, or smaller than about a pixel on screen, are no longer raymarched, so the larger catalog costs no frame rate. A selected nebula is always drawn.
- Planetary nebulae farther than 2,000 light-years are only included when their distance is known to within about ±20 %.

## [0.6.1] - 2026-12-06 (9)

### Changed
- The large sphere of bright background stars around the Sun no longer ends in a sharp edge about 3,000 light-years out. From about 2,000 light-years (600 parsecs) outwards the stars thin out gradually and fade away by about 4,600 light-years (1,400 parsecs). The fainter stars go first, and a random share of every brightness is dropped too, so the outskirts look like the rest of the field rather than only giants. Named stars and every star that is visible to the naked eye from Earth or a Koïnon homeworld are always kept. The catalog shrinks to about 522,000 stars, the app gets a little smaller, and it loads slightly faster.

## [0.6.0] - 2026-12-06 (8)

### Changed
- The star bubbles around the Koïnon homeworlds are now as large as the Sun's: every star Gaia measures stays within 30 light-years of a homeworld, and the bubble fades out to 100 parsecs (326 light-years), exactly like the thinned core around the Sun. About 54,000 stars in total (was 10,400); the catalog grows to about 593,000 stars.
- "Jämn täthet" now also thins the homeworld bubbles with the same rule and radius slider as the Sun's core, so all bubbles look alike. With the switch off, the Sun's core shows every star out to 100 parsecs while the homeworld bubbles keep their built-in 30 light-year profile (Gaia cannot see the faintest stars at their distance anyway).

## [0.5.0] - 2026-12-06 (7)

### Changed
- The star bubbles around the Koïnon homeworlds are no longer hard 50 light-year spheres. Like the thinned core around the Sun, they are densest at each homeworld and fade smoothly outwards over 150 light-years into the ordinary bright background stars, without a visible edge. All stars Gaia measures stay within 20 light-years; further out only increasingly bright stars remain. Overlapping bubbles (Niva, Ak'dor, Selyx 3, Vitas, Torum's star and Herisson's star) merge into one region. About 10,400 stars in total.

### Added
- "Visa Koïnon-namn" in the Koïnon section of the sidebar (⇧⌘L): shows the Koïnon names independently of "Visa namn", so they can appear without every other star and nebula name. Turning off the Koïnon layer still hides its names.
## [0.4.0] - 2026-12-06 (6)

### Added
- Koïnon layer with its own toggle (⇧⌘K): the 356 stars of the Koïnon world-building chart placed in the real map, with labels tinted by affiliation, bold homeworlds, hover card, information panel and search by name, affiliation or colony type.
- The nine species homeworlds are listed in the sidebar and fly-to with one click.
- The Sun, α Centauri A and B and Tau Ceti are the real catalog stars, not duplicates; their information panel shows the Koïnon details too.
- Search hits are marked in the map before you click: rings where they are, arrows at the edge for hits outside the view, dashed when filters hide the star; the hit under the pointer in the list is highlighted.
- "Jämn täthet" switch: thins the dense 100 pc core so its density falls smoothly into the outer field instead of ending in a visible bubble. Every star within an adjustable radius (default 30 light-years) stays, as do named and naked-eye stars; the rest of the catalog is only hidden, never removed.
- Planet systems: the 100 most interesting known systems within 100 parsecs (TRAPPIST-1, Proxima Centauri, Tau Ceti and others) are marked with a small orbit ring, green when a temperate rocky planet is known, and named in the map. The information panel lists each planet with size, mass, orbit, insolation and discovery. The selection avoids the Kepler field so one patch of sky does not dominate. Toggle with ⇧⌘P.
- "Planetsystem" section in the sidebar to hide or show the planet orbit rings and names, with a count of systems; the information panel still shows planet data when the rings are hidden.
- Fictional star colours come from the spectral class (blackbody temperature), so they match the real stars next to them.

### Changed
- Nebula look: softer default gain, dark clouds only dim the stars behind them and blend into the background colour, so they hide stars without showing as black patches, ragged edges and filaments, and emission and reflection nebulae lit by nearby catalog stars.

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

[Unreleased]: https://github.com/henriok/GalaxySimulator/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/henriok/GalaxySimulator/compare/v0.19.0...v1.0.0
[0.19.0]: https://github.com/henriok/GalaxySimulator/compare/v0.18.1...v0.19.0
[0.18.1]: https://github.com/henriok/GalaxySimulator/compare/v0.18.0...v0.18.1
[0.18.0]: https://github.com/henriok/GalaxySimulator/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/henriok/GalaxySimulator/compare/v0.16.1...v0.17.0
[0.16.1]: https://github.com/henriok/GalaxySimulator/compare/v0.16.0...v0.16.1
[0.16.0]: https://github.com/henriok/GalaxySimulator/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/henriok/GalaxySimulator/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/henriok/GalaxySimulator/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/henriok/GalaxySimulator/compare/v0.12.3...v0.13.0
[0.12.3]: https://github.com/henriok/GalaxySimulator/compare/v0.12.2...v0.12.3
[0.12.2]: https://github.com/henriok/GalaxySimulator/compare/v0.12.1...v0.12.2
[0.12.1]: https://github.com/henriok/GalaxySimulator/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/henriok/GalaxySimulator/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/henriok/GalaxySimulator/compare/v0.10.0...v0.11.0
[0.3.1]: https://github.com/henriok/GalaxySimulator/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/henriok/GalaxySimulator/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/henriok/GalaxySimulator/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/henriok/GalaxySimulator/releases/tag/v0.1.0
