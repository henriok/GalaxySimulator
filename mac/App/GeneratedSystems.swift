import Foundation

/// Deterministic FNV-1a hash, so generated systems look the same on every launch.
func stableHash(_ text: String) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return hash
}

/// Small deterministic generator (SplitMix64) for generated systems.
struct SeededRandom {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
}

/// FAB code for a real exoplanet from its archive radius, mass and temperature (SystemForge's classifier;
/// the random draws only pick among the classes those values allow).
func curatedFAB(radius: Double, mass: Double?, teq: Double, axisAu: Double, stellar: StellarParameters, seed: UInt64) -> String {
    var rng = SplitMix64(seed)
    // Mass from radius when the archive lacks it (rocky ~ R^3.7, giants ~ Jupiter-ish).
    let m = mass ?? (radius < 1.6 ? pow(radius, 3.7) : radius < 6 ? 2.7 * pow(radius, 1.3) : 150)
    let beyondSnow = axisAu > Formation.snowLineAU(luminositySolar: stellar.luminositySolar)
    let f = Classify.physical(radius: radius, mass: m, teq: teq, beyondSnow: beyondSnow, rng: &rng)
    let a = Classify.atmosphere(physical: f, radius: radius, teq: teq, starTeff: stellar.teffK, orbitAU: axisAu, rng: &rng)
    let b = Classify.biology(physical: f, atmosphere: a, teq: teq, rng: &rng)
    return Classify.repaired(String([f, a, b]))
}

extension StarSystem {
    /// A schematic system for one of the curated exoplanet hosts. Planets get a generic look from their
    /// radius and temperature; nothing here is a survey, so the UI marks it as generated. The star uses the
    /// catalog's Teff, luminosity and spectral class (radius from Stefan-Boltzmann).
    static func generated(from system: PlanetSystem, stellar: StellarParameters, positionLy: SIMD3<Double> = .zero) -> StarSystem {
        let luminosity = stellar.luminositySolar
        var planets: [Planet] = []
        let sorted = system.planets.sorted { ($0.semiMajorAxisAu ?? 0) < ($1.semiMajorAxisAu ?? 0) }
        for (index, source) in sorted.enumerated() {
            let radius = source.radiusEarth ?? source.massEarth.map { $0 < 2 ? pow($0, 0.27) : min(13, pow($0, 0.5)) } ?? 1
            // Kepler's third law with the star's mass when the archive lacks the semi-major axis.
            let mass = stellar.massSolar ?? 1
            let axis = source.semiMajorAxisAu ?? source.periodDays.map { pow(mass * pow($0 / 365.25, 2), 1.0 / 3) } ?? 0.05 * Double(index + 1)
            let period = source.periodDays ?? 365.25 * pow(axis, 1.5) / sqrt(mass)
            let kind: Planet.Kind = radius < 1.7 ? .rocky : radius < 6 ? .iceGiant : .gasGiant
            var random = SeededRandom(stableHash(source.name))
            let temperature = source.eqTempK ?? equilibriumTemperature(luminositySolar: luminosity, distanceAu: axis)
            let slug = source.name.lowercased().filter { $0.isLetter || $0.isNumber }
            var planet = Planet(
                id: slug.isEmpty ? "p\(index)" : slug, name: source.name, type: kind, semiMajorAxisAu: axis,
                eccentricity: 0, inclinationDeg: random.range(-2, 2), periodDays: period, meanAnomalyDeg: random.range(0, 360),
                radiusEarth: radius, massEarth: source.massEarth, axialTiltDeg: random.range(0, 30), rotationHours: random.range(10, 60),
                northPole: nil, description: generatedDescription(source, kind: kind, temperature: temperature),
                atmosphere: generatedAtmosphere(kind: kind, temperature: temperature, temperate: source.temperate, random: &random),
                bands: kind == .rocky ? nil : generatedBands(kind: kind, temperature: temperature, random: &random),
                rings: nil, moons: nil,
                surface: kind == .rocky ? generatedSurface(temperature: temperature, temperate: source.temperate, random: &random) : nil)
            planet.eqTempK = temperature
            planet.fab = curatedFAB(radius: radius, mass: source.massEarth, teq: temperature, axisAu: axis,
                                    stellar: stellar, seed: stableHash(source.name))
            planets.append(planet)
        }
        let star = Star(name: system.host, renderIndex: system.renderIndex, catalogId: system.starId, spectralClass: stellar.spectralClass,
                        teffK: stellar.teffK, radiusSolar: stellar.radiusSolar, luminositySolar: luminosity, color: nil,
                        massSolar: stellar.massSolar)
        var result = StarSystem(id: "exo-\(system.starId)", name: "\(system.host)-systemet", star: star, planets: planets)
        result.generated = true
        result.originLy = positionLy
        return result
    }

    /// A star on its own, generated on demand for any catalog or Koinon star without known planets.
    /// No planets are invented; the UI says "Inga kända planeter".
    static func starOnly(id: String, name: String, renderIndex: Int?, catalogId: String?, koinonId: String? = nil,
                         stellar: StellarParameters, positionLy: SIMD3<Double>) -> StarSystem {
        let star = Star(name: name, renderIndex: renderIndex, catalogId: catalogId, spectralClass: stellar.spectralClass,
                        teffK: stellar.teffK, radiusSolar: stellar.radiusSolar, luminositySolar: stellar.luminositySolar, color: nil,
                        positionLy: [positionLy.x, positionLy.y, positionLy.z], massSolar: stellar.massSolar, koinonId: koinonId)
        var result = StarSystem(id: id, name: name, star: star, planets: [])
        result.generated = true
        result.originLy = positionLy
        return result
    }

    private static func generatedDescription(_ planet: PlanetSystem.Planet, kind: Planet.Kind, temperature: Double) -> String {
        let kindText = switch kind { case .rocky: "Stenplanet"; case .iceGiant: "Isjätte eller mini-Neptunus"; case .gasGiant: "Gasjätte"; case .dwarf: "Dvärgplanet" }
        let climate = planet.temperate ? "tempererad" : temperature > 500 ? "het" : temperature < 180 ? "kall" : "måttligt varm"
        return "\(kindText), \(climate) (cirka \(Int(temperature)) K). Utseendet är genererat från radie och temperatur, inte observerat."
    }

    private static func generatedAtmosphere(kind: Planet.Kind, temperature: Double, temperate: Bool,
                                            random: inout SeededRandom) -> Planet.Atmosphere? {
        switch kind {
        case .rocky where temperate:
            return .init(color: [0.4, 0.6, 1], thickness: 0.6, cloudCover: Float(random.range(0.3, 0.7)), cloudColor: [1, 1, 1])
        case .rocky where temperature > 600:
            return .init(color: [1, 0.6, 0.3], thickness: 0.4, cloudCover: 0, cloudColor: nil)
        case .rocky: return random.next() < 0.5 ? nil : .init(color: [0.8, 0.75, 0.7], thickness: 0.2, cloudCover: 0.05, cloudColor: nil)
        case .iceGiant: return .init(color: [0.5, 0.75, 1], thickness: 0.5, cloudCover: 0, cloudColor: nil)
        case .gasGiant, .dwarf: return .init(color: [0.95, 0.85, 0.7], thickness: 0.4, cloudCover: 0, cloudColor: nil)
        }
    }

    private static func generatedBands(kind: Planet.Kind, temperature: Double, random: inout SeededRandom) -> Planet.Bands {
        let hot = temperature > 900
        let base: [Float] = kind == .iceGiant ? [0.45, 0.68, 0.9] : hot ? [0.55, 0.3, 0.22] : [0.85, 0.75, 0.6]
        let colors = (0..<4).map { _ in base.map { min(1, max(0, $0 + Float(random.range(-0.12, 0.12)))) } }
        let storms: [Planet.Storm] = random.next() < 0.4
            ? [.init(name: "Storm", lat: random.range(-35, 35), lon: random.range(0, 360), sizeDeg: random.range(6, 14),
                     color: base.map { $0 * 0.7 }, note: nil)] : []
        return .init(count: Int(random.range(4, 14)), colors: colors, turbulence: Float(random.range(0.1, 0.6)), storms: storms)
    }

    private static func generatedSurface(temperature: Double, temperate: Bool, random: inout SeededRandom) -> Surface {
        let seed = Int(random.next() * 100_000)
        guard temperate else {
            // Airless or scorched rock: craters and a palette from temperature.
            let hot = temperature > 500
            return Surface(seed: seed, seaLevel: -1, oceanFraction: nil, roughness: 0.5, craters: 0.7,
                           palette: .init(oceanDeep: nil, oceanShallow: nil,
                                          low: hot ? [0.35, 0.22, 0.15] : [0.4, 0.4, 0.42], high: hot ? [0.6, 0.4, 0.3] : [0.7, 0.7, 0.72]),
                           iceCaps: temperature < 200 ? .init(lat: 50, color: [0.9, 0.92, 0.95], note: nil) : nil,
                           continents: [], ranges: [], regions: [])
        }
        // Temperate: an ocean world with a handful of random landmasses.
        let continents = (0..<Int(random.range(3, 8))).map { index in
            Surface.Continent(name: "Landmassa \(index + 1)", elevation: random.range(0.2, 0.5), note: "Genererad landmassa.",
                              blobs: (0..<Int(random.range(1, 5))).map { _ in [random.range(-60, 60), random.range(-180, 180), random.range(6, 18)] })
        }
        return Surface(seed: seed, seaLevel: 0, oceanFraction: 0.6, roughness: 0.4, craters: 0,
                       palette: .init(oceanDeep: [0.02, 0.07, 0.2], oceanShallow: [0.06, 0.25, 0.42], low: [0.3, 0.42, 0.2], high: [0.48, 0.42, 0.34]),
                       iceCaps: .init(lat: 70, color: [0.95, 0.97, 1], note: nil), continents: continents, ranges: [], regions: [])
    }
}
