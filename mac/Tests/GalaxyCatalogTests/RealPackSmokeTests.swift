import XCTest
@testable import GalaxyCatalog

/// Opt-in smoke test that merges a real pack into a real catalog and reports timing and overlap.
///     GS_SMOKE_CATALOG=/path/to/catalog GS_SMOKE_PACK=/path/to/pack.gspack swift test -c release --filter RealPackSmokeTests
final class RealPackSmokeTests: XCTestCase {
    func testRealPackMerges() throws {
        let env = ProcessInfo.processInfo.environment
        guard let catalog = env["GS_SMOKE_CATALOG"], let packPath = env["GS_SMOKE_PACK"] else { throw XCTSkip("opt-in") }
        let base = try Catalog(directory: URL(fileURLWithPath: catalog))
        let pack = try StarPack(url: URL(fileURLWithPath: packPath))
        let start = Date()
        let merged = try MergedCatalog(base: base, packs: [pack])
        let elapsed = Date().timeIntervalSince(start)
        let layer = merged.layers[1]
        print("SMOKE base=\(base.stars.count) pack=\(layer.starCount) new=\(layer.newStars) total=\(merged.stars.count) t=\(elapsed)")
        XCTAssertEqual(merged.stars.count, base.stars.count + layer.newStars)
        if let last = try merged.metadata(at: merged.stars.count - 1) { print("SMOKE last=\(last.name)") }
    }
}
