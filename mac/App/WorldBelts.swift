import MetalKit
import PlanetCore
import simd

/// Belts, debris disks (PlanetKit 0.12 `BeltParticles`) and the habitable zone (`HabitableZone`) in the system view,
/// on the same log-compressed radius as the planets.
@MainActor
extension WorldRenderer {
    private struct BeltParticle { var orbit: SIMD4<Float>; var phase: SIMD4<Float> }
    private struct BeltUniforms { var info: SIMD4<Float>; var color: SIMD4<Float> }
    private struct ZoneUniforms { var radii: SIMD4<Float>; var info: SIMD4<Float> }

    /// PlanetKit's view of the system, enough for belt sampling: the star and the planet the belt's gaps resonate with.
    static func beltSystem(_ system: StarSystem) -> PlanetCore.PlanetSystem {
        var kit = RenderContractBridge.contractSystem(system.star)
        let ids = Set(system.belts.compactMap(\.resonantBodyId))
        if let fab = FABCode("JAA") {
            kit.bodies = system.planets.filter { ids.contains($0.id) }.map {
                SystemBody(id: $0.id, spec: .preset(fab), orbitAU: $0.semiMajorAxisAu)
            }
        }
        return kit
    }

    func drawBelts(_ f: WorldFrame, system: StarSystem) {
        guard !system.belts.isEmpty else { return }
        let device = queue.device
        if beltCache.id != system.id {
            let kit = Self.beltSystem(system)
            let mass = max(system.star.massSolar ?? 1, 0.05)
            beltCache = (system.id, system.belts.compactMap { belt in
                let particles = BeltParticles.generate(belt, in: kit).map { p in
                    BeltParticle(orbit: SIMD4(Float(p.a), Float(p.e), Float(p.inclination), Float(p.node)),
                                 phase: SIMD4(Float(p.periapsis), Float(p.meanAnomaly),
                                              Float(365.25 * pow(p.a, 1.5) / mass.squareRoot()), Float(p.size)))
                }
                guard !particles.isEmpty, let buffer = particles.withUnsafeBytes({
                    device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                }) else { return nil }
                return (buffer, particles.count, belt.composition)
            })
        }
        f.encoder.setRenderPipelineState(pipelines.belt)
        f.encoder.setDepthStencilState(pipelines.depthRead)
        // The orbit clock wraps per particle in the shader; keep days small for float precision.
        let days = Float(world.days.truncatingRemainder(dividingBy: 365.25 * 1e5))
        for belt in beltCache.belts {
            let color: SIMD3<Float> = switch belt.composition {
            case .rocky: SIMD3(0.8, 0.7, 0.55)
            case .icy: SIMD3(0.6, 0.78, 1)
            case .dusty: SIMD3(0.95, 0.78, 0.6)
            }
            var uniforms = BeltUniforms(info: SIMD4(Float(system.innermostAu), days, 1.6, belt.composition == .dusty ? 0.35 : 0.5),
                                        color: SIMD4(color, 1))
            f.encoder.setVertexBuffer(belt.buffer, offset: 0, index: 0)
            f.encoder.setVertexBytes(&uniforms, length: MemoryLayout<BeltUniforms>.stride, index: 2)
            f.encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: belt.count)
        }
    }

    func drawHabitableZone(_ f: WorldFrame, system: StarSystem) {
        let zone = HabitableZone(luminositySolar: system.star.luminositySolar, temperatureK: system.star.teffK)
        let innermost = system.innermostAu
        func r(_ au: Double) -> Float { Float(SchematicScale.orbitRadius(au: au, innermost: innermost)) }
        var uniforms = ZoneUniforms(radii: SIMD4(r(zone.optimisticInnerAU), r(zone.conservativeInnerAU),
                                                 r(zone.conservativeOuterAU), r(zone.optimisticOuterAU)),
                                    info: SIMD4(0.12, 0, 0, 0))
        f.encoder.setRenderPipelineState(pipelines.zone)
        f.encoder.setDepthStencilState(pipelines.depthRead)
        f.encoder.setCullMode(.none)
        f.encoder.setVertexBytes(&uniforms, length: MemoryLayout<ZoneUniforms>.stride, index: 2)
        f.encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ZoneUniforms>.stride, index: 2)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
}

/// Habitability of a planet by its distance (1 conservative zone, 0.5 optimistic margins, 0 outside).
func habitability(_ planet: Planet, star: StarSystem.Star) -> Double {
    HabitableZone(luminositySolar: star.luminositySolar, temperatureK: star.teffK).habitability(au: planet.semiMajorAxisAu)
}
