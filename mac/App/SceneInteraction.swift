import AppKit

struct SceneLabel {
    let index: Int
    let name: String
    let rect: CGRect
}

func sceneLabels(stars: [RenderStar], namedStars: [StarMetadata], selectedIndex: Int?, enabled: Bool,
                 filter: SceneFilter, camera: OrbitCamera, size: CGSize) -> [SceneLabel] {
    guard enabled || selectedIndex != nil else { return [] }
    let selectedName = namedStars.first { $0.index == selectedIndex }
    let names = (selectedName.map { [$0] } ?? []) + namedStars.filter { $0.index != selectedName?.index }
    var labels: [SceneLabel] = []
    for metadata in names where enabled || metadata.index == selectedIndex {
        let star = stars[metadata.index]
        guard filter.includes(star), let point = camera.project(scenePosition(star), size: size) else { continue }
        let name = filter.names == 2 ? metadata.fields["common_name"] ?? metadata.name : metadata.name
        let measured = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
        let rect = CGRect(x: point.x + 7, y: point.y - 7, width: measured.width + 5, height: measured.height + 4)
        guard !labels.contains(where: { $0.rect.intersects(rect) }) else { continue }
        labels.append(SceneLabel(index: metadata.index, name: name, rect: rect))
        if labels.count >= 120 { break }
    }
    return labels
}

@MainActor
func sceneLabels(model: AppModel, size: CGSize) -> [SceneLabel] {
    sceneLabels(stars: model.stars, namedStars: model.namedStars, selectedIndex: model.selected?.index,
                enabled: model.labelsEnabled, filter: model.filter, camera: model.camera, size: size)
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
