import MetalKit
import simd

@MainActor
extension WorldRenderer {
    /// One planet: body (terrain mesh or procedural sphere), clouds, atmosphere, rings and optionally moons.
    func drawBody(_ f: WorldFrame, planet: Planet, systemID: String, center: SIMD3<Float>, radius: Float, detail: Int,
                  uniforms: inout WorldUniforms, moons: Bool, summary: MTLTexture? = nil) {
        let tilt = rotation(axis: SIMD3(0, 0, 1), angle: Float((planet.axialTiltDeg ?? 0) * .pi / 180))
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
        if moons {
            for (index, moon) in moonPlacements(planet, center: center, radius: radius, days: world.days).enumerated() {
                drawMoon(f, moon, index: index, occluder: SIMD4(center, radius))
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

    /// Schematic moon positions around a planet drawn at `center` with `radius` (first six moons).
    func moonPlacements(_ planet: Planet, center: SIMD3<Float>, radius: Float, days: Double)
        -> [(center: SIMD3<Float>, radius: Float, color: SIMD3<Float>)] {
        guard let list = planet.moons, !list.isEmpty else { return [] }
        let tilt = rotation(axis: SIMD3(0, 0, 1), angle: Float((planet.axialTiltDeg ?? 0) * .pi / 180))
        let planetKm = planet.radiusEarth * 6371
        return list.prefix(6).enumerated().map { index, moon in
            let distance = Float(SchematicScale.moonDistance(km: moon.distanceKm, planetRadiusKm: planetKm, index: index)) * radius
            let angle = Float(moonOrbitAngle(moon, planet: planet, index: index, days: days))
            let offset = tilt * SIMD4(cos(angle) * distance, 0, -sin(angle) * distance, 0)
            let moonRadius = max(radius * 0.06, Float(moon.radiusKm / planetKm) * radius * 1.6)
            return (center + SIMD3(offset.x, offset.y, offset.z), moonRadius, color3(moon.color, SIMD3(repeating: 0.6)))
        }
    }

    func drawMoon(_ f: WorldFrame, _ moon: (center: SIMD3<Float>, radius: Float, color: SIMD3<Float>), index: Int, occluder: SIMD4<Float>) {
        var m = ObjectUniforms()
        m.model = translation(moon.center) * scaling(moon.radius)
        m.center = SIMD4(moon.center, moon.radius)
        m.color0 = SIMD4(moon.color, 2)
        m.params.z = Float(index) * 7.3
        m.occluder = occluder
        drawMesh(f, meshes.lowSphere, object: &m, pipeline: pipelines.planet)
    }

    // MARK: Planet view

    /// The planet at the origin with radius 1, lit by the star from its true schematic direction.
    func drawPlanet(_ f: WorldFrame, system: StarSystem, planet: Planet) {
        let camera = world.camera
        drawSpaceBackdrop(f, camera: camera, frame: Self.eclipticFrame, exposure: 1)
        let position = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
        let spin = spinAngle(rotationHours: planet.rotationHours, days: world.days)
        // PlanetKit's world: the app's world turned so PlanetKit's pole is the planet's true pole (see poleTwist).
        let untwist = poleTwist(planet, spin: spin).transpose
        let untwist4 = float4x4(untwist)
        let toStar = untwist * simd_normalize(-position)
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
        guard let lens = bridge.lens(planet: planet, system: system, camera: camera, size: view.drawableSize),
              let matrices = bridge.matrices(planet: planet, system: system, camera: camera, size: view.drawableSize) else { return false }
        let position = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
        let spin = spinAngle(rotationHours: planet.rotationHours, days: world.days)
        // PlanetKit's world: the app's world turned so PlanetKit's pole is the planet's true pole (see poleTwist).
        let untwist = poleTwist(planet, spin: spin).transpose
        let untwist4 = float4x4(untwist)
        let toStar = untwist * simd_normalize(-position)
        let light = SIMD3<Float>(toStar * 400)
        let flux = insolation(luminositySolar: system.star.luminositySolar, distanceAu: planet.semiMajorAxisAu)
        let eye = SIMD3<Float>(matrices.position)
        // PlanetKit's camera in the app's uniforms (camera-relative view; the planet at the origin with radius 1).
        func uniforms(_ g: WorldFrame) -> WorldUniforms {
            var u = worldUniforms(g, camera: camera, light: light, lightRadius: 2,
                                  lightColor: stellarLight(teffK: system.star.teffK, insolation: flux), ambient: 0.012, exposure: 1)
            u.viewProjection = matrices.projection * matrices.view * translation(-eye)
            u.cameraPosition = SIMD4(eye, f.time)
            return u
        }
        // Moons beyond the plane of the planet's limb are behind it: drawn before PlanetKit, so the planet and its
        // atmosphere (which writes no depth) cover them. Moons in front are drawn after, depth-tested against the planet.
        let eyeDistance = simd_length(eye)
        let axis = -eye / max(eyeDistance, 1e-6)
        let limb = (eyeDistance * eyeDistance - 1) / max(eyeDistance, 1e-6)
        let moons = moonPlacements(planet, center: .zero, radius: 1, days: world.days).enumerated()
            .map { item -> (index: Int, moon: (center: SIMD3<Float>, radius: Float, color: SIMD3<Float>), depth: Float) in
                var moon = item.element
                let c = untwist4 * SIMD4(moon.center, 0)
                moon.center = SIMD3(c.x, c.y, c.z)
                return (item.offset, moon, simd_dot(moon.center - eye, axis))
            }
        let behind = moons.filter { $0.depth > limb }.sorted { $0.depth > $1.depth }
        let front = moons.filter { $0.depth <= limb }

        drawSpaceBackdrop(f, camera: camera, frame: untwist4 * Self.eclipticFrame, exposure: 1, lens: lens)
        if !behind.isEmpty {
            var u = uniforms(f)
            setWorld(f, &u)
            f.encoder.setDepthStencilState(pipelines.depthOff)
            f.encoder.setCullMode(.back)
            for m in behind { drawMoon(f, m.moon, index: m.index, occluder: SIMD4(0, 0, 0, 1)) }
        }
        f.encoder.endEncoding()
        world.planetOrientation = PlanetKitBridge.orientation(spec: Float(planet.axialTiltDeg ?? 0), spin: spin)
        _ = bridge.encode(view, command: command, pass: pass, planet: planet, system: system,
                          camera: camera, toStar: toStar, spin: spin)
        // Third pass on PlanetKit's colour and reversed-Z depth: moons in front and the star's glow.
        pass.colorAttachments[0].loadAction = .load
        pass.depthAttachment.loadAction = .load
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return true }
        encoder.setFrontFacing(.counterClockwise)
        let g = WorldFrame(encoder: encoder, size: f.size, scale: f.scale, time: f.time)
        var u = uniforms(g)
        setWorld(g, &u)
        encoder.setDepthStencilState(pipelines.reversedOn)
        encoder.setCullMode(.back)
        for m in front { drawMoon(g, m.moon, index: m.index, occluder: SIMD4(0, 0, 0, 1)) }
        // The star: PlanetKit draws its true-size disc; the app adds the glow so it reads at any size.
        encoder.setCullMode(.none)
        let angular = stellarAngularRadius(radiusSolar: system.star.radiusSolar, distanceAu: planet.semiMajorAxisAu)
        let disc = Float(400 * tan(max(angular, 0.0005)))
        let color = system.star.lightColor
        let halo = Float(min(max(pow(flux, 0.25), 0.4), 2.5))
        drawGlows(g, [GlowInstance(center: SIMD4(light, disc * 6 + 10 * halo), color: SIMD4(color, 0.9 * halo)),
                      GlowInstance(center: SIMD4(light, disc * 1.25), color: SIMD4(color, 6))],
                  camera: camera, depth: pipelines.reversedRead)
        encoder.endEncoding()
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
