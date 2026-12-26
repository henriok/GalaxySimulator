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
                ? String(localized: "Katalogen \(catalogVersion) kräver en nyare version av appen.")
                : String(localized: "Katalogen \(catalogVersion) har ett äldre format än appen läser.")
        }
        if CatalogStore.compareVersions(minAppVersion, appVersion) == .orderedDescending {
            return String(localized: "Katalogen \(catalogVersion) kräver Galaxy Simulator \(minAppVersion) eller senare.")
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
            throw CatalogError.invalid(String(localized: "Katalogmanifestet kunde inte hämtas (HTTP \(http.statusCode))"))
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
    /// An interrupted download (cancel, lost network) resumes from `resumeFile(for:)` on the next attempt.
    public func install(_ manifest: CatalogReleaseManifest, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let resume = resumeFile(for: manifest)
        let stored = try? Data(contentsOf: resume)
        try? FileManager.default.removeItem(at: resume)
        let file: URL, response: URLResponse
        do {
            (file, response) = try await ResumableDownload(session: session, url: manifest.archive.url, totalBytes: manifest.archive.bytes, progress: progress)
                .run(resumeData: stored)
        } catch let error as ResumableDownload.Interrupted {
            if let data = error.resumeData {
                try? FileManager.default.createDirectory(at: store.installRoot, withIntermediateDirectories: true)
                try? data.write(to: resume)
            }
            throw error.underlying
        }
        defer { try? FileManager.default.removeItem(at: file) }
        // 206 Partial Content when a download was resumed; the size and SHA-256 checks cover the whole file.
        if let http = response as? HTTPURLResponse, http.statusCode != 200 && http.statusCode != 206 {
            throw CatalogError.invalid(String(localized: "Katalogen kunde inte hämtas (HTTP \(http.statusCode))"))
        }
        return try installArchive(at: file, manifest: manifest)
    }

    /// Resume data for a partly downloaded archive of this catalog version.
    public func resumeFile(for manifest: CatalogReleaseManifest) -> URL {
        store.installRoot.appendingPathComponent(".resume-\(manifest.catalogVersion)")
    }

    /// True when a partial download of this version can be resumed.
    public func canResume(_ manifest: CatalogReleaseManifest) -> Bool {
        FileManager.default.fileExists(atPath: resumeFile(for: manifest).path)
    }

    /// Verifies a downloaded archive against the manifest, extracts it and installs it atomically.
    public func installArchive(at archive: URL, manifest: CatalogReleaseManifest) throws -> URL {
        let size = (try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == manifest.archive.bytes else {
            throw CatalogError.invalid(String(localized: "Den hämtade katalogen har fel storlek (\(size) av \(manifest.archive.bytes) byte)"))
        }
        guard try Self.sha256(of: archive) == manifest.archive.sha256.lowercased() else {
            throw CatalogError.invalid(String(localized: "Den hämtade katalogens kontrollsumma stämmer inte"))
        }
        guard manifest.schemaVersion == CatalogStore.schemaVersion else {
            throw CatalogError.invalid(String(localized: "Katalogen \(manifest.catalogVersion) har ett format som appen inte läser"))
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

/// One download task with progress; on failure or cancellation it hands back resume data when the server allows it.
struct ResumableDownload: Sendable {
    struct Interrupted: Error { let underlying: Error; let resumeData: Data? }

    let session: URLSession
    let url: URL
    /// The whole archive: a resumed task only counts the remaining bytes, so progress is offset by what is already on disk.
    let totalBytes: Int64
    let progress: @Sendable (Double) -> Void

    func run(resumeData: Data?) async throws -> (URL, URLResponse) {
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(URL, URLResponse), Error>) in
                let handler: @Sendable (URL?, URLResponse?, Error?) -> Void = { location, response, error in
                    if let error {
                        let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data ?? box.resumeData
                        continuation.resume(throwing: Interrupted(underlying: error, resumeData: data)); return
                    }
                    guard let location, let response else {
                        continuation.resume(throwing: Interrupted(underlying: URLError(.unknown), resumeData: nil)); return
                    }
                    // The system deletes `location` when the handler returns: keep a copy.
                    let kept = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString).aar")
                    do { try FileManager.default.moveItem(at: location, to: kept); continuation.resume(returning: (kept, response)) }
                    catch { continuation.resume(throwing: Interrupted(underlying: error, resumeData: nil)) }
                }
                let task = resumeData.map { session.downloadTask(withResumeData: $0, completionHandler: handler) }
                    ?? session.downloadTask(with: url, completionHandler: handler)
                box.observe(task, totalBytes: totalBytes, progress)
                task.resume()
            }
        } onCancel: { box.cancel() }
    }
}

/// Holds the running task for the cancellation handler (which may run on any thread).
private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var observation: NSKeyValueObservation?
    private var cancelled = false
    private(set) var resumeData: Data?

    func observe(_ task: URLSessionDownloadTask, totalBytes: Int64, _ report: @escaping @Sendable (Double) -> Void) {
        lock.lock(); defer { lock.unlock() }
        self.task = task
        observation = task.progress.observe(\.fractionCompleted) { [weak task] _, _ in
            guard let task, totalBytes > 0 else { return }
            let expected = task.countOfBytesExpectedToReceive
            let already = expected > 0 ? max(0, totalBytes - expected) : 0
            report(min(1, Double(already + task.countOfBytesReceived) / Double(totalBytes)))
        }
        if cancelled { task.cancel(byProducingResumeData: { _ in }) }
    }

    func cancel() {
        lock.lock(); cancelled = true; let task = task; lock.unlock()
        // The completion handler then receives NSURLErrorCancelled with the resume data in userInfo.
        task?.cancel(byProducingResumeData: { _ in })
    }
}
