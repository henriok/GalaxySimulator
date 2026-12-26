import Foundation
import PlanetForge

/// Swedish FAB descriptions and the procedural look (atmosphere, bands, rings, surface) per FAB letter.
extension Planet {
    static func fabPhysicalTitle(_ f: Character, translated: Bool = true) -> String {
        let title = switch f {
        case "A": "Luftlös stenkropp (mini)"
        case "B": "Sten och is med ytvätska (mini)"
        case "C": "Isskorpa över underhav (mini)"
        case "D": "Isklump (mini)"
        case "E": "Ökenvärld"
        case "F": "Terran med land och hav"
        case "G": "Oceanvärld"
        case "H": "Frusen terran"
        case "I": "Superjord-öken"
        case "J": "Superjord med kontinenter och hav"
        case "K": "Super-oceanvärld"
        case "L": "Super-isvärld"
        case "Q": "Kall isjätte"
        case "R": "Varm isjätte"
        case "S": "Saturnus-lik gasjätte"
        case "T": "Jupiter-lik gasjätte"
        case "U": "Super-Jupiter"
        case "V": "Het jätte (hot Jupiter)"
        case "W": "Brun dvärg"
        default: "Okänd typ"
        }
        return translated ? localized(title) : title
    }

    static func fabAtmosphereTitle(_ a: Character, translated: Bool = true) -> String {
        let title = switch a {
        case "A": "luftlik standardatmosfär"
        case "B": "tunn atmosfär"
        case "C": "praktiskt vakuum"
        case "D": "tjock men hanterbar atmosfär"
        case "E": "extremt giftig atmosfär (Venus-klass)"
        case "F": "gasjätteatmosfär (H₂/He)"
        case "G": "exotisk men stabil atmosfär (metan, ammoniak)"
        default: "okänd atmosfär"
        }
        return translated ? localized(title) : title
    }

    static func fabBiologyTitle(_ b: Character, translated: Bool = true) -> String {
        let title = switch b {
        case "A": "steril eller nästan steril"
        case "B": "enkel biologi (mikrober, enkel flora)"
        case "C": "standardbiosfär med jordlik mångfald"
        case "D": "överproduktiv, aggressiv biosfär"
        case "E": "exotisk biosfär med annan kemi"
        case "G": "kollapsad biosfär med spår av tidigare komplext liv"
        default: "okänd biologi"
        }
        return translated ? localized(title) : title
    }

    static func forgedDescription(f: Character, a: Character, b: Character, teq: Double) -> String {
        "\(fabPhysicalTitle(f, translated: false)) med \(fabAtmosphereTitle(a, translated: false)), \(fabBiologyTitle(b, translated: false)). Cirka \(Int(teq)) K. "
            + "Planeten är påhittad: genererad ur stjärnans egenskaper med FAB-modellen."
    }

    /// Generated descriptions are localized only for display, so exports remain language-independent.
    func displayDescription(forged: Bool) -> String? {
        if forged, let fab, fab.count == 3, let teq = eqTempK {
            let code = Array(fab)
            return String(localized: "\(Self.fabPhysicalTitle(code[0])) med \(Self.fabAtmosphereTitle(code[1])), \(Self.fabBiologyTitle(code[2])). Cirka \(Int(teq)) K. ")
                + String(localized: "Planeten är påhittad: genererad ur stjärnans egenskaper med FAB-modellen.")
        }
        return description.map(localized)
    }

    static func forgedAtmosphere(f: Character, a: Character, teq: Double, rng: inout SplitMix64) -> Atmosphere? {
        switch a {
        case "A": return .init(color: [0.4, 0.6, 1], thickness: 0.6, cloudCover: Float(rng.range(0.3, 0.7)), cloudColor: [1, 1, 1])
        case "B": return .init(color: teq > 260 ? [0.95, 0.7, 0.5] : [0.7, 0.75, 0.85], thickness: 0.2, cloudCover: Float(rng.range(0, 0.1)), cloudColor: nil)
        case "D": return .init(color: [0.6, 0.7, 0.95], thickness: 0.85, cloudCover: Float(rng.range(0.5, 0.9)), cloudColor: [0.95, 0.95, 0.92])
        case "E": return .init(color: [1, 0.85, 0.55], thickness: 1, cloudCover: 1, cloudColor: [0.95, 0.88, 0.65])
        case "G": return .init(color: [0.9, 0.7, 0.4], thickness: 0.8, cloudCover: Float(rng.range(0.6, 1)), cloudColor: [0.9, 0.72, 0.45])
        case "F":
            if "QR".contains(f) { return .init(color: [0.5, 0.75, 1], thickness: 0.5, cloudCover: 0, cloudColor: nil) }
            return .init(color: teq > 900 ? [1, 0.55, 0.35] : [0.95, 0.85, 0.7], thickness: 0.4, cloudCover: 0, cloudColor: nil)
        default: return nil
        }
    }

    static func forgedBands(f: Character, teq: Double, rng: inout SplitMix64) -> Bands {
        let base: [Float] = switch f {
        case "Q": [0.45, 0.68, 0.9]
        case "R": [0.5, 0.72, 0.8]
        case "V": [0.55, 0.3, 0.22]
        case "W": [0.55, 0.3, 0.3]
        case "S": [0.9, 0.82, 0.62]
        default: teq > 400 ? [0.7, 0.6, 0.55] : [0.85, 0.75, 0.6]
        }
        let colors = (0..<4).map { _ in base.map { min(1, max(0, $0 + Float(rng.range(-0.12, 0.12)))) } }
        let storms: [Storm] = rng.chance(0.4)
            ? [.init(name: "Stormvirvel", lat: rng.range(-35, 35), lon: rng.range(0, 360), sizeDeg: rng.range(6, 14),
                     color: base.map { $0 * 0.7 }, note: nil)] : []
        return .init(count: Int(rng.range(4, 14)), colors: colors, turbulence: Float(rng.range(0.1, 0.6)), storms: storms)
    }

    static func forgedRings(rng: inout SplitMix64) -> Rings {
        let inner = Float(rng.range(1.2, 1.5))
        let outer = inner + Float(rng.range(0.3, 1.0))
        let gap = Float(rng.range(Double(inner) + 0.1, Double(outer) - 0.1))
        return .init(innerRadius: inner, outerRadius: outer, color: [0.85, 0.8, 0.7], opacity: Float(rng.range(0.3, 0.85)),
                     gaps: rng.chance(0.5) ? [[gap, gap + 0.05]] : [], note: nil)
    }
}
