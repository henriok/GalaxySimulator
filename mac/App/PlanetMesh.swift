import Foundation
import simd

/// One vertex of a planet mesh. position.w = height, normal.w = 1 on water (specular), color.w = ice/snow amount.
struct PlanetVertex: Sendable { var position: SIMD4<Float>; var normal: SIMD4<Float>; var color: SIMD4<Float> }

struct PlanetMesh: Sendable {
    var vertices: [PlanetVertex]
    var indices: [UInt32]
}

extension TerrainModel {
    /// Surface colour at a direction with a known height (linear RGB), plus the water flag and ice amount.
    func color(_ p: SIMD3<Float>, height h: Float) -> (rgb: SIMD3<Float>, water: Bool, ice: Float) {
        let palette = surface.palette
        let lat = abs(asin(max(-1, min(1, p.y)))) * 180 / .pi
        let jitter = noise.fbm(p * 9 + 40, octaves: 3)
        var ice: Float = 0
        if let caps = surface.iceCaps {
            ice = smoothstepF(Float(caps.lat) - 4, Float(caps.lat) + 3, lat + jitter * 8)
        }
        if surface.hasOcean && h < Float(surface.seaLevel) {
            let deep = color3(palette.oceanDeep, SIMD3(0.02, 0.06, 0.2)), shallow = color3(palette.oceanShallow, SIMD3(0.05, 0.25, 0.45))
            let depth = smoothstepF(-0.02, -0.45, h)
            var rgb = simd_mix(shallow, deep, SIMD3(repeating: depth))
            // Sea ice: a little narrower than the land caps.
            let seaIce = surface.iceCaps.map { smoothstepF(Float($0.lat) + 2, Float($0.lat) + 8, lat + jitter * 6) } ?? 0
            if seaIce > 0 { rgb = simd_mix(rgb, color3(surface.iceCaps?.color, SIMD3(repeating: 0.95)) * 0.9, SIMD3(repeating: seaIce)) }
            return (rgb, seaIce < 0.5, seaIce)
        }
        let low = color3(palette.low, SIMD3(0.3, 0.4, 0.2)), high = color3(palette.high, SIMD3(0.5, 0.45, 0.35))
        let land = max(0, h - Float(surface.seaLevel))
        var rgb = simd_mix(low, high, SIMD3(repeating: smoothstepF(0.05, 0.55, land + jitter * 0.08)))
        if surface.hasOcean {
            // Climate by latitude: green temperate, drier subtropics, pale tundra.
            let sub = 1 - smoothstepF(8, 18, abs(lat - 25))
            rgb = simd_mix(rgb, SIMD3(0.55, 0.47, 0.3), SIMD3(repeating: sub * 0.35))
            rgb = simd_mix(rgb, SIMD3(0.45, 0.45, 0.38), SIMD3(repeating: smoothstepF(58, 70, lat)))
            // Beaches.
            rgb = simd_mix(rgb, SIMD3(0.62, 0.56, 0.4), SIMD3(repeating: 1 - smoothstepF(0.0, 0.025, land)))
        }
        if let (kind, weight) = biome(p) {
            let tint: SIMD3<Float> = switch kind {
            case "desert": SIMD3(0.72, 0.56, 0.33) * (0.9 + 0.15 * jitter)
            case "forest": SIMD3(0.07, 0.24, 0.06)
            case "boreal": SIMD3(0.1, 0.2, 0.11)
            case "tundra": SIMD3(0.42, 0.42, 0.36)
            case "grassland": SIMD3(0.4, 0.45, 0.2)
            default: SIMD3(0.9, 0.92, 0.95)
            }
            rgb = simd_mix(rgb, tint, SIMD3(repeating: weight * (kind == "desert" ? 0.9 : 0.75) * (1 - smoothstepF(0.35, 0.7, land))))
        }
        // Bare rock and snow on high ground; the snow line drops towards the poles.
        rgb = simd_mix(rgb, high * 0.85, SIMD3(repeating: smoothstepF(0.45, 0.75, land)))
        if surface.hasOcean {
            let snowLine = 0.85 - lat / 90 * 0.6
            ice = max(ice, smoothstepF(snowLine, snowLine + 0.12, land + jitter * 0.05))
        }
        rgb = simd_mix(rgb, color3(surface.iceCaps?.color, SIMD3(repeating: 0.95)), SIMD3(repeating: ice))
        return (rgb, false, ice)
    }
}

/// Icosphere with `subdivisions` levels, displaced by the terrain (or smooth when `terrain` is nil).
/// `relief` is the displacement of height 1 as a fraction of the radius (exaggerated for visibility).
func buildPlanetMesh(terrain: TerrainModel?, subdivisions: Int, relief: Float, baseColor: SIMD3<Float> = SIMD3(repeating: 0.7)) -> PlanetMesh {
    let (directions, indices) = icosphere(subdivisions: subdivisions)
    var heights = [Float](repeating: 0, count: directions.count)
    if let terrain {
        // Per-vertex height evaluation dominates; split across cores.
        heights = parallelMap(directions.count) { terrain.height(directions[$0]) }
    }
    let sea = Float(terrain?.surface.seaLevel ?? -2)
    let hasOcean = terrain?.surface.hasOcean ?? false
    func radius(_ h: Float) -> Float { 1 + max(h, hasOcean ? sea : -10) * relief }
    let positions = directions.indices.map { directions[$0] * radius(heights[$0]) }
    // Smooth vertex normals from the displaced triangles.
    var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
    for t in stride(from: 0, to: indices.count, by: 3) {
        let a = Int(indices[t]), b = Int(indices[t + 1]), c = Int(indices[t + 2])
        let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
        normals[a] += n; normals[b] += n; normals[c] += n
    }
    let finalPositions = positions, finalNormals = normals, finalHeights = heights
    let vertices = parallelMap(positions.count) { i -> PlanetVertex in
        let d = directions[i]
        var rgb = baseColor, water = false, ice: Float = 0
        if let terrain { (rgb, water, ice) = terrain.color(d, height: finalHeights[i]) }
        let n = simd_length(finalNormals[i]) > 0 ? simd_normalize(finalNormals[i]) : d
        return PlanetVertex(position: SIMD4(finalPositions[i], finalHeights[i]), normal: SIMD4(water ? d : n, water ? 1 : 0),
                            color: SIMD4(rgb, ice))
    }
    return PlanetMesh(vertices: vertices, indices: indices)
}

/// Unit icosphere: shared vertices, counter-clockwise outward triangles.
func icosphere(subdivisions: Int) -> ([SIMD3<Float>], [UInt32]) {
    let t: Float = (1 + sqrt(5)) / 2
    var vertices: [SIMD3<Float>] = [
        [-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t],
        [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1],
    ].map { simd_normalize($0) }
    var faces: [UInt32] = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
                           3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
    for _ in 0..<subdivisions {
        var cache: [UInt64: UInt32] = [:]
        cache.reserveCapacity(faces.count)
        func midpoint(_ a: UInt32, _ b: UInt32) -> UInt32 {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let index = cache[key] { return index }
            vertices.append(simd_normalize(vertices[Int(a)] + vertices[Int(b)]))
            let index = UInt32(vertices.count - 1)
            cache[key] = index
            return index
        }
        var next: [UInt32] = []
        next.reserveCapacity(faces.count * 4)
        for i in stride(from: 0, to: faces.count, by: 3) {
            let a = faces[i], b = faces[i + 1], c = faces[i + 2]
            let ab = midpoint(a, b), bc = midpoint(b, c), ca = midpoint(c, a)
            next += [a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]
        }
        faces = next
    }
    return (vertices, faces)
}

/// Pointer box for disjoint parallel writes in parallelMap.
private struct WriteBuffer<T>: @unchecked Sendable { let base: UnsafeMutablePointer<T> }

/// Evaluates `transform` for 0..<count across all cores; results keep their order.
func parallelMap<T: Sendable>(_ count: Int, _ transform: @Sendable (Int) -> T) -> [T] {
    guard count > 0 else { return [] }
    let buffer = UnsafeMutablePointer<T>.allocate(capacity: count)
    defer { buffer.deinitialize(count: count); buffer.deallocate() }
    let box = WriteBuffer(base: buffer), chunks = min(count, 32)
    DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
        for i in (count * chunk / chunks)..<(count * (chunk + 1) / chunks) { (box.base + i).initialize(to: transform(i)) }
    }
    return Array(UnsafeBufferPointer(start: buffer, count: count))
}
