import SwiftUI
import MetalKit
import simd

private struct GPUStar { var high: SIMD4<Float>; var low: SIMD4<Float>; var info: SIMD4<UInt32> }
private struct Uniforms {
    var matrix: simd_float4x4
    var originHigh: SIMD4<Float>
    var originLow: SIMD4<Float>
    var viewport: SIMD4<Float>
    var filters: SIMD4<Float>
    var options: SIMD4<UInt32>
    /// x: visible catalogue layer mask (bit 0 = base catalogue, then the star packs).
    var layers: SIMD4<UInt32> = SIMD4(UInt32.max, 0, 0, 0)
}

@MainActor
final class StarMetalView: MTKView {
    var model: AppModel?
    private var dragged = false
    private var hoverTracking: NSTrackingArea?
    private var lastHoverCheck = Date.distantPast

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTracking = area
    }
    private func scenePoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: bounds.height - point.y)
    }
    private func hit(at point: CGPoint) -> SceneHit? {
        guard let model else { return nil }
        // Use the same layout for drawing and picking names, with labels taking priority.
        if let label = sceneLabels(model: model, size: bounds.size).first(where: { $0.rect.contains(point) }) { return label.hit }
        // The world-building layer wins over catalog stars at the same screen point.
        if let star = nearestKoinonStar(model.koinon, filter: model.koinonFilter, camera: model.camera, point: point, size: bounds.size) {
            return .koinon(star)
        }
        if let star = nearestSceneStar(stars: model.stars, filter: model.filter, camera: model.camera, point: point, size: bounds.size) {
            return .star(star)
        }
        return sceneNebula(nebulae: model.nebulae, filter: model.nebulaFilter, camera: model.camera, point: point, size: bounds.size)
            .map(SceneHit.nebula)
    }
    override func mouseMoved(with event: NSEvent) {
        let now = Date()
        guard now.timeIntervalSince(lastHoverCheck) >= 0.05 else { return }
        lastHoverCheck = now
        let point = scenePoint(event)
        model?.hover(hit(at: point), at: point)
    }
    override func mouseExited(with event: NSEvent) { model?.hover(nil) }
    override func resignFirstResponder() -> Bool { model?.hover(nil); return super.resignFirstResponder() }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { dragged = false; window?.makeFirstResponder(self); model?.hover(nil); model?.stopFlight() }
    override func mouseDragged(with event: NSEvent) {
        dragged = true
        model?.stopFlight()
        if event.modifierFlags.contains(.shift) { model?.camera.pan(dx: event.deltaX, dy: event.deltaY) }
        else { model?.camera.orbit(dx: event.deltaX, dy: event.deltaY) }
    }
    override func rightMouseDragged(with event: NSEvent) { model?.stopFlight(); model?.camera.pan(dx: event.deltaX, dy: event.deltaY) }
    override func scrollWheel(with event: NSEvent) {
        model?.stopFlight()
        model?.camera.zoom(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.08))
    }
    override func magnify(with event: NSEvent) { model?.stopFlight(); model?.camera.zoom(-event.magnification * 2) }
    override func mouseUp(with event: NSEvent) {
        guard !dragged, let model else { return }
        guard let hit = hit(at: scenePoint(event)) else { return }
        model.pick(hit)
        // Double-click any star: zoom into its system (generated on demand when it has no known planets).
        if event.clickCount == 2 {
            switch hit {
            case .star(let i): model.openSystem(renderIndex: i)
            case .koinon(let k): if model.koinon.indices.contains(k) { model.openSystem(koinon: model.koinon[k]) }
            case .nebula: break
            }
        }
    }
}

@MainActor
final class StarRenderer: NSObject, MTKViewDelegate {
    private let model: AppModel
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let nebulaLayer: NebulaLayer
    private var buffer: MTLBuffer?
    private var starCount = 0
    private var starGeneration = -1
    private var koinonBuffer: MTLBuffer?
    private var koinonCount = -1
    private var frames = 0
    private var lastTime = Date()

    init(view: StarMetalView, model: AppModel) throws {
        guard let device = view.device, let queue = device.makeCommandQueue() else {
            throw CatalogError.invalid("Metal-biblioteket kunde inte laddas.")
        }
        self.model = model; self.queue = queue
        // Stars.metal is compiled by Xcode into the app's default.metallib.
        guard let library = device.makeDefaultLibrary() else {
            throw CatalogError.invalid("Metal-biblioteket saknas i appen.")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "starVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "starFragment")
        descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        nebulaLayer = try NebulaLayer(device: device, library: library, pixelFormat: view.colorPixelFormat)
        super.init()
        model.gpuName = device.name
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard !model.stars.isEmpty else { return }
        if starCount != model.stars.count || starGeneration != model.starsGeneration {
            starGeneration = model.starsGeneration
            let gpu = model.stars.map { star -> GPUStar in
                let position = scenePosition(star), high = SIMD3<Float>(position)
                let low = SIMD3<Float>(position - SIMD3<Double>(high))
                return GPUStar(high: SIMD4(high, star.magnitude ?? .infinity), low: SIMD4(low, star.distance),
                               info: SIMD4(star.index, star.flags, star.rgba, star.extinction.bitPattern))
            }
            buffer = gpu.withUnsafeBytes { view.device?.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            starCount = gpu.count
        }
        guard let buffer, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let origin = model.camera.target, high = SIMD3<Float>(origin), low = SIMD3<Float>(origin - SIMD3<Double>(high))
        var uniforms = Uniforms(matrix: model.camera.matrix(aspect: Float(view.drawableSize.width / max(view.drawableSize.height, 1))),
                                originHigh: SIMD4(high, 0), originLow: SIMD4(low, 0),
                                viewport: SIMD4(Float(view.drawableSize.width), Float(view.drawableSize.height), Float(view.drawableSize.width / max(view.bounds.width, 1)), 0),
                                filters: SIMD4(model.filter.maxDistance, model.filter.maxMagnitude, model.filter.thinningUniform,
                                               Float(min(model.filter.homeworldCentres.count, thinningMaxCentres))),
                                options: SIMD4(model.filter.reliableOnly ? 1 : 0, UInt32(model.filter.names), model.filter.earthBrightness ? 1 : 0,
                                               model.selected.map { UInt32($0.index) } ?? UInt32.max),
                                layers: SIMD4(model.filter.layerMask, 0, 0, 0))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        var centres = thinningCentres(model.filter.homeworldCentres)
        encoder.setVertexBytes(&centres, length: MemoryLayout<SIMD4<Float>>.stride * thinningMaxCentres, index: 2)
        var focus = focusUniform(model.focusPoint)
        encoder.setVertexBytes(&focus, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: starCount)
        drawKoinon(encoder: encoder, device: view.device, uniforms: uniforms)
        // Separate layer: emission adds light, dark clouds absorb the stars drawn behind them.
        if let device = view.device {
            nebulaLayer.draw(encoder: encoder, device: device, model: model, drawable: view.drawableSize)
        }
        encoder.endEncoding()
        command.present(drawable); command.commit()
        frames += 1
        let elapsed = Date().timeIntervalSince(lastTime)
        if elapsed >= 1 {
            model.fps = Double(frames) / elapsed; frames = 0; lastTime = Date()
            // Opt-in profiling: GALAXY_LOG_FPS=1 prints one fps sample per second to stderr.
            if Self.logFPS { FileHandle.standardError.write(Data("fps \(Int(model.fps.rounded()))\n".utf8)) }
        }
    }
    /// Fictional Koinon stars through the same star pipeline, at the same strength as catalog stars.
    /// They ignore the catalog filters (distance, magnitude, names); real chart stars are already in the catalog buffer.
    private func drawKoinon(encoder: MTLRenderCommandEncoder, device: MTLDevice?, uniforms base: Uniforms) {
        guard model.koinonFilter.enabled, let device else { return }
        if koinonCount != model.koinon.count {
            let records = model.koinon.enumerated().filter { !$0.element.isReal }.map { index, star -> GPUStar in
                let position = star.scenePosition, high = SIMD3<Float>(position)
                let low = SIMD3<Float>(position - SIMD3<Double>(high))
                // Real apparent magnitude from the Sun, so "Jordsynlighet" dims them like catalog stars.
                // Filters are disabled below; ids live above the catalog index range.
                return GPUStar(high: SIMD4(high, Float(star.apparentMagFromSun ?? 0)), low: SIMD4(low, Float(star.distanceLy)),
                               info: SIMD4(Self.koinonID(index), 7, star.rgba, 0))
            }
            koinonBuffer = records.isEmpty ? nil : records.withUnsafeBytes {
                device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
            }
            koinonCount = model.koinon.count
        }
        guard let koinonBuffer else { return }
        var uniforms = base
        uniforms.filters = SIMD4(.infinity, .infinity, -1, 0)
        let selected = model.selectedKoinon.flatMap { star in model.koinon.firstIndex { $0.id == star.id } }
        uniforms.options = SIMD4(0, 0, base.options.z, selected.map(Self.koinonID) ?? UInt32.max)
        encoder.setVertexBuffer(koinonBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                               instanceCount: koinonBuffer.length / MemoryLayout<GPUStar>.stride)
    }
    private static func koinonID(_ index: Int) -> UInt32 { 0x8000_0000 + UInt32(index) }
    private static let logFPS = ProcessInfo.processInfo.environment["GALAXY_LOG_FPS"] == "1"
}

struct MetalScene: NSViewRepresentable {
    let model: AppModel
    /// Paused while the system, planet or surface view covers the galaxy.
    var active = true
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> StarMetalView {
        let view = StarMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.model = model; view.colorPixelFormat = .bgra8Unorm_srgb
        view.clearColor = MTLClearColor(red: Double(sceneBackground.x), green: Double(sceneBackground.y), blue: Double(sceneBackground.z), alpha: 1)
        view.preferredFramesPerSecond = 60
        do { let renderer = try StarRenderer(view: view, model: model); context.coordinator.renderer = renderer; view.delegate = renderer }
        catch { model.error = error.localizedDescription }
        return view
    }
    func updateNSView(_ view: StarMetalView, context: Context) { view.isPaused = !active }
    @MainActor final class Coordinator { var renderer: StarRenderer? }
}
