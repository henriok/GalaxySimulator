import Foundation
import simd

/// One background star as seen from a system: ICRS unit direction, apparent magnitude from there,
/// linear colour and the catalog render index (-1 for none).
struct SkyStar: Sendable {
    var direction: SIMD3<Double>
    var magnitude: Double
    var color: SIMD3<Float>
    var renderIndex: Int
    var distanceLy: Double
}

/// Faintest magnitude kept in the world-view skies (the shader limit is 6.5 at night).
let worldSkyMagnitudeLimit = 7.0

/// Catalog stars seen from `originLy` (ICRS light-years). Every star with an absolute magnitude counts:
/// M_G0 = apparent_mag_sun - 5 log10(d_sun / 10 pc) (the pipeline's apparent_mag_sun already has the
/// Earth-line extinction removed), m = M_G0 + 5 log10(d / 10 pc), no extinction along the new line of
/// sight, exactly like AppModel.focusMagnitude. The Sun (M = 4.83) appears in other systems' skies; the
/// host star itself (closer than 0.01 ly) is excluded.
func skyStars(_ stars: [RenderStar], originLy: SIMD3<Double>, limit: Double = worldSkyMagnitudeLimit) -> [SkyStar] {
    var result: [SkyStar] = []
    result.reserveCapacity(12_000)
    for star in stars {
        let absolute: Double
        if star.isSun { absolute = sunAbsoluteMagnitude }
        else if let fromSun = star.magnitude {
            absolute = absoluteMagnitude(apparentFromSun: Double(fromSun), distanceLy: Double(star.distance), isSun: false)
        } else { continue }
        let offset = star.position - originLy
        let distance = simd_length(offset)
        guard distance >= 0.01 else { continue }
        let magnitude = apparentMagnitude(absolute: absolute, distanceLy: distance)
        guard magnitude <= limit else { continue }
        let rgba = star.rgba
        let srgb = SIMD3<Float>(Float(rgba & 255), Float((rgba >> 8) & 255), Float((rgba >> 16) & 255)) / 255
        result.append(SkyStar(direction: offset / distance, magnitude: magnitude, color: srgb * srgb,
                              renderIndex: Int(star.index), distanceLy: distance))
    }
    return result
}

/// A nebula as seen from a system: ICRS direction, angular semi-axis (rad) and catalog index.
struct SkyNebula: Sendable {
    var direction: SIMD3<Double>
    var angularRadius: Double
    var distanceLy: Double
    var index: Int
}

/// Nebulae seen from `originLy`: direction to the centre and angular size = physical size / distance.
/// Objects smaller than ~0.05° are dropped (they would be sub-pixel smudges).
func skyNebulae(_ nebulae: [Nebula], originLy: SIMD3<Double>, include: (Nebula) -> Bool) -> [SkyNebula] {
    nebulae.enumerated().compactMap { index, nebula in
        guard include(nebula) else { return nil }
        let offset = SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2]) - originLy
        let distance = simd_length(offset)
        guard distance > 1e-6 else { return nil }
        let radius = nebulaAngularRadius(radiusLy: nebula.boundingRadius, distanceLy: distance)
        guard radius > 0.05 * .pi / 180 else { return nil }
        return SkyNebula(direction: offset / distance, angularRadius: radius, distanceLy: distance, index: index)
    }
}

/// Galactic pole and centre in ICRS (J2000) as seen from the Sun, for the procedural Milky Way.
let galacticNorthPole = icrsVector(raDeg: 192.85948, decDeg: 27.12825)
let galacticCentre = icrsVector(raDeg: 266.40499, decDeg: -28.93617)

/// Galactic centre and north pole directions (ICRS) seen from `originLy`: the centre moves with the
/// observer (GC - position); the pole is a direction, the same everywhere.
func galacticDirections(originLy: SIMD3<Double>) -> (centre: SIMD3<Double>, pole: SIMD3<Double>) {
    (simd_normalize(galacticCentrePositionLy - originLy), galacticNorthPole)
}

/// A clicked or hovered background object.
enum SkyPick: Equatable, Sendable { case star(Int), nebula(Int) }

/// Maps ICRS directions (at infinity) to screen points: frame (ICRS -> render frame), then the
/// rotation-only view-projection. `hidesBelowHorizon` is set on the surface.
struct SkyProjection: Sendable {
    var frame: simd_double3x3
    var viewProjection: simd_double4x4
    var size: CGSize
    var hidesBelowHorizon: Bool
    var magnitudeLimit: Double

    func project(_ icrs: SIMD3<Double>) -> CGPoint? {
        let d = frame * icrs
        if hidesBelowHorizon && d.y < -0.02 { return nil }
        let clip = viewProjection * SIMD4(d, 1)
        guard clip.w > 1e-6 else { return nil }
        let x = clip.x / clip.w, y = clip.y / clip.w
        guard abs(x) <= 1.05, abs(y) <= 1.05 else { return nil }
        return CGPoint(x: (x + 1) / 2 * size.width, y: (1 - y) / 2 * size.height)
    }
    /// Screen point of a direction, pinned to the view edge when it is outside (or behind the camera);
    /// `onScreen` is false for pinned points. Directions below the horizon count as off screen.
    func marker(_ icrs: SIMD3<Double>, inset: Double = 14) -> (point: CGPoint, onScreen: Bool)? {
        let d = frame * icrs
        if let p = project(icrs), abs(p.x - size.width / 2) <= size.width / 2, abs(p.y - size.height / 2) <= size.height / 2 {
            return (p, true)
        }
        let clip = viewProjection * SIMD4(d, 1)
        // Dividing by |w| keeps the side right for directions behind the camera.
        let w = max(abs(clip.w), 1e-6)
        let x = clip.x / w * size.width / 2, y = -clip.y / w * size.height / 2
        guard hypot(x, y) > 1e-9 else { return nil }
        let scale = min((size.width / 2 - inset) / max(abs(x), 1e-9), (size.height / 2 - inset) / max(abs(y), 1e-9))
        return (CGPoint(x: size.width / 2 + x * scale, y: size.height / 2 + y * scale), false)
    }
    /// Points per radian at the screen centre (for nebula angular sizes).
    var pointsPerRadian: Double { viewProjection.columns.1.y * Double(size.height) / 2 }
}

extension simd_double4x4 {
    init(_ m: simd_float4x4) {
        self.init(columns: (SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3)))
    }
}

/// Nearest visible sky star within `radius` points, weighted by brightness (a bright star wins over a
/// slightly closer faint one); then a nebula whose disc contains the point.
func pickSky(_ point: CGPoint, stars: [SkyStar], nebulae: [SkyNebula], projection: SkyProjection, radius: Double = 9) -> SkyPick? {
    var best: (Int, Double)?
    for star in stars where star.magnitude <= projection.magnitudeLimit {
        guard let p = projection.project(star.direction) else { continue }
        let distance = hypot(p.x - point.x, p.y - point.y)
        guard distance < radius + max(0, 3 - star.magnitude) else { continue }
        let score = distance + 1.5 * star.magnitude
        if score < (best?.1 ?? .infinity) { best = (star.renderIndex, score) }
    }
    if let best { return .star(best.0) }
    var nebula: (Int, Double)?
    for item in nebulae {
        guard let p = projection.project(item.direction) else { continue }
        let r = max(8, item.angularRadius * projection.pointsPerRadian)
        let distance = hypot(p.x - point.x, p.y - point.y)
        if distance < r, distance / r < (nebula?.1 ?? .infinity) { nebula = (item.index, distance / r) }
    }
    return nebula.map { .nebula($0.0) }
}

/// What the cached sky-label candidates depend on.
struct SkyLabelKey: Equatable { let system: String?; let sky: Int; let names: Int; let world: Int; let worldHash: Int }

/// A sky label: text, anchor point and the object it names.
struct SkyLabel: Sendable { let text: String; let point: CGPoint; let rect: CGRect; let pick: SkyPick; let world: Bool }

/// Names for the brighter named background stars (and world names from star packs), brightest first, without overlaps.
func skyLabels(stars: [SkyStar], names: [Int: String], worldNames: [Int: String], projection: SkyProjection,
               maxLabels: Int = 60) -> [SkyLabel] {
    skyLabels(candidates: namedSkyStars(stars: stars, names: names, worldNames: worldNames),
              names: names, worldNames: worldNames, projection: projection, maxLabels: maxLabels)
}

/// The named stars of a sky, brightest first: the expensive part of the labels (the whole sky is scanned and sorted).
func namedSkyStars(stars: [SkyStar], names: [Int: String], worldNames: [Int: String]) -> [SkyStar] {
    stars.filter { names[$0.renderIndex] != nil || worldNames[$0.renderIndex] != nil }
        .sorted { $0.magnitude < $1.magnitude }
}

/// Places labels for precomputed candidates (see `namedSkyStars`); cheap enough to run every overlay tick.
func skyLabels(candidates: [SkyStar], names: [Int: String], worldNames: [Int: String], projection: SkyProjection,
               maxLabels: Int = 60) -> [SkyLabel] {
    var labels: [SkyLabel] = []
    var occupied: [CGRect] = []
    for star in candidates where star.magnitude <= min(projection.magnitudeLimit, 3.5) || worldNames[star.renderIndex] != nil {
        guard labels.count < maxLabels, let p = projection.project(star.direction) else { continue }
        let world = names[star.renderIndex] == nil
        let text = names[star.renderIndex] ?? worldNames[star.renderIndex]!
        let width = Double(text.count) * 6.4 + 6
        let rect = CGRect(x: p.x + 6, y: p.y - 8, width: width, height: 15)
        guard rect.minX >= 0, rect.maxX <= projection.size.width, rect.minY >= 0, rect.maxY <= projection.size.height,
              !occupied.contains(where: { $0.intersects(rect) }) else { continue }
        occupied.append(rect)
        labels.append(SkyLabel(text: text, point: p, rect: rect, pick: .star(star.renderIndex), world: world))
    }
    return labels
}
