import Foundation

/// The star pack library: the published index (`library.json` on GitHub Releases) and the packs on this Mac.
///
/// Installed packs are plain `.gspack` files in `~/Library/Application Support/Galaxy Simulator/Star Packs/`.
/// Which packs are loaded and which are visible is stored in user defaults.
public struct StarLibrary: Sendable {
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let summary: String
        public let description: String?
        public let category: String?
        public let version: String
        public let starCount: Int
        /// Nebulae in the pack (absent in older indexes).
        public let nebulaCount: Int?
        public let maxDistanceLy: Double
        public let bytes: Int64
        public let sha256: String
        public let url: URL
        public let minAppVersion: String?
    }

    public struct Index: Codable, Sendable, Equatable {
        public let schemaVersion: Int
        public let generatedAt: String?
        public let packs: [Entry]
    }

    public static let indexURL = URL(string: "https://github.com/henriok/GalaxySimulator/releases/download/library-latest/library.json")!

    public let root: URL

    public init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galaxy Simulator/Star Packs", isDirectory: true)
    }

    /// Installed pack files, by pack id (the newest when several versions are present).
    public func installed() -> [String: URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var result: [String: (URL, String)] = [:]
        for file in files where file.pathExtension == StarPack.fileExtension && !file.lastPathComponent.hasPrefix(".") {
            guard let info = try? StarPack.info(at: file) else { continue }
            if let current = result[info.id], CatalogStore.compareVersions(current.1, info.version) != .orderedAscending { continue }
            result[info.id] = (file, info.version)
        }
        return result.mapValues(\.0)
    }

    public func fetchIndex(session: URLSession = .shared, url: URL = StarLibrary.indexURL) async throws -> Index {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid(String(localized: "Biblioteket kunde inte hämtas (HTTP \(http.statusCode))"))
        }
        let index = try JSONDecoder().decode(Index.self, from: data)
        guard index.schemaVersion == 1 else { throw CatalogError.invalid(String(localized: "Biblioteket har ett format som appen inte läser")) }
        return index
    }

    /// Downloads, verifies (size and SHA-256) and installs a pack; returns the installed file.
    public func download(_ entry: Entry, session: URLSession = .shared,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (file, response): (URL, URLResponse)
        do {
            (file, response) = try await ResumableDownload(session: session, url: entry.url, totalBytes: entry.bytes,
                                                           progress: progress).run(resumeData: nil)
        } catch let error as ResumableDownload.Interrupted { throw error.underlying }
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid(String(localized: "Paketet kunde inte hämtas (HTTP \(http.statusCode))"))
        }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == entry.bytes else { throw CatalogError.invalid(String(localized: "Paketet har fel storlek (\(size) av \(entry.bytes) byte)")) }
        guard try CatalogDownloader.sha256(of: file) == entry.sha256.lowercased() else {
            throw CatalogError.invalid(String(localized: "Paketets kontrollsumma stämmer inte"))
        }
        // Published as an lzfse Apple Archive holding the single .gspack file.
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("gspack-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let packFile: URL
        if entry.url.pathExtension == "aar" {
            try CatalogDownloader.extract(file, to: staging)
            guard let found = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == StarPack.fileExtension }) else {
                throw CatalogError.invalid(String(localized: "Arkivet innehåller inget stjärnpaket"))
            }
            packFile = found
        } else {
            packFile = staging.appendingPathComponent("\(entry.id).gspack")
            try fm.copyItem(at: file, to: packFile)
        }
        let info = try StarPack.info(at: packFile)
        guard info.id == entry.id else { throw CatalogError.invalid(String(localized: "Fel paket i arkivet (\(info.id))")) }
        return try install(packFile, replacing: true)
    }

    /// Copies a pack file (opened from Finder or downloaded) into the library; older versions of the same id are removed.
    @discardableResult
    public func install(_ file: URL, replacing: Bool = true) throws -> URL {
        let info = try StarPack.info(at: file)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("\(info.id).gspack")
        if file.standardizedFileURL == target.standardizedFileURL { return target }
        let temporary = root.appendingPathComponent(".\(info.id)-\(UUID().uuidString).partial")
        try fm.copyItem(at: file, to: temporary)
        for (id, existing) in installed() where id == info.id { try? fm.removeItem(at: existing) }
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: temporary, to: target)
        return target
    }

    public func remove(id: String) throws {
        if let file = installed()[id] { try FileManager.default.removeItem(at: file) }
    }
}
