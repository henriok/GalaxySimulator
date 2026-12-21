import Foundation
import PlanetCore

/// A `.planetsystem` (from PlanetGen or the user's Systems folder) as an app system (henriok/GalaxySimulator#34).
/// Top-level bodies become planets that render from their stored spec; child bodies of a planet become its moons.
extension StarSystem {
    /// The app catalogue's id for a shared star id: PlanetKit's "Sol" is the catalogue's "sun" until #34 renames it.
    static func catalogId(sharedStarId id: String?) -> String? { id == PlanetCore.PlanetSystem.solStarId ? "sun" : id }

    static func imported(_ kit: PlanetCore.PlanetSystem) -> StarSystem {
        let catalogId = catalogId(sharedStarId: kit.starId)
        let star = Star(name: catalogId == "sun" ? "Solen" : kit.name.replacingOccurrences(of: "-systemet", with: ""),
                        renderIndex: nil, catalogId: catalogId, spectralClass: kit.spectralClass,
                        teffK: Double(kit.starTemperatureK), radiusSolar: kit.starRadiusSolar,
                        luminositySolar: kit.starLuminositySolar, color: nil, massSolar: kit.starMassSolar)
        let planets = kit.bodies.filter { $0.parentId == nil && $0.component == nil }
            .sorted { $0.orbitAU < $1.orbitAU }
            .map { body in importedPlanet(body, moons: kit.bodies.filter { $0.parentId == body.id }, starMassSolar: kit.starMassSolar) }
        var system = StarSystem(id: systemId(sharedStarId: kit.starId, name: kit.name), name: kit.name, star: star, planets: planets)
        system.variability = kit.variability
        system.belts = kit.belts
        return system
    }

    /// The bundled survey's id for Sol ("sol"), else a stable id from the star (so a file overrides one system).
    static func systemId(sharedStarId id: String?, name: String) -> String {
        if id == PlanetCore.PlanetSystem.solStarId { return "sol" }
        return "file-" + SystemBody.slug(id ?? name)
    }

    private static func importedPlanet(_ body: SystemBody, moons: [SystemBody], starMassSolar: Double) -> Planet {
        let spec = body.spec
        let kind: Planet.Kind = switch spec.fab.kind {
        case .gasGiant, .brownDwarf: .gasGiant
        case .iceGiant: .iceGiant
        case .micro: .dwarf
        case .solid: .rocky
        }
        let period = 365.25 * (pow(max(body.orbitAU, 1e-4), 3) / max(starMassSolar, 1e-3)).squareRoot()
        var planet = Planet(
            id: body.id, name: spec.name, type: kind, semiMajorAxisAu: body.orbitAU, eccentricity: body.eccentricity,
            inclinationDeg: body.inclinationDeg, periodDays: period, meanAnomalyDeg: body.phase * 180 / .pi,
            radiusEarth: spec.radiusKm / 6371, massEarth: body.massKg.map { $0 / earthMassKg },
            axialTiltDeg: Double(spec.axialTiltDeg), rotationHours: nil, northPole: nil, description: nil,
            atmosphere: nil, bands: nil, rings: nil,
            moons: moons.isEmpty ? nil : moons.map { moon in
                Planet.Moon(name: moon.spec.name, radiusKm: moon.spec.radiusKm, distanceKm: moon.orbitKm ?? 0,
                            color: [moon.spec.rockColor.x, moon.spec.rockColor.y, moon.spec.rockColor.z], spec: moon.spec)
            },
            surface: nil)
        planet.fab = spec.fab.description
        planet.seed = spec.seed
        planet.storedSpec = spec
        return planet
    }

    /// Until PlanetKit#94 carries rotation, pole, prose and survey geography, an imported body keeps those from the
    /// bundled body of the same id; its stored spec still decides how it renders.
    func keepingSurvey(of base: StarSystem) -> StarSystem {
        var merged = StarSystem(id: base.id, name: name, star: star, planets: planets.map { planet in
            guard let old = base.planets.first(where: { $0.id == planet.id }) else { return planet }
            // Period is not stored in the format: keep the survey's measured value while the orbit is unchanged.
            let period = abs(old.semiMajorAxisAu - planet.semiMajorAxisAu) < 1e-9 ? old.periodDays : planet.periodDays
            // The survey radius (schematic size) stays unless the spec's radius was edited.
            let derived = RenderContractBridge.spec(for: old, star: base.star)?.radiusKm
            let radius = derived.map { abs($0 - (planet.storedSpec?.radiusKm ?? $0)) < 1e-6 } == true ? old.radiusEarth : planet.radiusEarth
            var p = Planet(id: planet.id, name: planet.name, type: old.type, semiMajorAxisAu: planet.semiMajorAxisAu,
                           eccentricity: planet.eccentricity, inclinationDeg: planet.inclinationDeg, periodDays: period,
                           meanAnomalyDeg: planet.meanAnomalyDeg, radiusEarth: radius, massEarth: planet.massEarth ?? old.massEarth,
                           axialTiltDeg: planet.axialTiltDeg, rotationHours: old.rotationHours, northPole: old.northPole,
                           description: old.description, atmosphere: old.atmosphere, bands: old.bands, rings: old.rings,
                           moons: planet.moons, surface: old.surface)
            p.fab = planet.fab; p.seed = planet.seed; p.storedSpec = planet.storedSpec; p.eqTempK = old.eqTempK
            return p
        })
        merged.star.positionLy = base.star.positionLy
        merged.star.renderIndex = base.star.renderIndex ?? star.renderIndex
        merged.originLy = base.originLy
        merged.variability = variability ?? base.variability
        merged.belts = belts.isEmpty ? base.belts : belts
        merged.blackHole = base.blackHole
        merged.generated = base.generated; merged.forged = base.forged
        return merged
    }
}

/// `~/Library/Application Support/Galaxy Simulator/Systems/*.planetsystem`: the user's own systems. A file replaces the
/// bundled, archive or forged system of the same star (matched by `starId`).
enum UserSystems {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galaxy Simulator/Systems", isDirectory: true)
    }

    /// Every readable file, by shared star id; unreadable files are reported, not fatal.
    static func load(_ folder: URL = directory) -> (systems: [PlanetCore.PlanetSystem], errors: [String]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var systems: [PlanetCore.PlanetSystem] = [], errors: [String] = []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where url.pathExtension.lowercased() == PlanetSystemDocument.fileExtension {
            do { systems.append(try PlanetSystemDocument.read(from: url).system) }
            catch { errors.append("\(url.lastPathComponent): \(error)") }
        }
        return (systems, errors)
    }

    /// Copies a file into the folder, named after its star, and returns the installed system.
    static func install(_ url: URL) throws -> PlanetCore.PlanetSystem {
        let system = try PlanetSystemDocument.read(from: url).system
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(SystemBody.slug(system.starId ?? system.name))
            .appendingPathExtension(PlanetSystemDocument.fileExtension)
        try PlanetSystemDocument(system: system).write(to: target)
        return system
    }
}
