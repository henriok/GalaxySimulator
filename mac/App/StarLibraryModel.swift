import AppKit
import SwiftUI

/// Star packs on this Mac and in the published library: which are loaded into the map, which are visible,
/// downloads in progress, and opening .gspack files from Finder.
@MainActor @Observable
final class StarLibraryModel {
    enum Remote: Equatable { case idle, loading, loaded(StarLibrary.Index), failed(String) }

    var presented = false
    var remote = Remote.idle
    /// True while the index is being fetched again; the current list stays on screen meanwhile.
    var refreshing = false
    /// When the published index was last fetched successfully.
    var fetchedAt: Date?
    /// Installed pack id -> file and info.
    var installed: [String: (url: URL, info: StarPack.Info)] = [:]
    /// Packs merged into the map, in load order (each gets a layer bit).
    var loaded: [String] { didSet { UserDefaults.standard.set(loaded, forKey: "GSLoadedStarPacks") } }
    /// Packs (and "base") hidden in the map; their stars remain if another visible layer contains them.
    var hidden: Set<String> { didSet { UserDefaults.standard.set(Array(hidden), forKey: "GSHiddenStarLayers") } }
    var downloads: [String: Double] = [:]
    var message: String?
    /// Layers of the current merge, from CatalogService.
    var layers: [MergedCatalog.Layer] = []
    @ObservationIgnored let library = StarLibrary()
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    init() {
        loaded = UserDefaults.standard.stringArray(forKey: "GSLoadedStarPacks") ?? []
        hidden = Set(UserDefaults.standard.stringArray(forKey: "GSHiddenStarLayers") ?? [])
        refreshInstalled()
    }

    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func refreshInstalled() {
        var result: [String: (URL, StarPack.Info)] = [:]
        for (id, url) in library.installed() { if let info = try? StarPack.info(at: url) { result[id] = (url, info) } }
        installed = result
        loaded = loaded.filter { result[$0] != nil }
    }

    /// Files of the loaded packs, in layer order.
    var loadedURLs: [URL] { loaded.compactMap { installed[$0]?.url } }

    /// Layer mask for the scene filter: bit 0 = base, bit k = the k-th layer of the current merge.
    var layerMask: UInt32 {
        layers.reduce(UInt32(0)) { mask, layer in hidden.contains(layer.id) ? mask : mask | (1 << UInt32(layer.bit)) }
    }

    func open() {
        presented = true
        refreshInstalled()
        // Reuse a recent index; fetch again when it is missing or older than five minutes.
        if case .loaded = remote, let fetchedAt, Date().timeIntervalSince(fetchedAt) < 300 { return }
        fetchIndex()
    }

    /// Fetches the published index. With a list already shown it stays visible (`refreshing`) and is kept on failure.
    func fetchIndex() {
        guard !refreshing else { return }
        refreshInstalled()
        let hasList = { if case .loaded = self.remote { return true } else { return false } }()
        if hasList { refreshing = true } else { remote = .loading }
        let override = UserDefaults.standard.string(forKey: "GSStarLibraryURL").flatMap(URL.init(string:))
        let library = library
        Task {
            defer { refreshing = false }
            do {
                remote = .loaded(try await library.fetchIndex(url: override ?? StarLibrary.indexURL))
                fetchedAt = Date()
            } catch {
                if hasList { message = String(localized: "Biblioteket kunde inte uppdateras: \(error.localizedDescription)") }
                else { remote = .failed(error.localizedDescription) }
            }
        }
    }

    func download(_ entry: StarLibrary.Entry, then onInstalled: @escaping @MainActor (String) -> Void) {
        guard tasks[entry.id] == nil else { return }
        downloads[entry.id] = 0
        let library = library
        tasks[entry.id] = Task {
            defer { tasks[entry.id] = nil; downloads[entry.id] = nil }
            do {
                _ = try await library.download(entry) { value in Task { @MainActor in self.downloads[entry.id] = value } }
                refreshInstalled()
                onInstalled(entry.id)
            } catch is CancellationError {
            } catch { message = "\(entry.title): \(error.localizedDescription)" }
        }
    }

    func cancel(_ id: String) { tasks[id]?.cancel() }

    func remove(_ id: String) {
        loaded.removeAll { $0 == id }
        do { try library.remove(id: id) } catch { message = error.localizedDescription }
        refreshInstalled()
    }

    /// Installs a .gspack opened from Finder (or dropped on the app); returns its id.
    func importFile(_ url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let target = try library.install(url)
            refreshInstalled()
            return try StarPack.info(at: target).id
        } catch {
            message = "\(url.lastPathComponent): \(error.localizedDescription)"
            return nil
        }
    }

    func revealInFinder(_ id: String) {
        if let url = installed[id]?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

extension AppModel {
    /// Merges the loaded star packs into the map (after the base catalogue is loaded, and whenever the set changes).
    func applyStarPacks() async {
        let urls = starLibrary.loadedURLs
        guard !stars.isEmpty || !urls.isEmpty else { return }
        starPacksLoading = true
        defer { starPacksLoading = false }
        do {
            let started = ContinuousClock.now
            let result = try await catalogServiceSetPacks(urls)
            stars = result.stars
            starsGeneration += 1
            starLibrary.layers = result.layers
            worldTags = result.worldTags
            if UserDefaults.standard.string(forKey: "GSNebulaCatalog") == nil { setNebulae(result.nebulae) }
            let labelNames = Dictionary(result.labels.map { ($0.index, $0.name) }, uniquingKeysWith: { a, _ in a })
            worldNames = result.worldTags.entries.mapValues { $0.tag.name ?? "" }.merging(labelNames) { tag, label in tag.isEmpty ? label : tag }
                .filter { result.worldTags.entries[$0.key] != nil && !$0.value.isEmpty }
            let base = namedStars.filter { $0.index < baseStarCount }
            namedStars = (base + result.labels).sorted {
                (stars[$0.index].magnitude ?? 100) < (stars[$1.index].magnitude ?? 100)
            }
            if !result.failures.isEmpty { starLibrary.message = result.failures.joined(separator: "\n") }
            catalogMaxDistance = max(100, ceil(stars.map(\.distance).max() ?? 100))
            filter.maxDistance = max(filter.maxDistance, catalogMaxDistance)
            if filter.maxDistance > catalogMaxDistance { filter.maxDistance = catalogMaxDistance }
            applyLayerMask()
            FileHandle.standardError.write(Data("Star packs: \(result.layers.count - 1) loaded, \(stars.count) stars, \(nebulae.count) nebulae in \(started.duration(to: .now))\n".utf8))
        } catch { starLibrary.message = String(localized: "Stjärnpaketen kunde inte laddas: \(error.localizedDescription)") }
    }

    /// Visible layers and the "Jämn täthet" centres of their homeworlds.
    func applyLayerMask() {
        filter.layerMask = starLibrary.layerMask
        nebulaFilter.layerMask = starLibrary.layerMask
        filter.homeworldCentres = homeworldThinningCentres(visibleWorldTags, stars: stars)
        refreshCount()
        if !query.isEmpty { search() }
    }

    func setPackLoaded(_ id: String, _ on: Bool) {
        if on, !starLibrary.loaded.contains(id) {
            guard starLibrary.loaded.count < MergedCatalog.maxPacks else {
                starLibrary.message = String(localized: "Högst \(MergedCatalog.maxPacks) paket kan vara inladdade samtidigt."); return
            }
            starLibrary.loaded.append(id)
        } else if !on { starLibrary.loaded.removeAll { $0 == id } }
        Task { await applyStarPacks() }
    }

    func setLayerVisible(_ id: String, _ visible: Bool) {
        if visible { starLibrary.hidden.remove(id) } else { starLibrary.hidden.insert(id) }
        applyLayerMask()
    }

    /// A .gspack opened from Finder: install, load and show it.
    func openStarPack(_ url: URL) {
        guard let id = starLibrary.importFile(url) else { starLibrary.presented = true; return }
        starLibrary.hidden.remove(id)
        if !starLibrary.loaded.contains(id) { starLibrary.loaded.append(id) }
        Task { await applyStarPacks() }
    }
}
