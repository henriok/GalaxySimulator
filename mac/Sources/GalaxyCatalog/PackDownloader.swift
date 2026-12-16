import Foundation

/// `<id>-manifest.json` on the `<id>-latest` release: the newest version of a content pack.
public struct PackReleaseManifest: Codable, Sendable, Equatable {
    public struct Archive: Codable, Sendable, Equatable {
        public let name: String
        public let bytes: Int64
        public let sha256: String
        public let url: URL
    }
    public let id: String
    public let packVersion: String
    public let schemaVersion: Int
    public let minAppVersion: String
    public let title: String
    public let summary: String
    public let archive: Archive

    public func incompatibility(appVersion: String) -> String? {
        if schemaVersion != ContentPack.schemaVersion {
            return schemaVersion > ContentPack.schemaVersion ? "Paketet kräver en nyare version av appen." : "Paketet har ett äldre format än appen läser."
        }
        if CatalogStore.compareVersions(minAppVersion, appVersion) == .orderedDescending {
            return "Paketet kräver Galaxy Simulator \(minAppVersion) eller senare."
        }
        return nil
    }
}

/// Downloads, verifies and installs a content pack.
public struct PackDownloader: Sendable {
    public static func defaultManifestURL(_ id: String) -> URL {
        URL(string: "https://github.com/henriok/GalaxySimulator/releases/download/\(id)-latest/\(id)-manifest.json")!
    }

    public let store: ContentPackStore
    public let manifestURL: URL
    public let session: URLSession

    public init(store: ContentPackStore, manifestURL: URL? = nil, session: URLSession = .shared) {
        self.store = store
        self.manifestURL = manifestURL ?? Self.defaultManifestURL(store.id)
        self.session = session
    }

    public func fetchManifest() async throws -> PackReleaseManifest {
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid("Paketmanifestet kunde inte hämtas (HTTP \(http.statusCode))")
        }
        let manifest = try JSONDecoder().decode(PackReleaseManifest.self, from: data)
        guard manifest.id == store.id else { throw CatalogError.invalid("Fel paket i manifestet (\(manifest.id))") }
        return manifest
    }

    public func isNewer(_ manifest: PackReleaseManifest) -> Bool {
        guard let installed = store.installedVersions().first?.version else { return true }
        return CatalogStore.compareVersions(manifest.packVersion, installed) == .orderedDescending
    }

    public func install(_ manifest: PackReleaseManifest, progress: @escaping @Sendable (Double) -> Void) async throws -> ContentPack {
        let (file, response): (URL, URLResponse)
        do {
            (file, response) = try await ResumableDownload(session: session, url: manifest.archive.url,
                                                           totalBytes: manifest.archive.bytes, progress: progress).run(resumeData: nil)
        } catch let error as ResumableDownload.Interrupted { throw error.underlying }
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid("Paketet kunde inte hämtas (HTTP \(http.statusCode))")
        }
        return try installArchive(at: file, manifest: manifest)
    }

    /// Checks size and SHA-256, extracts next to the install root and installs atomically.
    public func installArchive(at archive: URL, manifest: PackReleaseManifest) throws -> ContentPack {
        let size = (try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == manifest.archive.bytes else { throw CatalogError.invalid("Paketet har fel storlek (\(size) av \(manifest.archive.bytes) byte)") }
        guard try CatalogDownloader.sha256(of: archive) == manifest.archive.sha256.lowercased() else {
            throw CatalogError.invalid("Paketets kontrollsumma stämmer inte")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: store.installRoot, withIntermediateDirectories: true)
        let staging = store.installRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try CatalogDownloader.extract(archive, to: staging)
        let pack = try store.install(extracted: staging)
        guard pack.version == manifest.packVersion else { throw CatalogError.invalid("Paketets version stämmer inte med manifestet") }
        store.prune(keeping: pack.version)
        return pack
    }
}
