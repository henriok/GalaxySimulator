import Foundation
import simd

struct SceneFilter {
    var maxDistance: Float = 70000
    var maxMagnitude: Float = 25
    var reliableOnly = true
    var names = 0
    var earthBrightness = false
    /// Thin the 100 pc core towards the density of the outer luminous field (see keepsInThinnedCore).
    var thinCore = false
    /// Inside this radius (ly) every star is kept when the core is thinned.
    var fullRadius: Float = 30

    /// Homeworld positions from the loaded packs (catalog ICRS ly). Their bubbles are thinned with the same rule as the Sun's core.
    var homeworldCentres: [SIMD3<Double>] = []

    /// GPU encoding of the thinning: full radius, or -1 when off.
    var thinningUniform: Float { thinCore ? fullRadius : -1 }

    /// Visible catalogue layers (bit 0 = base catalogue, bit k = the k-th loaded star pack).
    var layerMask: UInt32 = .max

    func includes(_ star: RenderStar) -> Bool {
        (star.layers == 0 || star.layers & layerMask != 0) && star.distance <= maxDistance && (star.magnitude ?? .infinity) <= maxMagnitude
            && (!reliableOnly || star.reliableDistance)
            && (names == 0 || (names == 1 ? star.labelable : star.commonName))
            && (!thinCore || keepsInThinnedCore(distance: star.distance, centreDistance: thinningDistance(star),
                                                magnitude: star.magnitude, extinction: star.extinction,
                                                named: star.labelable || star.alwaysKept, fullRadius: fullRadius))
    }

    /// Distance (ly) to the nearest thinning centre: the Sun or a homeworld.
    func thinningDistance(_ star: RenderStar) -> Float {
        homeworldCentres.reduce(star.distance) { min($0, Float(simd_distance(star.position, $1))) }
    }
}

/// Core edge (100 pc) and the outer field's absolute-magnitude limit, see docs/catalog-architecture.md.
let coreEdgeLy: Float = 326.156
let outerAbsoluteLimit: Float = 0.5
/// Faintest absolute magnitude kept just outside the full radius (below every catalog M dwarf).
let thinningFaintLimit: Float = 16

/// Thinned core: everything inside `fullRadius`, named and naked-eye stars everywhere, and otherwise only
/// stars brighter than a limit that rises logarithmically from M = 16 at `fullRadius` to the outer field's
/// M = +0.5 at 100 pc, so the density falls smoothly into the outer field. Mirrored in Stars.metal.
/// `distance` is from the Sun (for the absolute magnitude); `centreDistance` is to the nearest centre (the Sun or a
/// homeworld from a star pack), so the homeworld bubbles fade with exactly the same profile as the Sun's core. `extinction`
/// (A_G, 0 inside 100 pc) makes the limit an M_G0 limit like the catalog's bubble taper.
func keepsInThinnedCore(distance: Float, centreDistance: Float? = nil, magnitude: Float?, extinction: Float = 0,
                        named: Bool, fullRadius: Float) -> Bool {
    let full = max(fullRadius, 1), radial = centreDistance ?? distance
    if radial <= full || radial >= coreEdgeLy || named { return true }
    guard let magnitude else { return false }
    if magnitude <= 6.5 { return true }
    let absolute = magnitude - 5 * log10(distance / 32.6156) - extinction
    let t = log(radial / full) / log(coreEdgeLy / full)
    return absolute <= thinningFaintLimit + (outerAbsoluteLimit - thinningFaintLimit) * t
}

/// Homeworld thinning centres the GPU accepts (maxThinningCentres in Stars.metal).
let thinningMaxCentres = 8

/// GPU thinning centres: scene-space positions padded to `thinningMaxCentres` entries.
func thinningCentres(_ centres: [SIMD3<Double>]) -> [SIMD4<Float>] {
    let scene = centres.prefix(thinningMaxCentres).map { SIMD4<Float>(Float($0.x), Float($0.z), Float(-$0.y), 0) }
    return scene + Array(repeating: .zero, count: thinningMaxCentres - scene.count)
}

struct OrbitCamera {
    var target = SIMD3<Double>(repeating: 0)
    var radius: Double = 40
    var yaw: Double = 0.6
    var pitch: Double = 0.4

    var position: SIMD3<Double> {
        target + radius * SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
    }
    var forward: SIMD3<Double> { simd_normalize(target - position) }
    var right: SIMD3<Double> { simd_normalize(simd_cross(forward, SIMD3(0, 1, 0))) }
    var up: SIMD3<Double> { simd_cross(right, forward) }

    mutating func orbit(dx: Double, dy: Double) {
        yaw -= dx * 0.006
        pitch = min(1.5, max(-1.5, pitch + dy * 0.006))
    }
    mutating func zoom(_ amount: Double) { radius = min(150000, max(0.05, radius * exp(amount))) }
    mutating func pan(dx: Double, dy: Double) {
        target += (-right * dx + up * dy) * radius * 0.0015
    }

    func project(_ point: SIMD3<Double>, size: CGSize) -> CGPoint? {
        let offset = point - position
        let z = simd_dot(offset, forward)
        guard z > 0.001, size.height > 0 else { return nil }
        let scale = Double(size.height) / (2 * tan(Double.pi / 6))
        let x = Double(size.width) / 2 + simd_dot(offset, right) * scale / z
        let y = Double(size.height) / 2 - simd_dot(offset, up) * scale / z
        guard x >= 0, y >= 0, x <= size.width, y <= size.height else { return nil }
        return CGPoint(x: x, y: y)
    }

    func matrix(aspect: Float) -> simd_float4x4 {
        // Coordinates are relative to the double-precision target, not the galactic origin.
        let eye = SIMD3<Float>(position - target)
        let f = SIMD3<Float>(forward), r = SIMD3<Float>(right), u = SIMD3<Float>(up)
        let view = simd_float4x4(columns: (
            SIMD4(r.x, u.x, -f.x, 0), SIMD4(r.y, u.y, -f.y, 0),
            SIMD4(r.z, u.z, -f.z, 0), SIMD4(-simd_dot(r, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
        let near: Float = 0.001, far: Float = 400000, scale: Float = 1 / tan(.pi / 6)
        let projection = simd_float4x4(columns: (
            SIMD4(scale / max(aspect, 0.01), 0, 0, 0), SIMD4(0, scale, 0, 0),
            SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)))
        return projection * view
    }
}

/// Reference point for distances and visibility: the Sun by default, or the star the camera last flew to.
/// `positionLy` is catalog ICRS light-years (like RenderStar.position), not scene coordinates.
struct FocusPoint: Equatable {
    var id: String
    var name: String
    var positionLy: SIMD3<Double>
    static let sun = FocusPoint(id: "sun", name: "Solen", positionLy: .zero)
    var isSun: Bool { id == FocusPoint.sun.id }
    /// "från Solen", "från <stjärna>".
    var fromText: String { String(localized: "från \(isSun ? String(localized: "Solen") : name)") }
    func distanceLy(to positionLy: SIMD3<Double>) -> Double { simd_distance(self.positionLy, positionLy) }
}

/// The Sun's absolute magnitude (V and G alike at this precision).
let sunAbsoluteMagnitude = 4.83
let lyPerParsec = 3.261563777
/// Naked-eye limit used by the homeworld-sky catalog layer.
let nakedEyeLimit = 6.5

/// m = M + 5 log10(d / 10 pc), like scripts/homeworlds.apparent_from (no extinction along the observer line).
func apparentMagnitude(absolute: Double, distanceLy: Double) -> Double {
    absolute + 5 * log10(max(distanceLy / lyPerParsec, 1e-6) / 10)
}

/// Extinction-free absolute magnitude M_G0 of a catalog star from its pipeline magnitude seen from the Sun
/// (apparent_mag_sun = M_G0 + 5 log10(d/10 pc)). The Sun itself uses its absolute magnitude.
func absoluteMagnitude(apparentFromSun: Double, distanceLy: Double, isSun: Bool) -> Double {
    isSun || distanceLy <= 0 ? sunAbsoluteMagnitude : apparentFromSun - 5 * log10(max(distanceLy / lyPerParsec, 1e-6) / 10)
}

/// Apparent magnitude from `focus`, or nil for the focus star itself (distance below 0.01 ly).
func apparentMagnitude(absolute: Double, positionLy: SIMD3<Double>, focus: FocusPoint) -> Double? {
    let distance = focus.distanceLy(to: positionLy)
    return distance < 0.01 ? nil : apparentMagnitude(absolute: absolute, distanceLy: distance)
}

/// "4,2 mag · synlig med blotta ögat" / "9,8 mag · inte synlig med blotta ögat".
func visibilityDescription(_ magnitude: Double) -> String {
    let value = magnitude.formatted(.number.precision(.fractionLength(1)))
    return magnitude <= nakedEyeLimit ? String(localized: "\(value) mag · synlig med blotta ögat") : String(localized: "\(value) mag · inte synlig med blotta ögat")
}

/// GPU focus for the brightness option: scene xyz, w = 1 when the focus is not the Sun.
func focusUniform(_ focus: FocusPoint) -> SIMD4<Float> {
    let p = focus.positionLy
    return focus.isSun ? .zero : SIMD4(Float(p.x), Float(p.z), Float(-p.y), 1)
}

func scenePosition(_ star: RenderStar) -> SIMD3<Double> {
    SIMD3(star.position.x, star.position.z, -star.position.y)
}
