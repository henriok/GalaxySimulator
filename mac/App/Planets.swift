import Foundation

/// One of the curated planet systems (data/exoplanets/systems.json), attached to a catalog star.
struct PlanetSystem: Sendable, Decodable, Identifiable {
    struct Planet: Sendable, Decodable {
        let name: String
        let method: String
        let year: Int?
        let facility: String
        let temperate: Bool
        let rocky: Bool
        let radiusEarth: Double?
        let massEarth: Double?
        let eqTempK: Double?
        let insolationEarth: Double?
        let semiMajorAxisAu: Double?
        let periodDays: Double?
    }
    let rank: Int
    let host: String
    let renderIndex: Int
    let starId: String
    let distanceLy: Double
    let score: Double
    let reasons: [String]
    let planets: [Planet]

    var id: String { starId }
    var hasTemperateRocky: Bool { planets.contains { $0.temperate && $0.rocky } }
    var summary: String {
        let count = planets.count == 1 ? "1 planet" : "\(planets.count) planeter"
        return ([count] + reasons.filter { !$0.hasSuffix("planeter") }).joined(separator: " · ")
    }
}

private struct PlanetSystemFile: Decodable {
    let schemaVersion: Int
    let systems: [PlanetSystem]
}

enum PlanetCatalog {
    static func load(_ url: URL) throws -> [PlanetSystem] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(PlanetSystemFile.self, from: Data(contentsOf: url))
        guard file.schemaVersion == 1 else { throw CatalogError.invalid("Okänd planetschemaversion \(file.schemaVersion)") }
        return file.systems
    }
}
