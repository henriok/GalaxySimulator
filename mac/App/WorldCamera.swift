import SwiftUI
import simd

/// Orbit camera for the world views (system and planet). World units are star or planet radii.
struct WorldCamera: Equatable {
    var target = SIMD3<Double>(repeating: 0)
    var radius: Double = 60
    var yaw: Double = 0.4
    var pitch: Double = 0.45
    var minRadius: Double = 0.2
    var maxRadius: Double = 2000

    var position: SIMD3<Double> { target + radius * SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    var forward: SIMD3<Double> { simd_normalize(target - position) }
    var right: SIMD3<Double> { simd_normalize(simd_cross(forward, SIMD3(0, 1, 0))) }
    var up: SIMD3<Double> { simd_cross(right, forward) }
    static let fieldOfView = Double.pi / 4

    mutating func orbit(dx: Double, dy: Double) {
        yaw -= dx * 0.006
        pitch = min(1.52, max(-1.52, pitch + dy * 0.006))
    }
    mutating func pan(dx: Double, dy: Double) { target += (-right * dx + up * dy) * radius * 0.0015 }

    func view() -> simd_float4x4 {
        let eye = SIMD3<Float>(position), f = SIMD3<Float>(forward), r = SIMD3<Float>(right), u = SIMD3<Float>(up)
        return simd_float4x4(columns: (SIMD4(r.x, u.x, -f.x, 0), SIMD4(r.y, u.y, -f.y, 0), SIMD4(r.z, u.z, -f.z, 0),
                                       SIMD4(-simd_dot(r, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
    }
    func matrix(aspect: Float) -> simd_float4x4 { perspective(aspect: aspect, near: Float(radius) * 0.002, far: Float(radius) * 50 + 4000) * view() }

    /// Screen point (top-left origin) of a world position, nil when behind the camera.
    func project(_ point: SIMD3<Double>, size: CGSize) -> CGPoint? {
        let offset = point - position, z = simd_dot(offset, forward)
        guard z > 1e-6, size.height > 0 else { return nil }
        let scale = Double(size.height) / (2 * tan(Self.fieldOfView / 2))
        return CGPoint(x: Double(size.width) / 2 + simd_dot(offset, right) * scale / z,
                       y: Double(size.height) / 2 - simd_dot(offset, up) * scale / z)
    }
    /// Projected radius in points of a sphere at `point`.
    func projectedRadius(_ point: SIMD3<Double>, radius r: Double, size: CGSize) -> Double {
        let z = max(simd_dot(point - position, forward), 1e-6)
        return r * Double(size.height) / (2 * tan(Self.fieldOfView / 2)) / z
    }
    /// World-space ray through a screen point.
    func ray(_ point: CGPoint, size: CGSize) -> SIMD3<Double> {
        let t = tan(Self.fieldOfView / 2), aspect = Double(size.width / max(size.height, 1))
        let x = (Double(point.x) / Double(size.width) * 2 - 1) * t * aspect, y = (1 - Double(point.y) / Double(size.height) * 2) * t
        return simd_normalize(forward + right * x + up * y)
    }
}

func perspective(aspect: Float, near: Float, far: Float, fov: Float = .pi / 4) -> simd_float4x4 {
    let scale = 1 / tan(fov / 2)
    return simd_float4x4(columns: (SIMD4(scale / max(aspect, 0.01), 0, 0, 0), SIMD4(0, scale, 0, 0),
                                   SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)))
}

/// Distance along `ray` from `origin` to a sphere, or nil.
func raySphere(origin: SIMD3<Double>, ray: SIMD3<Double>, center: SIMD3<Double>, radius: Double) -> Double? {
    let oc = origin - center, b = simd_dot(oc, ray), c = simd_dot(oc, oc) - radius * radius
    let h = b * b - c
    guard h >= 0 else { return nil }
    let t = -b - sqrt(h)
    return t > 0 ? t : nil
}
