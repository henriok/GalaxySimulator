import Foundation
import PlanetCore

/// The app's planets as PlanetKit render-contract facts (no Metal, so the smoke tests can check them).
enum RenderContractBridge {
    /// Whether PlanetKit renders this planet (a valid FAB code).
    /// `defaults write se.wannheden.galaxysimulator GSBuiltInPlanets -bool YES` keeps the built-in planet renderer.
    static func handles(_ planet: Planet) -> Bool {
        guard !UserDefaults.standard.bool(forKey: "GSBuiltInPlanets") else { return false }
        if planet.storedSpec != nil { return true }
        guard let fab = planet.fab else { return false }
        return FABCode(fab) != nil
    }

    /// Render-contract facts for a planet (henriok/PlanetKit#18). Bodies PlanetKit's catalogue knows (Solsystemet,
    /// matched by id and FAB code) keep the catalogue's radius, tilt and rings, so every app renders them alike.
    static func facts(for planet: Planet, star: StarSystem.Star) -> BodyFacts? {
        guard let text = planet.fab, let fab = FABCode(text) else { return nil }
        let starId = contractStarId(star)
        var facts = BodyFacts(id: planet.id, name: planet.name, fab: fab, orbitAU: planet.semiMajorAxisAu,
                              radiusKm: planet.radiusEarth * 6371, axialTiltDeg: planet.axialTiltDeg ?? 0,
                              rings: planet.rings.map { .radii(inner: $0.innerRadius, outer: $0.outerRadius) } ?? .none,
                              seed: planet.seed, civilisation: nil,
                              phase: (planet.meanAnomalyDeg ?? 0) * .pi / 180, inclinationDeg: planet.inclinationDeg,
                              eccentricity: planet.eccentricity)
        if RenderContract.catalogueEntry(for: facts, starId: starId) != nil {
            facts.radiusKm = nil; facts.axialTiltDeg = nil; facts.rings = nil
        }
        return facts
    }

    /// The star id seeds are derived from: the catalog id ("sun" for the Sun), else the star's name.
    static func contractStarId(_ star: StarSystem.Star) -> String {
        // PlanetKit 0.8: Sol's id is the language-neutral "Sol" (exact case); the app's catalog id is "sun".
        if star.catalogId == "sun" { return PlanetCore.PlanetSystem.solStarId }
        return star.catalogId ?? star.name
    }

    static func contractSystem(_ star: StarSystem.Star) -> PlanetCore.PlanetSystem {
        PlanetCore.PlanetSystem(name: star.name, starId: contractStarId(star), starTemperatureK: Float(star.teffK),
                     starRadiusSolar: star.radiusSolar, starLuminositySolar: star.luminositySolar,
                     starMassSolar: star.massSolar ?? 1, spectralClass: star.spectralClass, bodies: [])
    }

    /// The planet's render spec: its stored spec when it has one (only the star's light applied), else built by
    /// PlanetKit's render contract from the facts.
    static func spec(for planet: Planet, star: StarSystem.Star) -> PlanetSpec? {
        if let stored = planet.storedSpec {
            return contractSystem(star).spec(of: SystemBody(id: planet.id, spec: stored, orbitAU: planet.semiMajorAxisAu))
        }
        return facts(for: planet, star: star).map { RenderContract.spec($0, in: contractSystem(star)) }
    }
}
