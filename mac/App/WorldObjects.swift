import MetalKit
import simd

/// Orientation of a planet's body frame in the view's world frame (y up = orbit normal).
/// Local +Y is the rotation pole; the tilt (+angle about z, PlanetKit's convention) leans it towards -X, the spin turns about it.
func planetBodyRotation(_ planet: Planet, days: Double) -> simd_float4x4 {
    let tilt = Float((planet.axialTiltDeg ?? 0) * .pi / 180)
    let spin = Float(spinAngle(rotationHours: planet.rotationHours, days: days))
    return rotation(axis: SIMD3(0, 0, 1), angle: tilt) * rotation(axis: SIMD3(0, 1, 0), angle: spin)
}

/// Builds and caches planet meshes off the main thread.
@MainActor
final class PlanetMeshCache {
    private var meshes: [String: GPUMesh] = [:]
    private var pending: Set<String> = []
    let sphere: GPUMesh
    let lowSphere: GPUMesh
    private let device: MTLDevice

    init(device: MTLDevice) {
        self.device = device
        sphere = makeGPUMesh(buildPlanetMesh(terrain: nil, subdivisions: 5, relief: 0), device: device)!
        lowSphere = makeGPUMesh(buildPlanetMesh(terrain: nil, subdivisions: 3, relief: 0), device: device)!
    }

    /// Terrain mesh for a planet with a surface at the given detail, or nil while it is being built.
    func terrain(_ planet: Planet, systemID: String, detail: Int) -> GPUMesh? {
        guard let surface = planet.surface else { return nil }
        let key = "\(systemID)/\(planet.id)/\(detail)"
        if let mesh = meshes[key] { return mesh }
        guard !pending.contains(key) else { return nil }
        pending.insert(key)
        let device = self.device
        // Relief is exaggerated (about 8x for Jorden) so ranges read in 3D but stay schematic.
        let relief: Float = surface.hasOcean ? 0.012 : 0.02
        // Utility priority: the render loop on the main thread must win over background mesh builds.
        Task.detached(priority: .utility) {
            let mesh = buildPlanetMesh(terrain: TerrainModel(surface), subdivisions: detail, relief: relief)
            let vertices = mesh.vertices, indices = mesh.indices
            await MainActor.run {
                if let gpu = makeGPUMesh(PlanetMesh(vertices: vertices, indices: indices), device: device) { self.meshes[key] = gpu }
                self.pending.remove(key)
            }
        }
        return nil
    }
}

/// Shading inputs for one planet body, from its description.
func planetObject(_ planet: Planet, model: simd_float4x4, spin: simd_float4x4, center: SIMD3<Float>, radius: Float,
                  seed: Float, hasTerrainMesh: Bool) -> ObjectUniforms {
    var o = ObjectUniforms()
    o.model = model; o.spin = spin
    o.center = SIMD4(center, radius)
    o.params.z = seed
    if let bands = planet.bands {
        let colors = bands.colors.map { color3($0, SIMD3(repeating: 0.7)) }
        o.color0 = SIMD4(colors.first ?? SIMD3(repeating: 0.8), 1)
        o.color1 = SIMD4(colors.count > 1 ? colors[1] : colors[0], 0)
        o.color2 = SIMD4(colors.count > 2 ? colors[2] : colors[0], 0)
        o.params.x = Float(bands.count); o.params.y = bands.turbulence
        if let storm = bands.storms.first {
            o.storm = SIMD4(unitVector(latDeg: storm.lat, lonDeg: storm.lon), Float(storm.sizeDeg * .pi / 180))
            o.stormColor = SIMD4(color3(storm.color, SIMD3(0.7, 0.3, 0.2)), 0)
        }
    } else if hasTerrainMesh {
        o.color0.w = 0
        o.color1 = vec4(planet.atmosphere?.cloudColor, SIMD3(repeating: 1), planet.atmosphere?.cloudCover ?? 0)
    } else {
        let base = planet.surface.map { color3($0.palette.high, SIMD3(repeating: 0.6)) * 0.8 + color3($0.palette.low, SIMD3(repeating: 0.4)) * 0.2 }
        o.color0 = SIMD4(base ?? color3(planet.atmosphere?.color, SIMD3(repeating: 0.6)), 2)
        o.color1 = vec4(planet.atmosphere?.cloudColor, SIMD3(repeating: 1), planet.atmosphere?.cloudCover ?? 0)
    }
    return o
}
