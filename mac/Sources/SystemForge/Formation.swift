import Foundation

/// Planet formation, statistical rather than simulated. Rates follow the
/// broad survey picture (Kepler, TESS, radial velocity, microlensing):
/// - small planets are common around every main-sequence star, most of all M dwarfs;
/// - giant planets scale with stellar mass (~3 % for M, ~10 % for FGK, ~20 % for A);
/// - orbits are spaced roughly log-uniformly (period ratios ~1.3–3);
/// - giants form near and beyond the snow line;
/// - giants engulf inner planets; white dwarfs keep only outer remnants.
public enum Formation {
    /// Snow line in AU (Hayashi-like, scaled with luminosity on the main sequence).
    public static func snowLineAU(luminositySolar: Double) -> Double { 2.7 * sqrt(max(luminositySolar, 1e-5)) }

    /// Equilibrium temperature, albedo 0.3, full redistribution.
    public static func equilibriumK(luminositySolar: Double, orbitAU: Double) -> Double {
        278.6 * pow(1 - 0.3, 0.25) * pow(max(luminositySolar, 1e-6), 0.25) / sqrt(max(orbitAU, 1e-4))
    }

    /// Chance that a star has any planet at all.
    static func hostProbability(_ star: StarInput) -> Double {
        switch star.stage {
        case .whiteDwarf: return 0.15
        case .giant: return 0.35
        case .mainSequence:
            if star.teffK < 3900 { return 0.9 }
            if star.teffK < 6200 { return 0.75 }
            if star.teffK < 7500 { return 0.5 }
            return 0.25 // B and hotter: short-lived, harsh discs
        }
    }

    static func giantProbability(_ star: StarInput) -> Double {
        min(0.3, 0.1 * pow(max(star.massSolar, 0.08), 1.2))
    }

    /// Orbits (AU) and a giant flag per slot, innermost first.
    static func orbits(_ star: StarInput, rng: inout SplitMix64) -> [(au: Double, giant: Bool)] {
        let snow = snowLineAU(luminositySolar: star.luminositySolar)
        // Inner edge near the dust sublimation radius, outer edge of the disc ~ 30 AU × M.
        let inner = max(0.008, 0.03 * sqrt(max(star.luminositySolar, 1e-5))) * rng.range(1, 2.5)
        let outer = max(snow * 3, 30 * pow(max(star.massSolar, 0.08), 0.8))
        var slots: [(Double, Bool)] = []
        var a = inner
        let hasGiants = rng.chance(giantProbability(star))
        let giantCount = hasGiants ? 1 + Int(rng.next() * (star.massSolar > 0.7 ? 3.5 : 1.5)) : 0
        var giantsLeft = giantCount
        // Compact systems are more common around low-mass stars.
        let compact = star.teffK < 3900 ? 1.0 : 0.0
        while a < outer && slots.count < 12 {
            let nearSnow = a > snow * 0.7
            let giant = giantsLeft > 0 && nearSnow && rng.chance(0.65)
            if giant { giantsLeft -= 1 }
            // Skip a slot now and then: real systems have gaps.
            if giant || rng.chance(0.8) { slots.append((a, giant)) }
            let ratio = giant ? rng.range(1.7, 2.8) : rng.range(1.3 - 0.05 * compact, 2.2 - 0.6 * compact)
            a *= ratio
            if slots.count >= 3 && giantsLeft == 0 && a > snow * 6 && rng.chance(0.35) { break }
        }
        // A hot Jupiter: ~1 % of FGK stars, migrated inwards.
        if star.teffK > 4500 && star.stage == .mainSequence && rng.chance(0.01) {
            slots.removeAll { $0.0 < 0.15 }
            slots.insert((rng.range(0.03, 0.08), true), at: 0)
        }
        // Stellar evolution.
        switch star.stage {
        case .giant: slots.removeAll { $0.0 < max(1, star.radiusSolar * 0.00465 * 3) }
        case .whiteDwarf: slots.removeAll { $0.0 < 3 }
        case .mainSequence: break
        }
        return slots
    }

    /// Radius (R⊕) and mass (M⊕) for a slot.
    static func size(au: Double, giant: Bool, star: StarInput, rng: inout SplitMix64) -> (radius: Double, mass: Double) {
        if giant {
            // Saturn to a few Jupiter masses, log-uniform; rare brown dwarfs.
            let mass = rng.chance(0.03) ? rng.logRange(4500, 20000) : rng.logRange(50, 2500)
            let radius = mass > 30000 ? 11 : min(13, 11.2 * pow(mass / 318, 0.03)) * (mass < 150 ? 0.85 : 1)
            return (radius, mass)
        }
        let snow = snowLineAU(luminositySolar: star.luminositySolar)
        // Radius distribution: super-Earths and sub-Neptunes dominate; ice giants beyond the snow line.
        let r: Double
        if au > snow && rng.chance(0.45) {
            r = rng.range(3.2, 4.5)
        } else {
            let mClass = star.teffK < 3900
            r = rng.logRange(0.3, mClass ? 2.2 : 3.5)
        }
        let mass = r < 1.6 ? pow(r, 3.7) : (r < 4.5 ? 2.7 * pow(r, 1.3) : 17 * pow(r / 3.9, 2))
        return (r, mass)
    }
}
