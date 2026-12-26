import XCTest
import Foundation
@testable import GalaxyCatalog

/// Frozen format fixtures (#38): files written once per format version and never regenerated. From 1.0 every app must
/// keep reading them; a failure here means a breaking format change (a new major version), not a fixture to update.
final class FormatFixtureTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    func testGspackV1() throws {
        let pack = try StarPack(url: fixtures.appendingPathComponent("format-v1.gspack"))
        XCTAssertEqual(pack.info.id, "format-fixture")
        XCTAssertEqual(pack.info.title, "Formatfixtur v1")
        XCTAssertEqual(pack.info.version, "1")
        XCTAssertEqual(pack.info.license, "CC0-1.0")
        XCTAssertEqual(pack.info.starCount, 2)
        XCTAssertEqual(pack.info.nebulaCount, 1)
        XCTAssertEqual(pack.info.spectralCounts["G"], 1)

        let stars = try pack.stars().sorted { $0.id < $1.id }
        XCTAssertEqual(stars.map(\.id), ["format-fixture:aurora", "gaia-dr4-1"])
        XCTAssertEqual(stars[0].position, SIMD3(10, 0, 0))
        XCTAssertEqual(stars[0].magnitude, 3.2)
        XCTAssertTrue(stars[0].reliable && stars[0].named)
        XCTAssertFalse(stars[1].reliable || stars[1].named)

        let tag = try XCTUnwrap(pack.worldTags()["format-fixture:aurora"])
        XCTAssertEqual(tag.affiliation, "Testförbundet")
        XCTAssertEqual(tag.colonyClass, "Core world")
        XCTAssertTrue(tag.homeworld)

        let nebula = try XCTUnwrap(pack.nebulae().first)
        XCTAssertEqual(nebula.id, "fixture-nebula")
        XCTAssertEqual(nebula.type, "planetary")
        XCTAssertEqual(nebula.size, SIMD3(1, 0.8, 0.6))
        XCTAssertTrue(nebula.shell && nebula.distanceReliable)
        XCTAssertEqual(nebula.seed, 42)
        XCTAssertEqual(nebula.aliases, ["FX N1"])

        XCTAssertEqual(try pack.search("FX Aurora", limit: 5), ["format-fixture:aurora"])
        XCTAssertEqual(try pack.search("Annoterad", limit: 5), ["gaia-dr4-1"])
        XCTAssertEqual(try pack.metadataFlags()["gaia-dr4-1"], 1)
    }
}
