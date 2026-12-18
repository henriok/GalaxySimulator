import CryptoKit
import Foundation
import XCTest
@testable import GalaxyCatalog

final class ContentPackTests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("ContentPackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temporary) }

    private func store(arguments: [String] = []) -> ContentPackStore {
        ContentPackStore(id: "koinon", installRoot: temporary.appendingPathComponent("Packs/koinon"), arguments: arguments,
                         configuredDirectory: "")
    }

    /// A pack directory like scripts/build_koinon_pack.py writes.
    private func makePack(version: String, id: String = "koinon", skip: String? = nil) throws -> URL {
        let directory = temporary.appendingPathComponent("src-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = ["koinon.json", "nebulae.json", "visibility.json"]
        for name in files where name != skip { try Data("{}".utf8).write(to: directory.appendingPathComponent(name)) }
        let manifest = ContentPack.Manifest(id: id, packVersion: version, schemaVersion: ContentPack.schemaVersion, files: files)
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent(ContentPack.manifestName))
        return directory
    }

    func testNoPackByDefault() {
        XCTAssertNil(store().resolve())
    }

    func testInstallResolveNewestAndUninstall() throws {
        let store = store()
        _ = try store.install(extracted: makePack(version: "2026.12.9"))
        _ = try store.install(extracted: makePack(version: "2026.12.16"))
        XCTAssertEqual(store.resolve()?.version, "2026.12.16")
        store.prune(keeping: "2026.12.16")
        XCTAssertEqual(store.installedVersions().map(\.version), ["2026.12.16"])
        try store.uninstall()
        XCTAssertNil(store.resolve())
    }

    func testRejectsIncompleteOrForeignPacks() throws {
        XCTAssertThrowsError(try store().install(extracted: makePack(version: "1", skip: "visibility.json")))
        XCTAssertThrowsError(try store().install(extracted: makePack(version: "1", id: "other")))
        XCTAssertNil(store().resolve())
    }

    func testLaunchArgumentWins() throws {
        let dev = try makePack(version: "dev")
        _ = try store().install(extracted: makePack(version: "2026.12.16"))
        XCTAssertEqual(store(arguments: ["app", "-GSPackDirectory-koinon", dev.path]).resolve()?.version, "dev")
    }

    func testArchiveChecksAndInstall() throws {
        let source = try makePack(version: "2026.12.16")
        let archive = temporary.appendingPathComponent("pack.aar")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/aa")
        process.arguments = ["archive", "-a", "lzfse", "-d", source.path, "-o", archive.path]
        try process.run(); process.waitUntilExit()
        let data = try Data(contentsOf: archive)
        func manifest(sha: String) -> PackReleaseManifest {
            PackReleaseManifest(id: "koinon", packVersion: "2026.12.16", schemaVersion: 1, minAppVersion: "0.11.0", title: "", summary: "",
                                archive: .init(name: "pack.aar", bytes: Int64(data.count), sha256: sha, url: archive))
        }
        let downloader = PackDownloader(store: store())
        XCTAssertThrowsError(try downloader.installArchive(at: archive, manifest: manifest(sha: String(repeating: "0", count: 64))))
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try downloader.installArchive(at: archive, manifest: manifest(sha: sha)).version, "2026.12.16")
        XCTAssertEqual(manifest(sha: sha).incompatibility(appVersion: "0.10.0"), "Paketet kräver Galaxy Simulator 0.11.0 eller senare.")
        XCTAssertNil(manifest(sha: sha).incompatibility(appVersion: "0.11.0"))
    }
}
