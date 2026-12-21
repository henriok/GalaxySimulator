import Foundation
import PlanetCore

/// The app's planets as PlanetKit render-contract facts (no Metal, so the smoke tests can check them).
enum RenderContractBridge {
    /// Whether PlanetKit renders this planet: every planet with a stored spec (files, and invented planets with a FAB code).
    /// `defaults write se.wannheden.galaxysimulator GSBuiltInPlanets -bool YES` keeps the built-in planet renderer.
    static func handles(_ planet: Planet) -> Bool {
        guard !UserDefaults.standard.bool(forKey: "GSBuiltInPlanets") else { return false }
        return planet.storedSpec != nil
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

    /// The planet's render spec: its stored spec with only the star's light applied. Every planet carries one: from
    /// its file, or built when the app invents it (`Planet.withSpec`).
    static func spec(for planet: Planet, star: StarSystem.Star) -> PlanetSpec? {
        planet.storedSpec.map { contractSystem(star).spec(of: SystemBody(id: planet.id, spec: $0, orbitAU: planet.semiMajorAxisAu)) }
    }
}

extension Planet {
    /// This invented planet (archive or forged) with a stored PlanetKit spec: the render contract's spec for its
    /// facts, with its own look (atmosphere, bands, rings, surface geography) written in as PlanetKit fields and
    /// features. PlanetKit then draws the same continents the surface view shows, and an export carries them.
    func withSpec(starId: String) -> Planet {
        guard storedSpec == nil, let text = fab, let code = FABCode(text) else { return self }
        let facts = BodyFacts(id: id, name: name, fab: code, orbitAU: semiMajorAxisAu, radiusKm: radiusEarth * 6371,
                              axialTiltDeg: axialTiltDeg ?? 0,
                              rings: rings.map { .radii(inner: $0.innerRadius, outer: $0.outerRadius) } ?? .none,
                              seed: seed, civilisation: nil, phase: (meanAnomalyDeg ?? 0) * .pi / 180,
                              inclinationDeg: inclinationDeg, eccentricity: eccentricity)
        var spec = RenderContract.bodySpec(facts, starId: starId)
        var ext: [String: JSONValue] = [:]
        SpecSurvey.write(atmosphere: atmosphere, bands: bands, rings: rings, surface: surface, to: &spec, extensions: &ext)
        var planet = self
        planet.storedSpec = spec
        return planet
    }
}
