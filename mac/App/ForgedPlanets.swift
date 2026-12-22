import Foundation
import PlanetForge

/// Look and Swedish description of a forged planet, derived only from its FAB code, size and temperature.
extension Planet {
    static func forged(_ p: ForgedPlanet, host: String, starMassSolar: Double = 1) -> Planet {
        var rng = SplitMix64(p.seed)
        let code = Array(p.fab)
        let f = code[0], a = code[1], b = code[2]
        let giant = "QRSTUVW".contains(f)
        let kind: Kind = "STUVW".contains(f) ? .gasGiant : "QR".contains(f) ? .iceGiant : "ABCD".contains(f) ? .dwarf : .rocky
        let letter = String(UnicodeScalar(UInt8(98 + min(p.index, 24))))
        var planet = Planet(
            id: "f\(p.index)", name: "\(host) \(letter)", type: kind, semiMajorAxisAu: p.orbitAU,
            eccentricity: 0, inclinationDeg: p.inclinationDeg, periodDays: p.periodDays,
            meanAnomalyDeg: p.phase * 180 / .pi, radiusEarth: p.radiusEarth, massEarth: p.massEarth,
            axialTiltDeg: rng.range(0, giant ? 30 : 35), rotationHours: p.orbitAU < 0.1 ? nil : rng.range(giant ? 9 : 14, giant ? 20 : 60),
            northPole: nil, description: forgedDescription(f: f, a: a, b: b, teq: p.equilibriumK),
            atmosphere: forgedAtmosphere(f: f, a: a, teq: p.equilibriumK, rng: &rng),
            bands: giant ? forgedBands(f: f, teq: p.equilibriumK, rng: &rng) : nil,
            rings: giant && rng.chance(f == "S" ? 0.6 : 0.2) && p.equilibriumK < 250 ? forgedRings(rng: &rng) : nil,
            moons: { let list = ForgedMoons.moons(planet: p, starMassSolar: starMassSolar, name: "\(host) \(letter)"); return list.isEmpty ? nil : list }(),
            surface: giant ? nil : forgedSurface(f: f, b: b, teq: p.equilibriumK, rng: &rng))
        planet.eqTempK = p.equilibriumK
        planet.fab = p.fab
        planet.seed = p.seed
        return planet
    }
}
