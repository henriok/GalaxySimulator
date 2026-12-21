import Foundation
import PlanetCore
import simd

/// A star system described like a passing survey ship would (data/systems/*.json, schema_version 1).
/// Planet geography is a list of procedural features, never a texture; see docs/views-architecture.md.
struct StarSystem: Sendable, Decodable, Identifiable {
    struct Pole: Sendable, Decodable { let raDeg: Double; let decDeg: Double }
    struct Star: Sendable, Decodable {
        let name: String
        var renderIndex: Int?
        let catalogId: String?
        let spectralClass: String?
        let teffK: Double
        let radiusSolar: Double
        let luminositySolar: Double
        let color: [Float]?
        /// Catalog ICRS position (ly); nil for survey files (taken from the catalog star) and the Sun.
        var positionLy: [Double]? = nil
        var massSolar: Double? = nil

        var physical: StellarParameters {
            StellarParameters(teffK: teffK, luminositySolar: luminositySolar, radiusSolar: radiusSolar,
                              massSolar: massSolar, spectralClass: spectralClass)
        }
        /// Linear light colour: the blackbody colour of Teff.
        var lightColor: SIMD3<Float> { blackbodyColor(teffK: teffK) }
    }
    let id: String
    let name: String
    var star: Star
    let planets: [Planet]
    /// True for systems generated from the exoplanet archive rather than a survey file.
    var generated = false
    /// True for systems invented by PlanetForge (FAB codes from the star's parameters, no observed planets).
    var forged = false
    /// A star with known planets that the app has no data for (outside the curated 100).
    var knownHostWithoutData = false
    /// Catalog ICRS position of the system (ly), the origin of its sky. Filled in when the system is loaded.
    var originLy: SIMD3<Double> = .zero
    /// Black-hole binary (black-holes pack): the star is the visible companion, the hole is at the origin.
    var blackHole: BlackHoleInfo?
    /// Known variable star (PlanetKit 0.13) and debris disks or belts (0.12), from the catalog aliases.
    var variability: StarVariability?
    var belts: [AsteroidBelt] = []
    private enum CodingKeys: String, CodingKey { case id, name, star, planets }
}

struct Planet: Sendable, Decodable, Identifiable {
    enum Kind: String, Sendable, Decodable { case rocky, gasGiant = "gas_giant", iceGiant = "ice_giant", dwarf }
    struct Atmosphere: Sendable, Decodable {
        let color: [Float]
        let thickness: Float
        let cloudCover: Float
        let cloudColor: [Float]?
    }
    struct Storm: Sendable, Decodable { let name: String; let lat: Double; let lon: Double; let sizeDeg: Double; let color: [Float]; let note: String? }
    struct Bands: Sendable, Decodable { let count: Int; let colors: [[Float]]; let turbulence: Float; let storms: [Storm] }
    struct Rings: Sendable, Decodable {
        let innerRadius: Float; let outerRadius: Float; let color: [Float]; let opacity: Float; let gaps: [[Float]]; let note: String?
    }
    struct Moon: Sendable, Decodable {
        let name: String; let radiusKm: Double; let distanceKm: Double; let color: [Float]?
        /// Stored PlanetKit spec of a moon from a `.planetsystem`, kept so a round trip changes nothing.
        var spec: PlanetSpec? = nil
        private enum CodingKeys: String, CodingKey { case name, radiusKm, distanceKm, color }
    }
    let id: String
    let name: String
    let type: Kind
    let semiMajorAxisAu: Double
    let eccentricity: Double
    let inclinationDeg: Double
    let periodDays: Double
    let meanAnomalyDeg: Double?
    let radiusEarth: Double
    let massEarth: Double?
    let axialTiltDeg: Double?
    let rotationHours: Double?
    let northPole: StarSystem.Pole?
    let description: String?
    let atmosphere: Atmosphere?
    let bands: Bands?
    let rings: Rings?
    let moons: [Moon]?
    let surface: Surface?
    /// Equilibrium temperature for generated exoplanets (drives their generic look).
    var eqTempK: Double? = nil
    /// FAB code (physical, atmosphere, biology): forged planets, curated exoplanets and survey files (`fab`).
    var fab: String? = nil
    /// PlanetKit seed: PlanetForge's for forged planets; nil means a stable hash of the planet id.
    var seed: UInt64? = nil
    /// The body's stored PlanetKit spec (a `.planetsystem` opened or edited in PlanetGen): rendered as is,
    /// never re-derived from the facts above (henriok/GalaxySimulator#34).
    var storedSpec: PlanetSpec? = nil

    private enum CodingKeys: String, CodingKey {
        case id, name, type, semiMajorAxisAu, eccentricity, inclinationDeg, periodDays, meanAnomalyDeg, radiusEarth, massEarth
        case axialTiltDeg, rotationHours, northPole, description, atmosphere, bands, rings, moons, surface, fab, seed
    }
    var hasSolidSurface: Bool { surface != nil || storedSpec.map { !$0.fab.isGiant } == true }
}

/// The survey description of a solid surface: a seed plus continents, ranges and biome regions.
struct Surface: Sendable, Decodable {
    struct Palette: Sendable, Decodable { let oceanDeep: [Float]?; let oceanShallow: [Float]?; let low: [Float]; let high: [Float] }
    struct IceCaps: Sendable, Decodable { let lat: Double; let color: [Float]; let note: String? }
    /// A landmass made of overlapping blobs [lat, lon, extent_deg].
    struct Continent: Sendable, Decodable { let name: String; let elevation: Double; let note: String; let blobs: [[Double]] }
    /// A mountain range (positive height) or a trench/canyon (negative) along a lat/lon polyline.
    struct Range: Sendable, Decodable { let name: String; let height: Double; let widthDeg: Double; let note: String; let points: [[Double]] }
    struct Region: Sendable, Decodable { let name: String; let biome: String; let lat: Double; let lon: Double; let extentDeg: Double; let note: String? }
    let seed: Int
    let seaLevel: Double
    let oceanFraction: Double?
    let roughness: Double
    let craters: Double?
    let palette: Palette
    let iceCaps: IceCaps?
    let continents: [Continent]
    let ranges: [Range]
    let regions: [Region]
    var hasOcean: Bool { seaLevel > -0.99 }
}

private struct SystemFileHeader: Decodable { let schemaVersion: Int }

enum StarSystemCatalog {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
    static func decode(_ data: Data) throws -> StarSystem {
        let header = try decoder().decode(SystemFileHeader.self, from: data)
        guard header.schemaVersion == 1 else { throw CatalogError.invalid("Okänd systemschemaversion \(header.schemaVersion)") }
        return try decoder().decode(StarSystem.self, from: data)
    }
    /// Every *.json file in the bundled Catalog/systems folder, sorted by id.
    static func load(_ directory: URL) throws -> [StarSystem] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        return try files.map { try decode(Data(contentsOf: $0)) }.sorted { $0.id < $1.id }
    }
}

extension StarSystem {
    /// Galaxy-view scene position of the system (same axis swap as scenePosition(_:)).
    var scenePosition: SIMD3<Double> { SIMD3(originLy.x, originLy.z, -originLy.y) }
}
