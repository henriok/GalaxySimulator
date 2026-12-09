import MetalKit
import simd

/// Renderer for the system, planet and surface views. The galaxy keeps its own StarRenderer.
@MainActor
final class WorldRenderer: NSObject, MTKViewDelegate {
    let model: AppModel
    let world: WorldState
    let queue: MTLCommandQueue
    let pipelines: WorldPipelines
    let meshes: PlanetMeshCache
    var ringBuffer: MTLBuffer?
    var skyBuffer: MTLBuffer?
    var skyCount = 0
    private var skyStarSource = -1
    private var startTime = Date()

    init(view: MTKView, model: AppModel, world: WorldState) throws {
        guard let device = view.device, let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
            throw CatalogError.invalid("Metal-biblioteket kunde inte laddas.")
        }
        self.model = model; self.world = world; self.queue = queue
        pipelines = try WorldPipelines(device: device, library: library, pixelFormat: view.colorPixelFormat, depthFormat: view.depthStencilPixelFormat)
        meshes = PlanetMeshCache(device: device)
        let ring = ringMesh()
        ringBuffer = ring.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Naked-eye-ish catalog stars as ICRS directions from the system's star (the Sun: the origin).
    private func updateSkyStars(device: MTLDevice, systemStar: Int?) {
        let source = systemStar ?? 0
        guard skyStarSource != source || skyBuffer == nil, !model.stars.isEmpty else { return }
        skyStarSource = source
        let origin = model.stars.indices.contains(source) ? model.stars[source].position : .zero
        let originDistance = model.stars.indices.contains(source) ? Double(model.stars[source].distance) : 0
        var records: [SkyStarRecord] = []
        records.reserveCapacity(12_000)
        for star in model.stars where Int(star.index) != source {
            guard let fromSun = star.magnitude else { continue }
            let offset = star.position - origin
            let distance = simd_length(offset)
            guard distance > 1e-3 else { continue }
            var magnitude = Double(fromSun)
            if originDistance > 0.01 {
                let absolute = absoluteMagnitude(apparentFromSun: Double(fromSun), distanceLy: Double(star.distance), isSun: star.isSun)
                    - Double(star.extinction)
                magnitude = apparentMagnitude(absolute: absolute, distanceLy: distance)
            }
            guard magnitude <= 7.0 else { continue }
            let rgba = star.rgba
            let color = SIMD3<Float>(Float(rgba & 255), Float((rgba >> 8) & 255), Float((rgba >> 16) & 255)) / 255
            records.append(SkyStarRecord(direction: SIMD4(SIMD3<Float>(offset / distance), Float(magnitude)),
                                         color: SIMD4(color * color, 1)))
        }
        skyCount = records.count
        skyBuffer = records.isEmpty ? nil : records.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    func draw(in view: MTKView) {
        world.tick()
        guard let device = view.device, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let system = world.system(world.displayed.systemID)
        updateSkyStars(device: device, systemStar: system?.star.renderIndex)
        let frame = WorldFrame(encoder: encoder, size: view.bounds.size, scale: Float(view.drawableSize.width / max(view.bounds.width, 1)),
                               time: Float(Date().timeIntervalSince(startTime)))
        encoder.setFrontFacing(.counterClockwise)
        if let system {
            switch world.displayed {
            case .system: drawSystem(frame, system: system)
            case .planet(_, let id):
                if let planet = system.planets.first(where: { $0.id == id }) { drawPlanet(frame, system: system, planet: planet) }
            case .surface(_, let id):
                if let planet = system.planets.first(where: { $0.id == id }) { drawSurface(frame, system: system, planet: planet) }
            case .galaxy: break
            }
        }
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    /// ICRS -> system-view world frame: the orbit plane is the ecliptic for Solsystemet (generated systems use the same).
    /// World +Y is the ecliptic north pole; world +X the vernal equinox; world -Z = ecliptic longitude 90°.
    static let eclipticFrame: simd_float4x4 = {
        let e = Float(23.4393 * .pi / 180)
        // ICRS (x, y, z) -> ecliptic (x, y', z'), then ecliptic -> world (x, z', -y').
        let toEcliptic = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, cos(e), sin(e)), SIMD3(0, -sin(e), cos(e))])
        let toWorld = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0)])
        let m = toWorld * toEcliptic
        return simd_float4x4(columns: (SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), SIMD4(0, 0, 0, 1)))
    }()

    func worldUniforms(_ f: WorldFrame, camera: WorldCamera, light: SIMD3<Float>, lightRadius: Float, star: StarSystem.Star,
                       ambient: Float, exposure: Float) -> WorldUniforms {
        WorldUniforms(viewProjection: camera.matrix(aspect: Float(f.size.width / max(f.size.height, 1))),
                      cameraPosition: SIMD4(SIMD3<Float>(camera.position), f.time),
                      lightPosition: SIMD4(light, lightRadius),
                      lightColor: SIMD4(color3(star.color, SIMD3(1, 0.95, 0.88)) * 1.25, ambient),
                      viewport: SIMD4(Float(f.size.width) * f.scale, Float(f.size.height) * f.scale, f.scale, exposure))
    }

    // MARK: System view

    func drawSystem(_ f: WorldFrame, system: StarSystem) {
        let camera = world.camera
        drawSpaceBackdrop(f, camera: camera, frame: Self.eclipticFrame, exposure: 1)
        var uniforms = worldUniforms(f, camera: camera, light: .zero, lightRadius: 1, star: system.star, ambient: 0.025, exposure: 1)
        setWorld(f, &uniforms)
        // Orbits.
        f.encoder.setRenderPipelineState(pipelines.line)
        f.encoder.setDepthStencilState(pipelines.depthRead)
        for planet in system.planets {
            var points: [SIMD4<Float>] = (0...160).map { i in
                let p = orbitPoint(planet, innermost: system.innermostAu, fraction: Double(i) / 160)
                return SIMD4(SIMD3<Float>(p), 1)
            }
            let selected = planet.id == world.selectedPlanet || planet.id == world.hoveredPlanet
            var color = selected ? SIMD4<Float>(1, 0.85, 0.4, 0.9) : SIMD4<Float>(0.45, 0.65, 1, 0.35)
            f.encoder.setVertexBytes(&points, length: MemoryLayout<SIMD4<Float>>.stride * points.count, index: 0)
            f.encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            f.encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: points.count)
        }
        f.encoder.setDepthStencilState(pipelines.depthOn)
        f.encoder.setCullMode(.back)
        // The star.
        var star = ObjectUniforms()
        star.model = scaling(1); star.center = SIMD4(0, 0, 0, 1)
        star.color0 = SIMD4(color3(system.star.color, SIMD3(1, 0.93, 0.8)) * 1.3, 3)
        star.params.w = 1.6
        drawMesh(f, meshes.sphere, object: &star, pipeline: pipelines.planet)
        // Planets with their tilt, spin, rings and moons.
        for planet in system.planets {
            let center = SIMD3<Float>(schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days))
            let radius = Float(SchematicScale.planetRadius(earthRadii: planet.radiusEarth))
            drawBody(f, planet: planet, systemID: system.id, center: center, radius: radius, detail: 5, uniforms: &uniforms, moons: true)
        }
        f.encoder.setCullMode(.none)
        drawGlows(f, [GlowInstance(center: SIMD4(0, 0, 0, 4.2), color: SIMD4(color3(system.star.color, SIMD3(1, 0.9, 0.7)), 0.9))], camera: camera)
    }

    func orbitPoint(_ planet: Planet, innermost: Double, fraction: Double) -> SIMD3<Double> {
        let days = fraction * planet.periodDays - (planet.meanAnomalyDeg ?? 0) / 360 * planet.periodDays
        return schematicPlanetPosition(planet, innermost: innermost, days: days)
    }
}
