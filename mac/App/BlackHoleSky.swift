import MetalKit
import PlanetRender
import simd

/// The app's space backdrop (Milky Way, nebulae, catalog stars) baked into a cube map in the world frame, so
/// PlanetKit's black hole can lens the real sky (PlanetKit 0.10, `backgroundTexture`).
@MainActor
final class SkyCubeCache {
    private(set) var texture: MTLTexture?
    private var depth: MTLTexture?
    private var key = ""
    /// Face size: the lens magnifies the sky near the shadow, so a little above the screen's pixels per radian.
    let size = 1536

    /// Cube face cameras, Metal's face order (+X, -X, +Y, -Y, +Z, -Z): look direction and up vector.
    static let faces: [(forward: SIMD3<Float>, up: SIMD3<Float>)] = [
        (SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(-1, 0, 0), SIMD3(0, 1, 0)),
        (SIMD3(0, 1, 0), SIMD3(0, 0, -1)), (SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
        (SIMD3(0, 0, 1), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(0, 1, 0)),
    ]

    /// View matrix of a face. Cube maps are left-handed, so camera x is mirrored.
    static func faceView(_ face: Int) -> simd_float4x4 {
        let f = faces[face].forward, up = faces[face].up
        let r = simd_normalize(simd_cross(f, up)), u = simd_cross(r, f)
        let view = simd_float4x4(columns: (SIMD4(r.x, u.x, -f.x, 0), SIMD4(r.y, u.y, -f.y, 0),
                                           SIMD4(r.z, u.z, -f.z, 0), SIMD4(0, 0, 0, 1)))
        return simd_float4x4(diagonal: SIMD4(-1, 1, 1, 1)) * view
    }

    /// Whether the cube must be re-rendered for `key` (system, loaded packs, nebula filter).
    func needsBake(_ key: String) -> Bool { key != self.key || texture == nil }

    /// Render targets for a bake; the caller draws each face and then calls `finish`.
    func targets(device: MTLDevice, color: MTLPixelFormat, depthFormat: MTLPixelFormat) -> (MTLTexture, MTLTexture)? {
        if texture == nil || texture?.pixelFormat != color {
            let d = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: color, size: size, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
            texture = device.makeTexture(descriptor: d)
            let z = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: depthFormat, width: size, height: size, mipmapped: false)
            z.usage = [.renderTarget]; z.storageMode = .private
            depth = device.makeTexture(descriptor: z)
        }
        guard let texture, let depth else { return nil }
        return (texture, depth)
    }

    func finish(_ key: String) { self.key = key }
}

@MainActor
extension WorldRenderer {
    /// Bakes the backdrop seen from `system` into the cube (only when the system, packs or nebula filter change).
    func bakeBlackHoleSky(view: MTKView, command: MTLCommandBuffer, system: StarSystem) -> MTLTexture? {
        guard let device = view.device else { return nil }
        var filter = model.nebulaFilter
        if !world.showSkyNebulae { filter.enabled = false }
        let key = "\(system.id)#\(model.starsGeneration)#\(filter)"
        guard skyCube.needsBake(key) else { return skyCube.texture }
        guard let (cube, depth) = skyCube.targets(device: device, color: view.colorPixelFormat,
                                                 depthFormat: view.depthStencilPixelFormat) else { return nil }
        for face in 0..<6 {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = cube
            pass.colorAttachments[0].slice = face
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            pass.colorAttachments[0].storeAction = .store
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            let side = CGFloat(skyCube.size)
            let f = WorldFrame(encoder: encoder, size: CGSize(width: side, height: side), scale: 1, time: 0)
            drawSpaceBackdrop(f, camera: world.camera, frame: Self.eclipticFrame, exposure: 1,
                              lens: (view: SkyCubeCache.faceView(face), fovY: .pi / 2))
            encoder.endEncoding()
        }
        skyCube.finish(key)
        return cube
    }

    /// Sky labels and star picks with PlanetKit's camera (unlensed directions; the lens only shifts stars near the hole).
    func publishBlackHoleSkyProjection(_ f: WorldFrame, bridge: BlackHoleBridge, drawableSize: CGSize) {
        guard let matrices = bridge.cameraMatrices(size: drawableSize) else { world.skyProjection = nil; return }
        var rotation = matrices.view
        rotation.columns.3 = SIMD4(0, 0, 0, 1)
        publishSkyProjection(f, viewProjection: matrices.projection * rotation, frame: Self.eclipticFrame,
                             horizon: false, limit: 6.5)
    }
}
