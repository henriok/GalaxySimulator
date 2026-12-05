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

@MainActor @Observable
final class AppModel {
    var stars: [RenderStar] = []
    var namedStars: [StarMetadata] = []
    var results: [StarMetadata] = []
    var selected: StarMetadata?
    var hovered: StarMetadata?
    var hoverPoint = CGPoint.zero
    private var hoverIndex: Int?
    private var hoverTask: Task<Void, Never>?
    var query = ""
    var filter = SceneFilter()
    var camera = OrbitCamera()
    var labelsEnabled = false
    var loading = true
    var error: String?
    var visibleCount = 0
    var fps: Double = 0
    var gpuName = ""
    var catalogMaxDistance: Float = 70000
    var catalogMaxMagnitude: Float = 25
    var showInspector = true
    private let service = CatalogService()
    private var searchTask: Task<Void, Never>?
    private var flight: Task<Void, Never>?

    func load() async {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Catalog") else {
            error = "Katalogen saknas i appen."; loading = false; return
        }
        do {
            let (stars, names) = try await service.load(directory)
            self.stars = stars
            namedStars = names.sorted {
                (stars[$0.index].magnitude ?? 100) < (stars[$1.index].magnitude ?? 100)
            }
            catalogMaxDistance = max(100, ceil(stars.map(\.distance).max() ?? 100))
            catalogMaxMagnitude = max(25, ceil(stars.compactMap(\.magnitude).max() ?? 25))
            filter.maxDistance = catalogMaxDistance
            filter.maxMagnitude = catalogMaxMagnitude
            refreshCount()
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    func refreshCount() { hover(nil); visibleCount = stars.reduce(0) { $0 + (filter.includes($1) ? 1 : 0) } }
    func search() {
        searchTask?.cancel()
        let query = query
        searchTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(180))
                let hits = try await service.search(query)
                guard !Task.isCancelled else { return }
                results = hits
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    func hover(_ index: Int?, at point: CGPoint = .zero) {
        hoverPoint = point
        guard hoverIndex != index else { return }
        hoverTask?.cancel()
        hoverIndex = index
        hovered = nil
        guard let index else { return }
        hoverTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let metadata = try await service.details(index)
                guard !Task.isCancelled, hoverIndex == index else { return }
                hovered = metadata
            } catch { /* Hover must not interrupt exploration with an error panel. */ }
        }
    }

    func pick(_ index: Int) {
        Task {
            do { selected = try await service.details(index) }
            catch { self.error = error.localizedDescription }
        }
    }
    func focus(_ metadata: StarMetadata) {
        guard stars.indices.contains(metadata.index) else { return }
        hover(nil)
        selected = metadata
        let star = stars[metadata.index]
        filter.maxDistance = max(filter.maxDistance, ceil(star.distance))
        if let magnitude = star.magnitude { filter.maxMagnitude = max(filter.maxMagnitude, magnitude) }
        if !star.reliableDistance { filter.reliableOnly = false }
        if !star.labelable || (filter.names == 2 && !star.commonName) { filter.names = 0 }
        refreshCount()
        flight?.cancel()
        let start = camera
        let end = scenePosition(star)
        let endRadius = max(2.5, min(18, Double(star.distance) * 0.18))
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
    func reset() { stopFlight(); camera = OrbitCamera() }
}
