import Foundation
import simd

/// Simulated time since the start (time index 0), not a calendar date: "3 år 2 mån 11 d 06:40".
/// A year is 365.25 days and a month a twelfth of it (30.44 days), so the units mean the same in every system.
func elapsedTimeText(days: Double) -> String {
    let sign = days < 0 ? "−" : ""
    let totalMinutes = Int((abs(days) * 1440).rounded(.down))
    let yearMinutes = Int(365.25 * 1440), monthMinutes = yearMinutes / 12
    let years = totalMinutes / yearMinutes
    let months = totalMinutes % yearMinutes / monthMinutes
    let rest = totalMinutes % yearMinutes % monthMinutes
    let dayCount = rest / 1440, hours = rest % 1440 / 60, minutes = rest % 60
    return String(localized: "\(sign)\(years) år \(months) mån \(dayCount) d ") + String(format: "%02d:%02d", hours, minutes)
}

/// The view hierarchy: Galax › Stjärnsystem › Planet › Ytan, and Galax › Stjärnsystem › Stjärnan (close-up of the star).
enum WorldLevel: Equatable, Sendable {
    case galaxy
    case system(String)
    case planet(String, String)
    case surface(String, String)
    case star(String)

    var depth: Int {
        switch self { case .galaxy: 0; case .system: 1; case .planet, .star: 2; case .surface: 3 }
    }
    var systemID: String? {
        switch self { case .galaxy: nil; case .system(let s), .planet(let s, _), .surface(let s, _), .star(let s): s }
    }
    var planetID: String? {
        switch self { case .planet(_, let p), .surface(_, let p): p; default: nil }
    }
    var isStar: Bool { if case .star = self { true } else { false } }
    /// One step up the hierarchy.
    var parent: WorldLevel {
        switch self {
        case .galaxy, .system: .galaxy
        case .planet(let s, _), .star(let s): .system(s)
        case .surface(let s, let p): .planet(s, p)
        }
    }

    /// Parses the hidden launch argument `-GSInitialView system:sol`, `planet:sol/earth`, `surface:sol/earth`.
    init?(argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard let kind = parts.first else { return nil }
        let path = parts.count > 1 ? parts[1].split(separator: "/").map(String.init) : []
        switch (kind, path.count) {
        case ("galaxy", _): self = .galaxy
        case ("system", 1...): self = .system(path[0])
        case ("planet", 2...): self = .planet(path[0], path[1])
        case ("surface", 2...): self = .surface(path[0], path[1])
        case ("star", 1...): self = .star(path[0])
        default: return nil
        }
    }
}

/// One-second windows: sustained pressure lowers quality, recovery takes longer.
struct QualityGovernor {
    var level = 1
    private var slow = 0
    private var fast = 0
    mutating func sample(milliseconds: Double, enabled: Bool) -> Int {
        guard enabled else { level = 1; slow = 0; fast = 0; return level }
        if milliseconds > 20 { slow += 1; fast = 0 }
        else if milliseconds < 12 { fast += 1; slow = 0 }
        else { slow = 0; fast = 0 }
        if slow >= 3 { level = max(0, level - 1); slow = 0 }
        if fast >= 10 { level = min(1, level + 1); fast = 0 }
        return level
    }
}

/// Schematic ("ej skalenligt") scales for the system view. World units: the star's displayed radius is 1.
enum SchematicScale {
    /// Schematic star radius in the system view (world units): relative to the radius, compressed
    /// (Solen 1, a late M dwarf ~0.55, a giant up to 3). Labelled "ej skalenligt".
    static func starRadius(radiusSolar: Double) -> Double {
        min(max(pow(max(radiusSolar, 0.01), 0.25), 0.45), 3)
    }
    /// Logarithmically compressed orbital radius relative to the innermost planet: the order and the
    /// inner/outer contrast survive without the empty space (Merkurius 7, Jorden 10, Neptunus 28 star radii).
    static func orbitRadius(au: Double, innermost: Double) -> Double {
        let reference = max(innermost, 1e-4)
        return 3 + 4 * log2(1 + au / reference)
    }
    /// Exaggerated planet radius: Jorden 0.32 star radii, Jupiter about 0.76.
    static func planetRadius(earthRadii: Double) -> Double {
        max(0.12, 0.32 * pow(max(earthRadii, 0.05), 0.36))
    }
    /// Moon distance from the planet centre (planet radii), compressed.
    static func moonDistance(km: Double, planetRadiusKm: Double, index: Int) -> Double {
        1.8 + 0.9 * Double(index) + 0.6 * log10(max(km / planetRadiusKm, 1))
    }
}

/// Mean anomaly → eccentric anomaly → position in the orbital plane (x, z), in units of the semi-major axis.
func keplerPosition(meanAnomaly: Double, eccentricity e: Double) -> SIMD2<Double> {
    var E = meanAnomaly
    for _ in 0..<8 { E -= (E - e * sin(E) - meanAnomaly) / (1 - e * cos(E)) }
    return SIMD2(cos(E) - e, sqrt(1 - e * e) * sin(E))
}

/// Schematic world position of a planet at `days` since the epoch. The true distance from the star is compressed at
/// each point (not the semi-major axis), so eccentric orbits keep the right order: Pluto's perihelion (29.7 AU) stays
/// outside Uranus and just inside Neptune, as in reality.
func schematicPlanetPosition(_ planet: Planet, innermost: Double, days: Double) -> SIMD3<Double> {
    let mean = (planet.meanAnomalyDeg ?? 0) * .pi / 180 + 2 * .pi * days / planet.periodDays
    let p = keplerPosition(meanAnomaly: mean.truncatingRemainder(dividingBy: 2 * .pi), eccentricity: planet.eccentricity)
    let distance = max(simd_length(p), 1e-9)
    let r = SchematicScale.orbitRadius(au: planet.semiMajorAxisAu * distance, innermost: innermost) / distance
    let inclination = planet.inclinationDeg * .pi / 180
    // Prograde (counter-clockwise seen from +Y): x = cos, z = -sin.
    return SIMD3(p.x * r, -p.y * r * sin(inclination), -p.y * r * cos(inclination))
}

extension StarSystem {
    var innermostAu: Double {
        var smallest = Double.infinity
        for index in planets.indices { smallest = min(smallest, planets[index].semiMajorAxisAu) }
        return smallest.isFinite ? smallest : 1
    }
}

/// ICRS unit vector for right ascension / declination (degrees). Same axes as RenderStar.position.
func icrsVector(raDeg: Double, decDeg: Double) -> SIMD3<Double> {
    let ra = raDeg * .pi / 180, dec = decDeg * .pi / 180
    return SIMD3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))
}

/// Rotation from ICRS directions into the local horizon frame of an observer (x east, y up, z north).
/// `pole` is the planet's north rotation pole (ICRS), `rotationAngle` the planet's spin (radians) and
/// lat/lon the observer's planetocentric position. For Jorden the pole is ICRS dec +90 and the spin
/// angle is the local sidereal time, so Polaris stands at the observer's latitude above the north horizon.
func horizonMatrix(pole: SIMD3<Double>, rotationAngle: Double, latDeg: Double, lonDeg: Double) -> simd_double3x3 {
    let z = simd_normalize(pole)
    // Equatorial reference direction: the ascending node of the equator on the ICRS equator (or x when aligned).
    let reference = abs(z.z) > 0.999 ? SIMD3<Double>(1, 0, 0) : simd_normalize(simd_cross(SIMD3(0, 0, 1), z))
    let y = simd_cross(z, reference)
    // Local meridian direction in the equatorial plane after spin + longitude.
    let angle = rotationAngle + lonDeg * .pi / 180
    let meridian = reference * cos(angle) + y * sin(angle)
    let east = simd_cross(z, meridian)
    let lat = latDeg * .pi / 180
    let up = meridian * cos(lat) + z * sin(lat)
    let north = simd_cross(up, east)
    // Rows are the local axes, so M * v projects an ICRS vector onto (east, up, north).
    return simd_double3x3(rows: [east, up, north])
}

/// Inverse of `horizonMatrix`: the latitude and longitude whose local "up" is `up` (ICRS) at `rotationAngle`.
func observerLatLon(up: SIMD3<Double>, pole: SIMD3<Double>, rotationAngle: Double) -> (lat: Double, lon: Double) {
    let z = simd_normalize(pole), u = simd_normalize(up)
    let reference = abs(z.z) > 0.999 ? SIMD3<Double>(1, 0, 0) : simd_normalize(simd_cross(SIMD3(0, 0, 1), z))
    let y = simd_cross(z, reference)
    let lat = asin(max(-1, min(1, simd_dot(u, z))))
    var lon = (atan2(simd_dot(u, y), simd_dot(u, reference)) - rotationAngle) * 180 / .pi
    lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
    return (lat * 180 / .pi, lon)
}

/// Spin angle of a planet at `days`, from its sidereal rotation period (hours; negative = retrograde).
func spinAngle(rotationHours: Double?, days: Double, phase: Double = 0) -> Double {
    guard let hours = rotationHours, hours != 0 else { return phase }
    return (phase + 2 * .pi * days * 24 / hours).truncatingRemainder(dividingBy: 2 * .pi)
}

/// Daylight factor from the star's altitude (radians): 1 above +6°, 0 below -18° (astronomical night).
func daylightFactor(sunAltitude: Double) -> Double {
    let degrees = sunAltitude * 180 / .pi
    return max(0, min(1, (degrees + 18) / 24))
}

/// Faintest visible magnitude: 6.5 at night, falling to about -4 in full daylight.
func skyMagnitudeLimit(daylight: Double, hasAtmosphere: Bool) -> Double {
    hasAtmosphere ? 6.5 - 10.5 * pow(daylight, 0.6) : 6.5
}

/// ICRS -> system-view world frame: the orbit plane is the ecliptic for Solsystemet (generated systems use the same).
/// World +Y is the ecliptic north pole; world +X the vernal equinox; world -Z = ecliptic longitude 90°.
let worldEclipticFrame: simd_float4x4 = {
    let e = Float(23.4393 * .pi / 180)
    // ICRS (x, y, z) -> ecliptic (x, y', z'), then ecliptic -> world (x, z', -y').
    let toEcliptic = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, cos(e), sin(e)), SIMD3(0, -sin(e), cos(e))])
    let toWorld = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0)])
    let m = toWorld * toEcliptic
    return simd_float4x4(columns: (SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), SIMD4(0, 0, 0, 1)))
}()

/// Planet's rotation pole in ICRS: the system file's pole, Jorden's at dec +90, else the ecliptic pole tilted by the axial tilt.
func planetPoleICRS(_ planet: Planet) -> SIMD3<Double> {
    if let pole = planet.northPole { return icrsVector(raDeg: pole.raDeg, decDeg: pole.decDeg) }
    // Default: tilt away from the ecliptic north pole (ICRS ra 270°, dec 66.56°) towards the vernal equinox.
    let eclipticPole = icrsVector(raDeg: 270, decDeg: 66.5607)
    let tilt = (planet.axialTiltDeg ?? 0) * .pi / 180
    return simd_normalize(eclipticPole * cos(tilt) - SIMD3(1, 0, 0) * sin(tilt))
}

extension WorldLevel {
    /// Key for per-level settings that do not depend on which system or planet (time speed).
    var speedKey: Int { switch self { case .galaxy, .system: 0; case .planet: 1; case .surface: 2; case .star: 3 } }
}

/// Orbit angle (radians) of a planet's moon at `days`: Kepler period from the distance and the planet's mass.
func moonOrbitAngle(_ moon: Planet.Moon, planet: Planet, index: Int, days: Double) -> Double {
    let period = 2 * Double.pi * sqrt(pow(moon.distanceKm, 3) / (398_600 * (planet.massEarth ?? 1))) / 86400
    return 2 * .pi * days / max(period, 0.1) + Double(index) * 1.9
}
