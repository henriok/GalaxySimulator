import Foundation
import simd

struct SceneFilter {
    var maxDistance: Float = 70000
    var maxMagnitude: Float = 25
    var reliableOnly = true
    var names = 0
    var earthBrightness = false

    func includes(_ star: RenderStar) -> Bool {
        star.distance <= maxDistance && (star.magnitude ?? .infinity) <= maxMagnitude
            && (!reliableOnly || star.reliableDistance)
            && (names == 0 || (names == 1 ? star.labelable : star.commonName))
    }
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

func scenePosition(_ star: RenderStar) -> SIMD3<Double> {
    SIMD3(star.position.x, star.position.z, -star.position.y)
}
