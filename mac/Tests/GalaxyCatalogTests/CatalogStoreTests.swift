import CryptoKit
import Foundation
import XCTest
@testable import GalaxyCatalog

final class CatalogStoreTests: XCTestCase {
    private var starter: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Catalog")
    }
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temporary) }

    /// A copy of the starter's star files (no JSON layers) in a fresh directory.
    private func copyStarter(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["manifest.json", "stars.bin", "metadata.sqlite"] {
            try FileManager.default.copyItem(at: starter.appendingPathComponent(name), to: directory.appendingPathComponent(name))
        }
    }

    /// Apple Archive of the starter files plus its release manifest, as scripts/release_catalog.sh writes them.
    private func release(version: String, schema: Int = CatalogStore.schemaVersion, minApp: String = "0.1") throws
        -> (archive: URL, manifest: CatalogReleaseManifest) {
        let stage = temporary.appendingPathComponent("stage-\(version)")
        try copyStarter(to: stage)
        let archive = temporary.appendingPathComponent("galaxy-catalog-\(version).aar")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
        process.arguments = ["archive", "-a", "lzfse", "-d", stage.path, "-o", archive.path]
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        try FileManager.default.removeItem(at: stage)
        let data = try Data(contentsOf: archive)
        let json: [String: Any] = [
            "catalogVersion": version, "schemaVersion": schema, "minAppVersion": minApp, "totalStars": 1,
            "archive": ["name": archive.lastPathComponent, "bytes": data.count,
                        "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                        "url": archive.absoluteString],
        ]
        let manifest = try JSONDecoder().decode(CatalogReleaseManifest.self, from: JSONSerialization.data(withJSONObject: json))
        return (archive, manifest)
    }

    func testResolutionOrder() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: ["app"], configuredDirectory: nil)
        XCTAssertEqual(store.resolve()?.source, .bundled)
        // An installed catalog wins over the bundle, but only once it is marked complete.
        let installed = root.appendingPathComponent("2026.12.14")
        try copyStarter(to: installed)
        XCTAssertEqual(store.resolve()?.source, .bundled)
        try Data().write(to: installed.appendingPathComponent(CatalogStore.completeMarker))
        let resolved = try XCTUnwrap(store.resolve())
        XCTAssertEqual(resolved.source, .installed)
        XCTAssertEqual(resolved.version, "2026.12.14")
        XCTAssertEqual(resolved.directory.standardizedFileURL.path, installed.standardizedFileURL.path)
        // The launch argument wins over everything.
        let development = temporary.appendingPathComponent("dev")
        try copyStarter(to: development)
        let argued = CatalogStore(bundled: starter, installRoot: root, arguments: ["app", CatalogStore.argument, development.path], configuredDirectory: nil)
        XCTAssertEqual(argued.resolve()?.source, .launchArgument)
        // A missing launch-argument directory falls through.
        let missing = CatalogStore(bundled: starter, installRoot: root, arguments: ["app", CatalogStore.argument, "/nonexistent"], configuredDirectory: nil)
        XCTAssertEqual(missing.resolve()?.source, .installed)
        // The persistent user default works like the launch argument; the argument wins over it.
        let configured = CatalogStore(bundled: starter, installRoot: root, arguments: ["app"], configuredDirectory: development.path)
        XCTAssertEqual(configured.resolve()?.source, .launchArgument)
        XCTAssertEqual(configured.resolve()?.directory.standardizedFileURL.path, development.standardizedFileURL.path)
        XCTAssertNil(CatalogStore(bundled: nil, installRoot: temporary.appendingPathComponent("none"), arguments: [], configuredDirectory: nil).resolve())
    }

    func testNewestVersionAndSchema() throws {
        let root = temporary.appendingPathComponent("installed")
        for version in ["2026.12.9", "2026.12.14", "2026.12.14.1"] {
            let directory = root.appendingPathComponent(version)
            try copyStarter(to: directory)
            try Data().write(to: directory.appendingPathComponent(CatalogStore.completeMarker))
        }
        // A newer catalog with an unknown schema is ignored.
        let future = root.appendingPathComponent("2027.01.01")
        try copyStarter(to: future)
        try Data().write(to: future.appendingPathComponent(CatalogStore.completeMarker))
        let manifestURL = future.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["schemaVersion"] = CatalogStore.schemaVersion + 1
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        XCTAssertEqual(store.installedVersions().map(\.version), ["2026.12.14.1", "2026.12.14", "2026.12.9"])
        XCTAssertEqual(CatalogStore.compareVersions("2026.12.9", "2026.12.14"), .orderedAscending)
        XCTAssertEqual(CatalogStore.compareVersions("0.10.0", "0.9.1"), .orderedDescending)
        // Leftovers from interrupted installs go too.
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".staging-x"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent(".resume-2026.12.9"))
        store.prune(keeping: "2026.12.14.1")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["2026.12.14.1"])
    }

    func testInstallVerifiedArchive() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let (archive, manifest) = try release(version: "2026.12.14")
        XCTAssertTrue(downloader.isNewer(manifest))
        XCTAssertTrue(downloader.hasSpace(for: manifest))
        let installed = try downloader.installArchive(at: archive, manifest: manifest)
        XCTAssertEqual(store.resolve()?.source, .installed)
        XCTAssertEqual(store.resolve()?.directory.standardizedFileURL, installed.standardizedFileURL)
        XCTAssertNoThrow(try Catalog(directory: installed))
        XCTAssertFalse(downloader.isNewer(manifest))
        // No staging leftovers.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["2026.12.14"])
    }

    func testCorruptArchiveRejected() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let (archive, manifest) = try release(version: "2026.12.14")
        var data = try Data(contentsOf: archive)
        data[data.count / 2] ^= 0xff
        try data.write(to: archive)
        XCTAssertThrowsError(try downloader.installArchive(at: archive, manifest: manifest))
        data.removeLast()
        try data.write(to: archive)
        XCTAssertThrowsError(try downloader.installArchive(at: archive, manifest: manifest))
        XCTAssertEqual(store.resolve()?.source, .bundled)
        XCTAssertTrue(store.installedVersions().isEmpty)
    }

    func testFailedUpgradeKeepsPreviousCatalog() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let (oldArchive, oldManifest) = try release(version: "2026.12.14")
        let previous = try downloader.installArchive(at: oldArchive, manifest: oldManifest)
        let (newArchive, newManifest) = try release(version: "2026.12.15")
        var bytes = try Data(contentsOf: newArchive)
        bytes[bytes.count / 2] ^= 0xff
        try bytes.write(to: newArchive)

        XCTAssertThrowsError(try downloader.installArchive(at: newArchive, manifest: newManifest))
        XCTAssertEqual(store.resolve()?.version, oldManifest.catalogVersion)
        XCTAssertNoThrow(try Catalog(directory: previous))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(newManifest.catalogVersion).path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [oldManifest.catalogVersion])
    }

    func testInvalidReplacementKeepsSameVersion() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let (archive, manifest) = try release(version: "2026.12.14")
        let previous = try downloader.installArchive(at: archive, manifest: manifest)
        let invalid = temporary.appendingPathComponent("invalid")
        try copyStarter(to: invalid)
        let binary = invalid.appendingPathComponent("stars.bin")
        var bytes = try Data(contentsOf: binary)
        bytes[bytes.count - 1] ^= 0xff
        try bytes.write(to: binary)

        XCTAssertThrowsError(try store.install(extracted: invalid, version: manifest.catalogVersion))
        XCTAssertEqual(store.resolve()?.version, manifest.catalogVersion)
        XCTAssertNoThrow(try Catalog(directory: previous))
        XCTAssertTrue(FileManager.default.fileExists(atPath: previous.appendingPathComponent(CatalogStore.completeMarker).path))
    }

    func testSuccessfulUpgradeRetainsPreviousUntilPruned() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        for version in ["2026.12.14", "2026.12.15"] {
            let (archive, manifest) = try release(version: version)
            _ = try downloader.installArchive(at: archive, manifest: manifest)
        }
        XCTAssertEqual(store.resolve()?.version, "2026.12.15")
        XCTAssertEqual(store.installedVersions().map(\.version), ["2026.12.15", "2026.12.14"])
        XCTAssertNoThrow(try Catalog(directory: root.appendingPathComponent("2026.12.15")))
        store.prune(keeping: "2026.12.15")
        XCTAssertEqual(store.installedVersions().map(\.version), ["2026.12.15"])
    }

    func testIncompleteInstallFallsBackOffline() throws {
        let root = temporary.appendingPathComponent("installed")
        let partial = root.appendingPathComponent("2026.12.15")
        try copyStarter(to: partial)
        try Data().write(to: partial.appendingPathComponent(CatalogStore.completeMarker))
        try FileManager.default.removeItem(at: partial.appendingPathComponent("stars.bin"))
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let resolved = try XCTUnwrap(store.resolve())
        XCTAssertEqual(resolved.source, .bundled)
        XCTAssertNoThrow(try Catalog(directory: resolved.directory))
    }

    func testResumeAvailabilityIsVersionSpecificAcrossInstances() throws {
        let root = temporary.appendingPathComponent("installed")
        let store = CatalogStore(bundled: starter, installRoot: root, arguments: [], configuredDirectory: nil)
        let downloader = CatalogDownloader(store: store)
        let (_, first) = try release(version: "2026.12.14")
        let (_, second) = try release(version: "2026.12.15")
        XCTAssertFalse(downloader.canResume(first))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Opaque fixture tests persistence only, not URLSession's resume-data format.
        try Data([1, 2, 3]).write(to: downloader.resumeFile(for: first))
        let relaunched = CatalogDownloader(store: store)
        XCTAssertTrue(relaunched.canResume(first))
        XCTAssertFalse(relaunched.canResume(second))
        XCTAssertEqual(try Data(contentsOf: relaunched.resumeFile(for: first)), Data([1, 2, 3]))
    }

    func testCompatibility() throws {
        let (_, current) = try release(version: "2026.12.14", minApp: "0.10.0")
        XCTAssertNil(current.incompatibility(appVersion: "0.10.0"))
        XCTAssertNil(current.incompatibility(appVersion: "0.11"))
        XCTAssertNotNil(current.incompatibility(appVersion: "0.9.1"))
        let (_, future) = try release(version: "2026.12.15", schema: CatalogStore.schemaVersion + 1)
        XCTAssertNotNil(future.incompatibility(appVersion: "99"))
    }
}
