import PlanetCore
import SwiftUI
import simd

/// State of the system, planet and surface views, and the animated transitions between all four levels.
@MainActor @Observable
final class WorldState {
    var showPerformance = UserDefaults.standard.bool(forKey: "GSShowPerformance") {
        didSet { UserDefaults.standard.set(showPerformance, forKey: "GSShowPerformance") }
    }
    var automaticQuality = UserDefaults.standard.object(forKey: "GSAutomaticQuality") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automaticQuality, forKey: "GSAutomaticQuality") }
    }
    var renderQualityLevel = 1
    var renderFPS = 0.0
    var renderCPUMS = 0.0
    var renderGPUMS = 0.0
    var renderPresentedFPS = 0.0
    var systems: [StarSystem] = []
    var systemByRenderIndex: [Int: String] = [:]
    var level: WorldLevel = .galaxy
    /// Level whose renderer is visible; differs from `level` only during the fade out of a transition.
    var displayed: WorldLevel = .galaxy
    /// 0 = displayed level fully visible, 1 = covered (mid-transition).
    var fade: Double = 0
    var camera = WorldCamera()
    /// Simulated days since the epoch, and the time speed (days per second).
    var days: Double = 0
    var speed: Double = 1
    var paused = false
    /// Black-hole systems: PlanetKit's accretion disk (X-ray binaries) and the companion star.
    var showAccretionDisk = true
    var showCompanion = true
    /// System view: asteroid/Kuiper belts and debris disks (PlanetKit 0.12) and the habitable zone (Kopparapu 2014).
    var showBelts = UserDefaults.standard.object(forKey: "GSShowBelts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showBelts, forKey: "GSShowBelts") }
    }
    var showOrbits = UserDefaults.standard.object(forKey: "GSShowOrbits") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOrbits, forKey: "GSShowOrbits") }
    }
    var showHabitableZone = UserDefaults.standard.bool(forKey: "GSShowHabitableZone") {
        didSet { UserDefaults.standard.set(showHabitableZone, forKey: "GSShowHabitableZone") }
    }
    /// Star close-up of a system with a nebula (PlanetKit 0.25): the gas instead of the central star.
    var showNebulaGas = false
    /// Neutron star close-up: the beam the camera receives now (written by the renderer).
    @ObservationIgnored var receivedPulse = 0.0
    /// Star close-up: PlanetKit 0.14's cinematic look (default) or the physical, realistic one.
    var realisticStar = UserDefaults.standard.bool(forKey: "GSRealisticStar") {
        didSet { UserDefaults.standard.set(realisticStar, forKey: "GSRealisticStar") }
    }
    /// Variable-star clock (wall seconds, stops while paused): one cycle per `displayCycleSeconds`, independent of the orbit clock.
    var variabilityTime = 0.0
    var selectedPlanet: String?
    var hoveredPlanet: String?
    var hoverPoint = CGPoint.zero
    /// Observer on the surface (planetocentric degrees) and the look direction (radians).
    var observerLat = 57.7
    var observerLon = 12.0
    var lookYaw = Double.pi       // facing south
    var lookPitch = 0.35
    var surfaceFieldOfView = 70.0
    var meshDetail = 7
    /// The star's altitude and azimuth (degrees) in the surface view, written by the renderer.
    var sunAltitudeDeg = 0.0
    var sunAzimuthDeg = 0.0
    @ObservationIgnored var lookAtStarOnce = false
    /// Planet local frame -> world rotation, updated by the renderer each frame (for picking surface points).
    var planetOrientation = matrix_identity_double3x3

    // MARK: Background sky (written by the renderer when the displayed system changes)

    /// Background stars and nebulae seen from the displayed system (ICRS directions).
    var sky: [SkyStar] = []
    var skyNebulae: [SkyNebula] = []
    var skyGalacticCentre = galacticCentre
    /// "Visa nebulosor" in the world views (also needs the galaxy view's nebula layer on).
    var showSkyNebulae = true
    /// The background object under the pointer and the clicked one (its card is shown).
    var hoveredSky: SkyPick?
    var selectedSky: SkyPick?
    /// ICRS -> screen projection of the current view, written each frame for picking and labels
    /// (not observed: the overlay redraws on its own timeline).
    @ObservationIgnored var skyProjection: SkyProjection?

    /// Planetocentric lat/lon under a world-space direction from the planet centre.
    func surfacePoint(worldDirection: SIMD3<Double>) -> (lat: Double, lon: Double) {
        let local = planetOrientation.transpose * simd_normalize(worldDirection)
        let result = latLon(SIMD3<Float>(local))
        return (result.lat, result.lon)
    }
    /// Lands on the point of the globe facing the camera (or a clicked point) and switches to the surface view.
    func goToSurface(app: AppModel, worldDirection: SIMD3<Double>? = nil) {
        guard case .planet(let s, let p) = level, currentPlanet?.hasSolidSurface == true || currentPlanet != nil else { return }
        // The point under the camera (or the click) in the view's world frame -> ICRS, then the observer
        // position whose zenith is that direction in the surface view's frame (same pole and spin), so you land
        // exactly where you looked, with the same day or night.
        if let planet = currentPlanet {
            let world = simd_normalize(worldDirection ?? camera.position)
            if RenderContractBridge.handles(planet) {
                // PlanetKit planets: its lat/lon convention, under the orientation drawn last frame.
                let point = GeoCoordinate(direction: planetOrientation.transpose * world)
                observerLat = point.latitudeDeg; observerLon = point.longitudeDeg
                go(to: .surface(s, p), app: app)
                return
            }
            let icrs4 = worldEclipticFrame.transpose * SIMD4<Float>(SIMD3<Float>(world), 0)
            let icrs = SIMD3<Double>(Double(icrs4.x), Double(icrs4.y), Double(icrs4.z))
            let angle = spinAngle(rotationHours: planet.rotationHours, days: days)
            let point = observerLatLon(up: icrs, pole: planetPoleICRS(planet), rotationAngle: angle)
            observerLat = point.lat; observerLon = point.lon
        }
        go(to: .surface(s, p), app: app)
    }
    var error: String?
    private var transition: Task<Void, Never>?
    private var lastTick = Date()

    func system(_ id: String?) -> StarSystem? { systems.first { $0.id == id } }
    var currentSystem: StarSystem? { system(level.systemID) }
    var currentPlanet: Planet? { currentSystem?.planets.first { $0.id == level.planetID } }
    var isTransitioning: Bool { transition != nil }

    func load(directory: URL, planetSystems: [PlanetSystem], stars: [RenderStar], hosts: [Int: StellarParameters],
              catalogIndices: [String: Int] = [:], userSystems: [PlanetCore.PlanetSystem] = []) {
        var loaded: [StarSystem] = []
        do { loaded = try StarSystemCatalog.load(directory.appendingPathComponent("systems")) }
        catch { self.error = "Stjärnsystemen kunde inte laddas: \(error.localizedDescription)" }
        // The user's own .planetsystem files replace the bundled system of the same star, or add one (#34).
        for kit in userSystems {
            let system = StarSystem.imported(kit)
            if let index = loaded.firstIndex(where: { $0.id == system.id || ($0.star.catalogId != nil && $0.star.catalogId == system.star.catalogId) }) {
                loaded[index] = system.replacing(loaded[index])
            } else { loaded.append(system) }
        }
        // Survey files name their star by catalog id; the render index depends on the catalog build.
        for index in loaded.indices {
            if let id = loaded[index].star.catalogId { loaded[index].star.renderIndex = catalogIndices[id] }
        }
        // The sky origin of a survey file is its catalog star.
        for index in loaded.indices {
            if let p = loaded[index].star.positionLy, p.count == 3 { loaded[index].originLy = SIMD3(p[0], p[1], p[2]) }
            else if let r = loaded[index].star.renderIndex, stars.indices.contains(r) { loaded[index].originLy = stars[r].position }
        }
        // Schematic systems for the featured exoplanet hosts that have no survey file (others are built when opened).
        let surveyed = Set(loaded.compactMap(\.star.renderIndex))
        for system in planetSystems where system.featured && !surveyed.contains(system.renderIndex) && stars.indices.contains(system.renderIndex) {
            let stellar = hosts[system.renderIndex] ?? .derive(teffK: nil, spectralClass: nil, luminositySolar: nil, massSolar: nil, absoluteMagnitude: nil)
            loaded.append(.generated(from: system, stellar: stellar, positionLy: stars[system.renderIndex].position))
        }
        // Known belts and variability by name (on-demand systems match all catalog aliases in AppModel).
        for index in loaded.indices {
            let names = [loaded[index].star.name, loaded[index].name, loaded[index].star.catalogId ?? ""]
            if loaded[index].id == "sol" { loaded[index].belts = [.mainBelt, .kuiperBelt] }
            else if loaded[index].belts.isEmpty { loaded[index].belts = StarFeatures.belts(aliases: names) }
            loaded[index].variability = loaded[index].variability ?? StarFeatures.variability(aliases: names)
            loaded[index].applyKnownObjects(aliases: names)
        }
        systems = loaded
        systemByRenderIndex = Dictionary(loaded.compactMap { s in s.star.renderIndex.map { ($0, s.id) } }, uniquingKeysWith: { a, _ in a })
    }
    /// Adds a system generated on demand (a star without known planets) and indexes it.
    func add(_ system: StarSystem) {
        guard self.system(system.id) == nil else { return }
        systems.append(system)
        if let index = system.star.renderIndex { systemByRenderIndex[index] = system.id }
    }
    /// An opened `.planetsystem`: replaces the system of the same star (keeping its id, so views stay valid) or adds it.
    func replace(_ system: StarSystem) {
        let existing = system.star.renderIndex.flatMap { systemByRenderIndex[$0] } ?? self.system(system.id)?.id
        if let existing, let index = systems.firstIndex(where: { $0.id == existing }) {
            systems[index] = system.replacing(systems[index])
        } else { add(system) }
    }

    /// Advances simulated time; called once per frame by the renderer.
    func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now
        if !paused { days += dt * speed; variabilityTime += dt }
    }

    /// The displayed star's state now (luminosity, radius and temperature factors), nil for a steady star.
    func starState(_ system: StarSystem) -> StarVariability.State? {
        system.variability.map { $0.state(phase: $0.displayPhase(seconds: variabilityTime)) }
    }
    /// Light factor and effective temperature of the star now, for lighting planets (1 and Teff when steady).
    func starLight(_ system: StarSystem) -> (factor: Double, teffK: Double) {
        guard let state = starState(system) else { return (1, system.star.teffK) }
        return (state.luminosity, system.star.teffK + state.temperatureOffsetK)
    }

    /// A comfortable time speed per level: orbits in the system, a day in seconds on the planet,
    /// and a slowly turning sky on the surface.
    /// Last time speed per level kind, restored when you return to it.
    @ObservationIgnored private var speeds: [Int: Double] = [:]

    static func defaultSpeed(_ level: WorldLevel) -> Double {
        switch level {
        case .galaxy, .system: 7
        case .planet: 1.0 / 24
        case .surface: 1.0 / 1440
        case .star: 1
        }
    }

    // MARK: Cameras for each level

    /// Star close-up: distances in star radii (PlanetKit's StarCamera range 1.15–200). An eclipsing pair starts
    /// outside the companion's orbit.
    func starCamera(_ system: StarSystem) -> WorldCamera {
        var distance = 4.5
        if let v = system.variability, v.hasCompanion { distance = max(distance, v.separationRadii * 3) }
        // A star wind (PlanetKit 0.26) is framed whole, as PlanetKit's own apply(_:) does.
        if let wind = system.starWind { distance = max(distance, min(wind.extentRadii * 2.2, 40)) }
        // The other close-ups have their own units: Schwarzschild radii (neutron star), the orbit's separation
        // (close pair) and the disk's outer radius (young star).
        switch system.closeUp {
        case .neutronStar: return WorldCamera(target: .zero, radius: 24, yaw: 0.3, pitch: 0.15, minRadius: 6, maxRadius: 400)
        case .closeBinary: return WorldCamera(target: .zero, radius: 3.6, yaw: 0.3, pitch: 0.35, minRadius: 1.2, maxRadius: 20)
        case .disk: return WorldCamera(target: .zero, radius: 2.6, yaw: 0, pitch: 0, minRadius: 0.6, maxRadius: 12)
        case .surface: break
        }
        return WorldCamera(target: .zero, radius: distance, yaw: 0.3, pitch: 0.2, minRadius: 1.15, maxRadius: 200)
    }

    func systemCamera(_ system: StarSystem) -> WorldCamera {
        // Black hole: radius in Schwarzschild radii (PlanetKit's BlackHoleRenderer clamps to 4.5...200).
        if let hole = system.blackHole {
            // Accreting: from above the disk, so its far side is lensed up over the shadow. Dormant: low, near the plane,
            // and closer, since without a disk only the shadow and its lensed ring show the hole.
            return WorldCamera(target: .zero, radius: hole.accreting ? 70 : 48, yaw: 0.3, pitch: hole.accreting ? 0.42 : 0.22,
                               minRadius: 4.5, maxRadius: 200)
        }
        let orbits = system.planets.map(\.semiMajorAxisAu) + system.belts.map(\.outerAU)
        let outer = orbits.map { SchematicScale.orbitRadius(au: $0, innermost: system.innermostAu) }.max() ?? 10
        return WorldCamera(target: .zero, radius: max(outer * 1.55, 14), yaw: 0.3, pitch: 0.55, minRadius: 1.5, maxRadius: outer * 5 + 40)
    }
    /// Planet close-up framed from the day side, about 50 degrees off the star direction so the
    /// terminator, relief shading and the ocean glint are all visible.
    func planetCamera(_ target: WorldLevel? = nil) -> WorldCamera {
        var camera = WorldCamera(target: .zero, radius: 3.2, yaw: 0.6, pitch: 0.25, minRadius: 1.08, maxRadius: 40)
        let level = target ?? self.level
        if let systemID = level.systemID, let planetID = level.planetID, let system = system(systemID),
           let planet = system.planets.first(where: { $0.id == planetID }) {
            let toStar = -schematicPlanetPosition(planet, innermost: system.innermostAu, days: days)
            camera.yaw = atan2(toStar.x, toStar.z) - 0.85
            // Ringed planets need room for the rings and a higher vantage to show the ring shadow.
            if let rings = planet.rings { camera.radius = 2.4 * max(Double(rings.outerRadius), 1.5); camera.pitch = 0.42 }
        }
        return camera
    }

    // MARK: Transitions

    /// Smooth zoom on the outgoing view, cross-fade, then zoom-out from the incoming view's close-up.
    /// `zoomOut` is applied on the outgoing camera (galaxy flight is driven by AppModel).
    func go(to target: WorldLevel, app: AppModel) {
        guard target != level, transition == nil else { return }
        if case .system(let id) = target, system(id) == nil { return }
        let deeper = target.depth > level.depth
        let from = level
        transition = Task { [weak self] in
            guard let self else { return }
            defer { self.transition = nil }
            // 1. Outgoing: fly into the clicked object (deeper) or pull back (shallower).
            await self.animateOutgoing(from: from, to: target, deeper: deeper, app: app)
            // 2. Switch renderer under the cover of the fade.
            self.level = target
            self.displayed = target
            self.selectedSky = nil; self.hoveredSky = nil
            // Each level keeps the time speed it had last time (system orbits, planet day, surface sky).
            self.speeds[from.speedKey] = self.speed
            self.speed = self.speeds[target.speedKey] ?? Self.defaultSpeed(target)
            self.prepareIncoming(target, from: from, deeper: deeper, app: app)
            // 3. Incoming: settle the new camera and fade in.
            await self.animateIncoming(target, deeper: deeper, app: app)
        }
    }
    func goUp(app: AppModel) { if level != .galaxy { go(to: level.parent, app: app) } }

    /// Turns the orbit camera (system and planet views) to a new direction in about half a second, the shortest way round.
    func turnCamera(yaw: Double, pitch: Double) {
        let start = camera
        let dyaw = remainder(yaw - start.yaw, 2 * .pi)
        turn = Task { [weak self] in
            for step in 1...30 {
                guard let self, !Task.isCancelled else { return }
                let t = Double(step) / 30, s = t * t * (3 - 2 * t)
                self.camera.yaw = start.yaw + dyaw * s
                self.camera.pitch = start.pitch + (pitch - start.pitch) * s
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    /// Turns the observer's gaze on the surface.
    func turnLook(yaw: Double, pitch: Double) {
        let startYaw = lookYaw, startPitch = lookPitch
        let dyaw = remainder(yaw - startYaw, 2 * .pi)
        turn = Task { [weak self] in
            for step in 1...30 {
                guard let self, !Task.isCancelled else { return }
                let t = Double(step) / 30, s = t * t * (3 - 2 * t)
                self.lookYaw = startYaw + dyaw * s
                self.lookPitch = startPitch + (pitch - startPitch) * s
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    private var turn: Task<Void, Never>? { didSet { oldValue?.cancel() } }

    private func animateOutgoing(from: WorldLevel, to target: WorldLevel, deeper: Bool, app: AppModel) async {
        let steps = 28
        let startCamera = camera, startGalaxy = app.camera
        var destination = startCamera.target
        if deeper, case .planet(_, let planetID) = target, let system = currentSystem,
           let planet = system.planets.first(where: { $0.id == planetID }) {
            destination = schematicPlanetPosition(planet, innermost: system.innermostAu, days: days)
        }
        let galaxyTarget: SIMD3<Double>? = {
            guard deeper, from == .galaxy, let system = system(target.systemID) else { return nil }
            return system.scenePosition
        }()
        for step in 1...steps {
            guard !Task.isCancelled else { return }
            let t = Double(step) / Double(steps), smooth = t * t * (3 - 2 * t)
            switch from {
            case .galaxy:
                if let galaxyTarget {
                    app.camera.target = startGalaxy.target + (galaxyTarget - startGalaxy.target) * smooth
                    app.camera.radius = exp(log(startGalaxy.radius) + (log(0.06) - log(startGalaxy.radius)) * smooth)
                }
            case .surface:
                // Leaving the surface: look up into the sky before the planet fades in.
                lookPitch += (1.45 - lookPitch) * 0.12
            default:
                if deeper {
                    camera.target = startCamera.target + (destination - startCamera.target) * smooth
                    let close: Double
                    if case .star = target, let system = currentSystem {
                        close = SchematicScale.starRadius(radiusSolar: system.star.radiusSolar) * 1.6
                    } else {
                        close = from.depth == 1 ? SchematicScale.planetRadius(earthRadii: currentPlanetRadius(target)) * 2.2 : 1.03
                    }
                    camera.radius = exp(log(startCamera.radius) + (log(close) - log(startCamera.radius)) * smooth)
                    if from.depth == 2 { camera.pitch += (0.1 - camera.pitch) * 0.1 }
                } else {
                    camera.radius = exp(log(startCamera.radius) + (log(startCamera.maxRadius * 0.9) - log(startCamera.radius)) * smooth)
                }
            }
            // The cross-fade covers the last third of the outgoing motion.
            fade = max(0, (t - 0.6) / 0.4)
            try? await Task.sleep(for: .milliseconds(16))
        }
        fade = 1
    }

    private func currentPlanetRadius(_ target: WorldLevel) -> Double {
        currentSystem?.planets.first { $0.id == target.planetID }?.radiusEarth ?? 1
    }

    private func prepareIncoming(_ target: WorldLevel, from: WorldLevel, deeper: Bool, app: AppModel) {
        switch target {
        case .galaxy:
            if let system = system(from.systemID) {
                app.camera.target = system.scenePosition
                app.camera.radius = 0.06
            }
        case .system(let id):
            guard let system = system(id) else { return }
            var final = systemCamera(system)
            if deeper {
                // Start very close to the star: it looks like the galaxy point, then grows into the system.
                final.radius = 2.5
            } else if let planetID = from.planetID, let planet = system.planets.first(where: { $0.id == planetID }) {
                final.target = schematicPlanetPosition(planet, innermost: system.innermostAu, days: days)
                final.radius = SchematicScale.planetRadius(earthRadii: planet.radiusEarth) * 2.2
            } else if case .star = from {
                // Back from the star: start right at it, then pull out into the system.
                final.radius = SchematicScale.starRadius(radiusSolar: system.star.radiusSolar) * 2.5
            }
            camera = final
            selectedPlanet = from.planetID
        case .star(let id):
            guard let system = system(id) else { return }
            var final = starCamera(system)
            final.radius = min(final.radius * 4, final.maxRadius)
            camera = final
        case .planet:
            var final = planetCamera(target)
            final.radius = deeper ? 14 : 1.05
            camera = final
        case .surface:
            lookPitch = deeper ? -0.9 : lookPitch
        }
    }

    private func animateIncoming(_ target: WorldLevel, deeper: Bool, app: AppModel) async {
        let steps = 34
        let start = camera
        var final = camera
        if case .system(let id) = target, let system = system(id) {
            final = systemCamera(system)
            if !deeper { final.radius = max(start.radius * 18, final.radius * 0.5) }
        } else if case .planet = target {
            final = planetCamera(target)
        } else if case .star(let id) = target, let system = system(id) {
            final = starCamera(system)
        }
        let startPitch = lookPitch
        for step in 1...steps {
            guard !Task.isCancelled else { return }
            let t = Double(step) / Double(steps), smooth = 1 - pow(1 - t, 3)
            switch target {
            case .galaxy:
                app.camera.radius = exp(log(0.06) + (log(14) - log(0.06)) * smooth)
            case .surface:
                lookPitch = startPitch + (0.3 - startPitch) * smooth
            default:
                camera.target = start.target + (final.target - start.target) * smooth
                camera.radius = exp(log(start.radius) + (log(final.radius) - log(start.radius)) * smooth)
                camera.minRadius = final.minRadius; camera.maxRadius = final.maxRadius
            }
            fade = max(0, 1 - t * 2.2)
            try? await Task.sleep(for: .milliseconds(16))
        }
        fade = 0
    }
}
