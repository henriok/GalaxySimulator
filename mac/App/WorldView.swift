import SwiftUI
import MetalKit
import simd

/// Mouse and keyboard input for the system, planet and surface views.
@MainActor
final class WorldMetalView: MTKView {
    var model: AppModel?
    private var dragged = false
    private var tracking: NSTrackingArea?
    private var world: WorldState? { model?.world }

    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    /// Planet (or the star, as nil id) under a screen point in the system view.
    func pickPlanet(at point: CGPoint) -> String? {
        guard let world, case .system = world.level, let system = world.currentSystem else { return nil }
        var best: (String, Double)?
        for planet in system.planets {
            let center = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
            guard let screen = world.camera.project(center, size: bounds.size) else { continue }
            let radius = max(12, world.camera.projectedRadius(center, radius: SchematicScale.planetRadius(earthRadii: planet.radiusEarth), size: bounds.size) * 1.3)
            let distance = hypot(screen.x - point.x, screen.y - point.y)
            if distance < radius && distance < (best?.1 ?? .infinity) { best = (planet.id, distance) }
        }
        return best?.0
    }
    /// Whether a screen point is on the star (with a margin) in the system view.
    func pickStar(at point: CGPoint) -> Bool {
        guard let world, case .system = world.level, let system = world.currentSystem, system.blackHole == nil,
              let screen = world.camera.project(.zero, size: bounds.size) else { return false }
        let r = world.camera.projectedRadius(.zero, radius: Double(WorldRenderer.schematicStarRadius(system.star)), size: bounds.size)
        return hypot(screen.x - point.x, screen.y - point.y) < max(14, r * 1.3)
    }

    override func mouseDown(with event: NSEvent) {
        dragged = false
        window?.makeFirstResponder(self)
        guard let model, let world, !world.isTransitioning else { return }
        if event.clickCount == 2 {
            switch world.level {
            case .system(let s):
                if let id = pickPlanet(at: point(event)) { world.selectedPlanet = id; world.go(to: .planet(s, id), app: model) }
                else if pickStar(at: point(event)) { world.go(to: .star(s), app: model) }
            case .planet:
                let ray = world.camera.ray(point(event), size: bounds.size)
                if let t = raySphere(origin: world.camera.position, ray: ray, center: .zero, radius: 1) {
                    world.goToSurface(app: model, worldDirection: world.camera.position + ray * t)
                }
            default: break
            }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        dragged = true
        guard let world, !world.isTransitioning else { return }
        if case .surface = world.level {
            // Drag the sky: the view follows the pointer.
            let scale = world.surfaceFieldOfView / 70 * 0.004
            world.lookYaw -= event.deltaX * scale
            world.lookPitch = min(1.5, max(-0.6, world.lookPitch + event.deltaY * scale))
        } else if event.modifierFlags.contains(.shift), !world.level.isStar {
            world.camera.pan(dx: event.deltaX, dy: event.deltaY)
        } else {
            // Rotation slows down close to the planet surface.
            let damping = world.level.depth == 2 ? min(1, (world.camera.radius - 1) * 1.2 + 0.08) : 1
            world.camera.orbit(dx: event.deltaX * damping, dy: event.deltaY * damping)
        }
    }
    override func rightMouseDragged(with event: NSEvent) {
        // The star close-up always looks at the star's centre: no panning there.
        guard let world, world.level.depth < 3, !world.level.isStar else { return }
        world.camera.pan(dx: event.deltaX, dy: event.deltaY)
    }
    override func mouseUp(with event: NSEvent) {
        guard !dragged, event.clickCount == 1, let world else { return }
        let p = point(event)
        if case .system = world.level, let planet = pickPlanet(at: p) {
            world.selectedPlanet = planet; world.selectedSky = nil; return
        }
        // Clicking the star shows the system panel (with "Zooma in till stjärnan").
        if pickStar(at: p) { world.selectedPlanet = nil; world.selectedSky = nil; return }
        if let pick = pickSkyObject(at: p) { world.selectedSky = pick; return }
        world.selectedSky = nil
        if case .system = world.level { world.selectedPlanet = nil }
    }
    /// Background star or nebula under a point (not when a planet, or the planet view's globe, is in front).
    func pickSkyObject(at point: CGPoint) -> SkyPick? {
        guard let world, let projection = world.skyProjection else { return nil }
        if case .planet = world.level {
            let ray = world.camera.ray(point, size: bounds.size)
            if raySphere(origin: world.camera.position, ray: ray, center: .zero, radius: 1.03) != nil { return nil }
        }
        let nebulae = (model?.nebulaFilter.enabled ?? false) && world.showSkyNebulae ? world.skyNebulae : []
        return pickSky(point, stars: world.sky, nebulae: nebulae, projection: projection)
    }
    override func mouseMoved(with event: NSEvent) {
        guard let world else { return }
        world.hoverPoint = point(event)
        let hit = pickPlanet(at: world.hoverPoint)
        if world.hoveredPlanet != hit { world.hoveredPlanet = hit }
        let sky = hit == nil ? pickSkyObject(at: world.hoverPoint) : nil
        if world.hoveredSky != sky { world.hoveredSky = sky }
    }
    override func scrollWheel(with event: NSEvent) {
        zoom(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.08))
    }
    override func magnify(with event: NSEvent) { zoom(-event.magnification * 2) }

    /// Zoom with thresholds: past the far limit goes one level up, past the near limit of a planet lands on it.
    private func zoom(_ amount: Double) {
        guard let model, let world, !world.isTransitioning else { return }
        switch world.level {
        case .surface:
            world.surfaceFieldOfView = min(115, max(15, world.surfaceFieldOfView * exp(amount)))
            if world.surfaceFieldOfView >= 115 && amount > 0 { world.goUp(app: model) }
        case .planet:
            // Exponential approach towards the surface: the step shrinks with the altitude.
            let altitude = world.camera.radius - 1
            let next = 1 + altitude * exp(amount)
            if next > world.camera.maxRadius && amount > 0 { world.goUp(app: model); return }
            if next < world.camera.minRadius && amount < 0 {
                if world.currentPlanet?.hasSolidSurface == true { world.goToSurface(app: model) }
                world.camera.radius = world.camera.minRadius
                return
            }
            world.camera.radius = min(world.camera.maxRadius, max(world.camera.minRadius, next))
        case .star where world.currentSystem?.closeUp == .surface && !world.showNebulaGas:
            // Same exponential approach as on a planet, towards the photosphere (radius 1).
            let next = 1 + (world.camera.radius - 1) * exp(amount)
            if next > world.camera.maxRadius && amount > 0 { world.goUp(app: model); return }
            world.camera.radius = min(world.camera.maxRadius, max(world.camera.minRadius, next))
        default:
            let next = world.camera.radius * exp(amount)
            if next > world.camera.maxRadius && amount > 0 { world.goUp(app: model); return }
            world.camera.radius = min(world.camera.maxRadius, max(world.camera.minRadius, next))
        }
    }
    override func keyDown(with event: NSEvent) {
        guard let model, let world else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 53: world.goUp(app: model)                       // Esc
        case 49: world.paused.toggle()                         // Space
        default: super.keyDown(with: event)
        }
    }
}

struct WorldScene: NSViewRepresentable {
    let model: AppModel
    let active: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WorldMetalView {
        let view = WorldMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.model = model
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        view.preferredFramesPerSecond = 60
        view.isPaused = !active
        do {
            let renderer = try WorldRenderer(view: view, model: model, world: model.world)
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } catch { model.error = error.localizedDescription }
        return view
    }
    func updateNSView(_ view: WorldMetalView, context: Context) {
        view.isPaused = !active
        if active, view.window?.firstResponder !== view { DispatchQueue.main.async { view.window?.makeFirstResponder(view) } }
    }
    @MainActor final class Coordinator { var renderer: WorldRenderer? }
}
