import Foundation
import simd

/// Height and colour of a described surface at any direction on the unit sphere.
/// Height is dimensionless: 0 is sea level, about +1 the highest ranges, -1 the deepest ocean.
struct TerrainModel: Sendable {
    struct Blob: Sendable { let center: SIMD3<Float>; let radius: Float; let elevation: Float }
    struct Segment: Sendable { let a: SIMD3<Float>; let b: SIMD3<Float>; let width: Float; let height: Float }
    struct Biome: Sendable { let center: SIMD3<Float>; let radius: Float; let kind: String }
    let surface: Surface
    let noise: TerrainNoise
    let blobs: [Blob]
    let segments: [Segment]
    let biomes: [Biome]
    let hasContinents: Bool

    init(_ surface: Surface) {
        self.surface = surface
        noise = TerrainNoise(seed: surface.seed)
        blobs = surface.continents.flatMap { continent in
            continent.blobs.map { Blob(center: unitVector(latDeg: $0[0], lonDeg: $0[1]), radius: Float($0[2] * .pi / 180),
                                       elevation: Float(continent.elevation)) }
        }
        segments = surface.ranges.flatMap { range in
            zip(range.points, range.points.dropFirst()).map { a, b in
                Segment(a: unitVector(latDeg: a[0], lonDeg: a[1]), b: unitVector(latDeg: b[0], lonDeg: b[1]),
                        width: Float(range.widthDeg * .pi / 180), height: Float(range.height))
            }
        }
        biomes = surface.regions.map { Biome(center: unitVector(latDeg: $0.lat, lonDeg: $0.lon), radius: Float($0.extentDeg * .pi / 180), kind: $0.biome) }
        hasContinents = !surface.continents.isEmpty && surface.hasOcean
    }

    /// Angular distance from p to the great-circle segment a-b.
    private func segmentDistance(_ p: SIMD3<Float>, _ s: Segment) -> Float {
        let normal = simd_cross(s.a, s.b)
        let length = simd_length(normal)
        guard length > 1e-6 else { return angleBetween(p, s.a) }
        let n = normal / length
        let projected = p - n * simd_dot(p, n)
        if simd_length(projected) > 1e-6 {
            let q = simd_normalize(projected)
            // Inside the arc when q lies between a and b.
            if simd_dot(simd_cross(s.a, q), n) >= 0 && simd_dot(simd_cross(q, s.b), n) >= 0 {
                return asin(min(1, abs(simd_dot(p, n))))
            }
        }
        return min(angleBetween(p, s.a), angleBetween(p, s.b))
    }

    /// Continent mask in [0, 1]: smooth union of blobs with a noisy coastline.
    func landMask(_ p: SIMD3<Float>) -> (mask: Float, elevation: Float) {
        var mask: Float = 0, elevation: Float = 0
        let wobble = noise.fbm(p * 3.1 + 7.3, octaves: 4) * 0.55
        var carve: Float = 0
        for blob in blobs {
            let d = angleBetween(p, blob.center) / blob.radius
            let m = 1 - smoothstepF(0.55, 1.15, d + wobble * 0.5)
            // Negative elevations on ocean worlds are inland seas cut out of the land.
            if blob.elevation < 0 { carve = max(carve, m) } else if m > mask { mask = m; elevation = blob.elevation }
        }
        return (mask * (1 - carve), elevation)
    }

    func height(_ direction: SIMD3<Float>) -> Float {
        let p = simd_normalize(direction)
        let roughness = Float(surface.roughness)
        var h: Float
        if hasContinents {
            let (mask, elevation) = landMask(p)
            // Ocean floor around -0.6, shelves near coasts, land rising inland.
            h = -0.6 + mask * (0.62 + elevation * 0.35) + noise.fbm(p * 6, octaves: 5) * 0.18 * roughness
            h += mask * noise.fbm(p * 14 + 3, octaves: 4) * 0.12 * roughness
        } else {
            // Dry worlds: blobs are highlands or basins, plus broad noise.
            h = noise.fbm(p * 2.5, octaves: 6) * 0.5 * roughness
            for blob in blobs {
                let d = angleBetween(p, blob.center) / blob.radius
                h += blob.elevation * (1 - smoothstepF(0.4, 1.1, d + noise.fbm(p * 4, octaves: 3) * 0.3))
            }
        }
        for segment in segments {
            let d = segmentDistance(p, segment) / segment.width
            guard d < 1.6 else { continue }
            let falloff = 1 - smoothstepF(0, 1.4, d)
            let crest = 0.55 + 0.45 * noise.ridge(p * 22, octaves: 4)
            h += segment.height * falloff * (segment.height > 0 ? crest : 1)
        }
        if let craters = surface.craters, craters > 0 { h += craterField(p) * Float(craters) }
        return h
    }

    /// Cheap crater field: cells on a cube lattice with a rim and a bowl.
    private func craterField(_ p: SIMD3<Float>) -> Float {
        var total: Float = 0
        for (scale, depth) in [(Float(5), Float(0.25)), (11, 0.12), (23, 0.06)] {
            let q = p * scale, cell = floor(q)
            var best: Float = 9, radius: Float = 0.3
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                let c = cell + SIMD3(Float(dx), Float(dy), Float(dz))
                let jitter = SIMD3(noise.value(c * 1.7), noise.value(c * 2.3 + 5), noise.value(c * 3.1 + 9)) * 0.5 + 0.5
                let d = simd_length(q - (c + jitter))
                if d < best { best = d; radius = 0.18 + 0.2 * (noise.value(c + 11) * 0.5 + 0.5) }
            }}}
            let t = best / radius
            if t < 1.3 { total += depth * (t < 1 ? (t * t - 1) * 0.8 : (1.3 - t) / 0.3 * 0.25) }
        }
        return total
    }

    /// The biome region (if any) covering p, with its weight.
    func biome(_ p: SIMD3<Float>) -> (kind: String, weight: Float)? {
        var best: (String, Float)?
        let wobble = noise.fbm(p * 5 + 21, octaves: 3) * 0.4
        for biome in biomes {
            let w = 1 - smoothstepF(0.5, 1.1, angleBetween(p, biome.center) / biome.radius + wobble)
            if w > (best?.1 ?? 0) { best = (biome.kind, w) }
        }
        return best
    }
}

func smoothstepF(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

func color3(_ values: [Float]?, _ fallback: SIMD3<Float>) -> SIMD3<Float> {
    guard let values, values.count == 3 else { return fallback }
    return SIMD3(values[0], values[1], values[2])
}
