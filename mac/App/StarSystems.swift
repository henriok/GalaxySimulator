import Foundation
import PlanetCore
import simd

/// Presentation provenance, not an assertion that every quantity is directly measured.
enum ObjectProvenance: Sendable, Equatable {
    case observed, modeled, invented

    static func catalog(source: String?) -> Self {
        let source = source?.lowercased() ?? ""
        if ["fictional", "invented", "planetforge"].contains(source) { return .invented }
        if ["gaia", "simbad", "hipparcos", "hyg"].contains(where: { source.contains($0) }) { return .observed }
        // Unknown or authored pack data must not be presented as verified observations.
        return .modeled
    }

    static func system(generated: Bool, forged: Bool) -> Self {
        if forged { return .invented }
        return generated ? .observed : .modeled
    }
}

/// A star system described like a passing survey ship would (bundled `.planetsystem` files, see `StarSystemCatalog`).
/// Planet geography is a list of procedural features, never a texture; see docs/views-architecture.md.
struct StarSystem: Sendable, Identifiable {
    struct Pole: Sendable { let raDeg: Double; let decDeg: Double }
    struct Star: Sendable {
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
    /// PlanetKit 0.23–0.28 objects, from the `.planetsystem` file or the known-star tables (StarFeatures):
    /// a neutron star at the centre, a Roche-distorted close pair, the gas around a dying or massive star,
    /// a massive star's wind, a young star's planet-forming disk, and comets.
    var neutronStar: NeutronStarSystem?
    var closeBinary: CloseBinary?
    var nebulaShell: PlanetCore.Nebula?
    var starWind: StarWind?
    var protoplanetaryDisk: ProtoplanetaryDisk?
    var comets: [Comet] = []
    /// The `.planetsystem` this system was read from: export starts from it, so whatever the app does not show
    /// (pair bodies, barycentres, the star's pole, other apps' extensions) is written back unchanged.
    var source: PlanetCore.PlanetSystem?

    /// Classifies the planets, separately from the observed host star and rendered appearance.
    var planetProvenance: ObjectProvenance { .system(generated: generated, forged: forged) }

    /// What the star close-up shows: a neutron star, a close pair, a disk or the star's surface (with its wind).
    enum CloseUp: Equatable { case surface, neutronStar, closeBinary, disk }
    var closeUp: CloseUp {
        if neutronStar != nil { return .neutronStar }
        if closeBinary != nil { return .closeBinary }
        if protoplanetaryDisk != nil { return .disk }
        return .surface
    }

    /// Copies the PlanetKit objects of `kit` (import, and known stars).
    mutating func takeObjects(from kit: PlanetCore.PlanetSystem) {
        neutronStar = kit.neutronStar ?? neutronStar
        closeBinary = kit.closeBinary ?? closeBinary
        nebulaShell = kit.nebula ?? nebulaShell
        starWind = kit.starWind ?? starWind
        protoplanetaryDisk = kit.protoplanetaryDisk ?? protoplanetaryDisk
        if !kit.comets.isEmpty { comets = kit.comets }
    }
    /// Writes them into a PlanetKit system (export, and the close-up renderers).
    func addObjects(to kit: inout PlanetCore.PlanetSystem) {
        kit.neutronStar = neutronStar
        kit.closeBinary = closeBinary
        kit.nebula = nebulaShell
        kit.starWind = starWind
        kit.protoplanetaryDisk = protoplanetaryDisk
        kit.comets = comets
    }
}

struct Planet: Sendable, Identifiable {
    enum Kind: String, Sendable { case rocky, gasGiant = "gas_giant", iceGiant = "ice_giant", dwarf }
    struct Atmosphere: Sendable {
        let color: [Float]
        let thickness: Float
        let cloudCover: Float
        let cloudColor: [Float]?
    }
    struct Storm: Sendable { let name: String; let lat: Double; let lon: Double; let sizeDeg: Double; let color: [Float]; let note: String? }
    struct Bands: Sendable { let count: Int; let colors: [[Float]]; let turbulence: Float; let storms: [Storm] }
    struct Rings: Sendable {
        let innerRadius: Float; let outerRadius: Float; let color: [Float]; let opacity: Float; let gaps: [[Float]]; let note: String?
    }
    struct Moon: Sendable {
        let name: String; let radiusKm: Double; let distanceKm: Double; let color: [Float]?
        /// Stored PlanetKit spec of a moon from a `.planetsystem`, kept so a round trip changes nothing.
        var spec: PlanetSpec? = nil
        /// The whole child body as read (id, orbit, rotation, prose, extensions): written back with only `spec`
        /// and `orbitKm` refreshed, so what PlanetGen stores on a moon is never dropped.
        var body: SystemBody? = nil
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
    /// FAB code (physical, atmosphere, biology), from the stored spec or the forge.
    var fab: String? = nil
    /// PlanetKit seed: PlanetForge's for forged planets; nil means a stable hash of the planet id.
    var seed: UInt64? = nil
    /// The body's PlanetKit spec: what renders, as is. From its `.planetsystem` file, or built once when the app
    /// invents the planet (`withSpec`); never re-derived from the facts above (#34).
    var storedSpec: PlanetSpec? = nil
    /// The body as read from a `.planetsystem`, so export keeps its fields the app does not model.
    var sourceBody: SystemBody? = nil

    var hasSolidSurface: Bool { surface != nil || storedSpec.map { !$0.fab.isGiant } == true }
}

/// The survey description of a solid surface: a seed plus continents, ranges and biome regions.
struct Surface: Sendable {
    struct Palette: Sendable { let oceanDeep: [Float]?; let oceanShallow: [Float]?; let low: [Float]; let high: [Float] }
    struct IceCaps: Sendable { let lat: Double; let color: [Float]; let note: String? }
    /// A landmass made of overlapping blobs [lat, lon, extent_deg].
    struct Continent: Sendable { let name: String; let elevation: Double; let note: String; let blobs: [[Double]] }
    /// A mountain range (positive height) or a trench/canyon (negative) along a lat/lon polyline.
    struct Range: Sendable { let name: String; let height: Double; let widthDeg: Double; let note: String; let points: [[Double]] }
    struct Region: Sendable { let name: String; let biome: String; let lat: Double; let lon: Double; let extentDeg: Double; let note: String? }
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

/// The bundled systems: PlanetKit `.planetsystem` files in Catalog/systems (#34), the same format PlanetGen edits.
enum StarSystemCatalog {
    /// Every *.planetsystem file in the folder, sorted by id.
    static func load(_ directory: URL) throws -> [StarSystem] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == PlanetSystemDocument.fileExtension }
        return try files.map { StarSystem.imported(try PlanetSystemDocument.read(from: $0).system) }.sorted { $0.id < $1.id }
    }
}

extension StarSystem {
    /// Galaxy-view scene position of the system (same axis swap as scenePosition(_:)).
    var scenePosition: SIMD3<Double> { SIMD3(originLy.x, originLy.z, -originLy.y) }
}
