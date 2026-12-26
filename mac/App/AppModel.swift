import AppKit
import PlanetCore
import SwiftUI
import UniformTypeIdentifiers
import simd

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
    func setPacks(_ urls: [URL]) throws -> StarPackMerge {
        guard let catalog else { return StarPackMerge() }
        var packs: [StarPack] = [], failures: [String] = []
        for url in urls {
            do { packs.append(try StarPack(url: url)) } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        let result = try MergedCatalog(base: catalog, packs: packs)
        merged = result
        let labels = try result.namedPackStars.compactMap { try result.metadata(at: $0) }
        let tags = WorldTagIndex(entries: result.worldTags.mapValues { WorldTagIndex.Entry(tag: $0.tag, bit: $0.bit) },
                                 colors: result.affiliationColors)
        return StarPackMerge(stars: result.stars, labels: labels, layers: result.layers, failures: failures, worldTags: tags,
                             nebulae: result.nebulae.compactMap(Nebula.init))
    }
    func search(_ query: String, layers: UInt32 = .max) throws -> [StarMetadata] {
        try merged?.search(query, layers: layers) ?? catalog?.search(query) ?? []
    }
    func details(_ index: Int) throws -> StarMetadata? { try merged?.metadata(at: index) ?? catalog?.metadata(at: index) }
    func layerTitles(_ index: Int) -> [String] { merged?.layerTitles(at: index) ?? [] }
    func renderIndices(ids: [String]) throws -> [String: Int] {
        if let merged { return merged.renderIndices(ids: ids) }
        return try catalog?.renderIndices(ids: ids) ?? [:]
    }
}

/// The base catalogue merged with the loaded star packs.
struct StarPackMerge: Sendable {
    var stars: [RenderStar] = []
    var labels: [StarMetadata] = []
    var layers: [MergedCatalog.Layer] = []
    var failures: [String] = []
    var worldTags = WorldTagIndex()
    /// Nebulae from the loaded packs, once per id, with their layer bits.
    var nebulae: [Nebula] = []
}

/// What the pointer or a label refers to: a star render index or a nebula array index.
enum SceneHit: Equatable { case star(Int), nebula(Int) }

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
    /// World-building fields from the loaded star packs (the Koïnon pack's affiliations and homeworlds).
    var worldTags = WorldTagIndex()
    /// Names of homeworlds and affiliated stars, independent of the general "Visa namn".
    var showWorldNames = true
    /// Display names of the tagged stars (the pack's name, e.g. "Solen"), set with `worldTags`.
    var worldNames: [Int: String] = [:]
    /// The 100 curated planet systems, keyed by catalog render index.
    var planetSystems: [PlanetSystem] = []
    var planetByIndex: [Int: PlanetSystem] = [:]
    /// Stars with known planets outside the curated list: shown planetless rather than with invented planets.
    var knownPlanetHosts: Set<String> = []
    /// Hand-written nebula notes by nebula id (Catalog/nebula_notes.json); NebulaNotes fills in the rest.
    var nebulaNotes: [String: String] = [:]
    var showPlanets = true
    var hoverPoint = CGPoint.zero
    private var hoverIndex: SceneHit?
    private var hoverTask: Task<Void, Never>?
    var query = ""
    /// Also search packs that are loaded but switched off (off by default: hidden layers stay out of the results).
    var extendedSearch = UserDefaults.standard.bool(forKey: "GSExtendedSearch") {
        didSet { UserDefaults.standard.set(extendedSearch, forKey: "GSExtendedSearch"); search() }
    }
    /// True when a loaded, switched-on layer carries nebulae (the sidebar's nebula section is hidden otherwise).
    var hasActiveNebulae: Bool {
        let mask = starLibrary.layerMask
        return nebulae.contains { $0.layers == 0 || $0.layers & mask != 0 }
    }
    /// Layers the search looks in.
    var searchLayers: UInt32 { extendedSearch ? .max : starLibrary.layerMask }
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
        case .installed: String(localized: "katalog \(catalogSource?.version ?? "")")
        case .launchArgument: catalogSource?.directory.path.contains("Koinon-data") == true ? String(localized: "privat katalog") : String(localized: "utvecklingskatalog")
        default: String(localized: "startkatalog")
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
    func catalogServiceSetPacks(_ urls: [URL]) async throws -> StarPackMerge {
        try await service.setPacks(urls)
    }
    func layerTitles(_ index: Int) async -> [String] { await service.layerTitles(index) }
    private var searchTask: Task<Void, Never>?
    private var flight: Task<Void, Never>?

    func load() async {
        // JSON layers ship in the bundle; the star data may be an installed (downloaded) catalog.
        let directory = Bundle.main.resourceURL?.appendingPathComponent("Catalog") ?? URL(fileURLWithPath: "/nonexistent")
        guard let resolved = CatalogStore(bundled: directory).resolve() else {
            error = String(localized: "Stjärnkatalogen saknas i appen."); loading = false; return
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
            if let systems = try? PlanetCatalog.load(directory.appendingPathComponent("planets.json")),
               let planetIndices = try? await service.renderIndices(ids: systems.map(\.starId)) {
                planetSystems = systems.compactMap { $0.resolving(planetIndices) }
                planetByIndex = Dictionary(planetSystems.map { ($0.renderIndex, $0) }, uniquingKeysWith: { first, _ in first })
            }
            knownPlanetHosts = PlanetCatalog.knownHosts(directory.appendingPathComponent("planets.json"))
            nebulaNotes = NebulaNotes.load(directory.appendingPathComponent("nebula_notes.json"))
            catalogMaxDistance = max(100, ceil(stars.map(\.distance).max() ?? 100))
            catalogMaxMagnitude = max(25, ceil(stars.compactMap(\.magnitude).max() ?? 25))
            filter.maxDistance = catalogMaxDistance
            filter.maxMagnitude = catalogMaxMagnitude
            refreshCount()
        } catch { self.error = error.localizedDescription }
        // Nebulae come from star packs (applyStarPacks). A development override can still point at a JSON catalogue.
        if let path = UserDefaults.standard.string(forKey: "GSNebulaCatalog") {
            do { nebulae = try NebulaCatalog.load(URL(fileURLWithPath: path)) }
            catch { nebulaError = "Nebulosakatalogen kunde inte laddas: \(error.localizedDescription)" }
        }
        // Host star parameters (Teff, luminosity, spectral class) for the featured exoplanet systems, built at launch;
        // the other known systems are built when opened (ensureSystem).
        var hosts: [Int: StellarParameters] = [:]
        for system in planetSystems where system.featured {
            if let metadata = try? await service.details(system.renderIndex) { hosts[system.renderIndex] = StellarParameters(metadata: metadata) }
        }
        let user = UserSystems.load()
        if !user.errors.isEmpty { NSLog("User systems skipped: %@", user.errors.joined(separator: "; ")) }
        let surveyIds = ((try? StarSystemCatalog.load(directory.appendingPathComponent("systems")))?.compactMap(\.star.catalogId) ?? [])
            + user.systems.compactMap { StarSystem.catalogId(sharedStarId: $0.starId) }
        let surveyIndices = (try? await service.renderIndices(ids: surveyIds)) ?? [:]
        world.load(directory: directory, planetSystems: planetSystems, stars: stars, hosts: hosts, catalogIndices: surveyIndices,
                   userSystems: user.systems)
        // Star packs are appended after the base stars, so every index resolved above stays valid.
        if error == nil, !starLibrary.loadedURLs.isEmpty { await applyStarPacks() }
        if let pending = pendingOpenURLs.isEmpty ? nil : pendingOpenURLs { pendingOpenURLs = []; pending.forEach(openFile) }
        loading = false
        if error == nil { catalogUpdater.launched(with: resolved) }
        // Hidden launch argument for screenshots and tests: -GSInitialView system:sol | planet:sol/earth | surface:sol/earth,
        // system:star:<renderIndex> | system:named:<star name> (a star system generated on demand).
        if let argument = UserDefaults.standard.string(forKey: "GSInitialView") {
            // Optional simulation clock offset in days (e.g. 0.5 for local night), for screenshots.
            world.days += UserDefaults.standard.double(forKey: "GSInitialDays")
            // -GSPaused YES: freeze the clock so before/after screenshots compare pixel for pixel.
            if UserDefaults.standard.bool(forKey: "GSPaused") { world.paused = true }
            if let level = await resolveLaunchLevel(argument) { jump(to: level) }
            // -GSSkyNames YES: "Visa stjärnnamn"; -GSSelectSky <render index>: open that background star's card.
            if UserDefaults.standard.bool(forKey: "GSSkyNames") { labelsEnabled = true }
            if let index = UserDefaults.standard.object(forKey: "GSSelectSky") as? String, let value = Int(index) { world.selectedSky = .star(value) }
            if let yaw = UserDefaults.standard.object(forKey: "GSLookYaw") as? String, let value = Double(yaw) { world.lookYaw = value * .pi / 180 }
            world.lookAtStarOnce = UserDefaults.standard.bool(forKey: "GSLookAtStar")
            await applyScreenshotArguments()
        }
    }

    /// Hidden launch arguments for the Help illustrations (scripts/help_images.sh): -GSLabels YES, -GSSearch <text>,
    /// -GSFocus <star or nebula> (fly there and select it), -GSSelectPlanet <planet id> (info panel in the system view),
    /// -GSStarLibrary YES (open the library sheet).
    private func applyScreenshotArguments() async {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "GSLabels") { labelsEnabled = true }
        if let text = defaults.string(forKey: "GSSearch") { query = text; search() }
        if let name = defaults.string(forKey: "GSFocus") {
            if let nebula = NebulaCatalog.search(nebulae, name, limit: 1).first { focus(nebula) }
            else if let hit = try? await service.search(name).first { focus(hit) }
        }
        if let planet = defaults.string(forKey: "GSSelectPlanet") { world.selectedPlanet = planet }
        // -GSCameraRadius <r>: camera distance in the view's own units (e.g. Schwarzschild radii for a black hole).
        if let raw = defaults.string(forKey: "GSCameraRadius"), let radius = Double(raw) {
            world.camera.radius = min(max(radius, world.camera.minRadius), world.camera.maxRadius)
        }
        // -GSCameraYaw / -GSCameraPitch <degrees>: point the camera (e.g. so a black hole is seen against the Milky Way).
        if let raw = defaults.string(forKey: "GSCameraYaw"), let yaw = Double(raw) { world.camera.yaw = yaw * .pi / 180 }
        if let raw = defaults.string(forKey: "GSCameraPitch"), let pitch = Double(raw) { world.camera.pitch = pitch * .pi / 180 }
        if defaults.bool(forKey: "GSStarLibrary") { starLibrary.open() }
    }

    /// Launch argument -> level, generating on-demand systems for `system:star:<index>` and `system:named:<name>`.
    /// Deeper paths work too: `surface:exo-<star id>/<planet id>`.
    private func resolveLaunchLevel(_ argument: String) async -> WorldLevel? {
        let parts = argument.split(separator: ":").map(String.init)
        // planet:star:<index>/<planet id> and surface:star:<index>/<planet id>: forge the system first.
        if parts.count == 3, parts[0] == "planet" || parts[0] == "surface", parts[1] == "star" {
            let path = parts[2].split(separator: "/").map(String.init)
            guard path.count == 2, let index = Int(path[0]), let id = await ensureSystem(renderIndex: index) else { return nil }
            return parts[0] == "planet" ? .planet(id, path[1]) : .surface(id, path[1])
        }
        if parts.count == 3, parts[0] == "system" || parts[0] == "star" {
            let star = parts[0] == "star"
            func wrap(_ id: String) -> WorldLevel { star ? .star(id) : .system(id) }
            if parts[1] == "star", let index = Int(parts[2]) { return await ensureSystem(renderIndex: index).map(wrap) }
            // A star by name, from the base catalogue or a loaded pack (e.g. system:named:Niva with the Koïnon pack).
            if parts[1] == "named", let hit = try? await service.search(parts[2]).first {
                return await ensureSystem(renderIndex: hit.index).map(wrap)
            }
        }
        return WorldLevel(argument: argument)
    }

    /// The system for a catalog star, generating a planetless one on demand (never precomputed for the whole catalog).
    func ensureSystem(renderIndex index: Int) async -> String? {
        if let id = world.systemByRenderIndex[index] { return id }
        guard stars.indices.contains(index), let metadata = try? await service.details(index) else { return nil }
        if let id = world.systemByRenderIndex[index] { return id }
        // Display name only: the forged system's seed comes from the catalog id, so renaming never changes it.
        let name = metadata.name
        // PlanetForge invents a deterministic FAB system from the star, except around stars with known planets
        // that the app does not list (those stay planetless rather than contradict observations).
        let stellar = StellarParameters(metadata: metadata)
        let blackHole = worldTags.entries[index].flatMap { BlackHoleInfo(tag: $0.tag) }
        let names = [metadata.name, metadata.id] + metadata.aliases
        // A known system outside the featured 100: its archive planets, built now.
        if blackHole == nil, let known = planetByIndex[index] {
            var system = StarSystem.generated(from: known, stellar: stellar, positionLy: stars[index].position)
            system.variability = StarFeatures.variability(aliases: names)
            system.belts = StarFeatures.belts(aliases: names)
            system.applyKnownObjects(aliases: names)
            world.add(system)
            return system.id
        }
        // Stars whose whole system PlanetKit knows (PSR B1257+12 and its pulsar planets).
        if blackHole == nil, let kit = KnownObjects.kitSystem(aliases: names) {
            var system = StarSystem.imported(kit).placed(id: "star-\(index)", name: name, renderIndex: index,
                                                         catalogId: metadata.id, positionLy: stars[index].position)
            system.applyKnownObjects(aliases: names)
            world.add(system)
            return system.id
        }
        var system = knownPlanetHosts.contains(metadata.id) || blackHole != nil
            ? StarSystem.starOnly(id: "star-\(index)", name: name, renderIndex: index, catalogId: metadata.id,
                                  stellar: stellar, positionLy: stars[index].position)
            : StarSystem.forged(id: "star-\(index)", name: name, renderIndex: index, catalogId: metadata.id,
                                stellar: stellar, positionLy: stars[index].position)
        system.knownHostWithoutData = knownPlanetHosts.contains(metadata.id)
        system.blackHole = blackHole
        system.variability = StarFeatures.variability(aliases: names)
        // Observed belts (ε Eri, Vega ...) win over invented ones.
        let known = StarFeatures.belts(aliases: names)
        if !known.isEmpty || system.blackHole != nil { system.belts = known }
        system.applyKnownObjects(aliases: names)
        world.add(system)
        return system.id
    }
    /// "Visa stjärnsystemet" for any catalog star (generated on demand when needed).
    func openSystem(renderIndex index: Int) {
        Task { if let id = await ensureSystem(renderIndex: index) { openSystem(id) } }
    }
    /// ⇧⌘S and the galaxy button: the selected star's system, else Solsystemet.
    func openSelectedSystem() {
        if let selected { openSystem(renderIndex: selected.index) }
        else { openSystem("sol") }
    }
    /// Shows a catalog star in the galaxy view (leaving the world views first).
    func showInGalaxy(renderIndex index: Int) {
        guard stars.indices.contains(index) else { return }
        world.level = .galaxy; world.displayed = .galaxy; world.fade = 0
        Task { if let metadata = try? await service.details(index) { focus(metadata) } }
    }
    /// Metadata for a render index (sky star cards in the world views).
    func details(_ index: Int) async -> StarMetadata? { try? await service.details(index) }

    /// Opens a level directly, without the transition (launch argument).
    func jump(to level: WorldLevel) {
        guard level == .galaxy || world.system(level.systemID) != nil else { return }
        world.level = level; world.displayed = level
        world.speed = WorldState.defaultSpeed(level)
        if let system = world.system(level.systemID) {
            world.camera = level.isStar ? world.starCamera(system)
                : level.depth == 1 ? world.systemCamera(system) : world.planetCamera(level)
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

    /// The system shown now (any world view), or the selected star's system in the galaxy view.
    var exportableSystem: StarSystem? { world.currentSystem }

    /// "Exportera stjärnsystem…": writes the system as `.planetsystem` for PlanetGen (#34).
    func exportSystem() {
        guard let system = exportableSystem else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.planetSystem]
        panel.nameFieldStringValue = SystemBody.slug(system.sharedStarId) + "." + PlanetSystemDocument.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try system.planetSystemDocument().write(to: url) }
        catch { self.error = String(localized: "Systemet kunde inte sparas: \(error.localizedDescription)") }
    }

    /// A file from Finder, the Dock or the menu: a star pack or a star system.
    func openFile(_ url: URL) {
        if url.pathExtension.lowercased() == PlanetSystemDocument.fileExtension { openSystemFile(url) } else { openStarPack(url) }
    }

    func openSystemFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.planetSystem]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openSystemFile(url)
    }

    /// A `.planetsystem` opened from Finder or the menu: installed in the user's Systems folder, then shown.
    func openSystemFile(_ url: URL) {
        do {
            let kit = try UserSystems.install(url)
            var system = StarSystem.imported(kit)
            Task {
                let catalogId = system.star.catalogId
                if let catalogId, let index = try? await service.renderIndices(ids: [catalogId])[catalogId] {
                    system.star.renderIndex = index
                    if stars.indices.contains(index) { system.originLy = stars[index].position }
                }
                world.replace(system)
                openSystem(world.systemByRenderIndex[system.star.renderIndex ?? -1] ?? system.id)
            }
        } catch { self.error = String(localized: "\(url.lastPathComponent) kunde inte öppnas: \(error.localizedDescription)") }
    }
    var nebulaError: String?
    /// Render index -> display name for the world-view sky labels (built once from namedStars).
    @ObservationIgnored var skyNameCache: [Int: String]?
    @ObservationIgnored var skyLabelCache: (key: SkyLabelKey, stars: [SkyStar])?

    func refreshCount() { hover(nil); visibleCount = stars.reduce(0) { $0 + (filter.includes($1) ? 1 : 0) } }
    func search() {
        searchTask?.cancel()
        let query = query
        let layers = searchLayers
        nebulaResults = NebulaCatalog.search(nebulae.filter { $0.layers == 0 || $0.layers & layers != 0 }, query)
        // No query, no hits: clear at once instead of after the debounce.
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { results = []; return }
        searchTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(180))
                let hits = try await service.search(query, layers: layers)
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
                }
            } catch { /* Hover must not interrupt exploration with an error panel. */ }
        }
    }

    func pick(_ hit: SceneHit) {
        switch hit {
        case .star(let index):
            Task {
                do { selected = try await service.details(index); selectedNebula = nil }
                catch { self.error = error.localizedDescription }
            }
        case .nebula(let index):
            guard nebulae.indices.contains(index) else { return }
            selectedNebula = nebulae[index]; selected = nil
        }
    }
    func focus(_ metadata: StarMetadata) {
        guard stars.indices.contains(metadata.index) else { return }
        // World views: turn towards the star on this system's sky instead of leaving for the galaxy.
        if world.displayed != .galaxy, let system = world.system(world.displayed.systemID) {
            let offset = stars[metadata.index].position - system.originLy
            if simd_length(offset) > 0.01 { lookAtSky(direction: simd_normalize(offset), pick: .star(metadata.index)) }
            return
        }
        hover(nil)
        selected = metadata
        selectedNebula = nil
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
        if world.displayed != .galaxy, let system = world.system(world.displayed.systemID),
           let index = nebulae.firstIndex(where: { $0.id == nebula.id }) {
            let offset = SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2]) - system.originLy
            nebulaFilter.enabled = true; nebulaFilter.kinds.insert(nebula.type); world.showSkyNebulae = true
            if simd_length(offset) > 1e-6 { lookAtSky(direction: simd_normalize(offset), pick: .nebula(index)) }
            return
        }
        hover(nil)
        selectedNebula = nebula; selected = nil
        nebulaFilter.enabled = true
        nebulaFilter.kinds.insert(nebula.type)
        // Frame the whole object: its largest extent fills about two thirds of the view.
        fly(to: nebula.scenePosition, radius: max(3, nebula.boundingRadius * 3.2))
    }
    /// Flies to a star by render index (homeworld list, world-view cards).
    func focus(renderIndex index: Int) {
        Task {
            do { if let metadata = try await service.details(index) { focus(metadata) } }
            catch { self.error = error.localizedDescription }
        }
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
    /// Replaces the nebula list (from the loaded packs). Picks are array indices, so they are cleared; the selected
    /// nebula stays selected when the new list still has it.
    func setNebulae(_ list: [Nebula]) {
        let selectedID = selectedNebula?.id
        nebulae = list
        hoveredNebula = nil
        nebulaResults = NebulaCatalog.search(nebulae, query)
        selectedNebula = selectedID.flatMap { id in list.first { $0.id == id } }
        world.selectedSky = nil; world.hoveredSky = nil
    }

    /// Distance (ly) from the focus point to a catalog star.
    func focusDistance(_ index: Int) -> Double? {
        stars.indices.contains(index) ? focusPoint.distanceLy(to: stars[index].position) : nil
    }
    func focusDistance(_ nebula: Nebula) -> Double {
        focusPoint.distanceLy(to: SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2]))
    }
    /// Nearest visible homeworld from the loaded packs (the Sun included); falls back to the nebula catalog's field.
    func nearestHomeworld(_ nebula: Nebula) -> (name: String, distanceLy: Double)? {
        let position = SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2])
        return nearestWorldHomeworld(visibleWorldTags, stars: stars, names: worldNames, to: position)
            ?? nebula.nearestHomeworld.map { ($0.name, $0.distanceLy) }
    }
    /// World tags of the visible pack layers.
    var visibleWorldTags: [Int: StarPack.WorldTag] { worldTags.visible(starLibrary.layerMask) }
    /// Visible homeworlds, by name, for the sidebar list.
    var homeworlds: [(index: Int, name: String, tag: StarPack.WorldTag)] {
        let names = worldNames
        return visibleWorldTags.filter(\.value.homeworld)
            .map { (index: $0.key, name: names[$0.key] ?? String(localized: "Hemvärld"), tag: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
