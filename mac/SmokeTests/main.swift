import Foundation
import Metal
import simd

func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CatalogError.invalid(message) }
}

struct SmokeStar { var high: SIMD4<Float>; var low: SIMD4<Float>; var info: SIMD4<UInt32> }
struct SmokeUniforms {
    var matrix: simd_float4x4
    var originHigh: SIMD4<Float>
    var originLow: SIMD4<Float>
    var viewport: SIMD4<Float>
    var filters: SIMD4<Float>
    var options: SIMD4<UInt32>
}

do {
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    let catalog = try Catalog(directory: root.appendingPathComponent("mac/Catalog"))
    var camera = OrbitCamera()
    let center = try { () -> CGPoint in
        guard let point = camera.project(camera.target, size: CGSize(width: 512, height: 512)) else {
            throw CatalogError.invalid("Camera target is not projected")
        }
        return point
    }()
    try require(abs(center.x - 256) < 0.001 && abs(center.y - 256) < 0.001, "Camera target must project to center")
    camera.zoom(-1000)
    try require(camera.radius == 0.05, "Zoom lower bound")
    camera.zoom(1000)
    try require(camera.radius == 150000, "Zoom upper bound")
    camera = OrbitCamera()
    let size = CGSize(width: 512, height: 512)
    let named = try catalog.stars.filter(\.labelable).compactMap { try catalog.metadata(at: Int($0.index)) }
    let sun = try catalog.metadata(at: Int(catalog.stars.first { $0.isSun }!.index))!
    let labels = sceneLabels(stars: catalog.stars, namedStars: named, selectedIndex: sun.index, enabled: false,
                             filter: SceneFilter(), camera: camera, size: size)
    try require(labels.count == 1 && labels[0].index == sun.index, "Selected label remains visible with names disabled")
    let labelPoint = CGPoint(x: labels[0].rect.midX, y: labels[0].rect.midY)
    try require(labels.first { $0.rect.contains(labelPoint) }?.index == sun.index, "Label hit region matches rendered layout")
    try require(sceneLabels(stars: catalog.stars, namedStars: named, selectedIndex: nil, enabled: false,
                            filter: SceneFilter(), camera: camera, size: size).isEmpty, "Hidden names must not have hit regions")
    try require(nearestSceneStar(stars: catalog.stars, filter: SceneFilter(), camera: camera, point: center, size: size) == sun.index,
                "Point picking selects the centered Sun")
    var excluded = SceneFilter(); excluded.maxMagnitude = -100
    try require(nearestSceneStar(stars: catalog.stars, filter: excluded, camera: camera, point: center, size: size) == nil,
                "Filtered stars must not be selectable")
    let device = try { () -> MTLDevice in
        guard let device = MTLCreateSystemDefaultDevice() else { throw CatalogError.invalid("Metal unavailable") }
        return device
    }()
    // Load the same precompiled shader library the app uses.
    let library = try device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[2]))
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "starVertex")
    descriptor.fragmentFunction = library.makeFunction(name: "starFragment")
    descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
    descriptor.colorAttachments[0].isBlendingEnabled = true
    descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
    descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
    let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: false)
    textureDescriptor.usage = [.renderTarget]
    textureDescriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: textureDescriptor), let queue = device.makeCommandQueue() else {
        throw CatalogError.invalid("Cannot allocate Metal smoke-test resources")
    }
    let gpu = catalog.stars.map { star -> SmokeStar in
        let position = scenePosition(star), high = SIMD3<Float>(position)
        return SmokeStar(high: SIMD4(high, star.magnitude ?? .infinity),
                         low: SIMD4(SIMD3<Float>(position - SIMD3<Double>(high)), star.distance),
                         info: SIMD4(star.index, star.flags, star.rgba, 0))
    }
    guard let buffer = gpu.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else {
        throw CatalogError.invalid("Cannot allocate star buffer")
    }
    try require(MemoryLayout<SmokeStar>.stride == 48, "GPU record alignment")
    try require(MemoryLayout<SmokeUniforms>.stride == 144, "GPU uniform alignment")
    func render(maxMagnitude: Float) throws -> Int {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw CatalogError.invalid("Cannot create smoke render pass")
        }
        var uniforms = SmokeUniforms(matrix: camera.matrix(aspect: 1), originHigh: .zero, originLow: .zero,
                                     viewport: SIMD4(512, 512, 1, 0), filters: SIMD4(70000, maxMagnitude, 0, 0), options: SIMD4(1, 0, 0, .max))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SmokeUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: gpu.count)
        encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
        if let error = command.error { throw error }
        var pixels = [UInt8](repeating: 0, count: 512 * 512 * 4)
        texture.getBytes(&pixels, bytesPerRow: 512 * 4, from: MTLRegionMake2D(0, 0, 512, 512), mipmapLevel: 0)
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 0 || pixels[$0 + 1] > 0 || pixels[$0 + 2] > 0 }.count
    }
    let lit = try render(maxMagnitude: 25)
    let dark = try render(maxMagnitude: -100)
    try require(lit > 100, "Expected rendered stars, got \(lit) lit pixels")
    try require(dark == 0, "GPU magnitude filter failed")
    for nameMode in 0...2 {
        for reliable in [false, true] {
            var filter = SceneFilter()
            filter.maxDistance = 100
            filter.maxMagnitude = 10
            filter.names = nameMode; filter.reliableOnly = reliable
            let actual = catalog.stars.filter { filter.includes($0) }.count
            let reference = [[2045, 2030], [342, 327], [67, 52]][nameMode][reliable ? 1 : 0]
            try require(actual == reference, "Filter count differs from SQLite reference")
            print("Filter names=\(nameMode), reliable=\(reliable): \(actual)")
        }
    }
    print("PASS: \(device.name), \(lit) lit pixels, \(dark) pixels after exclusion; camera and ABI checks passed")
} catch {
    print("FAIL: \(error.localizedDescription)")
    exit(1)
}
