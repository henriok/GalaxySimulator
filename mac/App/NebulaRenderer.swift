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

func gpuNebula(_ nebula: Nebula, selected: Bool) -> GPUNebula {
    let position = nebula.scenePosition, high = SIMD3<Float>(position)
    let low = SIMD3<Float>(position - SIMD3<Double>(high))
    let radii = SIMD3<Float>(nebula.radii)
    return GPUNebula(high: SIMD4(high, Float(nebula.boundingRadius)), low: SIMD4(low, Float(nebula.type.index)),
                     radii: SIMD4(radii, nebula.shell ? 1 : 0), rotation: nebulaRotation(seed: nebula.seed).vector,
                     params: SIMD4(Float(nebula.seed % 100_000), selected ? 1 : 0, 0, 0))
}

func nebulaUniforms(camera: OrbitCamera, drawable: CGSize, brightness: Float) -> NebulaUniforms {
    let origin = camera.target, high = SIMD3<Float>(origin), low = SIMD3<Float>(origin - SIMD3<Double>(high))
    let aspect = Float(drawable.width / max(drawable.height, 1)), tanHalf = tan(Float.pi / 6)
    return NebulaUniforms(matrix: camera.matrix(aspect: aspect),
                          right: SIMD4(SIMD3<Float>(camera.right), aspect * tanHalf), up: SIMD4(SIMD3<Float>(camera.up), tanHalf),
                          forward: SIMD4(SIMD3<Float>(camera.forward), 0), originHigh: SIMD4(high, 0), originLow: SIMD4(low, 0),
                          camera: SIMD4(SIMD3<Float>(camera.position - camera.target), brightness),
                          viewport: SIMD4(Float(drawable.width), Float(drawable.height), 0, 0))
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
func visibleNebulae(_ nebulae: [Nebula], filter: NebulaFilter, camera: OrbitCamera) -> [Int] {
    let eye = camera.position
    return nebulae.indices.filter { filter.includes(nebulae[$0]) }
        .sorted { simd_distance(nebulae[$0].scenePosition, eye) > simd_distance(nebulae[$1].scenePosition, eye) }
}

@MainActor
final class NebulaLayer {
    private let pipeline: MTLRenderPipelineState
    private var buffer: MTLBuffer?
    private var signature: [Int] = []
    private var selectedID: String?

    init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) throws {
        pipeline = try makeNebulaPipeline(device: device, library: library, pixelFormat: pixelFormat)
    }

    func draw(encoder: MTLRenderCommandEncoder, device: MTLDevice, model: AppModel, drawable: CGSize) {
        let order = visibleNebulae(model.nebulae, filter: model.nebulaFilter, camera: model.camera)
        guard !order.isEmpty else { return }
        let selected = model.selectedNebula?.id
        if order != signature || selected != selectedID || buffer == nil {
            let records = order.map { gpuNebula(model.nebulae[$0], selected: model.nebulae[$0].id == selected) }
            buffer = records.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            signature = order; selectedID = selected
        }
        guard let buffer else { return }
        var uniforms = nebulaUniforms(camera: model.camera, drawable: drawable, brightness: model.nebulaFilter.brightness)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<NebulaUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: order.count)
    }
}
