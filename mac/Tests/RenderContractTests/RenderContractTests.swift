import XCTest
import PlanetCore
import PlanetForge

/// The forge's rules and PlanetKit's render-contract fixtures, as this app consumes them.
final class RenderContractTests: XCTestCase {
    func testBundledFixturesMatchThisPlanetKit() throws {
        let fixtures = try RenderContractFixtures.bundled
        XCTAssertEqual(fixtures.contractVersion, RenderContract.version)
        XCTAssertEqual(RenderContractFixtures.check(fixtures), [])
    }

    func testForgedSystemsMatchFixtures() throws {
        for c in try RenderContractFixtures.bundled.forged {
            let star = StarInput(id: c.star.id, teffK: c.star.teffK, luminositySolar: c.star.luminositySolar,
                                 massSolar: c.star.massSolar, spectralClass: c.star.spectralClass)
            let forged = PlanetForge.forge(star).planets
            XCTAssertEqual(forged.map(\.id), c.planets.map(\.id), c.star.name)
            for (a, b) in zip(forged, c.planets) {
                XCTAssertEqual(a.fab, b.fab); XCTAssertEqual(a.seed, b.seed)
                XCTAssertEqual(a.orbitAU, b.orbitAU, accuracy: 1e-12)
            }
        }
    }

    /// The app's seed recipe (FNV-1a of "<catalog id>/<planet id>") is PlanetKit's.
    func testSeedRecipe() {
        XCTAssertEqual(PlanetSeed.derive(starId: "Sol", bodyId: "earth"), PlanetSeed.fnv1a("Sol/earth"))
        XCTAssertEqual(PlanetSeed.fnv1a(""), 0xcbf2_9ce4_8422_2325)
    }

    func testDeterministic() {
        let sun = StarInput(id: "sun", teffK: 5772, luminositySolar: 1, massSolar: 1, spectralClass: "G2V")
        XCTAssertEqual(PlanetForge.forge(sun), PlanetForge.forge(sun))
        XCTAssertNotEqual(systemSeed(starId: "sun", version: 1), systemSeed(starId: "sun", version: 2))
    }

    func testCodesFollowRules() {
        for i in 0..<3000 {
            let teff = [3000.0, 4200, 5772, 7500, 9500][i % 5]
            let star = StarInput(id: "test-\(i)", teffK: teff, luminositySolar: pow(teff / 5772, 6), massSolar: pow(teff / 5772, 1.5))
            for p in PlanetForge.forge(star).planets {
                let c = Array(p.fab)
                XCTAssertEqual(c.count, 3)
                XCTAssertFalse("MNOPXYZ".contains(c[0]), p.fab)
                XCTAssertNotEqual(c[2], "F", "B:F is narrative only: \(p.fab)")
                if "QRSTUVW".contains(c[0]) { XCTAssertEqual(c[1], "F", p.fab); XCTAssertEqual(c[2], "A", p.fab) }
                else { XCTAssertNotEqual(c[1], "F", p.fab) }
                if "FJ".contains(c[0]) { XCTAssertNotEqual(c[1], "C", p.fab) }
                XCTAssertNotEqual(c[1], "H", "terraforming is narrative only: \(p.fab)")
                XCTAssertGreaterThan(p.orbitAU, 0)
            }
        }
    }

    func testLifeIsRare() {
        var eligible = 0, alive = 0
        for i in 0..<20000 {
            let star = StarInput(id: "life-\(i)", teffK: 5772, luminositySolar: 1, massSolar: 1)
            for p in PlanetForge.forge(star).planets where "FGJK".contains(Array(p.fab)[0]) {
                eligible += 1
                if Array(p.fab)[2] != "A" { alive += 1 }
            }
        }
        XCTAssertGreaterThan(eligible, 100)
        XCTAssertLessThan(Double(alive) / Double(eligible), 0.1)
    }

    /// The app resolves stars with PlanetKit's shared stellar model, so PlanetKit's reference cases must pass.
    func testStellarFixtures() throws {
        XCTAssertEqual(StellarFixtures.check(try StellarFixtures.bundled), [])
    }
}
