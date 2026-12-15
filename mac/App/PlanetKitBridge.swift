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

    init(device: MTLDevice, view: MTKView) {
        self.device = device
        format = RenderTargetFormat(color: view.colorPixelFormat, depth: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    /// Whether PlanetKit renders this planet (forged planets with a valid FAB code).
    /// `defaults write se.wannheden.galaxysimulator GSBuiltInPlanets -bool YES` keeps the built-in planet renderer.
    static func handles(_ planet: Planet) -> Bool {
        guard !UserDefaults.standard.bool(forKey: "GSBuiltInPlanets") else { return false }
        guard let fab = planet.fab else { return false }
        return FABCode(fab) != nil
    }

    /// PlanetKit's calibration bodies (real-body looks on top of the FAB preset) by Solsystemet planet id.
    private static let solBodies = ["venus": "Venus", "earth": "Earth", "mars": "Mars", "jupiter": "Jupiter",
                                    "saturn": "Saturn", "neptune": "Neptune"]

    static func spec(for planet: Planet, star: StarSystem.Star) -> PlanetSpec? {
        guard let text = planet.fab, let fab = FABCode(text) else { return nil }
        // Forged planets carry SystemForge's seed; survey files and curated exoplanets hash their id.
        let seed = planet.seed ?? stableHash("\(star.catalogId ?? star.name)/\(planet.id)")
        var spec: PlanetSpec
        if star.catalogId == "sun", let name = solBodies[planet.id], let entry = Catalogue.entry(named: name), entry.code == fab {
            // PlanetKit's Sol is the reference (henriok/PlanetKit#18): its catalogue seed, so PlanetGen shows the same
            // continents. Jorden keeps PlanetKit's civilisation (cities, night lights).
            spec = entry.spec()
        } else {
            spec = PlanetSpec.preset(fab, seed: seed, civilisation: false)
        }
        spec.name = planet.name
        spec.radiusKm = planet.radiusEarth * 6371
        // PlanetKit tilts +angle about z, the app -angle: negate so both describe the same pole.
        spec.axialTiltDeg = -Float(planet.axialTiltDeg ?? 0)
        spec.starTemperatureK = Float(star.teffK)
        spec.insolation = Float(insolation(luminositySolar: star.luminositySolar, distanceAu: planet.semiMajorAxisAu))
        let angular = stellarAngularRadius(radiusSolar: star.radiusSolar, distanceAu: planet.semiMajorAxisAu)
        spec.starAngularDiameterDeg = Float(2 * angular * 180 / .pi)
        if let rings = planet.rings {
            spec.hasRings = true
            spec.ringInnerRadii = rings.innerRadius
            spec.ringOuterRadii = rings.outerRadius
        } else if spec.fab.physical != "N" {
            spec.hasRings = false
        }
        return spec
    }

    private func renderer(for planet: Planet, system: StarSystem) -> PlanetRenderer? {
        let id = "\(system.id)/\(planet.id)"
        if id == key, let renderer { return renderer }
        guard let spec = Self.spec(for: planet, star: system.star) else { return nil }
        do {
            // Non-blocking (PlanetKit 0.5.0): draws at once, refines when the global layer lands.
            let made = try PlanetRenderer(device: device, spec: spec, globalLayerSynchronous: false)
            made.spinSpeed = 1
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

    /// Spin angle in radians (the app's clock) -> PlanetKit time with spinSpeed 1.
    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, planet: Planet, system: StarSystem,
                camera: WorldCamera, toStar: SIMD3<Double>, spin: Double) -> Bool {
        guard let renderer = renderer(for: planet, system: system) else { return false }
        renderer.camera = Self.orbitCamera(camera)
        renderer.sunDirection = toStar
        renderer.time = spin
        pass.colorAttachments[0].loadAction = .load
        pass.depthAttachment.loadAction = .clear
        // Kept for the app's moons and star glow drawn after PlanetKit with the same (reversed-Z) depth.
        pass.depthAttachment.storeAction = .store
        do {
            try renderer.encode(into: command, pass: pass, size: view.drawableSize, options: HostFrameOptions(drawStars: false, drawSun: true))
            return true
        } catch {
            NSLog("PlanetKit: encode failed: %@", String(describing: error))
            return false
        }
    }

    /// PlanetKit's view matrix and field of view for this frame, so the sky behind matches its camera.
    func lens(planet: Planet, system: StarSystem, camera: WorldCamera, size: CGSize) -> (view: simd_float4x4, fovY: Float)? {
        matrices(planet: planet, system: system, camera: camera, size: size).map { ($0.view, Float($0.fovY)) }
    }

    /// PlanetKit's camera for this frame (camera-relative view, reversed-Z projection), for drawing on top of it.
    func matrices(planet: Planet, system: StarSystem, camera: WorldCamera, size: CGSize) -> CameraMatrices? {
        guard let renderer = renderer(for: planet, system: system) else { return nil }
        renderer.camera = Self.orbitCamera(camera)
        return renderer.cameraMatrices(size: size)
    }

    /// PlanetKit's body orientation (tilt about z, then spin about y), for surface picking.
    static func orientation(spec tiltDeg: Float, spin: Double) -> simd_double3x3 {
        let m = rotation(axis: SIMD3(0, 0, 1), angle: tiltDeg * .pi / 180) * rotation(axis: SIMD3(0, 1, 0), angle: Float(spin))
        return simd_double3x3(m)
    }

    // MARK: System view summaries

    private var summaries: [String: MTLTexture] = [:]
    private var pending: Set<String> = []

    /// The planet's PlanetKit colour map (clouds baked in) for the system view, or nil while it is built
    /// off the main actor (PlanetKit 0.5.0 SummaryBuilder); the built-in look shows until then.
    func summaryTexture(for planet: Planet, system: StarSystem) -> MTLTexture? {
        let id = "\(system.id)/\(planet.id)"
        if let texture = summaries[id] { return texture }
        guard !pending.contains(id), let builder, let spec = Self.spec(for: planet, star: system.star) else { return nil }
        pending.insert(id)
        Task { [weak self] in
            let summary = await builder.build(spec: spec, options: .standard)
            guard let self else { return }
            self.pending.remove(id)
            if let texture = self.texture(summary) {
                // Keep the cache to a few systems' worth of maps (512 × 256 × 4 bytes each).
                if self.summaries.count > 96 { self.summaries.removeAll() }
                self.summaries[id] = texture
            }
        }
        return nil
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
