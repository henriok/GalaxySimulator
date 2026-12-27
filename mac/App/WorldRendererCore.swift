import MetalKit
import os
import PlanetCore
import PlanetRender
import simd

/// Opt-in per-frame evidence; no file IO or GPU waits during normal rendering.
@MainActor
final class FrameProbe {
    private let path = UserDefaults.standard.string(forKey: "GSFrameProbe")
    private var samples: [[String: Any]] = []
    private var first = 0.0
    private var last = 0.0
    private var finished = false
    private var stages: [String: Double] = [:]
    private static var preparation: [String: Double] = [:]
    static func recordPreparation(_ name: String, since start: Double) {
        guard UserDefaults.standard.string(forKey: "GSFrameProbe") != nil else { return }
        preparation[name] = (CACurrentMediaTime() - start) * 1000
    }
    func stage(_ name: String, since start: Double) {
        guard path != nil, !finished, start > 0 else { return }
        stages[name] = (CACurrentMediaTime() - start) * 1000
    }

    private struct GPUEvent: Sendable {
        var gpuMS = 0.0
        var completed = false
        var presented = 0.0
        var presentationReported = false
    }
    private let events = OSAllocatedUnfairLock(initialState: [Double: GPUEvent]())

    func begin() -> Double { path == nil || finished ? 0 : CACurrentMediaTime() }

    /// Callbacks only touch locked values; never wait for the GPU on the main thread.
    func track(_ drawable: CAMetalDrawable, command: MTLCommandBuffer, start: Double) {
        guard path != nil, !finished, start > 0 else { return }
        let events = events
        command.addCompletedHandler { command in
            events.withLock { values in
                var event = values[start] ?? GPUEvent()
                event.gpuMS = max(0, command.gpuEndTime - command.gpuStartTime) * 1000
                event.completed = true
                values[start] = event
            }
        }
        drawable.addPresentedHandler { drawable in
            events.withLock { values in
                var event = values[start] ?? GPUEvent()
                event.presented = drawable.presentedTime
                event.presentationReported = true
                values[start] = event
            }
        }
    }
    func end(_ start: Double, view: String) {
        guard let path, !finished, start > 0 else { return }
        let end = CACurrentMediaTime()
        if first == 0 { first = start }
        samples.append(["start": start, "view": view, "elapsed_ms": (start - first) * 1000,
                        "cpu_ms": (end - start) * 1000,
                        "gap_ms": last == 0 ? 0 : (start - last) * 1000, "stages_ms": stages,
                        "preparation_ms": Self.preparation])
        Self.preparation.removeAll(keepingCapacity: true)
        stages.removeAll(keepingCapacity: true)
        last = start
        guard end - first >= 8 else { return }
        finished = true
        let captured = events.withLock { $0 }
        var previousPresentation = 0.0
        for index in samples.indices {
            guard let start = samples[index]["start"] as? Double, let event = captured[start] else { continue }
            samples[index]["gpu_ms"] = event.gpuMS
            samples[index]["gpu_completed"] = event.completed
            samples[index]["presentation_reported"] = event.presentationReported
            samples[index]["presented"] = event.presented > 0
            if event.presented > 0 {
                samples[index]["presentation_latency_ms"] = (event.presented - start) * 1000
                samples[index]["presentation_gap_ms"] = previousPresentation == 0 ? 0 : (event.presented - previousPresentation) * 1000
                previousPresentation = event.presented
            }
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch { NSLog("Frame probe failed: %@", String(describing: error)) }
    }
}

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
    private var skyStarSource = ""
    var nebulaBuffer: MTLBuffer?
    var nebulaCount = 0
    private var nebulaFilterKey: NebulaFilter?
    private var startTime = Date()
    var planetKit: PlanetKitBridge?
    var blackHoles: BlackHoleBridge?
    var starSurface: StarSurfaceBridge?
    var closeUps: CloseUpBridge?
    let skyCube = SkyCubeCache()
    /// Orbit line points of the displayed system (see `drawSystem`).
    var orbitCache: (id: String, points: [[SIMD4<Float>]]) = ("", [])
    /// Belt particles of the displayed system (PlanetKit's BeltParticles), built once per system.
    var beltCache: (id: String, belts: [(buffer: MTLBuffer, count: Int, composition: AsteroidBelt.Composition)]) = ("", [])

    init(view: MTKView, model: AppModel, world: WorldState) throws {
        guard let device = view.device, let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
            throw CatalogError.invalid("Metal-biblioteket kunde inte laddas.")
        }
        self.model = model; self.world = world; self.queue = queue
        let preparationStart = CACurrentMediaTime()
        pipelines = try WorldPipelines(device: device, library: library, pixelFormat: view.colorPixelFormat, depthFormat: view.depthStencilPixelFormat)
        meshes = PlanetMeshCache(device: device)
        let ring = ringMesh()
        ringBuffer = ring.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        super.init()
        planetKit = PlanetKitBridge(device: device, view: view)
        blackHoles = BlackHoleBridge(device: device, view: view)
        starSurface = StarSurfaceBridge(device: device, view: view)
        closeUps = CloseUpBridge(device: device, view: view)
        FrameProbe.recordPreparation("world_renderer", since: preparationStart)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    // Opt-in profiling: GALAXY_LOG_FPS=1 prints frames per second and the longest frame gap once a second.
    static let logFPS = ProcessInfo.processInfo.environment["GALAXY_LOG_FPS"] == "1"
    private var fpsWindow = (start: Date(), last: Date(), frames: 0, worst: 0.0)
    private func logFrame() {
        guard Self.logFPS else { return }
        let now = Date()
        fpsWindow.worst = max(fpsWindow.worst, now.timeIntervalSince(fpsWindow.last))
        fpsWindow.last = now; fpsWindow.frames += 1
        let elapsed = now.timeIntervalSince(fpsWindow.start)
        guard elapsed >= 1 else { return }
        let shown = presentStats.withLock { stats -> String in
            return "shown \(stats.count) worst \(Int(stats.worst * 1000)) ms dropped \(stats.dropped) gpu \(Int(stats.gpuWorst * 1000)) ms"
        }
        FileHandle.standardError.write(Data("world fps \(Int((Double(fpsWindow.frames) / elapsed).rounded())) worst \(Int(fpsWindow.worst * 1000)) ms · \(shown)\n".utf8))
        fpsWindow = (now, now, 0, 0)
    }

    /// Frames that actually reached the screen (presentedTime), which can differ from draw callbacks.
    private struct PresentStats: Sendable { var last = 0.0, count = 0, dropped = 0, worst = 0.0, gpuWorst = 0.0 }
    private let presentStats = OSAllocatedUnfairLock(initialState: PresentStats())
    private func trackPresentation(_ drawable: CAMetalDrawable, command: MTLCommandBuffer) {
        let stats = presentStats
        drawable.addPresentedHandler { d in
            let t = d.presentedTime
            stats.withLock { s in
                if t == 0 { s.dropped += 1; return }
                if s.last > 0 { s.worst = max(s.worst, t - s.last) }
                s.last = t; s.count += 1
            }
        }
        command.addCompletedHandler { c in
            let gpu = c.gpuEndTime - c.gpuStartTime
            stats.withLock { $0.gpuWorst = max($0.gpuWorst, gpu) }
        }
    }

    /// Catalog stars (the Sun included) as ICRS directions and magnitudes from the displayed system's position.
    private func updateSkyStars(device: MTLDevice, system: StarSystem) {
        // Rebuilt when the system changes or star packs (stars and nebulae) are loaded or removed.
        let source = "\(system.id)#\(model.starsGeneration)"
        guard skyStarSource != source || skyBuffer == nil, !model.stars.isEmpty else { return }
        skyStarSource = source
        let stars = skyStars(model.stars, originLy: system.originLy)
        world.sky = stars
        world.skyNebulae = skyNebulae(model.nebulae, originLy: system.originLy) { _ in true }
        world.skyGalacticCentre = galacticDirections(originLy: system.originLy).centre
        let records = stars.map { star in
            SkyStarRecord(direction: SIMD4(SIMD3<Float>(star.direction), Float(star.magnitude)), color: SIMD4(star.color, 1))
        }
        skyCount = records.count
        skyBuffer = records.isEmpty ? nil : records.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        updateNebulaSprites(device: device)
    }

    /// Billboards for the background nebulae, rebuilt when the system or the nebula filter changes.
    func updateNebulaSprites(device: MTLDevice) {
        var filter = model.nebulaFilter
        if !world.showSkyNebulae { filter.enabled = false }
        nebulaFilterKey = filter
        let sprites: [SkyNebulaSprite] = world.skyNebulae.compactMap { item in
            let nebula = model.nebulae[item.index]
            guard filter.includes(nebula) else { return nil }
            let radii = nebula.radii
            let aspect = Float(max(radii.min() / max(radii.max(), 1e-6), 0.35))
            let strength: Float = nebula.type == .dark ? 0.7 : 0.5
            return SkyNebulaSprite(direction: SIMD4(SIMD3<Float>(item.direction), Float(item.angularRadius)),
                                   color: SIMD4(skyNebulaColor(nebula.type), strength),
                                   shape: SIMD4(Float(nebula.seed % 10_000), Float(nebula.type.index), aspect,
                                                Float(nebula.seed % 628) / 100))
        }
        nebulaCount = sprites.count
        nebulaBuffer = sprites.isEmpty ? nil : sprites.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    private let frameProbe = FrameProbe()
    private var governor = QualityGovernor()
    private var performanceLevel: WorldLevel?
    private var performanceStart = CACurrentMediaTime()
    private var performanceFrames = 0
    private var performanceCPU = 0.0
    private var performanceGPU = 0.0
    private func updatePerformance(start: Double) {
        if performanceLevel != world.displayed {
            performanceLevel = world.displayed
            performanceStart = start; performanceFrames = 0; performanceCPU = 0; performanceGPU = 0
            governor = QualityGovernor(); world.renderQualityLevel = 1
            return
        }
        performanceCPU += (CACurrentMediaTime() - start) * 1000
        performanceFrames += 1
        let elapsed = start - performanceStart
        guard elapsed >= 1 else { return }
        let stats = presentStats.withLock { value -> PresentStats in
            defer { value = PresentStats(last: value.last) }
            return value
        }
        performanceGPU = stats.gpuWorst * 1000
        world.renderCPUMS = performanceCPU / Double(max(performanceFrames, 1))
        world.renderGPUMS = performanceGPU
        world.renderPresentedFPS = Double(stats.count) / elapsed
        world.renderFPS = activeRendererFPS
        if UserDefaults.standard.string(forKey: "GSFrameProbe") != nil {
            FileHandle.standardError.write(Data("performance PK \(world.renderFPS) presented \(world.renderPresentedFPS) CPU \(world.renderCPUMS) GPU \(world.renderGPUMS)\n".utf8))
        }
        world.renderQualityLevel = governor.sample(milliseconds: max(world.renderCPUMS, performanceGPU), enabled: world.automaticQuality)
        performanceStart = start; performanceFrames = 0; performanceCPU = 0; performanceGPU = 0
    }
    private var activeRendererFPS: Double {
        guard let system = world.currentSystem else { return 0 }
        switch world.displayed {
        case .planet, .surface: return planetKit?.fps ?? 0
        case .system: return system.blackHole == nil ? world.renderPresentedFPS : blackHoles?.fps ?? 0
        case .star: return system.closeUp != .surface || world.showNebulaGas ? closeUps?.fps ?? 0 : starSurface?.fps ?? 0
        case .galaxy: return 0
        }
    }
    func draw(in view: MTKView) {
        let performanceFrameStart = CACurrentMediaTime()
        defer { updatePerformance(start: performanceFrameStart) }
        let probeStart = frameProbe.begin()
        defer { frameProbe.end(probeStart, view: String(describing: world.displayed)) }
        world.tick()
        logFrame()
        guard let device = view.device, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }
        frameProbe.track(drawable, command: command, start: probeStart)
        trackPresentation(drawable, command: command)
        let quality: PlanetRender.RenderQuality = world.renderQualityLevel == 0 ? .battery : .balanced
        planetKit?.quality = quality; blackHoles?.quality = quality
        starSurface?.quality = quality; closeUps?.quality = quality
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let system = world.system(world.displayed.systemID)
        if let system { updateSkyStars(device: device, system: system) }
        frameProbe.stage("sky_ready", since: probeStart)
        var filter = model.nebulaFilter
        if !world.showSkyNebulae { filter.enabled = false }
        if filter != nebulaFilterKey { updateNebulaSprites(device: device) }
        let frame = WorldFrame(encoder: encoder, size: view.bounds.size, scale: Float(view.drawableSize.width / max(view.bounds.width, 1)),
                               time: Float(Date().timeIntervalSince(startTime)))
        encoder.setFrontFacing(.counterClockwise)
        if let system {
            switch world.displayed {
            case .system:
                if let info = system.blackHole, let blackHoles {
                    encoder.endEncoding()
                    let sky = bakeBlackHoleSky(view: view, command: command, system: system)
                    if blackHoles.encode(view, command: command, pass: pass, system: system, info: info, camera: world.camera,
                                         days: world.days, showDisk: world.showAccretionDisk, showCompanion: world.showCompanion,
                                         sky: sky) {
                        publishBlackHoleSkyProjection(frame, bridge: blackHoles, drawableSize: view.drawableSize)
                        command.present(drawable)
                        command.commit()
                        return
                    }
                    world.skyProjection = nil
                    // Fallback: a fresh encoder for the schematic system.
                    pass.colorAttachments[0].loadAction = .clear
                    guard let retry = command.makeRenderCommandEncoder(descriptor: pass) else { return }
                    retry.setFrontFacing(.counterClockwise)
                    drawSystem(WorldFrame(encoder: retry, size: frame.size, scale: frame.scale, time: frame.time), system: system)
                    retry.endEncoding()
                    command.present(drawable)
                    command.commit()
                    return
                }
                drawSystem(frame, system: system)
                frameProbe.stage("system_encoded", since: probeStart)
            case .planet(_, let id):
                guard let planet = system.planets.first(where: { $0.id == id }) else { break }
                if PlanetKitBridge.handles(planet), let planetKit,
                   drawPlanetKit(frame, view: view, command: command, pass: pass, bridge: planetKit, system: system, planet: planet) {
                    command.present(drawable)
                    command.commit()
                    return
                }
                drawPlanet(frame, system: system, planet: planet)
            case .surface(_, let id):
                guard let planet = system.planets.first(where: { $0.id == id }) else { break }
                if PlanetKitBridge.handles(planet), let planetKit,
                   drawPlanetKitSurface(frame, view: view, command: command, pass: pass, bridge: planetKit, system: system, planet: planet) {
                    command.present(drawable)
                    command.commit()
                    return
                }
                drawSurface(frame, system: system, planet: planet)
            case .star:
                // PlanetKit's close-up star fills the frame (corona to the edges); no app sky behind it.
                world.skyProjection = nil
                // Neutron stars, close pairs, young disks and nebula gas have their own PlanetKit close-ups.
                // Either way the frame's encoder ends here; the PlanetKit renderers encode their own passes.
                encoder.endEncoding()
                let gas = world.showNebulaGas && system.nebulaShell != nil
                if system.closeUp != .surface || gas, let closeUps,
                   closeUps.encode(view, command: command, pass: pass, system: system, camera: world.camera,
                                   paused: world.paused, gas: gas) {
                    world.receivedPulse = closeUps.receivedPulse
                } else if let starSurface {
                    // On failure the ended pass has already cleared the frame to black.
                    _ = starSurface.encode(view, command: command, pass: pass, system: system, camera: world.camera,
                                           variabilityTime: world.variabilityTime, paused: world.paused,
                                           realistic: world.realisticStar)
                }
                command.present(drawable)
                command.commit()
                return
            case .galaxy: break
            }
        }
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    static var eclipticFrame: simd_float4x4 { worldEclipticFrame }

    func worldUniforms(_ f: WorldFrame, camera: WorldCamera, light: SIMD3<Float>, lightRadius: Float, lightColor: SIMD3<Float>,
                       ambient: Float, exposure: Float) -> WorldUniforms {
        WorldUniforms(viewProjection: camera.matrix(aspect: Float(f.size.width / max(f.size.height, 1))),
                      cameraPosition: SIMD4(SIMD3<Float>(camera.position), f.time),
                      lightPosition: SIMD4(light, lightRadius),
                      lightColor: SIMD4(lightColor * 1.25, ambient),
                      viewport: SIMD4(Float(f.size.width) * f.scale, Float(f.size.height) * f.scale, f.scale, exposure))
    }

    /// Schematic star radius in the system view (world units), see `SchematicScale.starRadius`.
    static func schematicStarRadius(_ star: StarSystem.Star) -> Float {
        Float(SchematicScale.starRadius(radiusSolar: star.radiusSolar))
    }

    // MARK: System view

    func drawSystem(_ f: WorldFrame, system: StarSystem) {
        let camera = world.camera
        drawSpaceBackdrop(f, camera: camera, frame: Self.eclipticFrame, exposure: 1)
        // Variable star (PlanetKit 0.13): size, colour and the planets' light follow its cycle.
        let state = world.starState(system)
        let variable = system.variability
        let hasCompanion = variable?.hasCompanion == true && state != nil
        // Eclipses with a drawn companion come from the occultation, not from dimming the disc.
        let light = Float(hasCompanion ? 1 : state?.luminosity ?? 1)
        let teff = system.star.teffK + (state?.temperatureOffsetK ?? 0)
        // Planets are lit by the physical blackbody; the star itself is shown in PlanetKit's display colour.
        let starColor = blackbodyColor(teffK: teff), starTint = starDisplayColor(teffK: teff)
        var uniforms = worldUniforms(f, camera: camera, light: .zero, lightRadius: 1, lightColor: starColor * light, ambient: 0.025, exposure: 1)
        setWorld(f, &uniforms)
        let innermost = system.innermostAu
        if world.showHabitableZone { drawHabitableZone(f, system: system) }
        // Orbits: they only depend on the system, so the line points are built once per system.
        f.encoder.setRenderPipelineState(pipelines.line)
        f.encoder.setDepthStencilState(pipelines.depthRead)
        if orbitCache.id != system.id {
            orbitCache = (system.id, system.planets.map { planet in
                (0...160).map { i in SIMD4(SIMD3<Float>(orbitPoint(planet, innermost: innermost, fraction: Double(i) / 160)), 1) }
            })
        }
        for (index, planet) in system.planets.enumerated() where world.showOrbits && index < orbitCache.points.count {
            var points = orbitCache.points[index]
            let selected = planet.id == world.selectedPlanet || planet.id == world.hoveredPlanet
            var color = selected ? SIMD4<Float>(1, 0.85, 0.4, 0.9) : SIMD4<Float>(0.45, 0.65, 1, 0.35)
            f.encoder.setVertexBytes(&points, length: MemoryLayout<SIMD4<Float>>.stride * points.count, index: 0)
            f.encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            f.encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: points.count)
        }
        f.encoder.setDepthStencilState(pipelines.depthOn)
        f.encoder.setCullMode(.back)
        // The star: display colour, schematic size by radius (pulsating stars swell and shrink).
        let starRadius = Self.schematicStarRadius(system.star) * Float(state?.radius ?? 1)
        var star = ObjectUniforms()
        star.model = scaling(starRadius); star.center = SIMD4(0, 0, 0, starRadius)
        let surface = state.map { Float(pow($0.luminosity / ($0.radius * $0.radius), 0.5)) } ?? 1
        star.color0 = SIMD4(starTint * 1.3 * (hasCompanion ? 1 : surface), 3)
        star.params.w = 1.6
        drawMesh(f, meshes.sphere, object: &star, pipeline: pipelines.planet)
        // Eclipsing companion (Algol B …): a cooler second star on its orbit, in the ecliptic, covering the primary.
        var companion: (center: SIMD3<Float>, radius: Float, color: SIMD3<Float>)?
        if hasCompanion, let variable, let state, let offset = variable.companionOffset(phase: state.companionPhase) {
            // PlanetKit's frame looks along +z at phase 0; the app's default camera sits on +z too.
            let center = SIMD3<Float>(offset) * starRadius
            let radius = Float(variable.companionRadiusRatio) * starRadius
            let color = starDisplayColor(teffK: variable.companionTemperatureK)
                * Float(pow(variable.companionTemperatureK / system.star.teffK, 2))
            var body = ObjectUniforms()
            body.model = translation(center) * scaling(radius); body.center = SIMD4(center, radius)
            body.color0 = SIMD4(color * 1.3, 3)
            body.params.w = 1.6
            drawMesh(f, meshes.sphere, object: &body, pipeline: pipelines.planet)
            companion = (center, radius, color)
        }
        // Planets with their tilt, spin, rings and moons.
        for planet in system.planets {
            let center = SIMD3<Float>(schematicPlanetPosition(planet, innermost: innermost, days: world.days))
            let radius = Float(SchematicScale.planetRadius(earthRadii: planet.radiusEarth))
            let kit = PlanetKitBridge.handles(planet)
            let summary = kit ? planetKit?.summaryTexture(for: planet, system: system) : nil
            // PlanetKit planets wait for their map on the plain sphere: building a terrain mesh that the map
            // replaces a moment later kept every core busy and made the first seconds choppy.
            drawBody(f, planet: planet, systemID: system.id, center: center, radius: radius, detail: 5, uniforms: &uniforms, moons: true,
                     summary: summary, buildTerrain: !kit || planetKit == nil)
        }
        if world.showBelts { drawBelts(f, system: system) }
        f.encoder.setCullMode(.none)
        drawComets(f, system: system)
        // The glow follows the observed light (an eclipse dims it).
        let glow = Float(state?.luminosity ?? 1)
        var glows = [GlowInstance(center: SIMD4(0, 0, 0, 4.2 * starRadius), color: SIMD4(starTint, 0.9 * glow))]
        if let companion { glows.append(GlowInstance(center: SIMD4(companion.center, 3 * companion.radius), color: SIMD4(companion.color, 0.5))) }
        drawGlows(f, glows, camera: camera)
    }

    func orbitPoint(_ planet: Planet, innermost: Double, fraction: Double) -> SIMD3<Double> {
        let days = fraction * planet.periodDays - (planet.meanAnomalyDeg ?? 0) / 360 * planet.periodDays
        return schematicPlanetPosition(planet, innermost: innermost, days: days)
    }
}
