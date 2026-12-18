import Foundation
import simd

/// One star of the Koinon world-building chart (data/koinon/star_chart.json).
/// Fictional stars are drawn by the Koinon layer; the four real stars link to catalog objects
/// via `catalogLink` and are drawn only once, by the star layer.
struct KoinonStar: Sendable, Decodable, Identifiable {
    struct Link: Sendable, Decodable { let id: String; let renderIndex: Int; let offsetLy: Double }
    let id: String
    let name: String
    let chartIndex: Int
    /// Chart frame (origin at the chart's origin star, `chartOrigin`). Absent in the public subset.
    let chartLy: [Double]?
    let distanceFromOriginLy: Double?
    let positionLy: [Double]
    let distanceLy: Double
    let spectralClass: String?
    let teffK: Double?
    let colorHex: String
    let massSolar: Double?
    let luminositySolar: Double?
    let absMagV: Double?
    let apparentMagFromSun: Double?
    let colonyClass: String?
    let affiliation: String?
    let description: String?
    let homeworld: Bool
    let catalogDesignation: String?
    var catalogLink: Link?

    /// Same axis swap as scenePosition(_:) for catalog stars.
    var scenePosition: SIMD3<Double> { SIMD3(positionLy[0], positionLy[2], -positionLy[1]) }
    var isReal: Bool { catalogLink != nil }

    /// The link with the render index of `indices[link.id]`; stars whose catalog star is absent
    /// (e.g. from the starter catalog) lose the link and are drawn as chart stars.
    func resolvingLink(_ indices: [String: Int]) -> KoinonStar {
        guard let link = catalogLink else { return self }
        var copy = self
        copy.catalogLink = indices[link.id].map { Link(id: link.id, renderIndex: $0, offsetLy: link.offsetLy) }
        return copy
    }
    /// Packed R, G, B, A bytes like the catalog render records.
    var rgba: UInt32 {
        let hex = UInt32(colorHex.dropFirst(), radix: 16) ?? 0xFFFFFF
        return ((hex >> 16) & 255) | (((hex >> 8) & 255) << 8) | ((hex & 255) << 16) | (255 << 24)
    }
}

struct KoinonCatalogFile: Decodable {
    struct Observer: Decodable { let key: String; let label: String }
    let schemaVersion: Int
    let observers: [Observer]?
    let chartOrigin: String?
    let affiliationColors: [String: String]?
    let stars: [KoinonStar]
}

/// Label colours per affiliation, from koinon.json (set when the layer loads).
nonisolated(unsafe) var koinonAffiliationColors: [String: String] = [:]
/// Name of the chart's origin star (from the Koïnon pack); nil in the public subset.
nonisolated(unsafe) var koinonChartOrigin: String?

/// visibility.json in the Koïnon pack: naked-eye magnitudes from the homeworlds, by catalog id.
struct KoinonVisibilityFile: Decodable {
    struct Observer: Decodable { let key: String; let label: String }
    let schemaVersion: Int
    let observers: [Observer]
    let stars: [String: [String: Double]]
}

enum KoinonCatalog {
    /// The Koïnon content pack, if installed (or given with -GSPackDirectory-koinon).
    static var pack: ContentPack? { ContentPackStore(id: "koinon").resolve() }

    /// Observers and magnitudes for "Synlig från"; the public app only knows the Sun.
    static func loadVisibility(_ url: URL) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(KoinonVisibilityFile.self, from: Data(contentsOf: url))
        guard file.schemaVersion == 1 else { throw CatalogError.invalid("Okänd synlighetsversion \(file.schemaVersion)") }
        StarMetadata.observers = file.observers.map { ($0.key, $0.label) }
        StarMetadata.packVisibility = file.stars
    }

    static func load(_ url: URL) throws -> [KoinonStar] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(KoinonCatalogFile.self, from: Data(contentsOf: url))
        guard file.schemaVersion == 1 else { throw CatalogError.invalid("Okänd Koïnon-schemaversion \(file.schemaVersion)") }
        koinonAffiliationColors = file.affiliationColors ?? [:]
        koinonChartOrigin = file.chartOrigin
        return file.stars
    }

    /// Name, affiliation, colony class and catalog designation; homeworlds rank first on equal match quality.
    static func search(_ stars: [KoinonStar], _ text: String, limit: Int = 12) -> [KoinonStar] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func score(_ star: KoinonStar) -> Int? {
            if star.name.compare(query, options: options) == .orderedSame { return 0 }
            if star.name.range(of: query, options: options.union(.anchored)) != nil { return 1 }
            if star.name.range(of: query, options: options) != nil { return 2 }
            let other = [star.affiliation, star.colonyClass, star.catalogDesignation, "Koïnon"].compactMap { $0 }
            return other.contains { $0.range(of: query, options: options) != nil } ? 3 : nil
        }
        var scored: [(rank: Int, star: KoinonStar)] = []
        for star in stars {
            guard let match = score(star) else { continue }
            scored.append((match * 2 + (star.homeworld ? 0 : 1), star))
        }
        scored.sort { a, b in a.rank != b.rank ? a.rank < b.rank : a.star.distanceLy < b.star.distanceLy }
        return scored.prefix(limit).map { $0.star }
    }
}

/// Visibility of the Koinon layer.
struct KoinonFilter: Equatable {
    var enabled = true
    /// Koinon names, independent of the general "Visa namn" star/nebula labels.
    var names = true
    /// Show names of all chart stars, not only homeworlds and named colonies.
    var allNames = false
    /// Koinon labels are drawn only while the layer itself is visible.
    var showsNames: Bool { enabled && names }
    func includes(_ star: KoinonStar) -> Bool { enabled }
}

/// Nearest Koinon homeworld (the Sun included) to an ICRS ly position.
func nearestKoinonHomeworld(_ stars: [KoinonStar], to positionLy: SIMD3<Double>) -> (name: String, distanceLy: Double)? {
    stars.filter { $0.homeworld && $0.positionLy.count == 3 }
        .map { ($0.name, simd_distance(SIMD3($0.positionLy[0], $0.positionLy[1], $0.positionLy[2]), positionLy)) }
        .min { $0.1 < $1.1 }
}

/// ICRS positions of the Koinon homeworlds other than the Sun, used as "Jämn täthet" centres.
func homeworldThinningCentres(_ stars: [KoinonStar]) -> [SIMD3<Double>] {
    stars.filter { $0.homeworld && $0.distanceLy > 1 && $0.positionLy.count == 3 }
        .map { SIMD3($0.positionLy[0], $0.positionLy[1], $0.positionLy[2]) }
}
