import AppKit
import simd

struct SceneLabel {
    /// Star render index, or -1 for nebula labels.
    let index: Int
    let name: String
    let rect: CGRect
    /// Index into the nebula array for nebula labels.
    var nebula: Int? = nil
    /// Index into the Koinon array for Koinon labels.
    var koinon: Int? = nil
    var hit: SceneHit { koinon.map(SceneHit.koinon) ?? nebula.map(SceneHit.nebula) ?? .star(index) }
}

func sceneLabels(stars: [RenderStar], namedStars: [StarMetadata], selectedIndex: Int?, enabled: Bool,
                 filter: SceneFilter, camera: OrbitCamera, size: CGSize,
                 nebulae: [Nebula] = [], nebulaFilter: NebulaFilter = NebulaFilter(), selectedNebula: String? = nil,
                 koinon: [KoinonStar] = [], koinonFilter: KoinonFilter = KoinonFilter(enabled: false), selectedKoinon: String? = nil,
                 planetHosts: [(index: Int, name: String)] = []) -> [SceneLabel] {
    guard enabled || koinonFilter.showsNames || selectedIndex != nil || selectedNebula != nil || selectedKoinon != nil else { return [] }
    var labels: [SceneLabel] = []
    func place(_ label: SceneLabel) -> Bool {
        guard !labels.contains(where: { $0.rect.intersects(label.rect) }) else { return false }
        labels.append(label); return true
    }
    let selectedName = namedStars.first { $0.index == selectedIndex }
    func placeStar(_ metadata: StarMetadata) {
        let star = stars[metadata.index]
        guard filter.includes(star), let point = camera.project(scenePosition(star), size: size) else { return }
        let name = filter.names == 2 ? metadata.fields["common_name"] ?? metadata.name : metadata.name
        let measured = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
        let rect = CGRect(x: point.x + 7, y: point.y - 7, width: measured.width + 5, height: measured.height + 4)
        _ = place(SceneLabel(index: metadata.index, name: name, rect: rect))
    }
    // Selected objects first so they always win collisions.
    if let selectedName { placeStar(selectedName) }
    // Koinon names: selected first, then homeworlds, then affiliated colonies, then (optionally) the rest.
    // They follow the Koinon "names" switch, not the general star/nebula `enabled` flag.
    // Fictional stars only; real chart stars are labelled by the star layer, except real homeworlds (the Sun),
    // which get their Koinon homeworld label at the catalog star unless the star layer already labels it as selected.
    if koinonFilter.enabled {
        func rank(_ star: KoinonStar) -> Int {
            star.id == selectedKoinon ? 0 : star.homeworld ? 1 : star.affiliation != nil ? 2 : 3
        }
        let order = koinon.indices.filter { index in
            let star = koinon[index]
            if let link = star.catalogLink, !star.homeworld || link.renderIndex == selectedIndex { return false }
            return star.id == selectedKoinon || (koinonFilter.showsNames && (rank(star) < 3 || koinonFilter.allNames))
        }.sorted { rank(koinon[$0]) != rank(koinon[$1]) ? rank(koinon[$0]) < rank(koinon[$1]) : $0 < $1 }
        var placed = 0
        for index in order where placed < 80 {
            guard let point = camera.project(koinon[index].scenePosition, size: size) else { continue }
            let star = koinon[index]
            let font = star.homeworld ? NSFont.systemFont(ofSize: 12, weight: .semibold) : NSFont.systemFont(ofSize: 11)
            let measured = (star.name as NSString).size(withAttributes: [.font: font])
            let rect = CGRect(x: point.x + 8, y: point.y - 8, width: measured.width + 5, height: measured.height + 4)
            if place(SceneLabel(index: -1, name: star.name, rect: rect, koinon: index)) { placed += 1 }
        }
    }
    var nebulaOrder = nebulae.indices.filter { nebulaFilter.includes(nebulae[$0]) && (enabled || nebulae[$0].id == selectedNebula) }
    // Selected nebula first, then by apparent size so large clouds get names before tiny shells.
    let eye = camera.position
    nebulaOrder.sort { a, b in
        if (nebulae[a].id == selectedNebula) != (nebulae[b].id == selectedNebula) { return nebulae[a].id == selectedNebula }
        return nebulae[a].boundingRadius / simd_distance(nebulae[a].scenePosition, eye)
            > nebulae[b].boundingRadius / simd_distance(nebulae[b].scenePosition, eye)
    }
    var nebulaCount = 0
    for index in nebulaOrder where nebulaCount < 40 {
        guard let point = camera.project(nebulae[index].scenePosition, size: size) else { continue }
        let name = nebulae[index].name
        let measured = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)])
        let rect = CGRect(x: point.x - measured.width / 2 - 3, y: point.y - measured.height / 2 - 2,
                          width: measured.width + 6, height: measured.height + 4)
        if place(SceneLabel(index: -1, name: name, rect: rect, nebula: index)) { nebulaCount += 1 }
    }
    // Planet hosts get their archive name (TRAPPIST-1, GJ 667 C) even when the catalog has no common name.
    if enabled && !planetHosts.isEmpty {
        // Catalog names win where they exist (Proxima Centauri rather than the archive's "Proxima Cen").
        let hosts = Set(planetHosts.map(\.index))
        let catalogNames = Dictionary(namedStars.filter { hosts.contains($0.index) }.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        for host in planetHosts where host.index != selectedIndex && stars.indices.contains(host.index) {
            let star = stars[host.index]
            guard filter.includes(star), let point = camera.project(scenePosition(star), size: size) else { continue }
            let name = catalogNames[host.index].map { filter.names == 2 ? $0.fields["common_name"] ?? $0.name : $0.name } ?? host.name
            let measured = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
            _ = place(SceneLabel(index: host.index, name: name, rect: CGRect(x: point.x + 9, y: point.y - 7,
                                                                                     width: measured.width + 5, height: measured.height + 4)))
        }
    }
    var starCount = labels.filter { $0.nebula == nil && $0.koinon == nil }.count
    let placedStars = Set(labels.compactMap { $0.nebula == nil && $0.koinon == nil ? $0.index : nil })
        .union(labels.compactMap { $0.koinon.flatMap { koinon[$0].catalogLink?.renderIndex } })
    for metadata in namedStars where enabled && metadata.index != selectedName?.index && !placedStars.contains(metadata.index) {
        if starCount >= 120 { break }
        let before = labels.count
        placeStar(metadata)
        if labels.count > before { starCount += 1 }
    }
    return labels
}

@MainActor
func sceneLabels(model: AppModel, size: CGSize) -> [SceneLabel] {
    sceneLabels(stars: model.stars, namedStars: model.namedStars, selectedIndex: model.selected?.index,
                enabled: model.labelsEnabled, filter: model.filter, camera: model.camera, size: size,
                nebulae: model.nebulae, nebulaFilter: model.nebulaFilter, selectedNebula: model.selectedNebula?.id,
                koinon: model.koinon, koinonFilter: model.koinonFilter, selectedKoinon: model.selectedKoinon?.id,
                planetHosts: model.showPlanets ? model.planetSystems.map { ($0.renderIndex, $0.host) } : [])
}

/// Nearest fictional Koinon star within 9 points; real chart stars are picked through the star layer.
func nearestKoinonStar(_ stars: [KoinonStar], filter: KoinonFilter, camera: OrbitCamera, point: CGPoint, size: CGSize) -> Int? {
    guard filter.enabled else { return nil }
    var best: (Int, Double)?
    for index in stars.indices where !stars[index].isReal {
        guard let screen = camera.project(stars[index].scenePosition, size: size) else { continue }
        let distance = hypot(screen.x - point.x, screen.y - point.y)
        if distance < 9 && distance < (best?.1 ?? 9) { best = (index, distance) }
    }
    return best?.0
}

func nearestSceneStar(stars: [RenderStar], filter: SceneFilter, camera: OrbitCamera, point: CGPoint, size: CGSize) -> Int? {
    var best: (Int, Double)?
    for star in stars where filter.includes(star) {
        guard let screen = camera.project(scenePosition(star), size: size) else { continue }
        let distance = hypot(screen.x - point.x, screen.y - point.y)
        if distance < 9 && distance < (best?.1 ?? 9) { best = (Int(star.index), distance) }
    }
    return best?.0
}

/// The nebula whose projected bounding sphere contains the point; the smallest (most specific) wins.
/// The camera must be outside the object so that clicking anywhere inside a cloud does not select it.
func sceneNebula(nebulae: [Nebula], filter: NebulaFilter, camera: OrbitCamera, point: CGPoint, size: CGSize) -> Int? {
    let scale = Double(size.height) / (2 * tan(Double.pi / 6))
    var best: (Int, Double)?
    for index in nebulae.indices where filter.includes(nebulae[index]) {
        let nebula = nebulae[index]
        let depth = simd_dot(nebula.scenePosition - camera.position, camera.forward)
        guard depth > nebula.boundingRadius, let center = camera.project(nebula.scenePosition, size: size) else { continue }
        // Use the mean radius so elongated clouds are not selectable far outside their visible body.
        let radius = max(8, (nebula.radii.x + nebula.radii.y + nebula.radii.z) / 3 * scale / depth)
        guard hypot(center.x - point.x, center.y - point.y) <= radius else { continue }
        if radius < (best?.1 ?? .infinity) { best = (index, radius) }
    }
    return best?.0
}

/// Where a search hit lies on screen. Off-screen hits are pinned to the view edge with `onScreen == false`.
struct SearchMarker {
    let id: String
    let point: CGPoint
    let onScreen: Bool
    /// The catalog filters hide this star, so it is marked but not drawn.
    let hidden: Bool
    let kind: Kind
    enum Kind { case star, nebula, koinon }
}

func searchMarker(id: String, position: SIMD3<Double>, kind: SearchMarker.Kind, hidden: Bool,
                  camera: OrbitCamera, size: CGSize) -> SearchMarker? {
    if let point = camera.project(position, size: size) {
        return SearchMarker(id: id, point: point, onScreen: true, hidden: hidden, kind: kind)
    }
    // Direction in the image plane, also for points behind the camera.
    let offset = position - camera.position
    let x = simd_dot(offset, camera.right), y = -simd_dot(offset, camera.up)
    guard hypot(x, y) > 1e-9 else { return nil }
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    let inset = 14.0
    let scale = min((Double(size.width) / 2 - inset) / max(abs(x), 1e-9), (Double(size.height) / 2 - inset) / max(abs(y), 1e-9))
    return SearchMarker(id: id, point: CGPoint(x: center.x + x * scale, y: center.y + y * scale),
                        onScreen: false, hidden: hidden, kind: kind)
}

@MainActor
func searchMarkers(model: AppModel, size: CGSize) -> [SearchMarker] {
    var markers: [SearchMarker] = []
    for result in model.results where model.stars.indices.contains(result.index) {
        let star = model.stars[result.index]
        if let marker = searchMarker(id: result.id, position: scenePosition(star), kind: .star,
                                     hidden: !model.filter.includes(star), camera: model.camera, size: size) { markers.append(marker) }
    }
    for nebula in model.nebulaResults {
        if let marker = searchMarker(id: nebula.id, position: nebula.scenePosition, kind: .nebula,
                                     hidden: !model.nebulaFilter.includes(nebula), camera: model.camera, size: size) { markers.append(marker) }
    }
    // Real chart stars sit on their catalog star; skip those already marked as catalog search hits.
    let starHits = Set(model.results.map(\.index))
    for star in model.koinonResults where star.catalogLink.map({ !starHits.contains($0.renderIndex) }) ?? true {
        if let marker = searchMarker(id: star.id, position: star.scenePosition, kind: .koinon,
                                     hidden: !model.koinonFilter.enabled, camera: model.camera, size: size) { markers.append(marker) }
    }
    return markers
}

/// Screen positions of visible planet-system hosts, for the orbit-ring markers.
@MainActor
func planetMarkers(model: AppModel, size: CGSize) -> [(system: PlanetSystem, point: CGPoint)] {
    guard model.showPlanets else { return [] }
    return model.planetSystems.compactMap { system in
        let star = model.stars[system.renderIndex]
        guard model.filter.includes(star), let point = model.camera.project(scenePosition(star), size: size) else { return nil }
        return (system, point)
    }
}
