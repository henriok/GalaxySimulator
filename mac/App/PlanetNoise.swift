import Foundation
import simd

/// Deterministic 3D value noise and fBm for procedural terrain (CPU side; no textures).
struct TerrainNoise: Sendable {
    let seed: UInt32
    init(seed: Int) { self.seed = UInt32(truncatingIfNeeded: seed &* 2_654_435_761) }

    private func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: x) &* 0x8DA6_B343 ^ UInt32(bitPattern: y) &* 0xD816_3841 ^ UInt32(bitPattern: z) &* 0xCB1A_B31F ^ seed
        h = (h ^ (h >> 13)) &* 0x5BD1_E995
        h ^= h >> 15
        return Float(h & 0xFFFFFF) / Float(0xFFFFFF) * 2 - 1
    }

    /// Smooth value noise in [-1, 1].
    func value(_ p: SIMD3<Float>) -> Float {
        let i = floor(p), f = p - i
        let u = f * f * (SIMD3<Float>(repeating: 3) - 2 * f)
        let x = Int32(i.x), y = Int32(i.y), z = Int32(i.z)
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        let c00 = mix(hash(x, y, z), hash(x + 1, y, z), u.x), c10 = mix(hash(x, y + 1, z), hash(x + 1, y + 1, z), u.x)
        let c01 = mix(hash(x, y, z + 1), hash(x + 1, y, z + 1), u.x), c11 = mix(hash(x, y + 1, z + 1), hash(x + 1, y + 1, z + 1), u.x)
        return mix(mix(c00, c10, u.y), mix(c01, c11, u.y), u.z)
    }

    /// Fractal sum of `octaves` value-noise layers, roughly in [-1, 1].
    func fbm(_ p: SIMD3<Float>, octaves: Int = 5) -> Float {
        var sum: Float = 0, amplitude: Float = 0.5, frequency: Float = 1, norm: Float = 0
        for _ in 0..<octaves {
            sum += value(p * frequency) * amplitude
            norm += amplitude; amplitude *= 0.5; frequency *= 2.03
        }
        return sum / norm
    }

    /// Ridged noise in [0, 1]: sharp crests for mountain ranges.
    func ridge(_ p: SIMD3<Float>, octaves: Int = 4) -> Float {
        var sum: Float = 0, amplitude: Float = 0.5, frequency: Float = 1, norm: Float = 0
        for _ in 0..<octaves {
            let n = 1 - abs(value(p * frequency))
            sum += n * n * amplitude
            norm += amplitude; amplitude *= 0.5; frequency *= 2.1
        }
        return sum / norm
    }
}

/// Unit vector for a planetocentric latitude/longitude in degrees. +Y is north, longitude 0 on +Z, east towards +X.
func unitVector(latDeg: Double, lonDeg: Double) -> SIMD3<Float> {
    let lat = latDeg * .pi / 180, lon = lonDeg * .pi / 180
    return SIMD3(Float(cos(lat) * sin(lon)), Float(sin(lat)), Float(cos(lat) * cos(lon)))
}

/// Latitude and longitude (degrees) of a unit vector, inverse of unitVector.
func latLon(_ v: SIMD3<Float>) -> (lat: Double, lon: Double) {
    let n = simd_normalize(v)
    return (Double(asin(max(-1, min(1, n.y)))) * 180 / .pi, Double(atan2(n.x, n.z)) * 180 / .pi)
}

/// Great-circle angle (radians) between two unit vectors.
func angleBetween(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { acos(max(-1, min(1, simd_dot(a, b)))) }
