import MetalKit
import PlanetCore
import simd

/// Comets (PlanetKit 0.27 `Comet`) in the system view: orbit line, nucleus with coma, a straight blue ion tail pointing
/// away from the star and a curved yellowish dust tail lagging along the orbit. Distances use the same log-compressed
/// scale as the planets; the tails grow near perihelion (`Comet.activity`).
@MainActor
extension WorldRenderer {
    /// Schematic display position of a heliocentric position in AU.
    private static func cometDisplay(_ au: SIMD3<Double>, innermost: Double) -> SIMD3<Double> {
        let d = simd_length(au)
        return d > 0 ? au / d * SchematicScale.orbitRadius(au: d, innermost: innermost) : au
    }

    func drawComets(_ f: WorldFrame, system: StarSystem) {
        guard !system.comets.isEmpty else { return }
        let innermost = system.innermostAu
        let mass = max(system.star.massSolar ?? 1, 0.05), luminosity = system.star.luminositySolar
        let years = world.days / 365.25
        if world.showOrbits {
            f.encoder.setRenderPipelineState(pipelines.line)
            f.encoder.setDepthStencilState(pipelines.depthRead)
            for comet in system.comets {
                let body = comet.orbitBody
                // Even steps in the eccentric anomaly keep the curve smooth through perihelion.
                var points: [SIMD4<Float>] = (0...200).map { k in
                    let e = Double(k) / 200 * 2 * .pi
                    let au = Orbit.positionAU(of: body, meanAnomaly: e - comet.eccentricity * sin(e))
                    return SIMD4(SIMD3<Float>(Self.cometDisplay(au, innermost: innermost)), 1)
                }
                var color = SIMD4<Float>(0.6, 0.75, 0.85, 0.22)
                f.encoder.setVertexBytes(&points, length: MemoryLayout<SIMD4<Float>>.stride * points.count, index: 0)
                f.encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                f.encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: points.count)
            }
        }
        var glows: [GlowInstance] = []
        for comet in system.comets {
            let au = comet.positionAU(years: years, starMassSolar: mass)
            let r = simd_length(au)
            let activity = comet.activity(au: r, luminositySolar: luminosity)
            let head = Self.cometDisplay(au, innermost: innermost)
            let away = simd_normalize(head)
            let velocity = comet.velocityDirection(years: years, starMassSolar: mass)
            glows.append(GlowInstance(center: SIMD4(SIMD3<Float>(head), Float(0.08 + 0.25 * activity)),
                                      color: SIMD4(0.85, 0.95, 1, Float(0.5 + 0.4 * min(activity, 1)))))
            guard activity > 0.01 else { continue }
            let length = comet.tailLength(au: r, luminositySolar: luminosity) * simd_length(head) + 0.4 * activity
            let steps = 28
            for k in 1...steps {
                let t = Double(k) / Double(steps)
                let ion = head + away * (length * t)
                glows.append(GlowInstance(center: SIMD4(SIMD3<Float>(ion), Float(0.06 + 0.12 * t)),
                                          color: SIMD4(0.35, 0.6, 1, Float(activity * 0.35 * (1 - t) * (1 - t)))))
                let dust = head + away * (0.65 * length * t) - velocity * (0.35 * length * t * t)
                glows.append(GlowInstance(center: SIMD4(SIMD3<Float>(dust), Float(0.07 + 0.2 * t)),
                                          color: SIMD4(1, 0.85, 0.55, Float(activity * 0.4 * (1 - t)))))
            }
        }
        drawGlows(f, glows, camera: world.camera)
    }

    /// Display position of each comet's nucleus now (labels and picking).
    func cometPositions(_ system: StarSystem) -> [(Comet, SIMD3<Double>)] {
        let mass = max(system.star.massSolar ?? 1, 0.05)
        return system.comets.map { ($0, Self.cometDisplay($0.positionAU(years: world.days / 365.25, starMassSolar: mass),
                                                          innermost: system.innermostAu)) }
    }
}
