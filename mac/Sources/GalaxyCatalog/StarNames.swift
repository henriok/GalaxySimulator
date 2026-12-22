import Foundation

/// The name shown for a star: the best known or shortest designation that exists, Gaia DR4 as the last resort.
/// Display only: seeds and system ids come from the catalog id, never from this name.
///
/// Order: 1 proper/IAU name, 2 invented or narrative name from a pack, 3 Bayer or Flamsteed, 4 HR,
/// 5 HD, 6 HIP, 7 other well-known catalogs (GJ, Wolf, Ross, LHS, SAO, 2MASS, ...), 8 Gaia.
public enum StarNames {
    /// Ranked display name from the catalog name fields and SIMBAD aliases.
    /// `properName`: IAU/common name. `packName`: a name a star pack gives the star (invented or narrative).
    public static func display(properName: String?, packName: String?, designation: String?,
                               catalogName: String?, aliases: [String], id: String) -> String {
        if let name = clean(properName) { return name }
        if let name = clean(packName) { return name }
        if let name = bayerFlamsteed(aliases) ?? clean(designation) { return name }
        for prefix in ["HR", "HD", "HIP"] {
            if let name = catalogEntry(prefix, aliases) { return name }
        }
        for prefix in otherCatalogs {
            if let name = catalogEntry(prefix, aliases) { return name }
        }
        if let name = clean(catalogName) { return name }
        return aliases.lazy.compactMap(clean).first { $0.hasPrefix("Gaia DR4") } ?? id
    }

    /// Well-known catalogs after HIP, most familiar first.
    static let otherCatalogs = ["GJ", "Gl", "Wolf", "Ross", "LHS", "LP", "BD", "CD", "SAO", "TYC", "2MASS", "WISEA"]

    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "HD  95735" -> "HD 95735"; nil when no alias starts with that catalog.
    static func catalogEntry(_ prefix: String, _ aliases: [String]) -> String? {
        let matches = aliases.compactMap(clean).filter { $0.hasPrefix(prefix + " ") }
        return matches.min { $0.count < $1.count }
    }

    /// SIMBAD's "* alf Cen A", "* alf01 Cap", "*  61 Cyg" as "α Cen A", "α¹ Cap", "61 Cyg"; Bayer before Flamsteed.
    static func bayerFlamsteed(_ aliases: [String]) -> String? {
        var flamsteed: String?
        for alias in aliases where alias.hasPrefix("* ") {
            let parts = alias.dropFirst(2).split(separator: " ").map(String.init)
            guard parts.count >= 2 else { continue }
            let rest = parts.dropFirst().joined(separator: " ")
            if parts[0].allSatisfy(\.isNumber) {
                if flamsteed == nil { flamsteed = "\(Int(parts[0]) ?? 0) \(rest)" }
            } else if let letter = greek(parts[0]) {
                return "\(letter) \(rest)"
            }
        }
        return flamsteed
    }

    private static let letters: [String: String] = [
        "alf": "α", "bet": "β", "gam": "γ", "del": "δ", "eps": "ε", "zet": "ζ", "eta": "η", "tet": "θ",
        "iot": "ι", "kap": "κ", "lam": "λ", "mu.": "μ", "nu.": "ν", "ksi": "ξ", "omi": "ο", "pi.": "π",
        "rho": "ρ", "sig": "σ", "tau": "τ", "ups": "υ", "phi": "φ", "chi": "χ", "psi": "ψ", "ome": "ω",
        "mu": "μ", "nu": "ν", "pi": "π", "xi": "ξ",
    ]
    private static let superscripts: [Character: String] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
                                                            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"]

    /// "alf" -> "α", "alf02" -> "α²"; nil for anything that is not a Bayer letter.
    static func greek(_ token: String) -> String? {
        let base = String(token.prefix { !$0.isNumber })
        let digits = token.dropFirst(base.count)
        guard let letter = letters[base], digits.allSatisfy(\.isNumber) else { return nil }
        let index = digits.drop { $0 == "0" }
        return letter + index.compactMap { superscripts[$0] }.joined()
    }
}
