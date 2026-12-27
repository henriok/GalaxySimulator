import MetalKit
import PlanetCore
import PlanetRender
import simd

/// Close-up of a star's surface through PlanetKit's StarSurfaceRenderer (host mode, PlanetKit 0.11–0.13):
/// granulation, sunspots in Spörer belts, faculae, differential rotation, flares, prominences, chromosphere and
/// corona, plus the pulsation or eclipsing companion of a variable star. Scene units are star radii.
@MainActor
final class StarSurfaceBridge {
    private let format: RenderTargetFormat
    private let device: MTLDevice
    private var renderer: StarSurfaceRenderer?
    private var key = ""
    var quality: RenderQuality = .balanced { didSet { if quality != oldValue { renderer?.quality = quality } } }
    var fps: Double { renderer?.fps ?? 0 }
    private var lastWall: CFTimeInterval?

    init(device: MTLDevice, view: MTKView) {
        self.device = device
        format = RenderTargetFormat(color: view.colorPixelFormat, depth: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    /// PlanetKit's view of the star: catalogue values, variability and a stable seed from the star id.
    static func kitSystem(_ system: StarSystem) -> PlanetCore.PlanetSystem {
        var kit = RenderContractBridge.contractSystem(system.star)
        kit.variability = system.variability
        system.addObjects(to: &kit)
        return kit
    }

    /// Surface activity: PlanetKit's typical surface for the temperature and radius, seeded by the star id.
    static func surface(_ system: StarSystem) -> StarSurface {
        let kit = kitSystem(system)
        let id = kit.starId ?? kit.name
        let seed = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } % 10_007
        return .typical(temperatureK: Float(system.star.teffK), radiusSolar: system.star.radiusSolar, seed: seed)
    }

    private func renderer(for system: StarSystem) -> StarSurfaceRenderer? {
        if key == system.id, let renderer { return renderer }
        do {
            let made = try StarSurfaceRenderer(device: device)
            made.quality = quality
            try made.prepareHost(format: format)
            made.apply(Self.kitSystem(system), surface: Self.surface(system))
            renderer = made; key = system.id; lastWall = nil
            return made
        } catch {
            NSLog("PlanetKit star surface: %@", String(describing: error))
            renderer = nil; key = ""
            return nil
        }
    }

    /// Draws the star into the view's pass. The app camera and PlanetKit's StarCamera use the same spherical
    /// convention (sin yaw cos pitch, sin pitch, cos yaw cos pitch), so yaw and pitch carry over unchanged.
    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, system: StarSystem,
                camera: WorldCamera, variabilityTime: Double, paused: Bool, realistic: Bool) -> Bool {
        guard let renderer = renderer(for: system) else { return false }
        renderer.style = realistic ? .realistic : .cinematic
        renderer.camera.yaw = camera.yaw
        renderer.camera.pitch = camera.pitch
        renderer.camera.distanceRadii = min(StarCamera.distanceRange.upperBound, max(StarCamera.distanceRange.lowerBound, camera.radius))
        let now = CACurrentMediaTime()
        let dt = paused ? 0 : min(lastWall.map { now - $0 } ?? 0, 0.1)
        lastWall = now
        // Rotation and flares run on wall time; the pulsation phase follows the app's variability clock, so the
        // star and the light curve in the panel are in step (and both stop while paused).
        renderer.advance(dt: dt)
        renderer.time = variabilityTime
        pass.colorAttachments[0].loadAction = .clear
        do {
            try renderer.encode(into: command, pass: pass, size: view.drawableSize)
            return true
        } catch {
            NSLog("PlanetKit star surface: encode failed: %@", String(describing: error))
            return false
        }
    }
}
