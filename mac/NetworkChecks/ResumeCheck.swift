import Foundation
// Run with scripts/check_catalog_download.sh (needs network; downloads the published catalog twice in part).
// Integration check: start the real download, cancel after ~20 %, resume, verify the installed catalog.
@main struct Check {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gs-resume-\(UUID().uuidString)")
        let store = CatalogStore(bundled: nil, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let manifest = try await downloader.fetchManifest()
        print("manifest", manifest.catalogVersion, manifest.archive.bytes)
        let peak = Peak()
        let first = Task { try await downloader.install(manifest) { f in peak.set(f) } }
        while peak.value < 0.2 { try await Task.sleep(for: .milliseconds(50)) }
        first.cancel()
        do { _ = try await first.value; print("FAIL: not cancelled"); exit(1) } catch { print("cancelled at", peak.value, type(of: error)) }
        guard downloader.canResume(manifest) else { print("FAIL: no resume data"); exit(1) }
        let starts = Peak()
        let firstSeen = Peak(); let seen = Peak()
        let dir = try await downloader.install(manifest) { f in starts.set(f); if seen.value == 0 { seen.set(1); firstSeen.set(f) } }
        print("resumed; first progress", firstSeen.value, "installed", dir.lastPathComponent, store.resolve()?.source.rawValue ?? "-")
        guard firstSeen.value > 0.15 else { print("FAIL: restarted from zero"); exit(1) }
        guard !downloader.canResume(manifest) else { print("FAIL: resume data left"); exit(1) }
        try? FileManager.default.removeItem(at: root)
        print("PASS")
    }
}
final class Peak: @unchecked Sendable {
    private let lock = NSLock(); private var v = 0.0
    var value: Double { lock.lock(); defer { lock.unlock() }; return v }
    func set(_ x: Double) { lock.lock(); v = max(v, x); lock.unlock() }
}
