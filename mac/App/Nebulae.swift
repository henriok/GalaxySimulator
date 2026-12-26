import Foundation
import simd

/// Nebula types; raw values match data/nebulae.json and the shader's type index.
enum NebulaKind: String, CaseIterable, Sendable, Decodable {
    case emission, reflection, dark, planetary, snr

    var index: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) }
    var title: String {
        switch self {
        case .emission: String(localized: "Emissionsnebulosa")
        case .reflection: String(localized: "Reflexionsnebulosa")
        case .dark: String(localized: "Mörk nebulosa")
        case .planetary: String(localized: "Planetarisk nebulosa")
        case .snr: String(localized: "Supernovarest")
        }
    }
    var pluralTitle: String {
        switch self {
        case .emission: String(localized: "Emissionsnebulosor")
        case .reflection: String(localized: "Reflexionsnebulosor")
        case .dark: String(localized: "Mörka nebulosor")
        case .planetary: String(localized: "Planetariska nebulosor")
        case .snr: String(localized: "Supernovarester")
        }
    }
}

struct Nebula: Sendable, Decodable, Identifiable {
    let id: String
    let name: String
    let type: NebulaKind
    let raDeg: Double
    let decDeg: Double
    let distanceLy: Double
    let distanceErrLy: Double
    let distanceSource: String
    let distanceReliable: Bool
    let sizeLy: [Double]
    let sizeSource: String
    let shell: Bool
    let positionLy: [Double]
    let seed: UInt32
    let aliases: [String]
    /// Closest homeworld and its distance (older private catalogs); the app prefers the loaded packs' homeworlds.
    let nearestHomeworld: NearestHomeworld?
    /// Pack layers carrying the nebula (bit k = k-th loaded pack); 0 = always shown (JSON catalogues).
    var layers: UInt32 = 0

    private enum CodingKeys: String, CodingKey {
        case id, name, type, raDeg, decDeg, distanceLy, distanceErrLy, distanceSource, distanceReliable, sizeLy,
             sizeSource, shell, positionLy, seed, aliases, nearestHomeworld
    }

    struct NearestHomeworld: Sendable, Decodable {
        let name: String
        let distanceLy: Double
    }

    /// From a star pack's `nebulae` table; nil for an unknown type.
    init?(_ merged: MergedCatalog.MergedNebula) {
        let row = merged.nebula
        guard let kind = NebulaKind(rawValue: row.type) else { return nil }
        id = row.id; name = row.name; type = kind; raDeg = row.raDeg; decDeg = row.decDeg
        distanceLy = row.distanceLy; distanceErrLy = row.distanceErrLy; distanceSource = row.distanceSource
        distanceReliable = row.distanceReliable; sizeLy = [row.size.x, row.size.y, row.size.z]; sizeSource = row.sizeSource
        shell = row.shell; positionLy = [row.position.x, row.position.y, row.position.z]; seed = row.seed
        aliases = row.aliases; nearestHomeworld = nil; layers = merged.layers
    }
    /// Same axis swap as scenePosition(_:) for stars.
    var scenePosition: SIMD3<Double> { SIMD3(positionLy[0], positionLy[2], -positionLy[1]) }
    /// Semi-axes in light-years.
    var radii: SIMD3<Double> { SIMD3(sizeLy[0], sizeLy[1], sizeLy[2]) / 2 }
    var boundingRadius: Double { radii.max() }
}

struct NebulaCatalogFile: Decodable {
    let schemaVersion: Int
    let coordinateSystem: String
    let positionUnit: String
    let objects: [Nebula]
}

enum NebulaCatalog {
    static func load(_ url: URL) throws -> [Nebula] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(NebulaCatalogFile.self, from: Data(contentsOf: url))
        guard file.schemaVersion == 1, file.coordinateSystem == "equatorial-cartesian", file.positionUnit == "light_year" else {
            throw CatalogError.invalid("Unsupported nebula catalog format")
        }
        for nebula in file.objects {
            guard nebula.positionLy.count == 3, nebula.sizeLy.count == 3, nebula.sizeLy.allSatisfy({ $0 > 0 && $0.isFinite }),
                  nebula.positionLy.allSatisfy(\.isFinite) else {
                throw CatalogError.invalid("Invalid nebula record: \(nebula.id)")
            }
        }
        return file.objects
    }

    /// Literal, case- and diacritic-insensitive match on name, type and aliases.
    static func search(_ nebulae: [Nebula], _ text: String, limit: Int = 10) -> [Nebula] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func score(_ nebula: Nebula) -> Int? {
            let names = [nebula.name] + nebula.aliases
            if names.contains(where: { $0.compare(query, options: options) == .orderedSame }) { return 0 }
            if names.contains(where: { $0.range(of: query, options: options) != nil }) { return 1 }
            if nebula.type.title.range(of: query, options: options) != nil
                || nebula.type.pluralTitle.range(of: query, options: options) != nil { return 2 }
            return nil
        }
        var scored: [(rank: Int, nebula: Nebula)] = []
        for nebula in nebulae { if let rank = score(nebula) { scored.append((rank, nebula)) } }
        scored.sort { lhs, rhs in lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.nebula.distanceLy < rhs.nebula.distanceLy }
        return scored.prefix(limit).map { $0.nebula }
    }
}

/// Per-type visibility for the nebula layer.
struct NebulaFilter: Equatable {
    var enabled = true
    var kinds = Set(NebulaKind.allCases)
    var brightness: Float = 0.1
    /// Visible pack layers (as RenderFilter.layerMask); nebulae of hidden packs are not drawn.
    var layerMask: UInt32 = .max
    func includes(_ nebula: Nebula) -> Bool {
        enabled && kinds.contains(nebula.type) && (nebula.layers == 0 || nebula.layers & layerMask != 0)
    }
}
