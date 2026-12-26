import Foundation
import PlanetCore

/// Galaxy Simulator systems as PlanetKit `.planetsystem` (henriok/GalaxySimulator#34): what PlanetGen opens and edits.
/// Every body carries the spec the app renders, so the file opens to exactly the planets shown here.
extension StarSystem {
    /// The catalogue id of the star in the shared format: Sol is PlanetKit's "Sol", not the catalogue's "sun".
    var sharedStarId: String { RenderContractBridge.contractStarId(star) }

    func planetSystem() -> PlanetCore.PlanetSystem {
        var kit = RenderContractBridge.contractSystem(star)
        // Keep what the file had and the app does not model; everything shown is written from the app below.
        if let source {
            kit.starProvenance = source.starProvenance
            kit.starNorthPole = source.starNorthPole
            kit.barycentres = source.barycentres
            kit.blackHole = source.blackHole
            kit.extensions = source.extensions
            kit.starId = source.starId
        }
        kit.id = id
        kit.name = name
        kit.starName = star.name
        if let c = star.color { kit.extensions["galaxySimulator.starColor"] = .array(c.map { .double(Double($0)) }) }
        if star.catalogId != nil, star.catalogId != sharedStarId { kit.extensions["galaxySimulator.catalogId"] = .string(star.catalogId!) }
        kit.variability = variability
        kit.belts = belts
        addObjects(to: &kit)
        for planet in planets {
            guard let spec = RenderContractBridge.spec(for: planet, star: star) else { continue }
            var body = planet.sourceBody ?? SystemBody(id: planet.id, spec: spec, orbitAU: planet.semiMajorAxisAu)
            body.spec = spec
            body.orbitAU = planet.semiMajorAxisAu
            body.phase = (planet.meanAnomalyDeg ?? 0) * .pi / 180
            body.inclinationDeg = planet.inclinationDeg
            body.eccentricity = min(max(planet.eccentricity, 0), 0.99)
            body.rotationHours = planet.rotationHours
            body.northPole = planet.northPole.map { CelestialPole(raDeg: $0.raDeg, decDeg: $0.decDeg) }
            body.description = planet.description
            // The app's survey facts; a body read from a file keeps its own (the app never edits them).
            if planet.sourceBody == nil {
                body.extensions["galaxySimulator.periodDays"] = .double(planet.periodDays)
                if let a = planet.atmosphere { body.extensions["galaxySimulator.atmosphereThickness"] = .double(Double(a.thickness)) }
                if let s = planet.surface {
                    body.extensions["galaxySimulator.seaLevel"] = .double(s.seaLevel)
                    body.extensions["galaxySimulator.terrainSeed"] = .int(Int64(s.seed))
                }
            }
            let moons = planet.moons ?? []
            // Moons orbit their planet in km, which needs the host's mass.
            if !moons.isEmpty || planet.massEarth != nil {
                body.massKg = (planet.massEarth ?? Self.estimatedMassEarth(planet)) * Self.earthMassKg
            }
            kit.bodies.append(body)
            for moon in moons { kit.bodies.append(Self.moonBody(moon, host: planet, starId: sharedStarId)) }
        }
        // Bodies the app does not show (pair components and what orbits them) go back as they were.
        let written = Set(kit.bodies.map(\.id))
        kit.bodies += (source?.bodies ?? []).filter { !written.contains($0.id) }
        return kit
    }

    func planetSystemDocument() -> PlanetSystemDocument { PlanetSystemDocument(system: planetSystem()) }

    static let earthMassKg = 5.9722e24

    /// Rocky: M ∝ R^3.7 below 1.6 R⊕; larger bodies grow slower (same relation as PlanetForge's classifier).
    static func estimatedMassEarth(_ planet: Planet) -> Double {
        let r = planet.radiusEarth
        return r < 1.6 ? pow(r, 3.7) : r < 6 ? 2.7 * pow(r, 1.3) : 150
    }

    /// A moon as a full child body: an airless small body of its radius and colour (PlanetKit draws it from the spec).
    static func moonBody(_ moon: Planet.Moon, host: Planet, starId: String) -> SystemBody {
        let id = host.id + "-" + SystemBody.slug(moon.name)
        let fab = FABCode(moon.radiusKm > 1500 ? "ACA" : "DCA") ?? FABCode("ACA")!
        var spec = moon.spec ?? PlanetSpec.preset(fab, seed: PlanetSeed.derive(starId: starId, bodyId: id), civilisation: false)
        if moon.spec == nil {
            spec.name = moon.name
            spec.radiusKm = moon.radiusKm
            if let c = moon.color, c.count == 3 { spec.rockColor = SIMD3(c[0], c[1], c[2]) }
        }
        var body = moon.body ?? SystemBody(id: id, spec: spec, orbitAU: 0)
        body.spec = spec
        body.parentId = host.id
        body.orbitKm = moon.distanceKm
        return body
    }
}
