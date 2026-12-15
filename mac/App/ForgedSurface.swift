import Foundation
import PlanetForge

/// Procedural surfaces for forged solid planets: oceans, continents and ice from the FAB surface letter.
extension Planet {
    static func forgedSurface(f: Character, b: Character, teq: Double, rng: inout SplitMix64) -> Surface {
        let seed = Int(rng.nextUInt64() % 100_000)
        let hot = teq > 500
        // Surface family per FAB letter: dry, mixed land/sea, ocean, frozen (C/G/K oceans may be subglacial).
        let frozen = "DHL".contains(f) || ("CGK".contains(f) && teq < 220)
        let ocean = "GK".contains(f) && !frozen
        let mixed = "BFJ".contains(f)
        let living = "BCDE".contains(b)
        let green: [Float] = switch b {
        case "C": [0.25, 0.42, 0.18]
        case "D": [0.18, 0.4, 0.12]
        case "E": [0.45, 0.3, 0.45]
        case "G": [0.42, 0.38, 0.3]
        default: [0.4, 0.38, 0.3]
        }
        if frozen {
            return Surface(seed: seed, seaLevel: -1, oceanFraction: nil, roughness: 0.35, craters: f == "D" ? 0.5 : 0.2,
                           palette: .init(oceanDeep: nil, oceanShallow: nil, low: [0.78, 0.82, 0.88], high: [0.95, 0.96, 1]),
                           iceCaps: nil, continents: [], ranges: [], regions: [])
        }
        if ocean || mixed {
            let fraction = ocean ? rng.range(0.9, 0.99) : rng.range(0.4, 0.8)
            let count = ocean ? Int(rng.range(0, 4)) : Int(rng.range(3, 8))
            let continents = (0..<count).map { index in
                Surface.Continent(name: ocean ? "Ö-grupp \(index + 1)" : "Landmassa \(index + 1)", elevation: rng.range(0.2, 0.5),
                                  note: "Genererad landmassa.",
                                  blobs: (0..<Int(rng.range(1, ocean ? 2 : 5))).map { _ in
                                      [rng.range(-60, 60), rng.range(-180, 180), ocean ? rng.range(3, 7) : rng.range(6, 18)]
                                  })
            }
            let land: [Float] = living ? green : [0.45, 0.4, 0.33]
            return Surface(seed: seed, seaLevel: 0, oceanFraction: fraction, roughness: 0.4, craters: 0,
                           palette: .init(oceanDeep: [0.02, 0.07, 0.2], oceanShallow: [0.06, 0.25, 0.42], low: land, high: [0.48, 0.42, 0.34]),
                           iceCaps: teq < 300 ? .init(lat: rng.range(60, 78), color: [0.95, 0.97, 1], note: nil) : nil,
                           continents: continents, ranges: [], regions: [])
        }
        // Dry rock (A/E/I, or C/G/K whose ocean lies hidden under rock and ice): desert or scorched, cratered when airless.
        return Surface(seed: seed, seaLevel: -1, oceanFraction: nil, roughness: 0.5, craters: f == "A" ? 0.8 : 0.4,
                       palette: .init(oceanDeep: nil, oceanShallow: nil,
                                      low: hot ? [0.35, 0.22, 0.15] : f == "E" || f == "I" ? [0.55, 0.32, 0.18] : [0.4, 0.4, 0.42],
                                      high: hot ? [0.6, 0.4, 0.3] : f == "E" || f == "I" ? [0.78, 0.55, 0.36] : [0.7, 0.7, 0.72]),
                       iceCaps: teq < 220 ? .init(lat: 55, color: [0.9, 0.92, 0.95], note: nil) : nil,
                       continents: [], ranges: [], regions: [])
    }
}
