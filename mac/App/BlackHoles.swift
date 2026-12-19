import Foundation

/// A stellar-mass black hole from the black-holes pack. The pack star is the visible companion; the hole's mass,
/// period and eccentricity are read from the pack's description ("... (10.2 M☉) ... P = 172.78 d e = 0.030 ...").
struct BlackHoleInfo: Sendable, Equatable {
    enum Kind: Sendable, Equatable { case dormant, xray }
    var kind: Kind
    var massSolar: Double
    var periodDays: Double?
    var eccentricity: Double?

    /// Accreting systems (X-ray binaries) show a disk; dormant Gaia holes do not.
    var accreting: Bool { kind == .xray }

    init?(tag: StarPack.WorldTag) {
        guard let colony = tag.colonyClass else { return nil }
        if colony.hasPrefix("Dormant black hole") { kind = .dormant }
        else if colony.hasPrefix("X-ray black hole") { kind = .xray }
        else { return nil }
        let text = tag.description ?? ""
        massSolar = Self.number(in: text, pattern: #"\(~?([0-9.]+) M☉\)"#) ?? Self.number(in: text, pattern: #"~([0-9.]+) M☉"#) ?? 8
        periodDays = Self.number(in: text, pattern: #"P = ([0-9.]+) d"#) ?? Self.number(in: text, pattern: #"Omloppsperiod ([0-9.]+) dygn"#)
        eccentricity = Self.number(in: text, pattern: #"e = ([0-9.]+)"#)
    }

    init(kind: Kind, massSolar: Double, periodDays: Double?, eccentricity: Double?) {
        self.kind = kind; self.massSolar = massSolar; self.periodDays = periodDays; self.eccentricity = eccentricity
    }

    private static func number(in text: String, pattern: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Double(text[range])
    }

    /// Physical separation (AU) from Kepler's third law: a³ = (M_bh + M_star) P² (years, M☉).
    func separationAu(companionMassSolar: Double) -> Double? {
        guard let periodDays, periodDays > 0 else { return nil }
        let years = periodDays / 365.25
        return cbrt((massSolar + max(companionMassSolar, 0.1)) * years * years)
    }
}
