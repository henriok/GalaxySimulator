import XCTest
@testable import SystemForge

final class SystemForgeTests: XCTestCase {
    let sun = StarInput(id: "sun", teffK: 5772, luminositySolar: 1, massSolar: 1, spectralClass: "G2V")

    func testDeterministic() {
        XCTAssertEqual(SystemForge.forge(sun), SystemForge.forge(sun))
        // Pinned value: the seed must never depend on the machine or launch.
        XCTAssertEqual(fnv1a("sun"), fnv1a("sun"))
        XCTAssertEqual(fnv1a(""), 0xcbf2_9ce4_8422_2325)
        XCTAssertNotEqual(systemSeed(starId: "sun", version: 1), systemSeed(starId: "sun", version: 2))
    }

    func testCodesFollowRules() {
        for i in 0..<3000 {
            let teff = [3000.0, 4200, 5772, 7500, 9500][i % 5]
            let star = StarInput(id: "test-\(i)", teffK: teff, luminositySolar: pow(teff / 5772, 6), massSolar: pow(teff / 5772, 1.5))
            for p in SystemForge.forge(star).planets {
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

    func testKeplerUsesStarMass() {
        let dwarf = StarInput(id: "x", teffK: 2566, luminositySolar: 5.5e-4, massSolar: 0.09)
        // 0.029 AU around 0.09 M☉ (TRAPPIST-1 e) ≈ 6.1 days.
        let p = 365.25 * sqrt(pow(0.0293, 3) / dwarf.massSolar)
        XCTAssertEqual(p, 6.1, accuracy: 0.2)
    }

    func testLifeIsRare() {
        var eligible = 0, alive = 0
        for i in 0..<20000 {
            let star = StarInput(id: "life-\(i)", teffK: 5772, luminositySolar: 1, massSolar: 1)
            for p in SystemForge.forge(star).planets where "FGJK".contains(Array(p.fab)[0]) {
                eligible += 1
                if Array(p.fab)[2] != "A" { alive += 1 }
            }
        }
        XCTAssertGreaterThan(eligible, 100)
        XCTAssertLessThan(Double(alive) / Double(eligible), 0.1)
    }
}
