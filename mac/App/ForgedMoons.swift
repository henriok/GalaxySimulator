import Foundation
import PlanetCore
import PlanetForge

/// Moons and belts for systems PlanetForge invents. Only the prominent bodies a survey would list: at most a handful
/// of large moons per planet, never the swarm of small irregulars. Everything is drawn from a stream seeded by the
/// planet's own seed (or the star id for belts), so it is deterministic and leaves the planets themselves unchanged.
///
/// The rules follow what we know from the Solar System and exomoon theory:
/// - Giants form regular satellites in a circumplanetary disk; the total moon mass is about 1e-4 of the planet
///   (Canup & Ward 2006), split over 1-5 large moons with spacings that grow outward (Galilean, Saturnian systems).
/// - Small rocky planets get moons from giant impacts (Earth-Moon, Pluto-Charon): rare, but then large relative to
///   the planet; dwarf planets often have several small moons around one big one (Pluto, Haumea, Eris).
/// - Moons live between the Roche limit (≈ 2.44 R ρp/ρm, here 2.5 planet radii) and about half the Hill radius
///   (prograde orbits are stable inside ≈ 0.5 r_H, Domingos et al. 2006). Planets close to their star have tiny Hill
///   spheres and lose their moons to tides (Barnes & O'Brien 2002), so hot planets get none.
/// - Belts: a rocky asteroid belt where a giant planet stirs the region inside it (main belt: 2.1-3.3 AU inside
///   Jupiter at 5.2), an icy Kuiper-like belt outside the outermost planet, and a dusty debris disk around young,
///   hot stars (Vega, Fomalhaut, β Pic: debris disks are far more common around A stars, Su et al. 2006).
enum ForgedMoons {
    static let earthRadiusKm = 6371.0
    static let auKm = 1.495_978_707e8

    /// The moons of one forged planet, inner to outer.
    static func moons(planet: ForgedPlanet, starMassSolar: Double, name: String) -> [Planet.Moon] {
        var rng = SplitMix64(planet.seed ^ 0x6D6F_6F6E_7321)  // "moons!"
        let radiusKm = planet.radiusEarth * earthRadiusKm
        // Hill radius r_H = a (m / 3M)^(1/3); stable prograde moons stay inside about half of it.
        let massRatio = planet.massEarth * 3.0035e-6 / max(starMassSolar, 0.05)
        let hillKm = planet.orbitAU * auKm * cbrt(massRatio / 3)
        let outerKm = 0.45 * hillKm
        let innerKm = 2.5 * radiusKm
        // Tidal loss and too small a Hill sphere: no room for moons.
        guard outerKm > innerKm * 3, planet.orbitAU > 0.08 else { return [] }

        let code = Array(planet.fab)
        let f = code.first ?? "J"
        let giant = "QRSTUVW".contains(f)
        let dwarf = "ABCD".contains(f)
        let count: Int
        if giant {
            // Gas giants: 2-5 large regular moons (Jupiter 4, Saturn 1 giant + 5 mid-sized); ice giants 1-4 (Uranus 5, Neptune 1 captured).
            // Mini-Neptunes (Q/R under 3 R⊕) are not ice giants in the Solar System sense; give them moons less often.
            count = "STUVW".contains(f) ? Int(rng.range(2, 5.99))
                : rng.chance(planet.radiusEarth < 3 ? 0.4 : 0.8) ? Int(rng.range(1, 4.99)) : 0
        } else if dwarf {
            // Dwarf planets: often one large companion and a few small ones (Pluto 5, Eris 1, Haumea 2, Makemake 1).
            count = rng.chance(0.65) ? Int(rng.range(1, 4.99)) : 0
        } else {
            // Rocky planets: a giant-impact moon is uncommon (Earth 1, Mars 2 tiny, Venus and Mercury none).
            count = rng.chance(0.3) ? (rng.chance(0.25) ? 2 : 1) : 0
        }
        // Close to the star, tides from the star drain the moons' orbits (Barnes & O'Brien 2002): rare inside ~0.3 AU
        // for a Sun-like star, scaled with the luminosity so the cut sits at the same insolation.
        let tidalAU = 0.3 * pow(max(starMassSolar, 0.08), 0.7)
        let keep = min(1, pow(planet.orbitAU / tidalAU, 2))
        guard count > 0, rng.chance(keep) else { return [] }

        // Size of each moon. Giants: total moon mass ~1e-4 of the planet, the largest of size ~ Ganymede-Titan for
        // Jupiter-mass hosts. Rocky/dwarf hosts: impact moons up to half the planet's radius (Charon 0.51, Moon 0.27).
        var radii: [Double] = []
        for index in 0..<count {
            let r: Double
            if giant {
                // Largest moon from the 1e-4 mass ratio at icy-rock density (~1.9 g/cm3): R = (3 m / 4πρ)^(1/3).
                let totalKg = planet.massEarth * 5.972e24 * 1e-4
                // Capped near Mars size: even super-Jupiters' disks are not expected to build Earth-sized moons.
                let largest = min(cbrt(3 * totalKg * 0.4 / (4 * .pi * 1900)) / 1000, 3500)
                r = largest * (index == 0 ? 1 : rng.range(0.25, 0.9))
            } else if dwarf {
                r = radiusKm * (index == 0 ? rng.range(0.2, 0.52) : rng.range(0.008, 0.05))
            } else {
                r = radiusKm * (index == 0 ? rng.range(0.08, 0.3) : rng.range(0.003, 0.02))
            }
            radii.append(max(r, 5))
        }
        // The largest moon is not always the innermost (Titan is Saturn's 6th large moon, Charon is Pluto's innermost).
        if giant {
            for i in stride(from: radii.count - 1, to: 0, by: -1) { radii.swapAt(i, Int(rng.next() * Double(i + 1))) }
        }

        // Orbits: geometric spacing from just outside the Roche zone to the stable limit (Galilean ratios ~1.6-1.8).
        var distances: [Double] = []
        var distance = innerKm * (giant ? rng.range(2.2, 3.5) : rng.range(4, 18))
        for _ in 0..<count {
            guard distance < outerKm else { break }
            distances.append(distance)
            distance *= giant ? rng.range(1.45, 2.4) : rng.range(1.6, 3)
        }
        let suffixes = ["I", "II", "III", "IV", "V", "VI"]
        return distances.enumerated().map { index, km in
            let r = radii[index]
            // Icy moons are bright and neutral, rocky ones grey to brownish; large giant moons can be sulphur-yellow (Io)
            // or ruddy with tholins (Titan's haze is not modelled here).
            let icy = planet.equilibriumK < 170 || giant
            let tone = Float(rng.range(icy ? 0.55 : 0.35, icy ? 0.85 : 0.6))
            let tint = Float(rng.range(-0.06, 0.08))
            let color: [Float] = [tone + tint, tone, tone - tint * 1.2]
            return Planet.Moon(name: "\(name) \(suffixes[min(index, suffixes.count - 1)])", radiusKm: r.rounded(), distanceKm: km.rounded(),
                               color: color)
        }
    }

    /// Belts and debris disks around a forged system, from where its planets sit and how hot the star is.
    static func belts(planets: [Planet], star: StarSystem.Star, seed: UInt64) -> [AsteroidBelt] {
        var rng = SplitMix64(seed ^ 0x6265_6C74_7321)  // "belts!"
        var belts: [AsteroidBelt] = []
        let frost = 2.7 * sqrt(max(star.luminositySolar, 1e-4))  // snow line ≈ 2.7 AU √L
        let sorted = planets.sorted { $0.semiMajorAxisAu < $1.semiMajorAxisAu }
        // Asteroid belt: inside the innermost giant beyond the snow line, where its resonances stopped a planet forming.
        if let giant = sorted.first(where: { $0.type == .gasGiant && $0.semiMajorAxisAu > frost * 0.8 }), rng.chance(0.7) {
            let outer = giant.semiMajorAxisAu * pow(1.0 / 2, 2.0 / 3) * 1.05  // just inside the 2:1 resonance
            let inner = outer * rng.range(0.55, 0.7)
            // No belt where a planet already orbits.
            if !sorted.contains(where: { $0.semiMajorAxisAu > inner * 0.9 && $0.semiMajorAxisAu < outer * 1.05 }) {
                belts.append(AsteroidBelt(id: "forged-asteroid-belt", name: "Asteroid belt", innerAU: inner, outerAU: outer,
                                          composition: .rocky, inclinationSpreadDeg: rng.range(5, 10), eccentricitySpread: 0.1,
                                          massEarth: 0.0004 * rng.logRange(0.3, 5), displayCount: 7000, resonantBodyId: giant.id,
                                          gaps: [.init(3, 1, width: 0.025), .init(5, 2), .init(7, 3, width: 0.012)]))
            }
        }
        // Kuiper-like belt: icy leftovers beyond the outermost planet (or the snow line if there are no planets).
        let edge = max(sorted.last?.semiMajorAxisAu ?? 0, frost * 3)
        if rng.chance(sorted.isEmpty ? 0.35 : 0.6) {
            let inner = edge * rng.range(1.2, 1.6)
            let outer = inner * rng.range(1.4, 1.8)
            let shepherd = sorted.last.map { $0.type == .gasGiant || $0.type == .iceGiant ? $0.id : nil } ?? nil
            belts.append(AsteroidBelt(id: "forged-kuiper-belt", name: "Kuiper belt", innerAU: inner, outerAU: outer, composition: .icy,
                                      inclinationSpreadDeg: rng.range(6, 12), eccentricitySpread: 0.08, massEarth: 0.02 * rng.logRange(0.2, 5),
                                      displayCount: 10_000, resonantBodyId: shepherd, gaps: shepherd == nil ? [] : [.init(2, 3, width: 0.01)]))
        }
        // Young hot stars (A and late B, Teff 7,500-12,000 K) often carry a bright debris disk: Vega, Fomalhaut, β Pic.
        if star.teffK > 7500 && star.teffK < 12_000 && rng.chance(0.35), !belts.contains(where: { $0.composition == .icy }) {
            let inner = max(edge * 1.3, 30 * sqrt(star.luminositySolar) / 4)
            belts.append(AsteroidBelt(id: "forged-debris-disk", name: "Debris disk", innerAU: inner, outerAU: inner * rng.range(1.3, 2.2),
                                      composition: .dusty, inclinationSpreadDeg: rng.range(1.5, 5), eccentricitySpread: 0.05,
                                      massEarth: rng.logRange(0.5, 3), displayCount: 14_000))
        }
        return belts
    }
}
