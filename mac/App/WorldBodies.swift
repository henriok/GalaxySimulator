import MetalKit
import simd

@MainActor
extension WorldRenderer {
    /// One planet: body (terrain mesh or procedural sphere), clouds, atmosphere, rings and optionally moons.
    func drawBody(_ f: WorldFrame, planet: Planet, systemID: String, center: SIMD3<Float>, radius: Float, detail: Int,
                  uniforms: inout WorldUniforms, moons: Bool) {
        let tilt = rotation(axis: SIMD3(0, 0, 1), angle: -Float((planet.axialTiltDeg ?? 0) * .pi / 180))
        let body = planetBodyRotation(planet, days: world.days)
        let terrain = meshes.terrain(planet, systemID: systemID, detail: detail)
        let mesh = terrain ?? meshes.sphere
        var object = planetObject(planet, model: translation(center) * body * scaling(radius), spin: body, center: center, radius: radius,
                                  seed: Float(stableHash(planet.id) % 1000) / 10, hasTerrainMesh: terrain != nil)
        (object.ringNormal, object.ringInfo) = ringShadowInfo(planet, bodyTilt: tilt, radius: radius)
        f.encoder.setDepthStencilState(pipelines.depthOn)
        f.encoder.setCullMode(.back)
        drawMesh(f, mesh, object: &object, pipeline: pipelines.planet)
        // Moons: small lit spheres; the nearest one can cast an eclipse shadow on the planet (and vice versa).
        if moons, let list = planet.moons, !list.isEmpty {
            let planetKm = planet.radiusEarth * 6371
            for (index, moon) in list.prefix(6).enumerated() {
                let distance = Float(SchematicScale.moonDistance(km: moon.distanceKm, planetRadiusKm: planetKm, index: index)) * radius
                let period = 2 * Double.pi * sqrt(pow(moon.distanceKm, 3) / (398_600 * (planet.massEarth ?? 1)))  / 86400
                let angle = Float(2 * .pi * world.days / max(period, 0.1) + Double(index) * 1.9)
                let offset = (tilt * SIMD4(cos(angle) * distance, 0, -sin(angle) * distance, 0))
                let moonCenter = center + SIMD3(offset.x, offset.y, offset.z)
                let moonRadius = max(radius * 0.06, Float(moon.radiusKm / planetKm) * radius * 1.6)
                var m = ObjectUniforms()
                m.model = translation(moonCenter) * scaling(moonRadius)
                m.center = SIMD4(moonCenter, moonRadius)
                m.color0 = SIMD4(color3(moon.color, SIMD3(repeating: 0.6)), 2)
                m.params.z = Float(index) * 7.3
                m.occluder = SIMD4(center, radius)
                drawMesh(f, meshes.lowSphere, object: &m, pipeline: pipelines.planet)
            }
        }
        let atmosphere = planet.atmosphere
        if let atmosphere, atmosphere.cloudCover > 0, terrain != nil || planet.surface == nil && planet.bands == nil {
            var clouds = object
            clouds.model = translation(center) * body * scaling(radius * 1.012)
            clouds.color1 = vec4(atmosphere.cloudColor, SIMD3(repeating: 1), atmosphere.cloudCover)
            f.encoder.setDepthStencilState(pipelines.depthRead)
            drawMesh(f, meshes.sphere, object: &clouds, pipeline: pipelines.cloud)
        }
        if let atmosphere, atmosphere.thickness > 0 {
            var glow = object
            glow.model = translation(center) * scaling(radius * (1 + 0.04 * atmosphere.thickness + 0.02))
            glow.color2 = SIMD4(color3(atmosphere.color, SIMD3(0.4, 0.6, 1)), atmosphere.thickness)
            f.encoder.setDepthStencilState(pipelines.depthRead)
            f.encoder.setCullMode(.front)
            drawMesh(f, meshes.sphere, object: &glow, pipeline: pipelines.atmosphere)
            f.encoder.setCullMode(.back)
            drawMesh(f, meshes.sphere, object: &glow, pipeline: pipelines.atmosphere)
        }
        drawRings(f, planet, object: object, bodyTilt: tilt, center: center, radius: radius)
        f.encoder.setCullMode(.back)
    }

    // MARK: Planet view

    /// The planet at the origin with radius 1, lit by the star from its true schematic direction.
    func drawPlanet(_ f: WorldFrame, system: StarSystem, planet: Planet) {
        let camera = world.camera
        drawSpaceBackdrop(f, camera: camera, frame: Self.eclipticFrame, exposure: 1)
        let position = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
        let toStar = simd_normalize(-position)
        let light = SIMD3<Float>(toStar * 400)
        var uniforms = worldUniforms(f, camera: camera, light: light, lightRadius: 2, star: system.star, ambient: 0.012, exposure: 1)
        setWorld(f, &uniforms)
        // Detail follows the zoom: a finer mesh close to the surface.
        let detail = camera.radius < 2.2 ? world.meshDetail : 6
        world.planetOrientation = simd_double3x3(planetBodyRotation(planet, days: world.days))
        drawBody(f, planet: planet, systemID: system.id, center: .zero, radius: 1, detail: detail, uniforms: &uniforms, moons: true)
        // The star as a distant glowing disk in its direction.
        f.encoder.setCullMode(.none)
        drawGlows(f, [GlowInstance(center: SIMD4(light, 18), color: SIMD4(color3(system.star.color, SIMD3(1, 0.9, 0.75)), 1.6))], camera: camera)
    }
}

extension simd_double3x3 {
    init(_ m: simd_float4x4) {
        self.init(columns: (SIMD3<Double>(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)),
                            SIMD3<Double>(SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)),
                            SIMD3<Double>(SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
    }
}
