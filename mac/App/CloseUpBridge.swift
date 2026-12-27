import MetalKit
import PlanetCore
import PlanetRender
import simd

/// The star close-up for PlanetKit 0.23–0.29 objects that are not a single star's surface: a neutron star
/// (lensed surface and sweeping beams), a Roche-distorted close pair, a young star's protoplanetary disk,
/// and the gas of a nebula round a dying or massive star. Host mode, like `StarSurfaceBridge`.
/// The app camera (sin yaw cos pitch, sin pitch, cos yaw cos pitch) is the convention all four use.
@MainActor
final class CloseUpBridge {
    private let format: RenderTargetFormat
    private let device: MTLDevice
    private var neutron: NeutronStarRenderer?
    private var binary: CloseBinaryRenderer?
    private var disk: ProtoplanetaryDiskRenderer?
    private var nebula: NebulaRenderer?
    private var key = ""
    var quality: RenderQuality = .balanced {
        didSet {
            guard quality != oldValue else { return }
            neutron?.quality = quality; binary?.quality = quality; disk?.quality = quality; nebula?.quality = quality
        }
    }
    private var activeFPS = 0.0
    var fps: Double { activeFPS }
    private var lastWall: CFTimeInterval?
    /// Pulse the camera receives now (neutron star), 0 … 1, for the panel.
    private(set) var receivedPulse = 0.0

    init(device: MTLDevice, view: MTKView) {
        self.device = device
        format = RenderTargetFormat(color: view.colorPixelFormat, depth: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    private func prepared<R: PlanetKitRenderer>(_ make: () throws -> R, _ prepare: (R) throws -> Void) -> R? {
        do { let r = try make(); r.quality = quality; try prepare(r); return r }
        catch { NSLog("PlanetKit close-up: %@", String(describing: error)); return nil }
    }

    /// Draws the close-up into the view's pass; false when the system has none or PlanetKit fails (the caller then
    /// draws the star's surface).
    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, system: StarSystem,
                camera: WorldCamera, paused: Bool, gas: Bool) -> Bool {
        let kit = StarSurfaceBridge.kitSystem(system)
        let id = system.id + (gas ? "#gas" : "")
        let fresh = key != id
        if fresh { key = id; lastWall = nil }
        let now = CACurrentMediaTime()
        let dt = paused ? 0 : min(lastWall.map { now - $0 } ?? 0, 0.1)
        lastWall = now
        pass.colorAttachments[0].loadAction = .clear
        do {
            if gas, system.nebulaShell != nil {
                if nebula == nil {
                    // Balanced (PlanetKit 0.29): 3/4 resolution and 120 steps, much cheaper with almost no visible change.
                    nebula = prepared({ let r = try NebulaRenderer(device: device); r.quality = .balanced; return r },
                                      { try $0.prepareHost(format: format) })
                }
                guard let r = nebula else { return false }
                if fresh { r.apply(kit) }
                r.yaw = camera.yaw; r.pitch = camera.pitch; r.distance = camera.radius
                r.advance(dt: dt)
                try r.encode(into: command, pass: pass, size: view.drawableSize)
                activeFPS = r.fps
                return true
            }
            switch system.closeUp {
            case .neutronStar:
                if neutron == nil { neutron = prepared({ try NeutronStarRenderer(device: device) }, { try $0.prepareHost(format: format) }) }
                guard let r = neutron else { return false }
                if fresh { r.apply(kit) }
                r.camera.yaw = camera.yaw; r.camera.pitch = camera.pitch
                r.camera.distanceRs = min(NeutronStarCamera.distanceRange.upperBound, max(NeutronStarCamera.distanceRange.lowerBound, camera.radius))
                // Real pulsars spin 11 (Vela) to 700 (millisecond) times a second: slowed so the beams can be followed.
                r.spinTimeScale = min(1, 0.6 / (1 / r.star.spinPeriodSeconds))
                r.advance(dt: dt)
                receivedPulse = r.receivedPulse
                try r.encode(into: command, pass: pass, size: view.drawableSize)
                activeFPS = r.fps
            case .closeBinary:
                if binary == nil { binary = prepared({ try CloseBinaryRenderer(device: device) }, { try $0.prepareHost(format: format) }) }
                guard let r = binary else { return false }
                if fresh { r.apply(kit) }
                r.yaw = camera.yaw; r.pitch = camera.pitch; r.distance = camera.radius
                r.advance(dt: dt)
                try r.encode(into: command, pass: pass, size: view.drawableSize)
                activeFPS = r.fps
            case .disk:
                if disk == nil { disk = prepared({ try ProtoplanetaryDiskRenderer(device: device) }, { try $0.prepareHost(format: format) }) }
                guard let r = disk else { return false }
                if fresh { r.apply(kit) }
                r.yaw = camera.yaw; r.pitch = camera.pitch; r.distance = camera.radius
                r.advance(dt: dt)
                try r.encode(into: command, pass: pass, size: view.drawableSize)
                activeFPS = r.fps
            case .surface:
                return false
            }
            return true
        } catch {
            NSLog("PlanetKit close-up: encode failed: %@", String(describing: error))
            return false
        }
    }
}
