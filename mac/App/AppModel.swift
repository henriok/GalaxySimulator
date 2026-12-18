import SwiftUI

actor CatalogService {
    private var catalog: Catalog?
    private var merged: MergedCatalog?
    func load(_ directory: URL) throws -> ([RenderStar], [StarMetadata]) {
        let loaded = try Catalog(directory: directory)
        catalog = loaded
        merged = nil
        let labels = try loaded.stars.filter(\.labelable).compactMap { try loaded.metadata(at: Int($0.index)) }
        return (loaded.stars, labels)
    }
    /// Merges the loaded star packs into the base catalogue (base render indices are unchanged).
    /// Returns all stars, the extra labels from the packs and the layer list; a pack that fails is reported, not fatal.
    func setPacks(_ urls: [URL]) throws -> (stars: [RenderStar], labels: [StarMetadata], layers: [MergedCatalog.Layer], failures: [String]) {
        guard let catalog else { return ([], [], [], []) }
        var packs: [StarPack] = [], failures: [String] = []
        for url in urls {
            do { packs.append(try StarPack(url: url)) } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        let result = try MergedCatalog(base: catalog, packs: packs)
        merged = result
        let labels = try result.namedPackStars.compactMap { try result.metadata(at: $0) }
        return (result.stars, labels, result.layers, failures)
    }
    func search(_ query: String) throws -> [StarMetadata] { try merged?.search(query) ?? catalog?.search(query) ?? [] }
    func details(_ index: Int) throws -> StarMetadata? { try merged?.metadata(at: index) ?? catalog?.metadata(at: index) }
    func layerTitles(_ index: Int) -> [String] { merged?.layerTitles(at: index) ?? [] }
    func renderIndices(ids: [String]) throws -> [String: Int] {
        if let merged { return merged.renderIndices(ids: ids) }
        return try catalog?.renderIndices(ids: ids) ?? [:]
    }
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
    /// The installed Koïnon content pack (nil: the public app with only Solen and the Solborna colonies).
    var koinonPack: ContentPack?
    var packUpdater = PackUpdater(id: "koinon")
    /// The 100 curated planet systems, keyed by catalog render index.
    var planetSystems: [PlanetSystem] = []
    var planetByIndex: [Int: PlanetSystem] = [:]
    /// Stars with known planets outside the curated list: shown planetless rather than with invented planets.
    var knownPlanetHosts: Set<String> = []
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
    /// The active star catalog (launch argument, installed download or bundled starter).
    var catalogSource: CatalogStore.Resolved?
    /// Download of the full catalog when only the starter is present, and catalog updates.
    var catalogUpdater = CatalogUpdater()
    var catalogLabel: String {
        switch catalogSource?.source {
        case .installed: "katalog \(catalogSource?.version ?? "")"
        case .launchArgument: catalogSource?.directory.path.contains("Koinon-data") == true ? "privat Koïnon-katalog" : "utvecklingskatalog"
        default: "startkatalog"
        }
    }
    var catalogMaxDistance: Float = 70000
    var catalogMaxMagnitude: Float = 25
    var showInspector = true
    /// System, planet and surface views and the transitions between them.
    let world = WorldState()
    private let service = CatalogService()
    /// Star catalogue packs (.gspack): the library, the loaded set and the visible layers.
    var starLibrary = StarLibraryModel()
    var starPacksLoading = false
    /// .gspack files opened before the base catalogue finished loading.
    var pendingOpenURLs: [URL] = []
    /// Bumped when `stars` is replaced by a merge, so caches keyed on the count also notice same-size changes.
    var starsGeneration = 0
    /// Stars of the base catalogue (render indices below this are base stars).
    var baseStarCount = 0
    func catalogServiceSetPacks(_ urls: [URL]) async throws -> (stars: [RenderStar], labels: [StarMetadata], layers: [MergedCatalog.Layer], failures: [String]) {
        try await service.setPacks(urls)
    }
    func layerTitles(_ index: Int) async -> [String] { await service.layerTitles(index) }
    private var searchTask: Task<Void, Never>?
    private var flight: Task<Void, Never>?

    func load() async {
        // JSON layers ship in the bundle; the star data may be an installed (downloaded) catalog.
        let directory = Bundle.main.resourceURL?.appendingPathComponent("Catalog") ?? URL(fileURLWithPath: "/nonexistent")
        guard let resolved = CatalogStore(bundled: directory).resolve() else {
            error = "Stjärnkatalogen saknas i appen."; loading = false; return
        }
        catalogSource = resolved
        do {
            let started = ContinuousClock.now
            let (stars, names) = try await service.load(resolved.directory)
            // Startup profiling: catalog load time and size, visible in Console / stderr.
            FileHandle.standardError.write(Data("Catalog loaded (\(resolved.source.rawValue) \(resolved.directory.path)): \(stars.count) stars, \(names.count) labels in \(started.duration(to: .now))\n".utf8))
            self.stars = stars
            baseStarCount = stars.count
            namedStars = names.sorted {
                (stars[$0.index].magnitude ?? 100) < (stars[$1.index].magnitude ?? 100)
            }
            // The Koinon layer is optional. It is drawn independently of the star filters.
            do {
                // The full Koïnon world comes from the optional content pack; the bundle has only Solen and its colonies.
                let pack = KoinonCatalog.pack
                koinonPack = pack
                koinon = try KoinonCatalog.load(pack?.file("koinon.json") ?? directory.appendingPathComponent("koinon.json"))
                if let pack { try KoinonCatalog.loadVisibility(pack.file("visibility.json")) }
                FileHandle.standardError.write(Data("Koinon layer: \(koinon.count) stars (\(pack.map { "pack \($0.version)" } ?? "public subset"))\n".utf8))
                // Links are keyed by catalog id: render indices differ between the full and starter catalogs.
                let koinonIndices = try await service.renderIndices(ids: koinon.compactMap { $0.catalogLink?.id })
                koinon = koinon.map { $0.resolvingLink(koinonIndices) }
                // "Jämn täthet" thins each homeworld bubble with the Sun's rule (the Sun itself is the origin).
                filter.homeworldCentres = homeworldThinningCentres(koinon)
                koinonByRenderIndex = Dictionary(koinon.compactMap { star in star.catalogLink.map { ($0.renderIndex, star) } },
                                                 uniquingKeysWith: { first, _ in first })
            } catch { koinonError = "Koïnon-katalogen kunde inte laddas: \(error.localizedDescription)" }
            if let systems = try? PlanetCatalog.load(directory.appendingPathComponent("planets.json")),
               let planetIndices = try? await service.renderIndices(ids: systems.map(\.starId)) {
                planetSystems = systems.compactMap { $0.resolving(planetIndices) }
                planetByIndex = Dictionary(planetSystems.map { ($0.renderIndex, $0) }, uniquingKeysWith: { first, _ in first })
            }
            knownPlanetHosts = PlanetCatalog.knownHosts(directory.appendingPathComponent("planets.json"))
            catalogMaxDistance = max(100, ceil(stars.map(\.distance).max() ?? 100))
            catalogMaxMagnitude = max(25, ceil(stars.compactMap(\.magnitude).max() ?? 25))
            filter.maxDistance = catalogMaxDistance
            filter.maxMagnitude = catalogMaxMagnitude
            refreshCount()
        } catch { self.error = error.localizedDescription }
        // The nebula layer is optional: a missing or invalid file must not block the star map.
        do { nebulae = try NebulaCatalog.load(koinonPack?.file("nebulae.json") ?? directory.appendingPathComponent("nebulae.json")) }
        catch { nebulaError = "Nebulosakatalogen kunde inte laddas: \(error.localizedDescription)" }
        // Host star parameters (Teff, luminosity, spectral class) for the generated exoplanet systems.
        var hosts: [Int: StellarParameters] = [:]
        for system in planetSystems {
            if let metadata = try? await service.details(system.renderIndex) { hosts[system.renderIndex] = StellarParameters(metadata: metadata) }
        }
        let surveyIds = (try? StarSystemCatalog.load(directory.appendingPathComponent("systems")))?.compactMap(\.star.catalogId) ?? []
        let surveyIndices = (try? await service.renderIndices(ids: surveyIds)) ?? [:]
        world.load(directory: directory, planetSystems: planetSystems, stars: stars, hosts: hosts, catalogIndices: surveyIndices)
        // Star packs are appended after the base stars, so every index resolved above stays valid.
        if error == nil, !starLibrary.loadedURLs.isEmpty { await applyStarPacks() }
        if let pending = pendingOpenURLs.isEmpty ? nil : pendingOpenURLs { pendingOpenURLs = []; pending.forEach(openStarPack) }
        loading = false
        if error == nil { catalogUpdater.launched(with: resolved) }
        // Hidden launch argument for screenshots and tests: -GSInitialView system:sol | planet:sol/earth | surface:sol/earth,
        // system:star:<renderIndex> | system:koinon:<id or name> (a star system generated on demand).
        if let argument = UserDefaults.standard.string(forKey: "GSInitialView") {
            // Optional simulation clock offset in days (e.g. 0.5 for local night), for screenshots.
            world.days += UserDefaults.standard.double(forKey: "GSInitialDays")
            if let level = await resolveLaunchLevel(argument) { jump(to: level) }
            // -GSSkyNames YES: "Visa stjärnnamn"; -GSSelectSky <render index>: open that background star's card.
            world.showSkyNames = UserDefaults.standard.bool(forKey: "GSSkyNames")
            if let index = UserDefaults.standard.object(forKey: "GSSelectSky") as? String, let value = Int(index) { world.selectedSky = .star(value) }
            if let yaw = UserDefaults.standard.object(forKey: "GSLookYaw") as? String, let value = Double(yaw) { world.lookYaw = value * .pi / 180 }
            world.lookAtStarOnce = UserDefaults.standard.bool(forKey: "GSLookAtStar")
        }
    }

    /// Launch argument -> level, generating on-demand systems for `system:star:<index>` and `system:koinon:<id>`.
    /// Deeper paths work too: `surface:exo-<star id>/<planet id>`.
    private func resolveLaunchLevel(_ argument: String) async -> WorldLevel? {
        let parts = argument.split(separator: ":").map(String.init)
        // planet:star:<index>/<planet id> and surface:star:<index>/<planet id>: forge the system first.
        if parts.count == 3, parts[0] == "planet" || parts[0] == "surface", parts[1] == "star" {
            let path = parts[2].split(separator: "/").map(String.init)
            guard path.count == 2, let index = Int(path[0]), let id = await ensureSystem(renderIndex: index) else { return nil }
            return parts[0] == "planet" ? .planet(id, path[1]) : .surface(id, path[1])
        }
        if parts.count == 3, parts[0] == "system" {
            if parts[1] == "star", let index = Int(parts[2]) { return await ensureSystem(renderIndex: index).map(WorldLevel.system) }
            if parts[1] == "koinon", let star = koinon.first(where: { $0.id == parts[2] || $0.name.compare(parts[2], options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                return await ensureSystem(koinon: star).map(WorldLevel.system)
            }
        }
        return WorldLevel(argument: argument)
    }

    /// The system for a catalog star, generating a planetless one on demand (never precomputed for the whole catalog).
    func ensureSystem(renderIndex index: Int) async -> String? {
        if let id = world.systemByRenderIndex[index] { return id }
        guard stars.indices.contains(index), let metadata = try? await service.details(index) else { return nil }
        if let id = world.systemByRenderIndex[index] { return id }
        let name = metadata.fields["common_name"].flatMap { $0.isEmpty ? nil : $0 } ?? metadata.name
        // PlanetForge invents a deterministic FAB system from the star, except around stars with known planets
        // that the app does not list (those stay planetless rather than contradict observations).
        let stellar = StellarParameters(metadata: metadata)
        var system = knownPlanetHosts.contains(metadata.id)
            ? StarSystem.starOnly(id: "star-\(index)", name: name, renderIndex: index, catalogId: metadata.id,
                                  stellar: stellar, positionLy: stars[index].position)
            : StarSystem.forged(id: "star-\(index)", name: name, renderIndex: index, catalogId: metadata.id,
                                stellar: stellar, positionLy: stars[index].position)
        system.knownHostWithoutData = knownPlanetHosts.contains(metadata.id)
        world.add(system)
        return system.id
    }
    /// The system for a Koinon star: the real catalog star for linked chart stars, else one built from koinon.json.
    func ensureSystem(koinon star: KoinonStar) async -> String? {
        if let link = star.catalogLink { return await ensureSystem(renderIndex: link.renderIndex) }
        let id = "koinon-\(star.id)"
        if world.system(id) == nil {
            world.add(.starOnly(id: id, name: star.name, renderIndex: nil, catalogId: nil, koinonId: star.id,
                                stellar: StellarParameters(koinon: star),
                                positionLy: SIMD3(star.positionLy[0], star.positionLy[1], star.positionLy[2])))
        }
        return id
    }
    /// "Visa stjärnsystemet" for any catalog star (generated on demand when needed).
    func openSystem(renderIndex index: Int) {
        Task { if let id = await ensureSystem(renderIndex: index) { openSystem(id) } }
    }
    func openSystem(koinon star: KoinonStar) {
        Task { if let id = await ensureSystem(koinon: star) { openSystem(id) } }
    }
    /// ⇧⌘S and the galaxy button: the selected star's system, else Solsystemet.
    func openSelectedSystem() {
        if let selected { openSystem(renderIndex: selected.index) }
        else if let star = selectedKoinon { openSystem(koinon: star) }
        else { openSystem("sol") }
    }
    /// Shows a catalog star in the galaxy view (leaving the world views first).
    func showInGalaxy(renderIndex index: Int) {
        guard stars.indices.contains(index) else { return }
        world.level = .galaxy; world.displayed = .galaxy; world.fade = 0
        Task { if let metadata = try? await service.details(index) { focus(metadata) } }
    }
    func showInGalaxy(koinon star: KoinonStar) {
        world.level = .galaxy; world.displayed = .galaxy; world.fade = 0
        focus(star)
    }
    /// Metadata for a render index (sky star cards in the world views).
    func details(_ index: Int) async -> StarMetadata? { try? await service.details(index) }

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
    /// Render index -> display name for the world-view sky labels (built once from namedStars).
    @ObservationIgnored var skyNameCache: [Int: String]?
    @ObservationIgnored var skyLabelCache: (key: SkyLabelKey, stars: [SkyStar])?

    func refreshCount() { hover(nil); visibleCount = stars.reduce(0) { $0 + (filter.includes($1) ? 1 : 0) } }
    func search() {
        searchTask?.cancel()
        let query = query
        nebulaResults = NebulaCatalog.search(nebulae, query)
        koinonResults = koinonFilter.enabled ? KoinonCatalog.search(koinon, query) : []
        // No query, no hits: clear at once instead of after the debounce.
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { results = []; return }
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
