import AppKit
import SwiftUI
import simd

/// World-building fields (affiliation, colony class, homeworld) that star packs attach to stars, such as the Koïnon
/// pack. They live on ordinary catalogue or pack stars, by render index, and follow the tagging layer's visibility.
struct WorldTagIndex {
    struct Entry {
        let tag: StarPack.WorldTag
        /// Layer bit of the pack that tagged the star.
        let bit: Int
    }
    var entries: [Int: Entry] = [:]
    /// Affiliation -> "#rrggbb" from the packs' info.
    var colors: [String: String] = [:]

    var isEmpty: Bool { entries.isEmpty }

    /// Tags whose pack layer is visible in `mask`.
    func visible(_ mask: UInt32) -> [Int: StarPack.WorldTag] {
        entries.compactMapValues { mask & (1 << UInt32($0.bit)) != 0 ? $0.tag : nil }
    }
}

extension StarPack.WorldTag {
    /// "Hemvärld · Solborna", "I-planet (mogen koloni) · Kyrosin".
    var summary: String {
        var parts: [String] = []
        if homeworld { parts.append(String(localized: "Hemvärld")) } else if let colonyClass { parts.append(worldColonyTitle(colonyClass)) }
        if let affiliation { parts.append(affiliation) }
        return parts.isEmpty ? String(localized: "Världsstjärna") : parts.joined(separator: " · ")
    }
    /// Homeworlds and affiliated colonies get names in the map; other tagged stars only with "Visa namn".
    var isProminent: Bool { homeworld || affiliation != nil || colonyClass != nil }
}

/// Stable label colour per affiliation (from the pack's `affiliation_colors`); unknown ones are a muted gold.
func worldColor(_ affiliation: String?, colors: [String: String]) -> Color {
    guard let key = affiliation?.split(separator: "/").first.map(String.init) else { return Color(red: 0.85, green: 0.75, blue: 0.5) }
    guard let hex = colors[key], let rgb = UInt32(hex.dropFirst(), radix: 16) else { return Color(red: 0.85, green: 0.85, blue: 0.85) }
    return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}

func worldColonyTitle(_ colony: String) -> String {
    switch colony {
    case "Core world": String(localized: "Kärnvärld")
    case "I-planet": String(localized: "I-planet (mogen koloni)")
    case "U-colony": String(localized: "U-koloni (utvinning)")
    case "Arkopol": String(localized: "Arkopol (rymdkoloni)")
    case "Outpost": String(localized: "Utpost")
    case "Base": String(localized: "Bas")
    case "Dormant black hole": String(localized: "Vilande svart hål")
    case "X-ray black hole": String(localized: "Röntgenaktivt svart hål")
    default: colony
    }
}

/// Positions of the visible homeworlds other than the Sun: the "Jämn täthet" centres.
func homeworldThinningCentres(_ tags: [Int: StarPack.WorldTag], stars: [RenderStar]) -> [SIMD3<Double>] {
    tags.filter { $0.value.homeworld && stars.indices.contains($0.key) && !stars[$0.key].isSun }
        .sorted { $0.key < $1.key }
        .map { stars[$0.key].position }
}

/// Nearest visible homeworld (the Sun included when tagged) to an ICRS ly position.
func nearestWorldHomeworld(_ tags: [Int: StarPack.WorldTag], stars: [RenderStar], names: [Int: String],
                           to position: SIMD3<Double>) -> (name: String, distanceLy: Double)? {
    tags.filter { $0.value.homeworld && stars.indices.contains($0.key) }
        .map { (names[$0.key] ?? $0.value.name ?? String(localized: "Hemvärld"), simd_distance(stars[$0.key].position, position)) }
        .min { $0.1 < $1.1 }
}

/// The installed copy of the retired "Tillägg" Koïnon content pack (0.11–0.12), removed on launch.
enum LegacyKoinonPack {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galaxy Simulator/Packs/koinon", isDirectory: true)
    }
    /// Removes the old pack and its development default; true when there was one to remove.
    static func removeIfPresent() -> Bool {
        UserDefaults.standard.removeObject(forKey: "GSPackDirectory-koinon")
        guard FileManager.default.fileExists(atPath: directory.path) else { return false }
        try? FileManager.default.removeItem(at: directory)
        return true
    }
}
