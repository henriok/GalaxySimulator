import XCTest
@testable import GalaxyCatalog

/// Opt-in smoke test that merges real packs into a real catalog and reports timing and overlap.
///     GS_SMOKE_CATALOG=/path/to/catalog GS_SMOKE_PACKS=a.gspack:b.gspack swift test -c release --filter RealPackSmokeTests
final class RealPackSmokeTests: XCTestCase {
    func testRealPacksMerge() throws {
        let env = ProcessInfo.processInfo.environment
        guard let catalog = env["GS_SMOKE_CATALOG"], let list = env["GS_SMOKE_PACKS"] else { throw XCTSkip("opt-in") }
        let base = try Catalog(directory: URL(fileURLWithPath: catalog))
        let packs = try list.split(separator: ":").map { try StarPack(url: URL(fileURLWithPath: String($0))) }
        let start = Date()
        let merged = try MergedCatalog(base: base, packs: packs)
        let elapsed = Date().timeIntervalSince(start)
        print("SMOKE base=\(base.stars.count) total=\(merged.stars.count) t=\(String(format: "%.2f", elapsed)) s")
        for layer in merged.layers.dropFirst() {
            print("SMOKE layer \(layer.id): \(layer.starCount) stars, \(layer.newStars) new")
        }
        XCTAssertEqual(merged.stars.count, base.stars.count + merged.layers.dropFirst().reduce(0) { $0 + $1.newStars })
        // Every star belongs to at least one layer.
        XCTAssertFalse(merged.stars.contains { $0.layers == 0 })
        if let last = try merged.metadata(at: merged.stars.count - 1) { print("SMOKE last=\(last.name)") }
    }

    /// GS_SMOKE_LIBRARY=1: fetches the published library.json and installs its smallest pack through the app code.
    func testPublishedLibraryDownload() async throws {
        guard ProcessInfo.processInfo.environment["GS_SMOKE_LIBRARY"] == "1" else { throw XCTSkip("opt-in") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = StarLibrary(root: root)
        let index = try await library.fetchIndex()
        let entry = try XCTUnwrap(index.packs.filter { $0.id != "example-fictional" }.min { $0.bytes < $1.bytes })
        let file = try await library.download(entry) { _ in }
        let pack = try StarPack(url: file)
        print("SMOKE downloaded \(entry.id) \(pack.info.starCount) stars")
        XCTAssertEqual(pack.info.starCount, entry.starCount)
        XCTAssertEqual(library.installed()[entry.id]?.lastPathComponent, file.lastPathComponent)
        if entry.id == "koinon" {
            let tags = try pack.worldTags()
            XCTAssertEqual(tags["sun"]?.homeworld, true, "the Koïnon pack tags the catalogue's Sun")
            XCTAssertNotNil(tags["gaia-dr4-2452378776434477184"], "and Tau Ceti")
            XCTAssertFalse(pack.affiliationColors.isEmpty)
        }
    }
}
