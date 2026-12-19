import MetalKit
import PlanetRender
import simd

/// System view of a black-hole binary through PlanetKit's BlackHoleRenderer (host mode, PlanetKit 0.9).
/// The hole sits at the origin; the visible pack star is the companion on a circular display orbit.
@MainActor
final class BlackHoleBridge {
    private let format: RenderTargetFormat
    private var renderer: BlackHoleRenderer?
    private var key = ""
    private var lastDays: Double?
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
            made.companion = BlackHoleCompanionConfig(
                massSolar: mass, temperatureK: Float(star.teffK), displayRadiusRs: radius, separationRs: separation,
                orbitPhaseRadians: 1.1, orbitalPeriodSeconds: 60,
                fillsRocheLobe: rlof, showMassTransferStream: rlof)
            renderer = made; key = system.id; lastDays = nil
            return made
        } catch {
            NSLog("PlanetKit black hole: %@", String(describing: error))
            renderer = nil; key = ""
            return nil
        }
    }

    /// Draws the binary over what the app drew before (PlanetKit's own lensed star field replaces the sky).
    func encode(_ view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, system: StarSystem,
                info: BlackHoleInfo, camera: WorldCamera, days: Double, showDisk: Bool, showCompanion: Bool) -> Bool {
        guard let renderer = renderer(for: system, info: info) else { return false }
        // App camera (sin yaw cos pitch, sin pitch, cos yaw cos pitch) -> PlanetKit (cos pitch cos yaw', sin pitch, cos pitch sin yaw').
        renderer.camera.yaw = .pi / 2 - camera.yaw
        renderer.camera.pitch = camera.pitch
        renderer.camera.distanceRs = min(200, max(4.5, camera.radius))
        renderer.showAccretionDisk = showDisk && info.accreting
        renderer.companion?.enabled = showCompanion
        // The app's clock (days) drives the orbit, so pause and speed work as for planets. Real periods range from
        // 0.17 d to 12 years; tight X-ray binaries would spin many times a second at the default 7 d/s, so the
        // display period is at least 140 d (20 s per orbit at the default speed). Its orbit clock is private, so
        // it gets the clock's step.
        renderer.companion?.orbitalPeriodSeconds = Self.displayPeriodDays(info)
        let step = lastDays.map { days - $0 } ?? 0
        lastDays = days
        if step != 0, abs(step) < 1000 { renderer.advance(dt: step) }
        pass.colorAttachments[0].loadAction = .clear
        do {
            try renderer.encode(into: command, pass: pass, size: view.drawableSize)
            return true
        } catch {
            NSLog("PlanetKit black hole: encode failed: %@", String(describing: error))
            return false
        }
    }
}
