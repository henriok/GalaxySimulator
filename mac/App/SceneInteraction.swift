import AppKit
import simd

struct SceneLabel {
    /// Star render index, or -1 for nebula labels.
    let index: Int
    let name: String
    let rect: CGRect
    /// Index into the nebula array for nebula labels.
    var nebula: Int? = nil
    /// A world-building label (homeworld, colony) from a star pack, drawn in the affiliation's colour.
    var world: StarPack.WorldTag? = nil
    var hit: SceneHit { nebula.map(SceneHit.nebula) ?? .star(index) }
}

func sceneLabels(stars: [RenderStar], namedStars: [StarMetadata], selectedIndex: Int?, enabled: Bool,
                 filter: SceneFilter, camera: OrbitCamera, size: CGSize,
                 nebulae: [Nebula] = [], nebulaFilter: NebulaFilter = NebulaFilter(), selectedNebula: String? = nil,
                 worldTags: [Int: StarPack.WorldTag] = [:], worldNames: [Int: String] = [:], worldLabels: Bool = false,
                 planetHosts: [(index: Int, name: String)] = []) -> [SceneLabel] {
    let showsWorld = worldLabels && !worldTags.isEmpty
    guard enabled || showsWorld || selectedIndex != nil || selectedNebula != nil else { return [] }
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
    // World names (homeworlds first, then affiliated colonies) follow their own switch, not the general `enabled`.
    if showsWorld {
        let order = worldTags.filter { $0.value.isProminent && $0.key != selectedIndex && stars.indices.contains($0.key) }
            .sorted { a, b in a.value.homeworld != b.value.homeworld ? a.value.homeworld : a.key < b.key }
        var placed = 0
        for (index, tag) in order where placed < 80 {
            let star = stars[index]
            guard filter.includes(star), let name = worldNames[index], let point = camera.project(scenePosition(star), size: size) else { continue }
            let font = tag.homeworld ? NSFont.systemFont(ofSize: 12, weight: .semibold) : NSFont.systemFont(ofSize: 11)
            let measured = (name as NSString).size(withAttributes: [.font: font])
            let rect = CGRect(x: point.x + 8, y: point.y - 8, width: measured.width + 5, height: measured.height + 4)
            if place(SceneLabel(index: index, name: name, rect: rect, world: tag)) { placed += 1 }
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
    var starCount = labels.filter { $0.nebula == nil && $0.world == nil }.count
    let placedStars = Set(labels.compactMap { $0.nebula == nil ? $0.index : nil })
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
                worldTags: model.visibleWorldTags, worldNames: model.worldNames, worldLabels: model.showWorldNames,
                planetHosts: model.showPlanets ? model.planetSystems.filter(\.featured).map { ($0.renderIndex, $0.host) } : [])
}

/// Nearest visible star within 9 px of a screen point. Runs on every hover over millions of stars, so the
/// screen-distance test comes first as three dot products (no projection, no filter), the filter only runs on
/// the few stars near the pointer, and the catalogue is split across the cores.
func nearestSceneStar(stars: [RenderStar], filter: SceneFilter, camera: OrbitCamera, point: CGPoint, size: CGSize) -> Int? {
    guard size.height > 0, !stars.isEmpty else { return nil }
    let position = camera.position, f = camera.forward, r = camera.right, u = camera.up
    let scale = Double(size.height) / (2 * tan(Double.pi / 6))
    // Pointer offsets in the image plane at unit depth; a star at depth z is within 9 px when its offset from the
    // pointer ray, (o·r − a z, o·u − b z), is shorter than 9 z / scale.
    let a = (Double(point.x) - Double(size.width) / 2) / scale, b = -(Double(point.y) - Double(size.height) / 2) / scale
    let k = 9 / scale
    let chunks = min(max(ProcessInfo.processInfo.activeProcessorCount, 1), 16)
    let chunkSize = (stars.count + chunks - 1) / chunks
    var results = [(index: Int, distance: Double)?](repeating: nil, count: chunks)
    stars.withUnsafeBufferPointer { all in
        results.withUnsafeMutableBufferPointer { out in
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                var best: (Int, Double)?
                let lower = chunk * chunkSize, upper = min(lower + chunkSize, all.count)
                guard lower < upper else { return }
                for i in lower..<upper {
                    let star = all[i]
                    let o = SIMD3(star.position.x, star.position.z, -star.position.y) - position
                    let z = simd_dot(o, f)
                    guard z > 0.001 else { continue }
                    let dx = simd_dot(o, r) - a * z, dy = simd_dot(o, u) - b * z
                    let limit = k * z
                    guard dx * dx + dy * dy < limit * limit else { continue }
                    let distance = (dx * dx + dy * dy).squareRoot() / z * scale
                    guard distance < (best?.1 ?? 9), filter.includes(star) else { continue }
                    best = (Int(star.index), distance)
                }
                out[chunk] = best.map { (index: $0.0, distance: $0.1) }
            }
        }
    }
    return results.compactMap { $0 }.min { $0.distance < $1.distance }?.index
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
    enum Kind { case star, nebula }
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
