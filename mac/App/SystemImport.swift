import Foundation
import PlanetCore

/// A `.planetsystem` (bundled, from PlanetGen or the user's Systems folder) as an app system (#34).
/// Top-level bodies become planets that render from their stored spec; child bodies of a planet become its moons.
/// The survey facts the views show (rotation, pole, prose, named features) come from the same file.
extension StarSystem {
    /// The app catalogue's id for a shared star id: PlanetKit's "Sol" is the catalogue's "sun".
    static func catalogId(sharedStarId id: String?) -> String? { id == PlanetCore.PlanetSystem.solStarId ? "sun" : id }

    static func imported(_ kit: PlanetCore.PlanetSystem) -> StarSystem {
        let catalogId = kit.extensions["galaxySimulator.catalogId"]?.string ?? catalogId(sharedStarId: kit.starId)
        let color = kit.extensions["galaxySimulator.starColor"]?.floats
        let star = Star(name: kit.starName ?? kit.name.replacingOccurrences(of: "-systemet", with: ""),
                        renderIndex: kit.extensions["galaxySimulator.renderIndex"]?.number.map { Int($0) },
                        catalogId: catalogId, spectralClass: kit.spectralClass,
                        teffK: Double(kit.starTemperatureK), radiusSolar: kit.starRadiusSolar,
                        luminositySolar: kit.starLuminositySolar, color: color, massSolar: kit.starMassSolar)
        let planets = kit.bodies.filter { $0.parentId == nil && $0.component == nil }
            .sorted { $0.orbitAU < $1.orbitAU }
            .map { body in importedPlanet(body, moons: kit.bodies.filter { $0.parentId == body.id }, starMassSolar: kit.starMassSolar) }
        var system = StarSystem(id: kit.id ?? systemId(sharedStarId: kit.starId, name: kit.name), name: kit.name,
                                star: star, planets: planets)
        system.variability = kit.variability
        system.belts = kit.belts
        system.takeObjects(from: kit)
        system.source = kit
        return system
    }

    /// The bundled system's id for Sol ("sol"), else a stable id from the star (so a file overrides one system).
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
        case .solid: spec.radiusKm < 2000 ? .dwarf : .rocky
        }
        // The survey's measured period when stored, else Kepler III from the star's mass.
        let period = body.extensions["galaxySimulator.periodDays"]?.number
            ?? 365.25 * (pow(max(body.orbitAU, 1e-4), 3) / max(starMassSolar, 1e-3)).squareRoot()
        var planet = Planet(
            id: body.id, name: spec.name, type: kind, semiMajorAxisAu: body.orbitAU, eccentricity: body.eccentricity,
            inclinationDeg: body.inclinationDeg, periodDays: period, meanAnomalyDeg: body.phase * 180 / .pi,
            radiusEarth: spec.radiusKm / 6371, massEarth: body.massKg.map { $0 / earthMassKg },
            axialTiltDeg: Double(spec.axialTiltDeg), rotationHours: body.rotationHours,
            northPole: body.northPole.map { StarSystem.Pole(raDeg: $0.raDeg, decDeg: $0.decDeg) },
            description: body.description, atmosphere: SpecSurvey.atmosphere(spec, body.extensions),
            bands: SpecSurvey.bands(spec), rings: SpecSurvey.rings(spec),
            moons: moons.isEmpty ? nil : moons.map { moon in
                Planet.Moon(name: moon.spec.name, radiusKm: moon.spec.radiusKm, distanceKm: moon.orbitKm ?? 0,
                            color: [moon.spec.rockColor.x, moon.spec.rockColor.y, moon.spec.rockColor.z], spec: moon.spec,
                            body: moon)
            },
            surface: SpecSurvey.surface(spec, body.extensions))
        planet.fab = spec.fab.description
        planet.seed = spec.seed
        planet.storedSpec = spec
        planet.sourceBody = body
        return planet
    }

    /// This file in place of `base`, the system already shown for the same star: everything about the bodies comes
    /// from the file; where the star sits on the sky and what the app adds (black hole, archive flags) stay.
    func replacing(_ base: StarSystem) -> StarSystem {
        var merged = StarSystem(id: base.id, name: name, star: star, planets: planets)
        merged.star.positionLy = base.star.positionLy
        merged.star.renderIndex = base.star.renderIndex ?? star.renderIndex
        merged.originLy = base.originLy
        merged.variability = variability ?? base.variability
        merged.belts = belts.isEmpty ? base.belts : belts
        merged.blackHole = base.blackHole
        // Objects from the file win; the catalog's fill in what the file lacks.
        merged.neutronStar = neutronStar ?? base.neutronStar
        merged.closeBinary = closeBinary ?? base.closeBinary
        merged.nebulaShell = nebulaShell ?? base.nebulaShell
        merged.starWind = starWind ?? base.starWind
        merged.protoplanetaryDisk = protoplanetaryDisk ?? base.protoplanetaryDisk
        merged.comets = comets.isEmpty ? base.comets : comets
        merged.generated = base.generated; merged.forged = base.forged
        merged.source = source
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
