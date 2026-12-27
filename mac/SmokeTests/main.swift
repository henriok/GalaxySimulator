import Foundation
import PlanetCore
import ImageIO
import Metal
import simd

/// Nebula layer: catalog, search, picking, labels and an offscreen render of each type.
func nebulaSmoke(root: URL, device: MTLDevice, library: MTLLibrary, queue: MTLCommandQueue, stars: [RenderStar]) throws {
    let nebulae = try NebulaCatalog.load(root.appendingPathComponent("data/nebulae.json"))
    try require(nebulae.count > 50, "Expected nebula catalog")
    // Every nebula gets a description: a hand-written note (ids must exist) or one built from its data.
    let notes = NebulaNotes.load(root.appendingPathComponent("data/nebula_notes.json"))
    try require(notes.count > 100, "nebula notes (\(notes.count))")
    try require(notes.keys.filter { id in nebulae.contains { $0.id == id } }.count > 80, "nebula notes match catalogue ids")
    for nebula in nebulae {
        let text = NebulaNotes.text(for: nebula, notes: notes).text
        try require(text.count > 80 && !text.contains(" nan ") && !text.contains(" inf "), "description of \(nebula.id): \(text)")
    }
    print("SAMPLE: \(NebulaNotes.text(for: nebulae.first { $0.name.hasPrefix("Sh 2-") }!, notes: notes).text)")
    print("SAMPLE: \(NebulaNotes.text(for: nebulae.first { $0.type == .planetary && notes[$0.id] == nil }!, notes: notes).text)")
    // The library pack (tools/galaxy-pack/nebulae.py) must carry the same nebulae as the JSON source.
    let packURL = root.appendingPathComponent("builds/Library/packs/nebulae.gspack")
    if FileManager.default.fileExists(atPath: packURL.path) {
        let pack = try StarPack(url: packURL)
        let fromPack = try pack.nebulae().compactMap { Nebula(MergedCatalog.MergedNebula(nebula: $0, layers: 2)) }
        try require(Set(fromPack.map(\.id)) == Set(nebulae.map(\.id)), "Nebula pack matches data/nebulae.json")
        if let a = fromPack.first(where: { $0.id == "m42" }), let b = nebulae.first(where: { $0.id == "m42" }) {
            try require(a.positionLy == b.positionLy && a.sizeLy == b.sizeLy && a.seed == b.seed && a.aliases == b.aliases,
                        "Nebula pack record equals the JSON record")
        }
        var hidden = NebulaFilter(); hidden.layerMask = 1
        try require(fromPack.allSatisfy { !hidden.includes($0) }, "Hidden pack layer hides its nebulae")
        print("Nebula pack: \(fromPack.count) nebulae, layer filter OK")
    }
    try require(MemoryLayout<GPUNebula>.stride == 80, "Nebula GPU record alignment")
    try require(MemoryLayout<NebulaUniforms>.stride == 176, "Nebula uniform alignment")
    try require(MemoryLayout<NebulaLight>.stride == 32, "Nebula light alignment")
    let started = Date()
    let lights = nebulaLights(nebulae: nebulae, stars: stars)
    let litCount = lights.filter { !$0.isEmpty }.count
    print("Nebula lights: \(litCount) lit nebulae, \(lights.map(\.count).reduce(0, +)) lights in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    try require(litCount > 0, "Some nebulae should be lit by catalog stars")
    try require(zip(nebulae, lights).allSatisfy { !($0.shell || $0.type == .dark) || $1.isEmpty }, "Shells and dark clouds are unlit")
    if let pleiades = nebulae.firstIndex(where: { $0.aliases.contains { $0.contains("M 45") } || $0.name.contains("Plejad") }) {
        print("Pleiades lights: \(lights[pleiades].count)")
    }
    for (query, expected) in [("Orion", "Orionnebulosan"), ("M 27", "Hantelnebulosan (M27)"), ("helix nebula", "Helixnebulosan"),
                              ("Kolsacken", "Kolsäcken"), ("Supernovarest", nil), ("M 8", "Lagunnebulosan (M8)"),
                              ("Trifid", "Trifidnebulosan (M20)"), ("Omega Nebula", "Omeganebulosan (M17)"),
                              ("Pipe", "Pipenebulosan")] as [(String, String?)] {
        // M17 lies 6,500 ly away, beyond the public 4,500 ly nebula horizon.
        if query == "Omega Nebula" && !nebulae.contains(where: { $0.name.hasPrefix("Omeganebulosan") }) { continue }
        let hits = NebulaCatalog.search(nebulae, query)
        try require(!hits.isEmpty, "Nebula search: \(query)")
        if let expected { try require(hits.first?.name == expected, "Nebula search \(query) -> \(hits.first?.name ?? "-")") }
    }
    try require(NebulaCatalog.search(nebulae, "Supernovarest").allSatisfy { $0.type == .snr }, "Type search returns that type")
    // Culling: from the default view most of the far catalogue is sub-pixel or off-screen,
    // but the selected nebula always survives.
    let overview = OrbitCamera(), drawableSize = CGSize(width: 2560, height: 1600)
    let culled = visibleNebulae(nebulae, filter: NebulaFilter(), camera: overview, drawable: drawableSize)
    let all = visibleNebulae(nebulae, filter: NebulaFilter(), camera: overview)
    print("Nebula culling: \(culled.count) of \(all.count) drawn from the default view")
    try require(culled.count < all.count && !culled.isEmpty, "Nebula culling")
    let far = nebulae.indices.max { nebulae[$0].distanceLy < nebulae[$1].distanceLy }!
    try require(visibleNebulae(nebulae, filter: NebulaFilter(), camera: overview, drawable: drawableSize,
                               selectedID: nebulae[far].id).contains(far), "Selected nebula is never culled")
    try require(zip(all.dropLast(), all.dropFirst()).allSatisfy {
        simd_distance(nebulae[$0].scenePosition, overview.position) >= simd_distance(nebulae[$1].scenePosition, overview.position)
    }, "Far-to-near order")
    let size = CGSize(width: 512, height: 512)
    for kind in NebulaKind.allCases {
        let nebula = try { () -> Nebula in
            guard let found = nebulae.filter({ $0.type == kind }).max(by: { $0.boundingRadius < $1.boundingRadius }) else {
                throw CatalogError.invalid("Missing type \(kind)")
            }
            return found
        }()
        var camera = OrbitCamera()
        camera.target = nebula.scenePosition
        camera.radius = nebula.boundingRadius * 3.2
        let center = CGPoint(x: 256, y: 256)
        var filter = NebulaFilter()
        let index = nebulae.firstIndex { $0.id == nebula.id }!
        let picked = sceneNebula(nebulae: nebulae, filter: filter, camera: camera, point: center, size: size)
        try require(picked.map { nebulae[$0].boundingRadius <= nebula.boundingRadius } == true, "Centered nebula is pickable: \(nebula.name)")
        let labels = sceneLabels(stars: [], namedStars: [], selectedIndex: nil, enabled: false, filter: SceneFilter(), camera: camera,
                                 size: size, nebulae: nebulae, nebulaFilter: filter, selectedNebula: nebula.id)
        try require(labels.count == 1 && labels[0].hit == .nebula(index), "Selected nebula label")
        filter.kinds.remove(kind)
        try require(sceneNebula(nebulae: nebulae, filter: filter, camera: camera, point: center, size: size)
                        .map { nebulae[$0].type != kind } ?? true, "Filtered type not pickable")
        let lit = try renderNebula(nebula, camera: camera, device: device, library: library, queue: queue,
                                   background: kind == .dark ? 200 : 0, lights: lights[index])
        print("Nebula \(kind.rawValue) '\(nebula.name)' (\(Int(nebula.sizeLy[0])) ly): \(lit) changed pixels")
        try require(lit > 500, "Nebula \(nebula.name) should cover pixels, got \(lit)")
        if kind == .dark {
            // Over empty sky (the clear colour) a dark cloud must be invisible: never darker than the background.
            let visible = try renderNebula(nebula, camera: camera, device: device, library: library, queue: queue,
                                           background: 0, lights: [], srgb: true)
            try require(visible == 0, "Dark cloud over empty sky must match the background, \(visible) pixels differ")
        }
        // Inside the volume the fullscreen path must still render without NaNs washing out the frame.
        camera.radius = nebula.boundingRadius * 0.2
        _ = try renderNebula(nebula, camera: camera, device: device, library: library, queue: queue, background: 0)
    }
    print("PASS: nebula layer (\(nebulae.count) objects)")
}

/// Independent reference counts straight from the catalog's SQLite metadata.
func sqliteCount(_ database: URL, _ sql: String) throws -> Int {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    process.arguments = ["-readonly", database.path, sql]
    process.standardOutput = pipe
    try process.run(); process.waitUntilExit()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    guard process.terminationStatus == 0, let count = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        throw CatalogError.invalid("sqlite3 failed: \(sql)")
    }
    return count
}

func loadPlanets(_ root: URL, _ catalog: Catalog) throws -> [PlanetSystem] {
    let systems = try PlanetCatalog.load(root.appendingPathComponent("mac/Catalog/planets.json"))
    let indices = try catalog.renderIndices(ids: systems.map(\.starId))
    return systems.compactMap { $0.resolving(indices) }
}

func renderIndex(_ catalog: Catalog, _ id: String) throws -> Int {
    guard let index = try catalog.renderIndices(ids: [id])[id] else { throw CatalogError.invalid("\(id) missing from the catalog") }
    return index
}

/// The Koinon chart pack (GS_KOINON_PACK, built by scripts/test_mac.sh from the private repo) merged into the catalog.
nonisolated var koinonPrivate: Bool { ProcessInfo.processInfo.environment["GS_KOINON_PACK"] != nil }

struct WorldFixture {
    let merged: MergedCatalog
    let tags: [Int: StarPack.WorldTag]
    let names: [Int: String]
    func index(_ name: String) -> Int? { names.first { $0.value == name }?.key }
}

func loadWorld(_ catalog: Catalog) throws -> WorldFixture? {
    guard let path = ProcessInfo.processInfo.environment["GS_KOINON_PACK"] else { return nil }
    let merged = try MergedCatalog(base: catalog, packs: [try StarPack(url: URL(fileURLWithPath: path))])
    let tags = merged.worldTags.mapValues(\.tag)
    var names: [Int: String] = [:]
    for (index, tag) in tags { names[index] = tag.name }
    return WorldFixture(merged: merged, tags: tags, names: names)
}

/// World tags from the Koinon pack: real stars annotated in place, homeworlds, labels and thinning centres.
func worldTagSmoke(catalog: Catalog) throws {
    guard let world = try loadWorld(catalog) else { print("SKIP: Koinon pack (private repo missing)"); return }
    let merged = world.merged
    try require(merged.layers.last?.starCount == 356, "Koinon pack has 356 stars")
    try require(merged.stars.count == catalog.stars.count + 352, "Only the fictional stars are added")
    // The real chart stars sit on their catalogue stars; α Cen B has no affiliation of its own, only the layer.
    let packBit = UInt32(1) << UInt32(merged.layers.last!.bit)
    for id in ["sun", "simbad-3396054", "simbad-3396297", "gaia-dr4-2452378776434477184"] {
        guard let index = try catalog.renderIndices(ids: [id])[id] else { try require(false, "\(id) missing from the catalog"); continue }
        try require(merged.stars[index].layers & packBit != 0, "\(id) belongs to the Koinon layer")
        try require(id == "simbad-3396297" || world.tags[index]?.affiliation == "Solborna", "\(id) carries its Koinon affiliation")
    }
    let sun = try catalog.renderIndices(ids: ["sun"])["sun"]!
    try require(world.tags[sun]?.homeworld == true && world.names[sun] == "Solen", "Solen is a Koinon homeworld")
    try require(world.tags.values.filter(\.homeworld).count == 9, "Nine homeworlds")
    let centres = homeworldThinningCentres(world.tags, stars: merged.stars)
    try require(centres.count == 8 && centres.count <= thinningMaxCentres, "Eight thinning centres besides the Sun")
    try require(nearestWorldHomeworld(world.tags, stars: merged.stars, names: world.names, to: SIMD3(10, 20, 30))?.name == "Solen",
                "Nearest homeworld near the Sun")
    guard let niva = world.index("Niva") else { try require(false, "Niva missing"); return }
    try require(abs(Double(merged.stars[niva].distance) - 1250) < 1, "Niva is 1250 ly from the Sun")
    var camera = OrbitCamera()
    camera.target = scenePosition(merged.stars[niva]); camera.radius = 30
    let size = CGSize(width: 512, height: 512)
    let labels = sceneLabels(stars: merged.stars, namedStars: [], selectedIndex: nil, enabled: false, filter: SceneFilter(),
                             camera: camera, size: size, worldTags: world.tags, worldNames: world.names, worldLabels: true)
    try require(labels.contains { $0.index == niva && $0.world?.homeworld == true }, "Niva gets a world label")
    let off = sceneLabels(stars: merged.stars, namedStars: [], selectedIndex: nil, enabled: true, filter: SceneFilter(),
                          camera: camera, size: size, worldTags: world.tags, worldNames: world.names, worldLabels: false)
    try require(off.allSatisfy { $0.world == nil }, "World names off hides them")
    try require(nearestSceneStar(stars: merged.stars, filter: SceneFilter(), camera: camera, point: CGPoint(x: 256, y: 256), size: size) == niva,
                "Centered Niva is pickable as an ordinary star")
    var thinned = SceneFilter(); thinned.reliableOnly = false; thinned.thinCore = true; thinned.fullRadius = 0
    try require(world.tags.keys.allSatisfy { thinned.includes(merged.stars[$0]) }, "World stars survive density thinning")
    print("PASS: Koinon pack (\(world.tags.count) tagged stars, \(labels.count) labels around Niva)")
}

/// Black-hole pack descriptions -> mass, period and eccentricity for PlanetKit's BlackHoleRenderer.
func blackHoleSmoke() throws {
    let dormant = StarPack.WorldTag(name: "Gaia-BH1", affiliation: "Gaia DR4 (vilande)", colonyClass: "Dormant black hole", homeworld: false,
                                    description: "Vilande stjärnmasse-svart hål (8.7 M☉) med Elliptical (0.93 M☉) P = 185.42 d e = 0.432 Upptäckt med Gaia DR4 (Gaia-BH1).")
    let xray = StarPack.WorldTag(name: "Cyg X-1", affiliation: "Röntgendubbelstjärna", colonyClass: "X-ray black hole", homeworld: false,
                                 description: "Stjärnmasse-svart hål (~21.2 M☉) i röntgendubbelstjärna med HDE 226868 (O9.7 Iab). Omloppsperiod 5.600 dygn. Första kända.")
    let noPeriod = StarPack.WorldTag(name: "GRS 1716−249", affiliation: nil, colonyClass: "X-ray black hole", homeworld: false,
                                     description: "Stjärnmasse-svart hål (~6 M☉) i röntgendubbelstjärna med okänd donor.")
    let star = StarPack.WorldTag(name: "Niva", affiliation: "Solborna", colonyClass: "I-planet", homeworld: false, description: nil)
    guard let a = BlackHoleInfo(tag: dormant), let b = BlackHoleInfo(tag: xray), let c = BlackHoleInfo(tag: noPeriod) else {
        try require(false, "Black-hole tags parse"); return
    }
    try require(a.kind == .dormant && !a.accreting && a.massSolar == 8.7 && a.periodDays == 185.42 && a.eccentricity == 0.432, "Gaia BH1 fields")
    try require(b.kind == .xray && b.accreting && b.massSolar == 21.2 && b.periodDays == 5.6 && b.eccentricity == nil, "Cyg X-1 fields")
    try require(c.massSolar == 6 && c.periodDays == nil && c.separationAu(companionMassSolar: 1) == nil, "No period, no separation")
    try require(BlackHoleInfo(tag: star) == nil, "Ordinary world tags are not black holes")
    // Gaia BH1: a ≈ 1.4 AU (El-Badry et al. 2023).
    try require(abs((a.separationAu(companionMassSolar: 0.93) ?? 0) - 1.4) < 0.05, "Kepler separation of Gaia BH1")
    print("PASS: black-hole tags (Gaia BH1 a = \(String(format: "%.2f", a.separationAu(companionMassSolar: 0.93)!)) AU)")
}

/// Known variables and debris disks are found by catalog alias (GCVS "V* …", SIMBAD "* …") or common name.
func starFeatureSmoke() throws {
    try require(StarFeatures.variability(aliases: ["Betelgeuse", "HIP 27989"])?.kind == .semiRegular, "Betelgeuse is semi-regular")
    try require(StarFeatures.variability(aliases: ["Gaia DR4 1", "V* del Cep"])?.kind == .cepheid, "δ Cephei is a Cepheid")
    try require(StarFeatures.variability(aliases: ["Sheliak"])?.hasCompanion == true, "β Lyrae has a drawn companion")
    try require(StarFeatures.variability(aliases: ["Vega", "* alf Lyr"]) == nil, "Vega is steady")
    // Star close-up level: parsed from the launch argument, sits beside the planet level under the system.
    try require(WorldLevel(argument: "star:sol") == .star("sol") && WorldLevel.star("sol").parent == .system("sol")
                && WorldLevel.star("sol").depth == 2 && WorldLevel.star("sol").planetID == nil, "star level")
    let sunNotes = StarFeatures.surfaceNotes(.typical(temperatureK: 5772), radiusSolar: 1).map(\.0)
    let vegaNotes = StarFeatures.surfaceNotes(.typical(temperatureK: 9600, radiusSolar: 2.4), radiusSolar: 2.4).map(\.0)
    try require(sunNotes.contains("Solfläckar") && !vegaNotes.contains("Solfläckar") && vegaNotes.contains("Strålningszon ända ut"),
                "surface notes follow convection")
    try require(StarFeatures.belts(aliases: ["* alf Lyr"]).first?.id == "vega-disk", "Vega's debris disk")
    for (alias, v) in StarFeatures.variables {
        try require(v.periodDays > 0 && v.amplitudeMag >= 0 && (v.kind != .eclipsing || v.primaryDepth > 0), "variability of \(alias)")
    }
    print("PASS: star features (\(StarFeatures.variables.count) variable aliases, \(StarFeatures.belts.count) disk aliases)")
}

/// Search markers: on-screen rings and edge arrows for hits behind the camera.
func searchMarkerSmoke() throws {
    let camera = OrbitCamera(), size = CGSize(width: 512, height: 512)
    let ahead = searchMarker(id: "a", position: camera.target, kind: .star, hidden: false, camera: camera, size: size)
    try require(ahead?.onScreen == true && abs(ahead!.point.x - 256) < 1, "Search marker on a visible hit")
    let behind = searchMarker(id: "b", position: camera.position - camera.forward * 100 + camera.right * 10, kind: .star,
                              hidden: false, camera: camera, size: size)
    try require(behind?.onScreen == false && behind!.point.x > 256 && behind!.point.x <= 512, "Edge arrow for a hit behind the camera")
}

/// Focus point: distances and apparent magnitudes relative to the star last flown to.
let lyPerParsecSmoke = 3.261563777

func focusSmoke(root: URL, catalog: Catalog) throws {
    let sirius = try { () -> (RenderStar, StarMetadata) in
        for star in catalog.stars where star.labelable && star.distance > 8 && star.distance < 9 {
            if let metadata = try catalog.metadata(at: Int(star.index)), metadata.name.contains("Sirius") { return (star, metadata) }
        }
        throw CatalogError.invalid("Sirius missing")
    }()
    let fromSun = Double(sirius.1.fields["apparent_mag_sun"]!)!
    let absolute = absoluteMagnitude(apparentFromSun: fromSun, distanceLy: Double(sirius.0.distance), isSun: false)
    // From the Sun the focus formula reproduces the catalog value.
    let sunView = apparentMagnitude(absolute: absolute, positionLy: sirius.0.position, focus: .sun)!
    try require(abs(sunView - fromSun) < 0.01, "Sun focus reproduces apparent_mag_sun (\(sunView) vs \(fromSun))")
    // A remote focus 1250 ly out: the Sun is M_V 4.83 at 1250 ly ≈ 12.75 mag.
    let remote = FocusPoint(id: "remote", name: "Fjärran", positionLy: SIMD3(0, -1250, 0))
    let fromRemote = apparentMagnitude(absolute: absolute, positionLy: sirius.0.position, focus: remote)!
    let expected = absolute + 5 * log10(simd_distance(sirius.0.position, remote.positionLy) / lyPerParsecSmoke / 10)
    try require(abs(fromRemote - expected) < 0.01, "Remote focus distance modulus (\(fromRemote) vs \(expected))")
    let sunFromRemote = apparentMagnitude(absolute: absoluteMagnitude(apparentFromSun: -26.74, distanceLy: 0, isSun: true),
                                          positionLy: .zero, focus: remote)!
    try require(abs(sunFromRemote - 12.747) < 0.01, "Sun seen from 1250 ly \(sunFromRemote)")
    // Private build: the focus formula reproduces the pipeline's apparent_mag_niva.
    if let catalogNiva = sirius.1.fields["apparent_mag_niva"].flatMap(Double.init),
       let world = try loadWorld(catalog), let nivaIndex = world.index("Niva") {
        let niva = FocusPoint(id: "niva", name: "Niva", positionLy: world.merged.stars[nivaIndex].position)
        let fromNiva = apparentMagnitude(absolute: absolute, positionLy: sirius.0.position, focus: niva)!
        try require(abs(fromNiva - catalogNiva) < 0.05, "Niva focus matches apparent_mag_niva (\(fromNiva) vs \(catalogNiva))")
    }
    // The focus star itself has no apparent magnitude.
    let self_ = FocusPoint(id: sirius.1.id, name: sirius.1.name, positionLy: sirius.0.position)
    try require(apparentMagnitude(absolute: absolute, positionLy: sirius.0.position, focus: self_) == nil, "Focus star itself")
    try require(!visibilityDescription(1.0).contains("inte") && visibilityDescription(7).contains("inte synlig"), "Visibility wording")
    try require(focusUniform(.sun) == .zero && focusUniform(remote).w == 1, "GPU focus uniform")
    print("PASS: focus point (Sirius \(String(format: "%.2f", fromSun)) from the Sun, \(String(format: "%.2f", fromRemote)) from 1250 ly)")
}

/// World views: system files decode, terrain is deterministic and recognisable, coordinate frames are sane.
func worldSmoke(root: URL, library: MTLLibrary, planetSystems: [PlanetSystem]) throws {
    var qualityGovernor = QualityGovernor()
    for _ in 0..<2 { try require(qualityGovernor.sample(milliseconds: 30, enabled: true) == 1, "Transient load preserves quality") }
    try require(qualityGovernor.sample(milliseconds: 30, enabled: true) == 0, "Sustained load lowers quality")
    for _ in 0..<9 { try require(qualityGovernor.sample(milliseconds: 8, enabled: true) == 0, "Recovery hysteresis") }
    try require(qualityGovernor.sample(milliseconds: 8, enabled: true) == 1, "Sustained recovery restores quality")
    try require(qualityGovernor.sample(milliseconds: 30, enabled: false) == 1, "Disabled automatic quality stays balanced")
    try require(ObjectProvenance.system(generated: true, forged: false) == .observed, "Archive planet provenance")
    try require(ObjectProvenance.system(generated: true, forged: true) == .invented, "Forge takes precedence")
    try require(ObjectProvenance.system(generated: false, forged: false) == .modeled, "Authored file is not observation proof")
    try require(ObjectProvenance.catalog(source: "fictional") == .invented, "Fictional catalogue")
    try require(ObjectProvenance.catalog(source: "Gaia DR4") == .observed, "Gaia catalogue")
    try require(ObjectProvenance.catalog(source: nil) == .modeled, "Unknown provenance is conservative")
    let systems = try StarSystemCatalog.load(root.appendingPathComponent("mac/Catalog/systems"))
    guard let sol = systems.first(where: { $0.id == "sol" }) else { try require(false, "Solsystemet missing"); return }
    // Solsystemet is a PlanetKit .planetsystem (#34): every planet renders from the spec in the file, untouched.
    try require(RenderContractBridge.contractStarId(sol.star) == "Sol", "Solen is PlanetKit's \"Sol\"")
    let solFile = try PlanetSystemDocument.read(from: root.appendingPathComponent("mac/Catalog/systems/sol.planetsystem")).system
    for planet in sol.planets {
        guard let body = solFile.bodies.first(where: { $0.id == planet.id }) else { try require(false, "\(planet.id) not in sol.planetsystem"); continue }
        try require(RenderContractBridge.spec(for: planet, star: sol.star) == solFile.spec(of: body), "\(planet.id) renders from its file spec")
        try require(body.spec.seed == PlanetSeed.derive(starId: "Sol", bodyId: planet.id), "\(planet.id) keeps PlanetKit's seed")
    }
    try require(sol.star.name == "Solen" && sol.planets.filter { $0.type != .dwarf }.count == 8, "Solen with eight planets")
    try systemFileSmoke(sol)
    // Simulated time is shown from time index 0, not as a calendar date.
    try require(elapsedTimeText(days: 0) == "0 år 0 mån 0 d 00:00", "time index 0")
    try require(elapsedTimeText(days: 365.25 + 30.4375 + 2.25) == "1 år 1 mån 2 d 06:00", "elapsed years, months and days")
    // Pluto: PlanetKit's own seed for the body id "pluto", so PlanetGen and PlanetKit's Pluto–Charon sample match.
    if let pluto = sol.planets.first(where: { $0.id == "pluto" }) {
        try require(pluto.type == .dwarf && pluto.moons?.first?.name == "Charon" && pluto.moons?.count == 5, "Pluto with Charon and four small moons")
        try require(RenderContractBridge.spec(for: pluto, star: sol.star)?.seed == PlanetSeed.derive(starId: "Sol", bodyId: "pluto"), "Pluto's PlanetKit seed")
    } else { try require(false, "Pluto missing") }
    try require(sol.planets.map(\.semiMajorAxisAu) == sol.planets.map(\.semiMajorAxisAu).sorted(), "Planets sorted outwards")
    guard let earth = sol.planets.first(where: { $0.id == "earth" }), let surface = earth.surface else { try require(false, "Jorden survey missing"); return }
    try require(earth.name == "Jorden" && surface.continents.count >= 6 && !surface.ranges.isEmpty, "Jorden survey features")
    try require(sol.planets.first { $0.id == "saturn" }?.rings != nil, "Saturnus rings")
    // Terrain: deterministic, Eurasia is land, the mid-Pacific is ocean, roughly 60-80 % ocean.
    let terrain = TerrainModel(surface), again = TerrainModel(surface)
    let probe = unitVector(latDeg: 48, lonDeg: 40)
    try require(terrain.height(probe) == again.height(probe), "Deterministic height")
    try require(terrain.height(unitVector(latDeg: 55, lonDeg: 80)) > 0, "Siberia is land")
    try require(terrain.height(unitVector(latDeg: 0, lonDeg: -150)) < 0, "Pacific is ocean")
    var ocean = 0, samples = 0
    for lat in stride(from: -80.0, through: 80, by: 5) {
        for lon in stride(from: -180.0, to: 180, by: 5) {
            samples += 1
            if terrain.height(unitVector(latDeg: lat, lonDeg: lon)) < 0 { ocean += 1 }
        }
    }
    let fraction = Double(ocean) / Double(samples)
    try require(fraction > 0.5 && fraction < 0.85, "Ocean fraction \(fraction)")
    let mesh = buildPlanetMesh(terrain: terrain, subdivisions: 4, relief: 0.02)
    try require(!mesh.indices.isEmpty && mesh.indices.allSatisfy { Int($0) < mesh.vertices.count }, "Planet mesh indices")
    // Coordinates: lat/lon round trip; Jorden's pole at dec +90 puts Polaris (dec 89.3) at ~57.7° altitude from Göteborg.
    let ll = latLon(unitVector(latDeg: 57.7, lonDeg: 12))
    try require(abs(ll.lat - 57.7) < 1e-3 && abs(ll.lon - 12) < 1e-3, "lat/lon round trip")
    for angle in [0.0, 1.3, 4.0] {
        let m = horizonMatrix(pole: SIMD3(0, 0, 1), rotationAngle: angle, latDeg: 57.7, lonDeg: 12)
        let polaris = m * icrsVector(raDeg: 37.95, decDeg: 89.26)
        try require(abs(asin(polaris.y) * 180 / .pi - 57.7) < 1.0 && polaris.z > 0, "Polaris altitude and north")
    }
    try require(daylightFactor(sunAltitude: 0.5) == 1 && daylightFactor(sunAltitude: -0.4) == 0, "Daylight factor")
    let p = keplerPosition(meanAnomaly: 0, eccentricity: 0.5)
    try require(abs(p.x - 0.5) < 1e-9 && abs(p.y) < 1e-9, "Kepler perihelion")
    try require(WorldLevel(argument: "surface:sol/earth") == .surface("sol", "earth") && WorldLevel(argument: "system:sol") == .system("sol"),
                "Launch argument parsing")
    // Generated exoplanet systems: one per host, deterministic.
    let generated = planetSystems.map { StarSystem.generated(from: $0, stellar: .derive(teffK: nil, spectralClass: nil, luminositySolar: nil, massSolar: nil, absoluteMagnitude: nil)) }
    try require(generated.count == planetSystems.count && generated.allSatisfy { !$0.planets.isEmpty }, "Generated systems")
    let first = StarSystem.generated(from: planetSystems[0], stellar: .derive(teffK: nil, spectralClass: nil, luminositySolar: nil, massSolar: nil, absoluteMagnitude: nil))
    try require(first.planets.map(\.radiusEarth) == generated[0].planets.map(\.radiusEarth), "Generated systems deterministic")
    try require(!generated.flatMap(\.planets).contains { $0.description?.contains("mininepunus") == true }, "mini-Neptunus spelling")
    // Invented planets carry a stored spec whose features are the surface view's geography (#34).
    for planet in generated.flatMap(\.planets) where planet.fab != nil {
        guard let spec = planet.storedSpec else { try require(false, "\(planet.id) has no stored spec"); continue }
        try require(spec.features.filter { $0.kind == .landmass }.count == planet.surface?.continents.count ?? 0,
                    "\(planet.id): PlanetKit draws the surface view's continents")
    }
    try forgedMoonSmoke()
    for name in ["planetVertex", "planetFragment", "cloudFragment", "atmosphereFragment", "ringVertex", "ringFragment",
                 "skyVertex", "skyFragment", "skyStarVertex", "skyStarFragment", "lineVertex", "glowVertex",
                 "skyNebulaVertex", "skyNebulaFragment"] {
        try require(library.makeFunction(name: name) != nil, "World shader \(name)")
    }
    print("PASS: world views (\(systems.count) system files, Jorden \(Int(fraction * 100)) % ocean, \(generated.count) generated systems)")
}

/// Invented systems: moons stay few, inside the Hill sphere and outside the Roche zone; belts avoid planets;
/// all of it deterministic.
func forgedMoonSmoke() throws {
    var moons = 0, giantsWithMoons = 0, giants = 0, belts = 0
    for i in 0..<300 {
        let teff = [3400.0, 5200, 5800, 6500, 9000][i % 5]
        let stellar = StellarParameters.derive(teffK: teff, spectralClass: nil, luminositySolar: nil, massSolar: nil, absoluteMagnitude: nil)
        let make = { StarSystem.forged(id: "t\(i)", name: "T\(i)", renderIndex: nil, catalogId: "gaia-dr4-\(900_000 + i)",
                                       stellar: stellar, positionLy: .zero) }
        let system = make(), again = make()
        try require(system.planets.map { $0.moons?.map(\.distanceKm) ?? [] } == again.planets.map { $0.moons?.map(\.distanceKm) ?? [] }
                    && system.belts == again.belts, "forged moons and belts are deterministic")
        belts += system.belts.count
        for belt in system.belts {
            try require(!system.planets.contains { $0.semiMajorAxisAu > belt.innerAU && $0.semiMajorAxisAu < belt.outerAU },
                        "\(belt.id) of T\(i) contains no planet")
        }
        for planet in system.planets {
            let list = planet.moons ?? []
            moons += list.count
            if planet.type == .gasGiant { giants += 1; if !list.isEmpty { giantsWithMoons += 1 } }
            try require(list.count <= 5, "\(planet.name): at most a handful of moons")
            let radiusKm = planet.radiusEarth * 6371
            for moon in list {
                try require(moon.distanceKm >= 2.5 * radiusKm, "\(moon.name) outside the Roche zone")
                try require(moon.radiusKm < radiusKm * 0.55 && moon.radiusKm <= 3500, "\(moon.name) smaller than its planet")
            }
            try require(list.map(\.distanceKm) == list.map(\.distanceKm).sorted(), "\(planet.name) moons inner to outer")
        }
    }
    try require(giants == 0 || Double(giantsWithMoons) / Double(giants) > 0.7, "most forged gas giants have moons")
    try require(moons > 0 && belts > 0, "forged moons (\(moons)) and belts (\(belts))")
}

/// Planet systems: every linked host (the starter catalog holds a few hundred), 100 featured, few Kepler/K2 among
/// the featured, labels for hosts.
func planetSmoke(root: URL, catalog: Catalog) throws {
    let all = try loadPlanets(root, catalog)
    try require(all.count > 100 && Set(all.map(\.renderIndex)).count == all.count, "distinct planet hosts beyond the featured 100")
    let systems = all.filter(\.featured)
    try require(systems.count <= 100 && systems.count > 50, "featured systems (\(systems.count))")
    for system in systems {
        let star = catalog.stars[system.renderIndex]
        try require(abs(Double(star.distance) - system.distanceLy) < 0.01, "\(system.host) uses the catalog distance")
    }
    let kepler = systems.filter { $0.planets.contains { $0.facility.contains("Kepler") || $0.facility.contains("K2") } }.count
    try require(kepler <= 10, "Kepler field must not dominate (\(kepler))")
    for host in ["TRAPPIST-1", "Proxima Cen", "tau Cet"] {
        try require(systems.contains { $0.host == host }, "\(host) is selected")
    }
    let trappist = systems.first { $0.host == "TRAPPIST-1" }!
    var camera = OrbitCamera(); camera.target = scenePosition(catalog.stars[trappist.renderIndex]); camera.radius = 5
    var filter = SceneFilter(); filter.reliableOnly = false
    let labels = sceneLabels(stars: catalog.stars, namedStars: [], selectedIndex: nil, enabled: true, filter: filter, camera: camera,
                             size: CGSize(width: 512, height: 512), planetHosts: systems.map { ($0.renderIndex, $0.host) })
    try require(labels.contains { $0.index == trappist.renderIndex && $0.name == "TRAPPIST-1" }, "Planet host label")
    print("PASS: planet systems (\(all.count) hosts, \(systems.count) featured, \(systems.reduce(0) { $0 + $1.planets.count }) planets, \(kepler) Kepler/K2)")
}

/// Thinned core: CPU counts, smooth density at the 100 pc seam, and GPU agreement on a vertex-only pass.
func thinningSmoke(root: URL, catalog: Catalog, device: MTLDevice, library: MTLLibrary, queue: MTLCommandQueue) throws {
    var filter = SceneFilter(); filter.reliableOnly = false; filter.thinCore = true
    let world = try loadWorld(catalog)
    filter.homeworldCentres = world.map { homeworldThinningCentres($0.tags, stars: $0.merged.stars) } ?? []
    try require(filter.homeworldCentres.count == (koinonPrivate ? 8 : 0) && filter.homeworldCentres.count <= thinningMaxCentres, "Homeworld thinning centres")
    let kept = catalog.stars.filter { filter.includes($0) }
    // Homeworld bubbles: the catalog already holds the 30 ly taper, so the default slider keeps (almost) all of them.
    let bubble = koinonPrivate ? catalog.stars.filter { $0.distance > coreEdgeLy && filter.thinningDistance($0) < coreEdgeLy } : []
    if koinonPrivate {
    let bubbleKept = bubble.filter { filter.includes($0) }.count
    try require(bubble.count > 10000 && bubbleKept > bubble.count * 97 / 100, "Bubbles keep \(bubbleKept) of \(bubble.count)")
    var narrow = filter; narrow.fullRadius = 5
    let narrowKept = bubble.filter { narrow.includes($0) }.count
    try require(narrowKept < bubbleKept, "A smaller full radius thins the bubbles too (\(narrowKept) vs \(bubbleKept))")
    print("PASS: homeworld bubbles keep \(bubbleKept) of \(bubble.count) (\(narrowKept) at 5 ly)")
    }
    let core = kept.filter { $0.distance < coreEdgeLy }.count
    try require(kept.contains { $0.isSun } && kept.contains { $0.index == 42 }, "Sun and Tau Ceti stay")
    try require(core > 3000 && core < 40000, "Thinned core keeps \(core) stars")
    // Shell densities (per ly^3) just inside and outside the core edge should be within a factor 3.
    func density(_ a: Float, _ b: Float) -> Double {
        let n = kept.filter { $0.distance >= a && $0.distance < b }.count
        return Double(n) / (4.0 / 3.0 * .pi * (pow(Double(b), 3) - pow(Double(a), 3)))
    }
    // Shells right at the 100 pc edge: further in, the thinning limit is deliberately still brighter than the outer field's.
    let inside = density(290, 326), outside = density(326, 420)
    try require(inside / outside < 3 && outside / inside < 3, "Density seam \(inside) vs \(outside)")
    print("PASS: thinned core keeps \(core) stars; seam density \(String(format: "%.2e / %.2e", inside, outside))")
    // v0.8.0: the catalog core is already baked at 30 ly, so the default slider removes (almost) nothing,
    // and always-kept stars (exoplanet hosts, corridor members) survive even the 5 ly setting.
    let catalogCore = catalog.stars.filter { $0.distance < coreEdgeLy }.count
    try require(catalogCore - core < max(200, catalogCore / 100), "Baked core: \(core) of \(catalogCore) kept at 30 ly")
    let flagged = catalog.stars.filter { $0.alwaysKept }
    var tiny = filter; tiny.fullRadius = 5
    try require(flagged.count > (catalog.stars.count < 50_000 ? 5 : 50) && flagged.allSatisfy { tiny.includes($0) }, "Always-kept stars survive (\(flagged.count))")
    print("PASS: baked core \(catalogCore) stars, \(flagged.count) always kept")
    // The GPU mirror: count vertices that survive the filter using a tiny sample through a point pipeline.
    struct Probe { var high: SIMD4<Float>; var low: SIMD4<Float>; var info: SIMD4<UInt32> }
    let sample = Array(catalog.stars.filter { $0.distance < 326 }.prefix(20000)) + bubble
        + catalog.stars.filter { $0.alwaysKept && $0.distance > 50 }
    let cpu = sample.filter { filter.includes($0) }.count
    let gpu = sample.map { star in
        // Real scene positions (high/low split) so the homeworld distances are evaluated on the GPU.
        let position = scenePosition(star), high = SIMD3<Float>(position)
        return Probe(high: SIMD4(high, star.magnitude ?? .infinity), low: SIMD4(SIMD3<Float>(position - SIMD3<Double>(high)), star.distance),
              info: SIMD4(star.index, star.flags, 0xFFFFFFFF, star.extinction.bitPattern))
    }
    // Every probe sits at the camera target, so each visible star lights the centre pixel; draw one at a time is too slow,
    // so compare against the CPU through additive alpha: each kept star adds exactly one unit to an r32Float target.
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
    descriptor.usage = [.renderTarget]; descriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: descriptor),
          let buffer = gpu.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else {
        throw CatalogError.invalid("Cannot allocate thinning probe")
    }
    let pipelineDescriptor = MTLRenderPipelineDescriptor()
    pipelineDescriptor.vertexFunction = library.makeFunction(name: "starThinningProbe")
    pipelineDescriptor.fragmentFunction = library.makeFunction(name: "starThinningCount")
    pipelineDescriptor.colorAttachments[0].pixelFormat = .r32Float
    pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
    pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
    pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .one
    let pipeline = try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
    guard let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
        throw CatalogError.invalid("Cannot create thinning pass")
    }
    var radius = filter.thinningUniform
    encoder.setRenderPipelineState(pipeline)
    encoder.setVertexBuffer(buffer, offset: 0, index: 0)
    encoder.setVertexBytes(&radius, length: 4, index: 1)
    var centres = thinningCentres(filter.homeworldCentres), count = UInt32(filter.homeworldCentres.count)
    encoder.setVertexBytes(&centres, length: MemoryLayout<SIMD4<Float>>.stride * thinningMaxCentres, index: 2)
    encoder.setVertexBytes(&count, length: 4, index: 3)
    encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: gpu.count)
    encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
    var value: Float = 0
    texture.getBytes(&value, bytesPerRow: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0)
    // Fast-math log10/log on the GPU flips a few stars sitting exactly on the limit.
    try require(abs(Int(value) - cpu) <= max(5, cpu / 200), "GPU thinning keeps \(Int(value)), CPU \(cpu)")
    print("PASS: GPU thinning matches CPU (\(cpu) of \(sample.count))")
}

/// Renders one nebula over a uniform background and counts pixels that differ from it.
func renderNebula(_ nebula: Nebula, camera: OrbitCamera, device: MTLDevice, library: MTLLibrary,
                  queue: MTLCommandQueue, background: UInt8, lights: [NebulaLight] = [], srgb: Bool = false) throws -> Int {
    let format: MTLPixelFormat = srgb ? .rgba8Unorm_srgb : .rgba8Unorm
    let pipeline = try makeNebulaPipeline(device: device, library: library, pixelFormat: format)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 512, height: 512, mipmapped: false)
    descriptor.usage = [.renderTarget]; descriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: descriptor) else { throw CatalogError.invalid("Nebula texture") }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    // sRGB mode clears with the real scene background (linear), like the app.
    let value = Double(background) / 255
    pass.colorAttachments[0].clearColor = srgb
        ? MTLClearColor(red: Double(sceneBackground.x), green: Double(sceneBackground.y), blue: Double(sceneBackground.z), alpha: 1)
        : MTLClearColor(red: value, green: value, blue: value, alpha: 1)
    var records = [gpuNebula(nebula, selected: false, lightCount: lights.count)]
    var packed = lights + Array(repeating: NebulaLight(position: .zero, color: .zero), count: nebulaMaxLights - lights.count)
    var uniforms = nebulaUniforms(camera: camera, drawable: CGSize(width: 512, height: 512), brightness: 1)
    guard let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass),
          let buffer = device.makeBuffer(bytes: &records, length: MemoryLayout<GPUNebula>.stride),
          let lightBuffer = device.makeBuffer(bytes: &packed, length: MemoryLayout<NebulaLight>.stride * nebulaMaxLights) else {
        throw CatalogError.invalid("Nebula render pass")
    }
    encoder.setRenderPipelineState(pipeline)
    encoder.setVertexBuffer(buffer, offset: 0, index: 0)
    encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
    encoder.setFragmentBuffer(lightBuffer, offset: 0, index: 2)
    encoder.setVertexBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 1)
    encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
    if let error = command.error { throw error }
    var pixels = [UInt8](repeating: 0, count: 512 * 512 * 4)
    texture.getBytes(&pixels, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
    if let directory = ProcessInfo.processInfo.environment["NEBULA_SNAPSHOTS"] {
        // Optional visual check: write the offscreen render as PNG.
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(nebula.type.rawValue)-\(Int(camera.radius)).png")
        if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil); CGImageDestinationFinalize(destination)
        }
    }
    if srgb {
        // Compare against the untouched corner pixel (the cleared scene background), allowing 1 step of rounding.
        let reference = Array(pixels[0..<3])
        return stride(from: 0, to: pixels.count, by: 4).filter { i in (0..<3).contains { abs(Int(pixels[i + $0]) - Int(reference[$0])) > 1 } }.count
    }
    return stride(from: 0, to: pixels.count, by: 4).filter { abs(Int(pixels[$0]) - Int(background)) > 2 || abs(Int(pixels[$0 + 2]) - Int(background)) > 2 }.count
}

func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CatalogError.invalid(message) }
}

struct SmokeStar { var high: SIMD4<Float>; var low: SIMD4<Float>; var info: SIMD4<UInt32> }
struct SmokeUniforms {
    var matrix: simd_float4x4
    var originHigh: SIMD4<Float>
    var originLow: SIMD4<Float>
    var viewport: SIMD4<Float>
    var filters: SIMD4<Float>
    var options: SIMD4<UInt32>
}

do {
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    // Star data: GS_CATALOG_DIR (the full public or private catalog) or the bundled starter in mac/Catalog.
    let starDirectory = ProcessInfo.processInfo.environment["GS_CATALOG_DIR"].map { URL(fileURLWithPath: $0) }
        ?? root.appendingPathComponent("mac/Catalog")
    let catalog = try Catalog(directory: starDirectory)
    print("Catalog: \(catalog.stars.count) stars from \(starDirectory.path)")
    var camera = OrbitCamera()
    let center = try { () -> CGPoint in
        guard let point = camera.project(camera.target, size: CGSize(width: 512, height: 512)) else {
            throw CatalogError.invalid("Camera target is not projected")
        }
        return point
    }()
    try require(abs(center.x - 256) < 0.001 && abs(center.y - 256) < 0.001, "Camera target must project to center")
    camera.zoom(-1000)
    try require(camera.radius == 0.05, "Zoom lower bound")
    camera.zoom(1000)
    try require(camera.radius == 150000, "Zoom upper bound")
    camera = OrbitCamera()
    let size = CGSize(width: 512, height: 512)
    let named = try catalog.stars.filter(\.labelable).compactMap { try catalog.metadata(at: Int($0.index)) }
    let sun = try catalog.metadata(at: Int(catalog.stars.first { $0.isSun }!.index))!
    let labels = sceneLabels(stars: catalog.stars, namedStars: named, selectedIndex: sun.index, enabled: false,
                             filter: SceneFilter(), camera: camera, size: size)
    try require(labels.count == 1 && labels[0].index == sun.index, "Selected label remains visible with names disabled")
    let labelPoint = CGPoint(x: labels[0].rect.midX, y: labels[0].rect.midY)
    try require(labels.first { $0.rect.contains(labelPoint) }?.index == sun.index, "Label hit region matches rendered layout")
    try require(sceneLabels(stars: catalog.stars, namedStars: named, selectedIndex: nil, enabled: false,
                            filter: SceneFilter(), camera: camera, size: size).isEmpty, "Hidden names must not have hit regions")
    try require(nearestSceneStar(stars: catalog.stars, filter: SceneFilter(), camera: camera, point: center, size: size) == sun.index,
                "Point picking selects the centered Sun")
    var excluded = SceneFilter(); excluded.maxMagnitude = -100
    try require(nearestSceneStar(stars: catalog.stars, filter: excluded, camera: camera, point: center, size: size) == nil,
                "Filtered stars must not be selectable")
    let device = try { () -> MTLDevice in
        guard let device = MTLCreateSystemDefaultDevice() else { throw CatalogError.invalid("Metal unavailable") }
        return device
    }()
    // Load the same precompiled shader library the app uses.
    let library = try device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[2]))
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "starVertex")
    descriptor.fragmentFunction = library.makeFunction(name: "starFragment")
    descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
    descriptor.colorAttachments[0].isBlendingEnabled = true
    descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
    descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
    let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: false)
    textureDescriptor.usage = [.renderTarget]
    textureDescriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: textureDescriptor), let queue = device.makeCommandQueue() else {
        throw CatalogError.invalid("Cannot allocate Metal smoke-test resources")
    }
    let gpu = catalog.stars.map { star -> SmokeStar in
        let position = scenePosition(star), high = SIMD3<Float>(position)
        return SmokeStar(high: SIMD4(high, star.magnitude ?? .infinity),
                         low: SIMD4(SIMD3<Float>(position - SIMD3<Double>(high)), star.distance),
                         info: SIMD4(star.index, star.flags, star.rgba, star.extinction.bitPattern))
    }
    guard let buffer = gpu.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else {
        throw CatalogError.invalid("Cannot allocate star buffer")
    }
    try require(MemoryLayout<SmokeStar>.stride == 48, "GPU record alignment")
    try require(MemoryLayout<SmokeUniforms>.stride == 144, "GPU uniform alignment")
    func render(maxMagnitude: Float) throws -> Int {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw CatalogError.invalid("Cannot create smoke render pass")
        }
        var uniforms = SmokeUniforms(matrix: camera.matrix(aspect: 1), originHigh: .zero, originLow: .zero,
                                     viewport: SIMD4(512, 512, 1, 0), filters: SIMD4(70000, maxMagnitude, -1, 0), options: SIMD4(1, 0, 0, .max))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SmokeUniforms>.stride, index: 1)
        var centres = thinningCentres([])
        encoder.setVertexBytes(&centres, length: MemoryLayout<SIMD4<Float>>.stride * thinningMaxCentres, index: 2)
        var focus = SIMD4<Float>.zero
        encoder.setVertexBytes(&focus, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: gpu.count)
        encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
        if let error = command.error { throw error }
        var pixels = [UInt8](repeating: 0, count: 512 * 512 * 4)
        texture.getBytes(&pixels, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 0 || pixels[$0 + 1] > 0 || pixels[$0 + 2] > 0 }.count
    }
    let lit = try render(maxMagnitude: 25)
    let dark = try render(maxMagnitude: -100)
    try require(lit > 100, "Expected rendered stars, got \(lit) lit pixels")
    try require(dark == 0, "GPU magnitude filter failed")
    try nebulaSmoke(root: root, device: device, library: library, queue: queue, stars: catalog.stars)
    try worldTagSmoke(catalog: catalog)
    try blackHoleSmoke()
    try starFeatureSmoke()
    try searchMarkerSmoke()
    try focusSmoke(root: root, catalog: catalog)
    try thinningSmoke(root: root, catalog: catalog, device: device, library: library, queue: queue)
    try planetSmoke(root: root, catalog: catalog)
    try skySmoke(root: root, catalog: catalog)
    try worldSmoke(root: root, library: library,
                   planetSystems: try loadPlanets(root, catalog))
    for nameMode in 0...2 {
        for reliable in [false, true] {
            var filter = SceneFilter()
            filter.maxDistance = 100
            filter.maxMagnitude = 10
            filter.names = nameMode; filter.reliableOnly = reliable
            let actual = catalog.stars.filter { filter.includes($0) }.count
            let reference = try sqliteCount(starDirectory.appendingPathComponent("metadata.sqlite"),
                "SELECT count(*) FROM stars WHERE distance_ly <= 100 AND apparent_magnitude <= 10"
                + (reliable ? " AND distance_reliable = 1" : "")
                + ["", " AND (common_name IS NOT NULL OR constellation_name IS NOT NULL)", " AND common_name IS NOT NULL"][nameMode])
            try require(actual == reference, "Filter count \(actual) differs from SQLite reference \(reference)")
            print("Filter names=\(nameMode), reliable=\(reliable): \(actual)")
        }
    }
    print("PASS: \(device.name), \(lit) lit pixels, \(dark) pixels after exclusion; camera and ABI checks passed")
} catch {
    print("FAIL: \(error.localizedDescription)")
    exit(1)
}
