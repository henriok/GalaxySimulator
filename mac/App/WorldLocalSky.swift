import Foundation
import simd

/// A body of the observer's own system in the sky: the planet's moons and the other planets.
struct LocalSkyBody: Sendable {
    var name: String
    /// Unit direction in the system-view world frame (ecliptic, +Y north), from the observer's planet.
    var direction: SIMD3<Double>
    /// Apparent magnitude.
    var magnitude: Double
    /// Angular radius (rad).
    var angularRadius: Double
    /// Lit fraction of the disc (0 new, 1 full) and the direction to the star (world frame), for the phase.
    var phase: Double
    var toStar: SIMD3<Double>
    var color: SIMD3<Float>
    var isMoon: Bool
}

/// Physical (not schematic) heliocentric position in AU, in the same frame and angles as `schematicPlanetPosition`.
func physicalPlanetPositionAu(_ planet: Planet, days: Double) -> SIMD3<Double> {
    let mean = (planet.meanAnomalyDeg ?? 0) * .pi / 180 + 2 * .pi * days / planet.periodDays
    let p = keplerPosition(meanAnomaly: mean.truncatingRemainder(dividingBy: 2 * .pi), eccentricity: planet.eccentricity)
    let a = planet.semiMajorAxisAu
    let inclination = planet.inclinationDeg * .pi / 180
    return SIMD3(p.x * a, -p.y * a * sin(inclination), -p.y * a * cos(inclination))
}

/// Geometric albedo by kind, for magnitudes.
func geometricAlbedo(_ planet: Planet) -> Double {
    switch planet.type {
    case .gasGiant: 0.5
    case .iceGiant: 0.45
    case .dwarf: 0.12
    case .rocky: planet.atmosphere.map { 0.15 + 0.5 * Double($0.cloudCover) } ?? 0.15
    }
}

/// Apparent magnitude of a body of radius `radiusKm` and albedo `albedo` at `distanceKm` from the observer and
/// `starDistanceAu` from a star of luminosity L, at phase angle `alpha` (Lambert sphere).
func reflectedMagnitude(radiusKm: Double, albedo: Double, distanceKm: Double, starDistanceAu: Double,
                        luminositySolar: Double, alpha: Double) -> Double {
    // Sun's apparent magnitude at 1 AU is -26.74; flux scales with L / d².
    let sunAtBody = -26.74 - 2.5 * log10(max(luminositySolar, 1e-8) / max(starDistanceAu * starDistanceAu, 1e-12))
    let phase = max((sin(alpha) + (.pi - alpha) * cos(alpha)) / .pi, 1e-6)
    let ratio = albedo * pow(radiusKm / max(distanceKm, 1), 2) * phase
    return sunAtBody - 2.5 * log10(max(ratio, 1e-40))
}

/// Moons and other planets seen from `planet` at `days` (world frame, physical distances).
func localSkyBodies(system: StarSystem, planet: Planet, days: Double) -> [LocalSkyBody] {
    let auKm = 149_597_870.7
    let here = physicalPlanetPositionAu(planet, days: days)
    let toStar = simd_normalize(-here)
    let starDistance = simd_length(here)
    var bodies: [LocalSkyBody] = []
    // Moons: true distances; the orbit plane follows the planet's tilt, like the planet view.
    let tilt = simd_float4x4(simd_quatf(angle: -Float((planet.axialTiltDeg ?? 0) * .pi / 180), axis: SIMD3(0, 0, 1)))
    for (index, moon) in (planet.moons ?? []).prefix(6).enumerated() {
        let angle = moonOrbitAngle(moon, planet: planet, index: index, days: days)
        let local = tilt * SIMD4(Float(cos(angle)), 0, Float(-sin(angle)), 0)
        let direction = simd_normalize(SIMD3<Double>(Double(local.x), Double(local.y), Double(local.z)))
        let alpha = acos(max(-1, min(1, simd_dot(-direction, toStar))))
        let magnitude = reflectedMagnitude(radiusKm: moon.radiusKm, albedo: 0.12, distanceKm: moon.distanceKm,
                                           starDistanceAu: starDistance, luminositySolar: system.star.luminositySolar, alpha: alpha)
        bodies.append(LocalSkyBody(name: moon.name, direction: direction, magnitude: magnitude,
                                   angularRadius: atan(moon.radiusKm / moon.distanceKm), phase: (1 + cos(alpha)) / 2,
                                   toStar: toStar, color: color3(moon.color, SIMD3(repeating: 0.6)), isMoon: true))
    }
    for other in system.planets where other.id != planet.id {
        let there = physicalPlanetPositionAu(other, days: days)
        let offset = there - here
        let distanceAu = simd_length(offset)
        guard distanceAu > 1e-6 else { continue }
        let direction = offset / distanceAu
        let alpha = acos(max(-1, min(1, simd_dot(-direction, simd_normalize(-there)))))
        let radiusKm = other.radiusEarth * 6371
        let magnitude = reflectedMagnitude(radiusKm: radiusKm, albedo: geometricAlbedo(other), distanceKm: distanceAu * auKm,
                                           starDistanceAu: simd_length(there), luminositySolar: system.star.luminositySolar, alpha: alpha)
        let color = color3(other.atmosphere?.color, SIMD3(0.9, 0.85, 0.75))
        bodies.append(LocalSkyBody(name: other.name, direction: direction, magnitude: magnitude,
                                   angularRadius: atan(radiusKm / (distanceAu * auKm)), phase: (1 + cos(alpha)) / 2,
                                   toStar: toStar, color: simd_mix(color, SIMD3(repeating: 1), SIMD3(repeating: 0.5)), isMoon: false))
    }
    return bodies
}
