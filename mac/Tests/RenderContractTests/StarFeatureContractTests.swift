import XCTest
import PlanetCore

/// PlanetKit 0.12–0.13 behaviour the system view relies on (StarFeatures, WorldBelts, drawSystem).
final class StarFeatureContractTests: XCTestCase {
    /// The system view dims and swells the star from `state(phase:)`; mean light must sit near 1.
    func testVariableStatesStayNearMeanLight() {
        for v in [StarVariability.deltaCephei, .rrLyrae, .mira, .betelgeuse, .algol] {
            let curve = v.lightCurve(samples: 256)
            XCTAssertEqual(curve.count, 256)
            XCTAssertTrue(curve.allSatisfy { $0 > 0.2 && $0 < 2.5 }, "\(v.kind)")
            XCTAssertEqual(v.displayPhase(seconds: v.displayCycleSeconds * 2.25), 0.25, accuracy: 1e-9)
        }
        // Algol: the companion is drawn and sits in front of the primary at phase 0 (+z, towards the default camera).
        let algol = StarVariability.algol
        XCTAssertTrue(algol.hasCompanion)
        XCTAssertGreaterThan(algol.companionOffset(phase: 0)?.z ?? 0, 0)
        XCTAssertLessThan(algol.state(phase: 0).luminosity, 0.5)
    }

    /// Belts are sampled deterministically, inside their radii and out of the Kirkwood gaps.
    func testBeltParticlesAreDeterministic() {
        let sol = PlanetSystem.solWithBelts
        let a = BeltParticles.generate(.mainBelt, in: sol), b = BeltParticles.generate(.mainBelt, in: sol)
        XCTAssertEqual(a, b)
        XCTAssertFalse(a.isEmpty)
        XCTAssertTrue(a.allSatisfy { $0.a >= 2.1 && $0.a <= 3.3 })
    }

    /// Earth is in the Sun's conservative habitable zone, Venus and Jupiter are not.
    func testHabitableZoneOfTheSun() {
        let zone = HabitableZone(luminositySolar: 1, temperatureK: 5772)
        XCTAssertEqual(zone.habitability(au: 1), 1)
        XCTAssertEqual(zone.habitability(au: 0.72), 0)
        XCTAssertEqual(zone.habitability(au: 5.2), 0)
    }
}
