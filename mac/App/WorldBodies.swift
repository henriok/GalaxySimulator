import MetalKit
import simd

@MainActor
extension WorldRenderer {
    /// One planet: body (terrain mesh or procedural sphere), clouds, atmosphere, rings and optionally moons.
    func drawBody(_ f: WorldFrame, planet: Planet, systemID: String, center: SIMD3<Float>, radius: Float, detail: Int,
                  uniforms: inout WorldUniforms, moons: Bool, summary: MTLTexture? = nil) {
        let tilt = rotation(axis: SIMD3(0, 0, 1), angle: -Float((planet.axialTiltDeg ?? 0) * .pi / 180))
        let body = planetBodyRotation(planet, days: world.days)
        // A PlanetKit summary map replaces the built-in surface (and its clouds, which the map includes).
        let terrain = summary == nil ? meshes.terrain(planet, systemID: systemID, detail: detail) : nil
        let mesh = terrain ?? meshes.sphere
        var object = planetObject(planet, model: translation(center) * body * scaling(radius), spin: body, center: center, radius: radius,
                                  seed: Float(stableHash(planet.id) % 1000) / 10, hasTerrainMesh: terrain != nil)
        (object.ringNormal, object.ringInfo) = ringShadowInfo(planet, bodyTilt: tilt, radius: radius)
        f.encoder.setDepthStencilState(pipelines.depthOn)
        f.encoder.setCullMode(.back)
        if let summary { f.encoder.setFragmentTexture(summary, index: 0) }
        drawMesh(f, mesh, object: &object, pipeline: summary == nil ? pipelines.planet : pipelines.summary)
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
        if summary == nil, let atmosphere, atmosphere.cloudCover > 0, terrain != nil || planet.surface == nil && planet.bands == nil {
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
        let flux = insolation(luminositySolar: system.star.luminositySolar, distanceAu: planet.semiMajorAxisAu)
        let lightColor = stellarLight(teffK: system.star.teffK, insolation: flux)
        var uniforms = worldUniforms(f, camera: camera, light: light, lightRadius: 2, lightColor: lightColor, ambient: 0.012, exposure: 1)
        setWorld(f, &uniforms)
        // Detail follows the zoom: a finer mesh close to the surface.
        let detail = camera.radius < 2.2 ? world.meshDetail : 6
        world.planetOrientation = simd_double3x3(planetBodyRotation(planet, days: world.days))
        drawBody(f, planet: planet, systemID: system.id, center: .zero, radius: 1, detail: detail, uniforms: &uniforms, moons: true)
        // The star at its true angular size seen from the planet (a bright core of radius 400 tan θ at
        // distance 400), inside a wider glow whose size follows the brightness.
        f.encoder.setCullMode(.none)
        let angular = stellarAngularRadius(radiusSolar: system.star.radiusSolar, distanceAu: planet.semiMajorAxisAu)
        let disc = Float(400 * tan(max(angular, 0.0005)))
        let color = system.star.lightColor
        let halo = Float(min(max(pow(flux, 0.25), 0.4), 2.5))
        drawGlows(f, [GlowInstance(center: SIMD4(light, disc * 6 + 10 * halo), color: SIMD4(color, 0.9 * halo)),
                      GlowInstance(center: SIMD4(light, disc * 1.25), color: SIMD4(color, 6))], camera: camera)
    }
}

@MainActor
extension WorldRenderer {
    /// Planet view via PlanetKit: the app's sky (matched to PlanetKit's camera), then PlanetKit's planet and star
    /// in a second pass on the same drawable. Ends the frame's encoder; false (encoder untouched) when PlanetKit
    /// cannot build this planet, so the caller falls back to `drawPlanet`.
    func drawPlanetKit(_ f: WorldFrame, view: MTKView, command: MTLCommandBuffer, pass: MTLRenderPassDescriptor,
                       bridge: PlanetKitBridge, system: StarSystem, planet: Planet) -> Bool {
        let camera = world.camera
        guard let lens = bridge.lens(planet: planet, system: system, camera: camera, size: view.drawableSize) else { return false }
        drawSpaceBackdrop(f, camera: camera, frame: Self.eclipticFrame, exposure: 1, lens: lens)
        f.encoder.endEncoding()
        let position = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
        let toStar = simd_normalize(-position)
        let spin = spinAngle(rotationHours: planet.rotationHours, days: world.days)
        let tilt = -Float(planet.axialTiltDeg ?? 0)
        world.planetOrientation = PlanetKitBridge.orientation(spec: tilt, spin: spin)
        _ = bridge.encode(view, command: command, pass: pass, planet: planet, system: system,
                          camera: camera, toStar: toStar, spin: spin)
        return true
    }
}

extension simd_double3x3 {
    init(_ m: simd_float4x4) {
        self.init(columns: (SIMD3<Double>(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)),
                            SIMD3<Double>(SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)),
                            SIMD3<Double>(SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
    }
}
