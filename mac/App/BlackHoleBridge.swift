import MetalKit
import PlanetCore
import PlanetRender
import simd

/// System view of a black-hole binary through PlanetKit's BlackHoleRenderer (host mode, PlanetKit 0.10).
/// The hole sits at the origin; the visible pack star is the companion on its (eccentric) display orbit.
/// Escaped rays sample the app's own sky (Milky Way, nebulae, catalog stars) baked into a cube map.
@MainActor
final class BlackHoleBridge {
    private let format: RenderTargetFormat
    private var renderer: BlackHoleRenderer?
    private var key = ""
    var quality: RenderQuality = .balanced { didSet { if quality != oldValue { renderer?.quality = quality } } }
    var fps: Double { renderer?.fps ?? 0 }
    private var lastWall: CFTimeInterval?
    private let device: MTLDevice

    init(device: MTLDevice, view: MTKView) {
        self.device = device
        format = RenderTargetFormat(color: view.colorPixelFormat, depth: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    /// Orbital period shown in the view (days of the app's clock); slower than real for tight binaries.
    static func displayPeriodDays(_ info: BlackHoleInfo) -> Double { max(info.periodDays ?? 365, 140) }

    /// Display separation in Schwarzschild radii, log-compressed so the whole binary fits inside the default camera
    /// distance (70 Rs): 0.01 AU -> 12 Rs, 0.2 AU -> 24 Rs, 1 AU -> 30 Rs, 30 AU -> 45 Rs.
    static func separationRs(_ info: BlackHoleInfo, companionMass: Double) -> Float {
        guard let au = info.separationAu(companionMassSolar: companionMass) else { return info.accreting ? 22 : 36 }
        return Float(min(max(30 + 9 * log10(au), 12), 45))
    }

    private func renderer(for system: StarSystem, info: BlackHoleInfo) -> BlackHoleRenderer? {
        if key == system.id, let renderer { return renderer }
        do {
            let made = try BlackHoleRenderer(device: device)
            try made.prepareHost(format: format)
            made.massSolar = info.massSolar
            made.schwarzschildRadius = 1
            made.showAccretionDisk = info.accreting
            made.diskInclinationDeg = 12
            made.diskOuterRs = info.accreting ? 18 : 22
            let star = system.star
            let mass = star.massSolar ?? 1
            let separation = Self.separationRs(info, companionMass: mass)
            // A low-mass donor in a tight X-ray binary fills its Roche lobe and feeds the disk.
            let rlof = info.accreting && star.teffK < 7000 && (info.periodDays ?? 99) < 3
            // Companion size on screen: compressed with the star's radius, never more than a quarter of the gap.
            let radius = min(Float(1.6 * pow(max(star.radiusSolar, 0.02), 0.35)) + 0.6, separation / 4)
            // Eccentric orbits (Gaia BH1 e = 0.43, BH3 e = 0.73) are solved by PlanetKit with the hole at the focus.
            made.companion = BlackHoleCompanion(
                massSolar: mass, temperatureK: Float(star.teffK), displayRadiusRs: radius, separationRs: separation,
                orbitPhaseRadians: 1.1, orbitalPeriodSeconds: Self.displayPeriodDays(info),
                eccentricity: min(info.eccentricity ?? 0, 0.95), argumentOfPeriapsisRadians: 0.6,
                fillsRocheLobe: rlof, showMassTransferStream: rlof)
            // The orbit follows the app's clock (set each frame); only the disk turbulence runs on wall time.
            made.orbitTimeScale = 0
            // Bright disks clip less with a negative bias (PlanetKit's Cygnus X-1 preset uses -1 EV).
            made.exposureBiasEV = info.accreting ? -1 : 0
            made.quality = quality
            renderer = made; key = system.id; lastWall = nil
            return made
        } catch {
            NSLog("PlanetKit black hole: %@", String(describing: error))
            renderer = nil; key = ""
            return nil
        }
    }

    /// Draws the binary. `sky` is the app's sky as a cube map in the world frame (the same axes as PlanetKit's), lensed
    /// by the hole; nil keeps PlanetKit's procedural star field.
    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, system: StarSystem,
                info: BlackHoleInfo, camera: WorldCamera, days: Double, showDisk: Bool, showCompanion: Bool,
                sky: MTLTexture?) -> Bool {
        guard let renderer = renderer(for: system, info: info) else { return false }
        // App camera (sin yaw cos pitch, sin pitch, cos yaw cos pitch) -> PlanetKit (cos pitch cos yaw', sin pitch, cos pitch sin yaw').
        renderer.camera.yaw = .pi / 2 - camera.yaw
        renderer.camera.pitch = camera.pitch
        renderer.camera.distanceRs = min(BlackHoleCamera.distanceRange.upperBound, max(BlackHoleCamera.distanceRange.lowerBound, camera.radius))
        renderer.showAccretionDisk = showDisk && info.accreting
        renderer.companion?.enabled = showCompanion
        // The app's clock (days) is the orbit clock, so pause, speed and jumps work as for planets. Real periods range
        // from 0.17 d to 12 years; tight X-ray binaries would spin many times a second at the default 7 d/s, so the
        // display period is at least 140 d (20 s per orbit at the default speed).
        renderer.orbitTime = days
        let now = CACurrentMediaTime()
        renderer.advance(dt: min(lastWall.map { now - $0 } ?? 0, 0.1))
        lastWall = now
        renderer.backgroundTexture = sky
        // The baked sky is display-referred; lift it by the system's exposure bias so it reads as in other views.
        renderer.backgroundIntensity = 1.3 * pow(2, -renderer.exposureBiasEV)
        pass.colorAttachments[0].loadAction = .clear
        do {
            try renderer.encode(into: command, pass: pass, size: view.drawableSize)
            return true
        } catch {
            NSLog("PlanetKit black hole: encode failed: %@", String(describing: error))
            return false
        }
    }

    /// PlanetKit's camera for the current frame (for sky labels and picking).
    func cameraMatrices(size: CGSize) -> CameraMatrices? { renderer?.cameraMatrices(size: size) }

    /// Companion centre (scene units = Rs) and radius, for picking.
    var companion: (position: SIMD3<Double>, radius: Double)? {
        guard let renderer, let p = renderer.companionPosition, let r = renderer.companionRadius else { return nil }
        return (p, r)
    }
}
