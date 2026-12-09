import SwiftUI

actor CatalogService {
    private var catalog: Catalog?
    func load(_ directory: URL) throws -> ([RenderStar], [StarMetadata]) {
        let loaded = try Catalog(directory: directory)
        catalog = loaded
        let labels = try loaded.stars.filter(\.labelable).compactMap { try loaded.metadata(at: Int($0.index)) }
        return (loaded.stars, labels)
    }
    func search(_ query: String) throws -> [StarMetadata] { try catalog?.search(query) ?? [] }
    func details(_ index: Int) throws -> StarMetadata? { try catalog?.metadata(at: index) }
}

/// What the pointer or a label refers to: a star render index or a nebula array index.
/// Koinon hits index the Koinon star array.
enum SceneHit: Equatable { case star(Int), nebula(Int), koinon(Int) }

@MainActor @Observable
final class AppModel {
    var stars: [RenderStar] = []
    var namedStars: [StarMetadata] = []
    var results: [StarMetadata] = []
    var selected: StarMetadata?
    var hovered: StarMetadata?
    var nebulae: [Nebula] = []
    var nebulaFilter = NebulaFilter()
    var nebulaResults: [Nebula] = []
    /// Search row under the pointer; its marker in the scene is emphasised.
    var hoveredResult: String?
    var selectedNebula: Nebula?
    var hoveredNebula: Nebula?
    var koinon: [KoinonStar] = []
    var koinonFilter = KoinonFilter()
    var koinonResults: [KoinonStar] = []
    var selectedKoinon: KoinonStar?
    var hoveredKoinon: KoinonStar?
    /// Catalog render index -> Koinon entry for the real stars that appear in the chart.
    var koinonByRenderIndex: [Int: KoinonStar] = [:]
    var koinonError: String?
    /// The 100 curated planet systems, keyed by catalog render index.
    var planetSystems: [PlanetSystem] = []
    var planetByIndex: [Int: PlanetSystem] = [:]
    var showPlanets = true
    var hoverPoint = CGPoint.zero
    private var hoverIndex: SceneHit?
    private var hoverTask: Task<Void, Never>?
    var query = ""
    var filter = SceneFilter()
    var camera = OrbitCamera()
    /// Reference point for distances and "Jordsynlighet": the Sun, or the star last flown to.
    var focusPoint = FocusPoint.sun
    var labelsEnabled = false
    var loading = true
    var error: String?
    var visibleCount = 0
    var fps: Double = 0
    var gpuName = ""
    var catalogMaxDistance: Float = 70000
    var catalogMaxMagnitude: Float = 25
    var showInspector = true
    /// System, planet and surface views and the transitions between them.
    let world = WorldState()
    private let service = CatalogService()
    private var searchTask: Task<Void, Never>?
    private var flight: Task<Void, Never>?

    func load() async {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Catalog") else {
            error = "Katalogen saknas i appen."; loading = false; return
        }
        do {
            let started = ContinuousClock.now
            let (stars, names) = try await service.load(directory)
            // Startup profiling: catalog load time and size, visible in Console / stderr.
            FileHandle.standardError.write(Data("Catalog loaded: \(stars.count) stars, \(names.count) labels in \(started.duration(to: .now))\n".utf8))
            self.stars = stars
            namedStars = names.sorted {
                (stars[$0.index].magnitude ?? 100) < (stars[$1.index].magnitude ?? 100)
            }
            // The Koinon layer is optional. It is drawn independently of the star filters.
            do {
                koinon = try KoinonCatalog.load(directory.appendingPathComponent("koinon.json"))
                // "Jämn täthet" thins each homeworld bubble with the Sun's rule (the Sun itself is the origin).
                filter.homeworldCentres = homeworldThinningCentres(koinon)
                koinonByRenderIndex = Dictionary(koinon.compactMap { star in star.catalogLink.map { ($0.renderIndex, star) } },
                                                 uniquingKeysWith: { first, _ in first })
            } catch { koinonError = "Koïnon-katalogen kunde inte laddas: \(error.localizedDescription)" }
            if let systems = try? PlanetCatalog.load(directory.appendingPathComponent("planets.json")) {
                planetSystems = systems.filter { stars.indices.contains($0.renderIndex) }
                planetByIndex = Dictionary(planetSystems.map { ($0.renderIndex, $0) }, uniquingKeysWith: { first, _ in first })
            }
            catalogMaxDistance = max(100, ceil(stars.map(\.distance).max() ?? 100))
            catalogMaxMagnitude = max(25, ceil(stars.compactMap(\.magnitude).max() ?? 25))
            filter.maxDistance = catalogMaxDistance
            filter.maxMagnitude = catalogMaxMagnitude
            refreshCount()
        } catch { self.error = error.localizedDescription }
        // The nebula layer is optional: a missing or invalid file must not block the star map.
        do { nebulae = try NebulaCatalog.load(directory.appendingPathComponent("nebulae.json")) }
        catch { nebulaError = "Nebulosakatalogen kunde inte laddas: \(error.localizedDescription)" }
        world.load(directory: directory, planetSystems: planetSystems, stars: stars)
        loading = false
        // Hidden launch argument for screenshots and tests: -GSInitialView system:sol | planet:sol/earth | surface:sol/earth
        if let argument = UserDefaults.standard.string(forKey: "GSInitialView"), let level = WorldLevel(argument: argument) {
            // Optional simulation clock offset in days (e.g. 0.5 for local night), for screenshots.
            world.days += UserDefaults.standard.double(forKey: "GSInitialDays")
            jump(to: level)
        }
    }

    /// Opens a level directly, without the transition (launch argument).
    func jump(to level: WorldLevel) {
        guard level == .galaxy || world.system(level.systemID) != nil else { return }
        world.level = level; world.displayed = level
        world.speed = WorldState.defaultSpeed(level)
        if let system = world.system(level.systemID) {
            world.camera = level.depth == 1 ? world.systemCamera(system) : world.planetCamera(level)
            world.selectedPlanet = level.planetID
        }
    }
    /// The star system (survey file or generated) for a catalog star, if any.
    func systemID(forRenderIndex index: Int) -> String? { world.systemByRenderIndex[index] }
    /// "Visa stjärnsystemet": fly into the star, then cross-fade into the system view.
    func openSystem(_ id: String) {
        stopFlight(); hover(nil)
        world.go(to: .system(id), app: self)
    }
    var nebulaError: String?

    func refreshCount() { hover(nil); visibleCount = stars.reduce(0) { $0 + (filter.includes($1) ? 1 : 0) } }
    func search() {
        searchTask?.cancel()
        let query = query
        nebulaResults = NebulaCatalog.search(nebulae, query)
        koinonResults = koinonFilter.enabled ? KoinonCatalog.search(koinon, query) : []
        searchTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(180))
                let hits = try await service.search(query)
                guard !Task.isCancelled else { return }
                results = hits
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    func hover(_ hit: SceneHit?, at point: CGPoint = .zero) {
        hoverPoint = point
        guard hoverIndex != hit else { return }
        hoverTask?.cancel()
        hoverIndex = hit
        hovered = nil
        hoveredNebula = nil
        hoveredKoinon = nil
        guard let hit else { return }
        hoverTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, hoverIndex == hit else { return }
                switch hit {
                case .star(let index):
                    let metadata = try await service.details(index)
                    guard !Task.isCancelled, hoverIndex == hit else { return }
                    hovered = metadata
                case .nebula(let index):
                    hoveredNebula = nebulae.indices.contains(index) ? nebulae[index] : nil
                case .koinon(let index):
                    // Real chart stars (the Sun's homeworld label) show the catalog star's card, with its Koinon line.
                    if koinon.indices.contains(index), let link = koinon[index].catalogLink {
                        let metadata = try await service.details(link.renderIndex)
                        guard !Task.isCancelled, hoverIndex == hit else { return }
                        hovered = metadata
                    } else {
                        hoveredKoinon = koinon.indices.contains(index) ? koinon[index] : nil
                    }
                }
            } catch { /* Hover must not interrupt exploration with an error panel. */ }
        }
    }

    func pick(_ hit: SceneHit) {
        switch hit {
        case .star(let index):
            Task {
                do { selected = try await service.details(index); selectedNebula = nil; selectedKoinon = nil }
                catch { self.error = error.localizedDescription }
            }
        case .nebula(let index):
            guard nebulae.indices.contains(index) else { return }
            selectedNebula = nebulae[index]; selected = nil; selectedKoinon = nil
        case .koinon(let index):
            guard koinon.indices.contains(index) else { return }
            // Real chart stars are catalog objects: select the catalog star, which shows the Koinon fields too.
            if let link = koinon[index].catalogLink { pick(.star(link.renderIndex)); return }
            selectedKoinon = koinon[index]; selected = nil; selectedNebula = nil
        }
    }
    func focus(_ metadata: StarMetadata) {
        guard stars.indices.contains(metadata.index) else { return }
        hover(nil)
        selected = metadata
        selectedNebula = nil
        selectedKoinon = nil
        let star = stars[metadata.index]
        filter.maxDistance = max(filter.maxDistance, ceil(star.distance))
        if let magnitude = star.magnitude { filter.maxMagnitude = max(filter.maxMagnitude, magnitude) }
        if !star.reliableDistance { filter.reliableOnly = false }
        if !star.labelable || (filter.names == 2 && !star.commonName) { filter.names = 0 }
        refreshCount()
        focusPoint = star.isSun ? .sun : FocusPoint(id: metadata.id, name: metadata.name, positionLy: star.position)
        fly(to: scenePosition(star), radius: max(2.5, min(18, Double(star.distance) * 0.18)))
    }
    func focus(_ nebula: Nebula) {
        hover(nil)
        selectedNebula = nebula; selected = nil; selectedKoinon = nil
        nebulaFilter.enabled = true
        nebulaFilter.kinds.insert(nebula.type)
        // Frame the whole object: its largest extent fills about two thirds of the view.
        fly(to: nebula.scenePosition, radius: max(3, nebula.boundingRadius * 3.2))
    }
    func focus(_ star: KoinonStar) {
        hover(nil)
        if let link = star.catalogLink {
            Task {
                do { if let metadata = try await service.details(link.renderIndex) { focus(metadata) } }
                catch { self.error = error.localizedDescription }
            }
            return
        }
        selectedKoinon = star; selected = nil; selectedNebula = nil
        koinonFilter.enabled = true
        focusPoint = FocusPoint(id: star.id, name: star.name, positionLy: SIMD3(star.positionLy[0], star.positionLy[1], star.positionLy[2]))
        fly(to: star.scenePosition, radius: 18)
    }
    private func fly(to end: SIMD3<Double>, radius endRadius: Double) {
        flight?.cancel()
        let start = camera
        flight = Task {
            for step in 1...40 {
                guard !Task.isCancelled else { return }
                let t = Double(step) / 40
                let smooth = t * t * (3 - 2 * t)
                camera.target = start.target + (end - start.target) * smooth
                camera.radius = exp(log(start.radius) + (log(endRadius) - log(start.radius)) * smooth)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    func stopFlight() { flight?.cancel(); hover(nil) }
    func reset() { stopFlight(); camera = OrbitCamera(); focusPoint = .sun }
    /// Distances and visibility from the Sun again; the camera stays where it is.
    func resetFocus() { focusPoint = .sun }
    /// Distance (ly) from the focus point to a catalog star.
    func focusDistance(_ index: Int) -> Double? {
        stars.indices.contains(index) ? focusPoint.distanceLy(to: stars[index].position) : nil
    }
    func focusDistance(_ star: KoinonStar) -> Double {
        focusPoint.distanceLy(to: SIMD3(star.positionLy[0], star.positionLy[1], star.positionLy[2]))
    }
    func focusDistance(_ nebula: Nebula) -> Double {
        focusPoint.distanceLy(to: SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2]))
    }
    /// Nearest homeworld among all Koinon homeworlds (the Sun included); falls back to the catalog field.
    func nearestHomeworld(_ nebula: Nebula) -> (name: String, distanceLy: Double)? {
        let position = SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2])
        return nearestKoinonHomeworld(koinon, to: position) ?? nebula.nearestHomeworld.map { ($0.name, $0.distanceLy) }
    }
    /// Apparent magnitude of a catalog star from the focus point (M_G0 from apparent_mag_sun); nil for the focus itself.
    func focusMagnitude(_ metadata: StarMetadata) -> Double? {
        guard stars.indices.contains(metadata.index) else { return nil }
        let star = stars[metadata.index]
        guard let fromSun = Double(metadata.fields["apparent_mag_sun"] ?? metadata.fields["apparent_magnitude"] ?? "") ?? (star.isSun ? -26.74 : nil)
        else { return nil }
        let absolute = absoluteMagnitude(apparentFromSun: fromSun, distanceLy: Double(star.distance), isSun: star.isSun)
        return apparentMagnitude(absolute: absolute, positionLy: star.position, focus: focusPoint)
    }
}
