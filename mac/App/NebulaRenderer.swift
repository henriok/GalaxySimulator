import MetalKit
import simd

struct GPUNebula {
    var high: SIMD4<Float>
    var low: SIMD4<Float>
    var radii: SIMD4<Float>
    var rotation: SIMD4<Float>
    var params: SIMD4<Float>
}

struct NebulaUniforms {
    var matrix: simd_float4x4
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var forward: SIMD4<Float>
    var originHigh: SIMD4<Float>
    var originLow: SIMD4<Float>
    var camera: SIMD4<Float>
    var viewport: SIMD4<Float>
}

/// Deterministic orientation from the catalog seed, so each nebula keeps its look across launches.
func nebulaRotation(seed: UInt32) -> simd_quatf {
    var state = seed == 0 ? 0x9E3779B9 : seed
    func next() -> Float {
        state ^= state << 13; state ^= state >> 17; state ^= state << 5
        return Float(state) / Float(UInt32.max)
    }
    // Uniform random rotation (Shoemake).
    let u1 = next(), u2 = next() * 2 * .pi, u3 = next() * 2 * .pi
    let a = sqrt(1 - u1), b = sqrt(u1)
    return simd_quatf(vector: SIMD4(a * sin(u2), a * cos(u2), b * sin(u3), b * cos(u3))).normalized
}

func gpuNebula(_ nebula: Nebula, selected: Bool, lightCount: Int = 0) -> GPUNebula {
    let position = nebula.scenePosition, high = SIMD3<Float>(position)
    let low = SIMD3<Float>(position - SIMD3<Double>(high))
    let radii = SIMD3<Float>(nebula.radii)
    return GPUNebula(high: SIMD4(high, Float(nebula.boundingRadius)), low: SIMD4(low, Float(nebula.type.index)),
                     radii: SIMD4(radii, nebula.shell ? 1 : 0), rotation: nebulaRotation(seed: nebula.seed).vector,
                     params: SIMD4(Float(nebula.seed % 100_000), selected ? 1 : 0, Float(lightCount), 0))
}

/// One illuminating star, position relative to the nebula center in scene light-years.
struct NebulaLight: Equatable {
    var position: SIMD4<Float>
    var color: SIMD4<Float>
}
let nebulaMaxLights = 4

/// The brightest real stars in and around each irregular nebula, ranked by the flux they deliver
/// to the cloud center. Intensity 1 corresponds to absolute magnitude -2 (a typical B star).
/// Shells (PN, SNR) and dark clouds are not lit. Computed once per catalog: stars too faint to pass the score
/// threshold anywhere are skipped, and the rest look up only the nebulae in their grid cell (millions of pack
/// stars × hundreds of nebulae would otherwise stall the main thread for minutes).
func nebulaLights(nebulae: [Nebula], stars: [RenderStar]) -> [[NebulaLight]] {
    var result = Array(repeating: [NebulaLight](), count: nebulae.count)
    let targets = nebulae.indices.filter { !nebulae[$0].shell && nebulae[$0].type != .dark }
    guard !targets.isEmpty else { return result }
    let centers = targets.map { nebulae[$0].scenePosition }
    let reach = targets.map { max(nebulae[$0].boundingRadius * 2.5, 5) }
    let softening = targets.map { max(nebulae[$0].boundingRadius * 0.35, 0.3) }
    let minScore = 0.005
    // score <= intensity = 10^(-0.4 (M + 2)), so stars fainter than this absolute magnitude never count.
    let faintest = -2 - 2.5 * log10(minScore)
    // Uniform grid over the targets' reach boxes.
    let cell = 50.0
    func key(_ p: SIMD3<Double>) -> SIMD3<Int32> { SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down))) }
    var grid: [SIMD3<Int32>: [Int]] = [:]
    for t in targets.indices {
        let lo = key(centers[t] - SIMD3(repeating: reach[t])), hi = key(centers[t] + SIMD3(repeating: reach[t]))
        for x in lo.x...hi.x { for y in lo.y...hi.y { for z in lo.z...hi.z { grid[SIMD3(x, y, z), default: []].append(t) } } }
    }
    var candidates = Array(repeating: [(score: Double, light: NebulaLight)](), count: targets.count)
    for star in stars where !star.isSun {
        guard let magnitude = star.magnitude, star.distance > 0 else { continue }
        let absolute = Double(magnitude) - 5 * log10(Double(star.distance) / 3.26156 / 10)
        guard absolute < faintest else { continue }
        let position = scenePosition(star)
        guard let nearby = grid[key(position)] else { continue }
        for t in nearby {
            let delta = position - centers[t]
            let squared = simd_length_squared(delta)
            guard squared < reach[t] * reach[t] else { continue }
            let intensity = min(pow(10, -0.4 * (absolute + 2)), 4)
            let score = intensity / (1 + squared / (softening[t] * softening[t]))
            guard score > minScore else { continue }
            let srgb = SIMD3<Float>(Float(star.rgba & 255), Float((star.rgba >> 8) & 255), Float((star.rgba >> 16) & 255)) / 255
            let linear = SIMD3<Float>(pow(srgb.x, 2.2), pow(srgb.y, 2.2), pow(srgb.z, 2.2))
            candidates[t].append((score, NebulaLight(position: SIMD4(SIMD3<Float>(delta), 0), color: SIMD4(linear, Float(intensity)))))
        }
    }
    for t in targets.indices {
        result[targets[t]] = candidates[t].sorted { $0.score > $1.score }.prefix(nebulaMaxLights).map(\.light)
    }
    return result
}

/// Scene clear colour (linear; the drawable is sRGB). Dark clouds fade towards it instead of pure black.
let sceneBackground = SIMD3<Float>(0.003, 0.005, 0.012)

func nebulaUniforms(camera: OrbitCamera, drawable: CGSize, brightness: Float) -> NebulaUniforms {
    let origin = camera.target, high = SIMD3<Float>(origin), low = SIMD3<Float>(origin - SIMD3<Double>(high))
    let aspect = Float(drawable.width / max(drawable.height, 1)), tanHalf = tan(Float.pi / 6)
    return NebulaUniforms(matrix: camera.matrix(aspect: aspect),
                          right: SIMD4(SIMD3<Float>(camera.right), aspect * tanHalf), up: SIMD4(SIMD3<Float>(camera.up), tanHalf),
                          forward: SIMD4(SIMD3<Float>(camera.forward), sceneBackground.x), originHigh: SIMD4(high, 0), originLow: SIMD4(low, 0),
                          camera: SIMD4(SIMD3<Float>(camera.position - camera.target), brightness),
                          viewport: SIMD4(Float(drawable.width), Float(drawable.height), sceneBackground.y, sceneBackground.z))
}

/// Premultiplied blending: emission adds light (alpha 0), dark clouds absorb (alpha > 0).
func makeNebulaPipeline(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "nebulaVertex")
    descriptor.fragmentFunction = library.makeFunction(name: "nebulaFragment")
    descriptor.colorAttachments[0].pixelFormat = pixelFormat
    descriptor.colorAttachments[0].isBlendingEnabled = true
    descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
    descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .zero
    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .one
    return try device.makeRenderPipelineState(descriptor: descriptor)
}

/// Visible nebulae sorted far to near, so nearer dark clouds absorb light from farther emission.
/// Culls volumes outside the view frustum and those whose projected radius is below `minPixels`
/// (the catalogue reaches ~6800 ly, so most distant PNe are sub-pixel from the solar neighbourhood).
/// The selected nebula is always kept.
func visibleNebulae(_ nebulae: [Nebula], filter: NebulaFilter, camera: OrbitCamera,
                    drawable: CGSize = .zero, selectedID: String? = nil, minPixels: Double = 0.75) -> [Int] {
    let eye = camera.position, forward = camera.forward, right = camera.right, up = camera.up
    let tanHalf = tan(Double.pi / 6), aspect = drawable.height > 0 ? Double(drawable.width / drawable.height) : 1
    let pixelsPerRadian = drawable.height > 0 ? Double(drawable.height) / (2 * tanHalf) : 0
    // Side-plane normals of the symmetric frustum (pointing inward).
    let planes = [simd_normalize(forward * aspect * tanHalf + right), simd_normalize(forward * aspect * tanHalf - right),
                  simd_normalize(forward * tanHalf + up), simd_normalize(forward * tanHalf - up)]
    func visible(_ nebula: Nebula) -> Bool {
        guard filter.includes(nebula) else { return false }
        if nebula.id == selectedID || pixelsPerRadian == 0 { return true }
        let offset = nebula.scenePosition - eye, radius = nebula.boundingRadius * 1.05
        let distance = simd_length(offset)
        if distance <= radius * 1.2 { return true }
        if simd_dot(offset, forward) < -radius { return false }
        for plane in planes where simd_dot(offset, plane) < -radius { return false }
        return radius / distance * pixelsPerRadian >= minPixels
    }
    let distances = nebulae.map { simd_distance($0.scenePosition, eye) }
    return nebulae.indices.filter { visible(nebulae[$0]) }.sorted { distances[$0] > distances[$1] }
}

@MainActor
final class NebulaLayer {
    private let pipeline: MTLRenderPipelineState
    private var buffer: MTLBuffer?
    private var lightBuffer: MTLBuffer?
    private var lights: [[NebulaLight]] = []
    private var lightStarCount = -1
    private var signature: [Int] = []
    private var selectedID: String?
    /// Nebulae drawn in the last frame after culling.
    private(set) var drawnCount = 0

    init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) throws {
        pipeline = try makeNebulaPipeline(device: device, library: library, pixelFormat: pixelFormat)
    }

    func draw(encoder: MTLRenderCommandEncoder, device: MTLDevice, model: AppModel, drawable: CGSize) {
        let order = visibleNebulae(model.nebulae, filter: model.nebulaFilter, camera: model.camera,
                                   drawable: drawable, selectedID: model.selectedNebula?.id)
        drawnCount = order.count
        guard !order.isEmpty else { return }
        if lightStarCount != model.stars.count || lights.count != model.nebulae.count {
            lights = nebulaLights(nebulae: model.nebulae, stars: model.stars)
            lightStarCount = model.stars.count; signature = []
        }
        let selected = model.selectedNebula?.id
        if order != signature || selected != selectedID || buffer == nil {
            let records = order.map { gpuNebula(model.nebulae[$0], selected: model.nebulae[$0].id == selected, lightCount: lights[$0].count) }
            buffer = records.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            let empty = NebulaLight(position: .zero, color: .zero)
            let packed = order.flatMap { lights[$0] + Array(repeating: empty, count: nebulaMaxLights - lights[$0].count) }
            lightBuffer = packed.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            signature = order; selectedID = selected
        }
        guard let buffer, let lightBuffer else { return }
        var uniforms = nebulaUniforms(camera: model.camera, drawable: drawable, brightness: model.nebulaFilter.brightness)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentBuffer(lightBuffer, offset: 0, index: 2)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: order.count)
    }
}
