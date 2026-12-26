import XCTest
import Foundation
import PlanetCore

/// Frozen `.planetsystem` fixture (#38), PlanetKit file version 4: a star with wind and gas, a planet with a moon, a
/// comet and app extensions. Written once (`GS_WRITE_FIXTURES=1 swift test --filter SystemFileFixtureTests`) and
/// committed; from 1.0 every app must read it. The smoke test also imports and re-exports it through the app.
final class SystemFileFixtureTests: XCTestCase {
    private var url: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/format-v4.planetsystem")
    }

    private static func fixture() -> PlanetSystemDocument {
        var system = PlanetSystem.wr124
        system.id = "format-fixture"
        system.name = "Formatfixtur"
        system.starName = "Fixturstjärnan"
        system.starNorthPole = CelestialPole(raDeg: 10, decDeg: 20)
        system.extensions["galaxySimulator.catalogId"] = .string("format-fixture:star")
        system.comets = [.halley]
        var planet = SystemBody(id: "fixture-b", spec: .preset(FABCode("ACA")!, seed: 7, civilisation: false), orbitAU: 2.5,
                                phase: 0.5, inclinationDeg: 3, eccentricity: 0.1)
        planet.spec.name = "Fixtur b"
        planet.massKg = 6e24
        planet.rotationHours = 30
        planet.description = "Planet i fixturen."
        planet.extensions["galaxySimulator.periodDays"] = .double(900)
        var moon = SystemBody(id: "fixture-b-i", spec: .preset(FABCode("DCA")!, seed: 8, civilisation: false), orbitAU: 0)
        moon.spec.name = "Fixtur b I"
        moon.parentId = "fixture-b"
        moon.orbitKm = 250_000
        system.bodies = [planet, moon]
        // Each spec carries the star's light as PlanetKit derives it (what every writer stores).
        system.bodies = system.bodies.map { var b = $0; b.spec = system.spec(of: b); return b }
        return PlanetSystemDocument(system: system)
    }

    func testPlanetSystemV4() throws {
        if ProcessInfo.processInfo.environment["GS_WRITE_FIXTURES"] == "1" { try Self.fixture().write(to: url) }
        let document = try PlanetSystemDocument.read(from: url)
        XCTAssertEqual(document.version, 4)
        let system = document.system
        XCTAssertEqual(system.id, "format-fixture")
        XCTAssertEqual(system.starName, "Fixturstjärnan")
        XCTAssertEqual(system.starNorthPole, CelestialPole(raDeg: 10, decDeg: 20))
        XCTAssertNotNil(system.starWind)
        XCTAssertNotNil(system.nebula)
        XCTAssertEqual(system.comets.map(\.id), ["halley"])
        XCTAssertEqual(system.bodies.map(\.id), ["fixture-b", "fixture-b-i"])
        XCTAssertEqual(system.bodies[1].parentId, "fixture-b")
        XCTAssertEqual(system.bodies[1].orbitKm, 250_000)
        XCTAssertEqual(system.bodies[0].spec.name, "Fixtur b")
        XCTAssertEqual(system.bodies[0].extensions["galaxySimulator.periodDays"]?.number, 900)
        // Reading and writing again gives the same document.
        XCTAssertEqual(try PlanetSystemDocument.decode(document.encoded()), document)
    }
}
