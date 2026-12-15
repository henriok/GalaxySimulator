import MetalKit
import simd

/// Per-frame inputs shared by the world view draw functions.
struct WorldFrame {
    let encoder: MTLRenderCommandEncoder
    let size: CGSize
    let scale: Float
    let time: Float
}

@MainActor
extension WorldRenderer {
    /// Space backdrop for the system and planet views: the procedural Milky Way and the catalog stars at infinity.
    /// `lens` replaces the camera's view and field of view (PlanetKit's camera in the planet view).
    func drawSpaceBackdrop(_ f: WorldFrame, camera: WorldCamera, frame: simd_float4x4, exposure: Float,
                           lens: (view: simd_float4x4, fovY: Float)? = nil) {
        let view = lens?.view ?? camera.view()
        var rotationOnly = view; rotationOnly.columns.3 = SIMD4(0, 0, 0, 1)
        let projection = perspective(aspect: Float(f.size.width / max(f.size.height, 1)), near: 0.1, far: 10,
                                     fov: lens?.fovY ?? .pi / 4)
        var viewProjection = projection * rotationOnly
        var sky = SkyUniforms()
        let pole = frame * SIMD4(SIMD3<Float>(galacticNorthPole), 0), centre = frame * SIMD4(SIMD3<Float>(world.skyGalacticCentre), 0)
        sky.milkyPole = SIMD4(pole.x, pole.y, pole.z, 0.07)
        sky.milkyCenter = SIMD4(centre.x, centre.y, centre.z, 0)
        sky.inverseViewProjection = viewProjection.inverse
        sky.groundColor.w = exposure
        sky.horizonColor.w = 1
        sky.sunColor.w = 6.5
        sky.viewport = SIMD4(Float(f.size.width) * f.scale, Float(f.size.height) * f.scale, f.scale, f.time)
        f.encoder.setDepthStencilState(pipelines.depthOff)
        f.encoder.setRenderPipelineState(pipelines.sky)
        f.encoder.setFragmentBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        drawSkyNebulae(f, viewProjection: &viewProjection, sky: &sky, frame: frame)
        drawSkyStars(f, viewProjection: &viewProjection, sky: &sky, frame: frame)
        publishSkyProjection(f, viewProjection: viewProjection, frame: frame, horizon: false, limit: 6.5)
    }

    /// Stores the ICRS -> screen mapping for picking and labels (main actor, read by the view and overlay).
    func publishSkyProjection(_ f: WorldFrame, viewProjection: simd_float4x4, frame: simd_float4x4, horizon: Bool, limit: Double) {
        let m = simd_double3x3(frame)
        world.skyProjection = SkyProjection(frame: m, viewProjection: simd_double4x4(viewProjection), size: f.size,
                                            hidesBelowHorizon: horizon, magnitudeLimit: limit)
    }

    func drawSkyNebulae(_ f: WorldFrame, viewProjection: inout simd_float4x4, sky: inout SkyUniforms, frame: simd_float4x4) {
        guard let nebulaBuffer, nebulaCount > 0 else { return }
        var frame = frame
        f.encoder.setRenderPipelineState(pipelines.skyNebula)
        f.encoder.setVertexBuffer(nebulaBuffer, offset: 0, index: 0)
        f.encoder.setVertexBytes(&viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        f.encoder.setVertexBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 2)
        f.encoder.setVertexBytes(&frame, length: MemoryLayout<simd_float4x4>.stride, index: 3)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: nebulaCount)
    }

    func drawSkyStars(_ f: WorldFrame, viewProjection: inout simd_float4x4, sky: inout SkyUniforms, frame: simd_float4x4) {
        guard let skyBuffer, skyCount > 0 else { return }
        var frame = frame
        f.encoder.setRenderPipelineState(pipelines.skyStar)
        f.encoder.setVertexBuffer(skyBuffer, offset: 0, index: 0)
        f.encoder.setVertexBytes(&viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        f.encoder.setVertexBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 2)
        f.encoder.setVertexBytes(&frame, length: MemoryLayout<simd_float4x4>.stride, index: 3)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: skyCount)
    }

    func setWorld(_ f: WorldFrame, _ uniforms: inout WorldUniforms) {
        f.encoder.setVertexBytes(&uniforms, length: MemoryLayout<WorldUniforms>.stride, index: 1)
        f.encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WorldUniforms>.stride, index: 1)
    }

    func drawMesh(_ f: WorldFrame, _ mesh: GPUMesh, object: inout ObjectUniforms, pipeline: MTLRenderPipelineState) {
        f.encoder.setRenderPipelineState(pipeline)
        f.encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)
        f.encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
        f.encoder.setFragmentBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
        f.encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.count, indexType: .uint32, indexBuffer: mesh.indices, indexBufferOffset: 0)
    }

    func drawGlows(_ f: WorldFrame, _ glows: [GlowInstance], camera: WorldCamera, depth: MTLDepthStencilState? = nil) {
        guard !glows.isEmpty else { return }
        var billboard = matrix_identity_float4x4
        billboard.columns.0 = SIMD4(SIMD3<Float>(camera.right), 0)
        billboard.columns.1 = SIMD4(SIMD3<Float>(camera.up), 0)
        var glows = glows
        f.encoder.setRenderPipelineState(pipelines.glow)
        f.encoder.setDepthStencilState(depth ?? pipelines.depthRead)
        f.encoder.setVertexBytes(&glows, length: MemoryLayout<GlowInstance>.stride * glows.count, index: 0)
        f.encoder.setVertexBytes(&billboard, length: MemoryLayout<simd_float4x4>.stride, index: 2)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: glows.count)
    }

    func drawRings(_ f: WorldFrame, _ planet: Planet, object base: ObjectUniforms, bodyTilt: simd_float4x4, center: SIMD3<Float>, radius: Float) {
        guard let rings = planet.rings, let ringBuffer else { return }
        var o = base
        let outer = rings.outerRadius * radius
        o.model = translation(center) * bodyTilt * scaling(outer)
        let normal = (bodyTilt * SIMD4(0, 1, 0, 0))
        o.ringNormal = SIMD4(normal.x, normal.y, normal.z, rings.innerRadius * radius)
        let gap = rings.gaps.first ?? [0, 0]
        o.ringInfo = SIMD4(outer, rings.opacity, (gap.first ?? 0) * radius, (gap.last ?? 0) * radius)
        o.color0 = vec4(rings.color, SIMD3(0.85, 0.8, 0.7))
        f.encoder.setRenderPipelineState(pipelines.ring)
        f.encoder.setDepthStencilState(pipelines.depthRead)
        f.encoder.setCullMode(.none)
        f.encoder.setVertexBuffer(ringBuffer, offset: 0, index: 0)
        f.encoder.setVertexBytes(&o, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
        f.encoder.setFragmentBytes(&o, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: ringBuffer.length / MemoryLayout<SIMD4<Float>>.stride)
    }

    /// Ring parameters for the planet shader (ring shadow on the body).
    func ringShadowInfo(_ planet: Planet, bodyTilt: simd_float4x4, radius: Float) -> (SIMD4<Float>, SIMD4<Float>) {
        guard let rings = planet.rings else { return (.zero, .zero) }
        let n = bodyTilt * SIMD4(0, 1, 0, 0)
        let gap = rings.gaps.first ?? [0, 0]
        return (SIMD4(n.x, n.y, n.z, rings.innerRadius * radius),
                SIMD4(rings.outerRadius * radius, rings.opacity, (gap.first ?? 0) * radius, (gap.last ?? 0) * radius))
    }
}
