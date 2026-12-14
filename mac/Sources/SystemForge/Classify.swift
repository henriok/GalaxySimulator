import Foundation

/// Assigns a FAB code from a planet's size, mass and temperature.
/// Generated planets never get N/O (we do not know stellar ages), M (not a
/// planet), H (terraforming) or B:F (managed biospheres, narrative only).
public enum Classify {
    public static func physical(radius r: Double, mass: Double, teq: Double, beyondSnow: Bool, rng: inout SplitMix64) -> Character {
        // Giants first.
        if mass > 4100 { return "W" }                    // > ~13 MJ: brown dwarf
        if r >= 6 || mass > 60 {
            if teq > 900 && mass > 60 { return "V" }      // hot / puffy Jupiter
            if mass > 950 { return "U" }                  // > ~3 MJ
            if mass < 190 { return "S" }                  // Saturn class
            return "T"
        }
        if r >= 2.0 { return teq > 300 ? "R" : "Q" }      // sub-Neptunes and ice giants
        // Solid bodies: size block, then surface.
        let block: [Character]                            // dry, mixed, ocean, frozen
        if r < 0.55 { block = ["A", "B", "C", "D"] }
        else if r < 1.3 { block = ["E", "F", "G", "H"] }
        else { block = ["I", "J", "K", "L"] }
        let mini = r < 0.55
        if teq > 330 { return block[0] }                  // too hot for surface water
        if teq < 190 || beyondSnow {
            // Frozen; some hide an ocean under the ice.
            if mini { return rng.chance(0.35) ? "C" : (rng.chance(0.15) ? "B" : "D") }
            return rng.chance(0.25) ? block[2] : block[3]
        }
        // Temperate.
        if mini { return rng.chance(0.85) ? "A" : "B" }
        let x = rng.next()
        return x < 0.45 ? block[0] : (x < 0.75 ? block[2] : block[1])
    }

    public static func atmosphere(physical f: Character, radius r: Double, teq: Double, starTeff: Double, orbitAU: Double, rng: inout SplitMix64) -> Character {
        if "QRSTUVW".contains(f) { return "F" }
        let mini = "ABCD".contains(f)
        // Flaring M dwarfs strip close, small planets.
        let stripped = starTeff < 3900 && teq > 230 && rng.chance(r < 1.3 ? 0.55 : 0.3)
        if mini {
            if f == "B" { return rng.chance(0.6) ? "G" : "B" }   // Titan or thin
            return rng.chance(0.08) ? "B" : "C"
        }
        let needsAir = "FGJK".contains(f)
        if stripped && !needsAir { return "C" }
        let superEarth = "IJKL".contains(f)
        if teq > 330 {
            if stripped { return "C" }
            let x = rng.next()
            return x < 0.4 ? "E" : (x < 0.6 ? (superEarth ? "D" : "B") : "C")
        }
        if teq < 190 {
            let x = rng.next()
            if needsAir { return x < 0.6 ? "G" : "D" }
            return x < 0.35 ? "C" : (x < 0.7 ? "B" : "G")
        }
        // Temperate.
        let x = rng.next()
        if superEarth {
            return x < 0.35 ? "D" : (x < 0.55 ? "E" : (x < 0.7 ? "G" : (x < 0.85 ? "A" : "B")))
        }
        return x < 0.25 ? "A" : (x < 0.55 ? "B" : (x < 0.75 ? "D" : (x < 0.88 ? "E" : "G")))
    }

    /// Life is rare and mostly simple. Only bodies with liquid water (surface
    /// or subglacial) or exotic chemistry can carry it.
    public static func biology(physical f: Character, atmosphere a: Character, teq: Double, rng: inout SplitMix64) -> Character {
        let water = "FGJKC".contains(f) || ("HL".contains(f) && rng.chance(0.3))
        let exotic = a == "G" && teq < 190
        guard water || exotic, a != "E" else { return "A" }
        let x = rng.next()
        if exotic && !water {
            return x < 0.995 ? "A" : "E"
        }
        // Conditional rates on eligible worlds: A 94 %, B 5 %, C/D/E 0.3 % each, G 0.05 %.
        // Complex, aggressive and collapsed biospheres need a temperate surface;
        // subglacial and frozen worlds stay simple or exotic.
        let temperate = teq >= 190 && teq <= 330 && "FGJK".contains(f)
        if x < 0.9405 { return "A" }
        if x < 0.9905 { return "B" }
        if !temperate { return x < 0.9995 ? "A" : "E" }
        if x < 0.9935 { return "C" }
        if x < 0.9965 { return "D" }
        if x < 0.9995 { return "E" }
        return "G"
    }

    /// Repairs combinations the FAB rules forbid (mirrors PlanetKit's
    /// `FABCode.findings` errors), so every generated code validates.
    public static func repaired(_ code: String) -> String {
        var c = Array(code)
        let solidOrMicro = "ABCDEFGHIJKLM".contains(c[0])
        let giant = "QRSTUVW".contains(c[0])
        if solidOrMicro && c[1] == "F" { c[1] = "D" }
        if giant { c[1] = "F" }
        if "FJ".contains(c[0]) && c[1] == "C" { c[1] = "B" }
        if giant && c[2] != "A" { c[2] = "A" }
        return String(c)
    }
}
