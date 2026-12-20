import MetalKit
import simd

// Layouts must match Worlds.metal.
struct WorldUniforms {
    var viewProjection: simd_float4x4
    var cameraPosition: SIMD4<Float>
    var lightPosition: SIMD4<Float>
    var lightColor: SIMD4<Float>
    var viewport: SIMD4<Float>
}

struct ObjectUniforms {
    var model = matrix_identity_float4x4
    var spin = matrix_identity_float4x4
    var center = SIMD4<Float>.zero
    var color0 = SIMD4<Float>.zero
    var color1 = SIMD4<Float>.zero
    var color2 = SIMD4<Float>.zero
    var params = SIMD4<Float>.zero
    var storm = SIMD4<Float>.zero
    var stormColor = SIMD4<Float>.zero
    var ringNormal = SIMD4<Float>.zero
    var ringInfo = SIMD4<Float>.zero
    var occluder = SIMD4<Float>.zero
}

struct GlowInstance { var center: SIMD4<Float>; var color: SIMD4<Float> }

struct SkyUniforms {
    var milkyPole = SIMD4<Float>.zero
    var milkyCenter = SIMD4<Float>.zero
    var inverseViewProjection = matrix_identity_float4x4
    var sunDirection = SIMD4<Float>.zero
    var zenithColor = SIMD4<Float>.zero
    var horizonColor = SIMD4<Float>.zero
    var groundColor = SIMD4<Float>.zero
    var sunColor = SIMD4<Float>.zero
    var viewport = SIMD4<Float>.zero
}

struct SkyStarRecord { var direction: SIMD4<Float>; var color: SIMD4<Float> }
struct SkyMoonRecord { var direction: SIMD4<Float>; var toStar: SIMD4<Float>; var color: SIMD4<Float> }
struct SkyNebulaSprite { var direction: SIMD4<Float>; var color: SIMD4<Float>; var shape: SIMD4<Float> }

/// Display colour of a nebula type in the world-view skies (linear RGB).
func skyNebulaColor(_ kind: NebulaKind) -> SIMD3<Float> {
    switch kind {
    case .emission: SIMD3(1.0, 0.32, 0.42)
    case .reflection: SIMD3(0.35, 0.55, 1.0)
    case .dark: SIMD3(0, 0, 0)
    case .planetary: SIMD3(0.3, 0.9, 0.8)
    case .snr: SIMD3(0.9, 0.5, 0.45)
    }
}

/// GPU mesh: vertex + index buffers.
struct GPUMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let count: Int
}

/// Pipelines and shared meshes for the system, planet and surface views.
@MainActor
final class WorldPipelines {
    let planet: MTLRenderPipelineState
    let summary: MTLRenderPipelineState
    let cloud: MTLRenderPipelineState
    let atmosphere: MTLRenderPipelineState
    let ring: MTLRenderPipelineState
    let glow: MTLRenderPipelineState
    let line: MTLRenderPipelineState
    let belt: MTLRenderPipelineState
    let zone: MTLRenderPipelineState
    let sky: MTLRenderPipelineState
    let skyStar: MTLRenderPipelineState
    let skyNebula: MTLRenderPipelineState
    let skyMoon: MTLRenderPipelineState
    let depthOn: MTLDepthStencilState
    let depthRead: MTLDepthStencilState
    let depthOff: MTLDepthStencilState
    /// Reversed-Z (PlanetKit's depth convention), for drawing into its pass.
    let reversedOn: MTLDepthStencilState
    let reversedRead: MTLDepthStencilState

    init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat, depthFormat: MTLPixelFormat) throws {
        func make(_ vertex: String, _ fragment: String, blend: Int) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = pixelFormat
            d.depthAttachmentPixelFormat = depthFormat
            let c = d.colorAttachments[0]!
            switch blend {
            case 1: // alpha
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            case 2: // additive
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            case 3: // additive with alpha (lines)
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            default: break
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        planet = try make("planetVertex", "planetFragment", blend: 0)
        summary = try make("planetVertex", "summaryFragment", blend: 0)
        cloud = try make("planetVertex", "cloudFragment", blend: 1)
        atmosphere = try make("planetVertex", "atmosphereFragment", blend: 2)
        ring = try make("ringVertex", "ringFragment", blend: 1)
        glow = try make("glowVertex", "glowFragment", blend: 2)
        line = try make("lineVertex", "lineFragment", blend: 3)
        belt = try make("beltVertex", "beltFragment", blend: 3)
        zone = try make("zoneVertex", "zoneFragment", blend: 1)
        sky = try make("skyVertex", "skyFragment", blend: 0)
        skyStar = try make("skyStarVertex", "skyStarFragment", blend: 2)
        skyNebula = try make("skyNebulaVertex", "skyNebulaFragment", blend: 1)
        skyMoon = try make("skyMoonVertex", "skyMoonFragment", blend: 0)
        func depth(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = compare; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        depthOn = depth(.less, write: true)
        depthRead = depth(.less, write: false)
        depthOff = depth(.always, write: false)
        reversedOn = depth(.greater, write: true)
        reversedRead = depth(.greater, write: false)
    }
}

func makeGPUMesh(_ mesh: PlanetMesh, device: MTLDevice) -> GPUMesh? {
    guard let v = mesh.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
          let i = mesh.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
    else { return nil }
    return GPUMesh(vertices: v, indices: i, count: mesh.indices.count)
}

/// Annulus mesh in the XZ plane (as float4 x, z), radius 0...1 mapped to inner...outer by the shader's discard.
func ringMesh(segments: Int = 256) -> [SIMD4<Float>] {
    var vertices: [SIMD4<Float>] = []
    for i in 0..<segments {
        let a0 = Float(i) / Float(segments) * 2 * .pi, a1 = Float(i + 1) / Float(segments) * 2 * .pi
        let p0 = SIMD4<Float>(cos(a0), sin(a0), 0, 0), p1 = SIMD4<Float>(cos(a1), sin(a1), 0, 0)
        let q0 = p0 * 0.3, q1 = p1 * 0.3
        vertices += [q0, p0, p1, q0, p1, q1]
    }
    return vertices
}

func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
    var m = matrix_identity_float4x4; m.columns.3 = SIMD4(t, 1); return m
}
func scaling(_ s: Float) -> simd_float4x4 { simd_float4x4(diagonal: SIMD4(s, s, s, 1)) }
func rotation(axis: SIMD3<Float>, angle: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis))) }
func float4x4(_ m: simd_double3x3) -> simd_float4x4 {
    simd_float4x4(columns: (SIMD4(SIMD3<Float>(m.columns.0), 0), SIMD4(SIMD3<Float>(m.columns.1), 0),
                            SIMD4(SIMD3<Float>(m.columns.2), 0), SIMD4(0, 0, 0, 1)))
}
func vec4(_ v: [Float]?, _ fallback: SIMD3<Float>, _ w: Float = 0) -> SIMD4<Float> { SIMD4(color3(v, fallback), w) }
