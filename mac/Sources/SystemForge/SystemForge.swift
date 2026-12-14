import Foundation

/// Builds a deterministic planetary system for any star.
/// The same star id and generator version give the same system on every machine.
public enum SystemForge {
    public static func forge(_ star: StarInput, version: UInt64 = systemForgeVersion) -> ForgedSystem {
        let seed = systemSeed(starId: star.id, version: version)
        var rng = SplitMix64(seed)
        var planets: [ForgedPlanet] = []
        if rng.chance(Formation.hostProbability(star)) {
            let snow = Formation.snowLineAU(luminositySolar: star.luminositySolar)
            let slots = Formation.orbits(star, rng: &rng)
            // A shared plane with small scatter; compact systems are flatter.
            for (i, slot) in slots.enumerated() {
                var p = rng.child(i)
                let size = Formation.size(au: slot.au, giant: slot.giant, star: star, rng: &p)
                let teq = Formation.equilibriumK(luminositySolar: star.luminositySolar, orbitAU: slot.au)
                let f = Classify.physical(radius: size.radius, mass: size.mass, teq: teq, beyondSnow: slot.au > snow, rng: &p)
                let a = Classify.atmosphere(physical: f, radius: size.radius, teq: teq, starTeff: star.teffK, orbitAU: slot.au, rng: &p)
                let b = Classify.biology(physical: f, atmosphere: a, teq: teq, rng: &p)
                let code = Classify.repaired(String([f, a, b]))
                let periodDays = 365.25 * sqrt(pow(slot.au, 3) / max(star.massSolar, 0.05))
                planets.append(ForgedPlanet(
                    index: i, fab: code, seed: p.nextUInt64(), orbitAU: slot.au,
                    radiusEarth: size.radius, massEarth: size.mass, equilibriumK: teq,
                    periodDays: periodDays, inclinationDeg: abs(p.normal(0, 1.5)),
                    phase: p.range(0, 2 * .pi)))
            }
        }
        return ForgedSystem(starId: star.id, seed: seed, version: version, planets: planets)
    }
}
