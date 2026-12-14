import CryptoKit
import Foundation

/// `catalog-manifest.json` on the `catalog-latest` release (docs/distribution-plan.md, step 3).
public struct CatalogReleaseManifest: Decodable, Sendable, Equatable {
    public struct Archive: Decodable, Sendable, Equatable {
        public let name: String
        public let bytes: Int64
        public let sha256: String
        public let url: URL
    }
    public let catalogVersion: String
    public let schemaVersion: Int
    public let minAppVersion: String
    public let totalStars: Int?
    public let archive: Archive

    /// Space needed while installing: the archive plus the extracted files (about three times the archive).
    public var requiredBytes: Int64 { archive.bytes * 4 }

    /// Why this catalog cannot be installed by this app, or nil when it can.
    public func incompatibility(appVersion: String) -> String? {
        if schemaVersion != CatalogStore.schemaVersion {
            return schemaVersion > CatalogStore.schemaVersion
                ? "Katalogen \(catalogVersion) kräver en nyare version av appen."
                : "Katalogen \(catalogVersion) har ett äldre format än appen läser."
        }
        if CatalogStore.compareVersions(minAppVersion, appVersion) == .orderedDescending {
            return "Katalogen \(catalogVersion) kräver Galaxy Simulator \(minAppVersion) eller senare."
        }
        return nil
    }
}

/// Downloads, verifies and installs a catalog release into `CatalogStore.installRoot`.
public struct CatalogDownloader: Sendable {
    public static let defaultManifestURL =
        URL(string: "https://github.com/henriok/GalaxySimulator/releases/download/catalog-latest/catalog-manifest.json")!

    public let store: CatalogStore
    public let manifestURL: URL
    public let session: URLSession

    public init(store: CatalogStore, manifestURL: URL = CatalogDownloader.defaultManifestURL, session: URLSession = .shared) {
        self.store = store
        self.manifestURL = manifestURL
        self.session = session
    }

    public func fetchManifest() async throws -> CatalogReleaseManifest {
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid("Katalogmanifestet kunde inte hämtas (HTTP \(http.statusCode))")
        }
        return try JSONDecoder().decode(CatalogReleaseManifest.self, from: data)
    }

    /// True when `manifest` is newer than every installed version.
    public func isNewer(_ manifest: CatalogReleaseManifest) -> Bool {
        guard let installed = store.installedVersions().first?.version else { return true }
        return CatalogStore.compareVersions(manifest.catalogVersion, installed) == .orderedDescending
    }

    /// Free space check on the volume that will hold the catalog.
    public func hasSpace(for manifest: CatalogReleaseManifest) -> Bool {
        var probe = store.installRoot
        while !FileManager.default.fileExists(atPath: probe.path) && probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let available = values.volumeAvailableCapacityForImportantUsage else { return true }
        return available >= manifest.requiredBytes
    }

    /// Downloads the archive with progress (0...1), verifies it and installs it. Returns the installed directory.
    public func install(_ manifest: CatalogReleaseManifest, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (file, response) = try await session.download(from: manifest.archive.url, delegate: ProgressDelegate(progress))
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CatalogError.invalid("Katalogen kunde inte hämtas (HTTP \(http.statusCode))")
        }
        return try installArchive(at: file, manifest: manifest)
    }

    /// Verifies a downloaded archive against the manifest, extracts it and installs it atomically.
    public func installArchive(at archive: URL, manifest: CatalogReleaseManifest) throws -> URL {
        let size = (try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == manifest.archive.bytes else {
            throw CatalogError.invalid("Den hämtade katalogen har fel storlek (\(size) av \(manifest.archive.bytes) byte)")
        }
        guard try Self.sha256(of: archive) == manifest.archive.sha256.lowercased() else {
            throw CatalogError.invalid("Den hämtade katalogens kontrollsumma stämmer inte")
        }
        guard manifest.schemaVersion == CatalogStore.schemaVersion else {
            throw CatalogError.invalid("Katalogen \(manifest.catalogVersion) har ett format som appen inte läser")
        }
        // Extract next to the install root so the final move stays on one volume.
        let fm = FileManager.default
        try fm.createDirectory(at: store.installRoot, withIntermediateDirectories: true)
        let staging = store.installRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try Self.extract(archive, to: staging)
        // install() verifies every file's checksum (Catalog(directory:)) before moving it into place.
        try store.install(extracted: staging, version: manifest.catalogVersion)
        return store.installRoot.appendingPathComponent(manifest.catalogVersion, isDirectory: true)
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty { hasher.update(data: block) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Apple Archive (LZFSE) extraction with the system `aa` tool.
    static func extract(_ archive: URL, to directory: URL) throws {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
        process.arguments = ["extract", "-i", archive.path, "-d", directory.path]
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw CatalogError.invalid("Katalogarkivet kunde inte packas upp: \(message)")
        }
    }
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        report(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
