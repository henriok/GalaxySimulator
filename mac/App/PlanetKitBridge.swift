import MetalKit
import PlanetCore
import PlanetRender
import simd

/// Planet view through PlanetKit (host mode) for planets with a FAB code and seed.
/// The app draws the sky first; PlanetKit then draws the planet and its star into the same drawable.
@MainActor
final class PlanetKitBridge {
    private let device: MTLDevice
    private let format: RenderTargetFormat
    private var renderer: PlanetRenderer?
    private var key = ""
    var quality: RenderQuality = .balanced { didSet { if quality != oldValue { renderer?.quality = quality } } }
    var fps: Double { renderer?.fps ?? 0 }

    init(device: MTLDevice, view: MTKView) {
        self.device = device
        format = RenderTargetFormat(color: view.colorPixelFormat, depth: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    /// Whether PlanetKit renders this planet (forged planets with a valid FAB code).
    /// `defaults write se.wannheden.galaxysimulator GSBuiltInPlanets -bool YES` keeps the built-in planet renderer.
    static func handles(_ planet: Planet) -> Bool { RenderContractBridge.handles(planet) }

    static func spec(for planet: Planet, star: StarSystem.Star) -> PlanetSpec? { RenderContractBridge.spec(for: planet, star: star) }

    private func renderer(for planet: Planet, system: StarSystem) -> PlanetRenderer? {
        let id = "\(system.id)/\(planet.id)"
        if id == key, let renderer { return renderer }
        guard let spec = Self.spec(for: planet, star: system.star) else { return nil }
        let preparationStart = CACurrentMediaTime()
        defer { FrameProbe.recordPreparation("planet_renderer", since: preparationStart) }
        do {
            // Non-blocking (PlanetKit 0.5.0): draws at once, refines when the global layer lands.
            let made = try PlanetRenderer(device: device, spec: spec, globalLayerSynchronous: false)
            made.spinSpeed = 1
            // PlanetKit 0.29: far patches skip per-pixel roads and city lights (faster from orbit, close views unchanged).
            made.quality = quality
            try made.prepareHost(format: format)
            renderer = made; key = id
            return made
        } catch {
            NSLog("PlanetKit: %@ failed: %@", planet.name, String(describing: error))
            renderer = nil; key = ""
            return nil
        }
    }

    /// The app's orbit camera as PlanetKit's: same direction from the planet centre, altitude in radii.
    static func orbitCamera(_ camera: WorldCamera) -> PlanetRender.OrbitCamera {
        var orbit = PlanetRender.OrbitCamera()
        // App: (sin yaw cos pitch, sin pitch, cos yaw cos pitch); PlanetKit: (cos pitch cos yaw', sin pitch, cos pitch sin yaw').
        orbit.yaw = .pi / 2 - camera.yaw
        orbit.pitch = camera.pitch
        orbit.altitude = max(camera.radius - 1, 1e-5)
        return orbit
    }

    /// The camera, sun and clock for this frame. `surface` nil is the orbit (planet) view.
    /// `starLight` is a variable star's light factor now: the planet is lit only by its star, so PlanetKit's
    /// exposure follows it in stops (sky stars drawn by the app stay put).
    private func configure(_ planet: Planet, system: StarSystem, camera: WorldCamera, surface: SurfaceCamera?,
                           toStar: SIMD3<Double>? = nil, spin: Double? = nil, starLight: Double? = nil) -> PlanetRenderer? {
        guard let renderer = renderer(for: planet, system: system) else { return nil }
        renderer.camera = Self.orbitCamera(camera)
        renderer.surface = surface
        if let toStar { renderer.sunDirection = toStar }
        if let starLight { renderer.presentation.exposureEV = Float(log2(max(starLight, 0.01))) }
        // Spin angle in radians (the app's clock) -> PlanetKit time with spinSpeed 1.
        if let spin { renderer.time = spin }
        return renderer
    }

    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, planet: Planet, system: StarSystem,
                camera: WorldCamera, surface: SurfaceCamera? = nil, toStar: SIMD3<Double>, spin: Double, starLight: Double = 1,
                drawSun: Bool = true) -> Bool {
        guard let renderer = configure(planet, system: system, camera: camera, surface: surface, toStar: toStar, spin: spin,
                                       starLight: starLight) else { return false }
        pass.colorAttachments[0].loadAction = .load
        // PlanetKit 0.8 neither needs nor writes the host's depth: it composites its HDR frame (bloom, tone map).
        do {
            // Surface: PlanetKit dims the app's sky (drawn before) through the air, then adds its own sky light.
            try renderer.encode(into: command, pass: pass, size: view.drawableSize,
                                options: HostFrameOptions(drawStars: false, drawSun: drawSun, skyTransmittance: true))
            return true
        } catch {
            NSLog("PlanetKit: encode failed: %@", String(describing: error))
            return false
        }
    }

    /// PlanetKit's view matrix and field of view for this frame, so the sky behind matches its camera.
    func lens(planet: Planet, system: StarSystem, camera: WorldCamera, surface: SurfaceCamera? = nil, size: CGSize)
        -> (view: simd_float4x4, fovY: Float)? {
        matrices(planet: planet, system: system, camera: camera, surface: surface, size: size).map { ($0.view, Float($0.fovY)) }
    }

    /// PlanetKit's camera for this frame (camera-relative view, reversed-Z projection), for drawing on top of it.
    func matrices(planet: Planet, system: StarSystem, camera: WorldCamera, surface: SurfaceCamera? = nil, size: CGSize) -> CameraMatrices? {
        configure(planet, system: system, camera: camera, surface: surface)?.cameraMatrices(size: size)
    }

    /// Surface view: the sky seen by `surface` with the planet at `spin` and the star along `toStar` (world frame).
    func skyState(planet: Planet, system: StarSystem, camera: WorldCamera, surface: SurfaceCamera,
                  toStar: SIMD3<Double>, spin: Double) -> SkyState? {
        configure(planet, system: system, camera: camera, surface: surface, toStar: toStar, spin: spin)?.skyState()
    }

    /// Planet-fixed coordinate under a world direction at `spin` (PlanetKit's convention).
    func geoCoordinate(planet: Planet, system: StarSystem, camera: WorldCamera, worldDirection: SIMD3<Double>, spin: Double) -> GeoCoordinate? {
        configure(planet, system: system, camera: camera, surface: nil, spin: spin)?.geoCoordinate(worldDirection: worldDirection)
    }

    /// Observer's up and north in the world frame at `spin`, from PlanetKit's orientation (so the app's horizon is its terrain's).
    func observerAxes(planet: Planet, system: StarSystem, camera: WorldCamera, at coordinate: GeoCoordinate, spin: Double)
        -> (up: SIMD3<Double>, north: SIMD3<Double>)? {
        guard let renderer = configure(planet, system: system, camera: camera, surface: nil, spin: spin) else { return nil }
        let up = simd_normalize(renderer.worldDirection(of: coordinate))
        let axis = renderer.planetToWorld * SIMD3(0, 1, 0)
        var north = axis - up * simd_dot(axis, up)
        if simd_length(north) < 1e-9 { north = simd_cross(up, abs(up.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1)) }
        return (up, simd_normalize(north))
    }

    /// PlanetKit's body orientation (tilt about z, then spin about y), for surface picking.
    static func orientation(spec tiltDeg: Float, spin: Double) -> simd_double3x3 {
        let m = rotation(axis: SIMD3(0, 0, 1), angle: tiltDeg * .pi / 180) * rotation(axis: SIMD3(0, 1, 0), angle: Float(spin))
        return simd_double3x3(m)
    }

    // MARK: System view summaries

    private var summaries: [String: MTLTexture] = [:]
    private var pending: Set<String> = []
    private var queued: [(id: String, spec: PlanetSpec)] = []
    private var building = false

    /// The planet's PlanetKit colour map (clouds baked in) for the system view, or nil while it is built
    /// off the main actor (PlanetKit 0.5.0 SummaryBuilder); the built-in look shows until then.
    /// Builds run one at a time at utility priority: building all planets of a system in parallel at
    /// user-initiated priority starved the render loop for seconds (choppy frames until the maps were done).
    func summaryTexture(for planet: Planet, system: StarSystem) -> MTLTexture? {
        let id = "\(system.id)/\(planet.id)"
        if let texture = summaries[id] { return texture }
        guard !pending.contains(id), builder != nil, let spec = Self.spec(for: planet, star: system.star) else { return nil }
        pending.insert(id)
        queued.append((id, spec))
        buildNextSummary()
        return nil
    }

    private func buildNextSummary() {
        guard !building, !queued.isEmpty, let builder else { return }
        let (id, spec) = queued.removeFirst()
        building = true
        Task { [weak self] in
            let started = Date()
            let summary = await Task.detached(priority: .utility) { builder.buildSync(spec: spec, options: .standard) }.value
            if WorldRenderer.logFPS {
                FileHandle.standardError.write(Data("summary \(id) \(Int(Date().timeIntervalSince(started) * 1000)) ms\n".utf8))
            }
            guard let self else { return }
            self.pending.remove(id)
            if let texture = self.texture(summary) {
                // Keep the cache to a few systems' worth of maps (512 × 256 × 4 bytes each).
                if self.summaries.count > 96 { self.summaries.removeAll() }
                self.summaries[id] = texture
            }
            self.building = false
            self.buildNextSummary()
        }
    }

    private func texture(_ summary: PlanetSummary) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: summary.mapWidth,
                                                                  height: summary.mapHeight, mipmapped: true)
        descriptor.usage = .shaderRead
        guard summary.map.count == summary.mapWidth * summary.mapHeight * 4,
              let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        summary.map.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, summary.mapWidth, summary.mapHeight), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: summary.mapWidth * 4)
        }
        if let command = mipQueue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            command.commit()
        }
        return texture
    }

    private lazy var builder: SummaryBuilder? = try? SummaryBuilder(device: device)
    private lazy var mipQueue: MTLCommandQueue = device.makeCommandQueue()!
}
