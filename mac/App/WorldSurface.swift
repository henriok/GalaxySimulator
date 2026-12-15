import MetalKit
import simd

@MainActor
extension WorldRenderer {
    static func poleICRS(_ planet: Planet) -> SIMD3<Double> { planetPoleICRS(planet) }

    /// ICRS -> local render frame (x = west so that x, y, z = right-handed with y up, z north; looking south east is left).
    func surfaceFrame(_ planet: Planet, days: Double) -> simd_double3x3 {
        // Phase chosen so that Jorden's sidereal time at days = 0 is about 0h (vernal equinox on the meridian at lon 0).
        let angle = spinAngle(rotationHours: planet.rotationHours, days: days)
        let horizon = horizonMatrix(pole: Self.poleICRS(planet), rotationAngle: angle, latDeg: world.observerLat, lonDeg: world.observerLon)
        // Rows (east, up, north) -> (west, up, north).
        let flip = simd_double3x3(diagonal: SIMD3(-1, 1, 1))
        return flip * horizon
    }

    /// Direction of the system's star in ICRS as seen from the planet (opposite the planet's heliocentric direction).
    func starDirectionICRS(_ system: StarSystem, planet: Planet) -> SIMD3<Double> {
        let p = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
        let world = SIMD3<Float>(simd_normalize(-p))
        // World -> ICRS is the inverse of the ecliptic frame.
        let icrs = Self.eclipticFrame.transpose * SIMD4(world, 0)
        return simd_normalize(SIMD3<Double>(Double(icrs.x), Double(icrs.y), Double(icrs.z)))
    }

    func drawSurface(_ f: WorldFrame, system: StarSystem, planet: Planet) {
        let frame = surfaceFrame(planet, days: world.days)
        let sun = frame * starDirectionICRS(system, planet: planet)
        let altitude = asin(max(-1, min(1, sun.y)))
        let atmosphere = planet.atmosphere
        let hasAir = (atmosphere?.thickness ?? 0) > 0.05
        let daylight = hasAir ? daylightFactor(sunAltitude: altitude) : 0
        // Look direction: yaw 0 = north (+z), increasing towards east (-x).
        let yaw = world.lookYaw, pitch = world.lookPitch
        let forward = SIMD3<Float>(Float(-sin(yaw) * cos(pitch)), Float(sin(pitch)), Float(cos(yaw) * cos(pitch)))
        let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        let up = simd_cross(right, forward)
        let view = simd_float4x4(columns: (SIMD4(right.x, up.x, -forward.x, 0), SIMD4(right.y, up.y, -forward.y, 0),
                                           SIMD4(right.z, up.z, -forward.z, 0), SIMD4(0, 0, 0, 1)))
        let fov = Float(world.surfaceFieldOfView * .pi / 180)
        var viewProjection = perspective(aspect: Float(f.size.width / max(f.size.height, 1)), near: 0.1, far: 10, fov: fov) * view
        var sky = SkyUniforms()
        let pole = SIMD3<Float>(frame * galacticNorthPole), centre = SIMD3<Float>(frame * world.skyGalacticCentre)
        sky.milkyPole = SIMD4(pole, 0.16)
        sky.milkyCenter = SIMD4(centre, 1)
        sky.inverseViewProjection = viewProjection.inverse
        // Physical angular radius: atan(R * R☉ / a). Solen from Jorden 0.267°; a 0.02° floor keeps tiny discs drawable.
        let angular = stellarAngularRadius(radiusSolar: system.star.radiusSolar, distanceAu: planet.semiMajorAxisAu)
        sky.sunDirection = SIMD4(SIMD3<Float>(sun), Float(max(angular, 0.02 * .pi / 180)))
        // Daylight follows the insolation (L / a²) and the star's blackbody colour: a red dwarf gives a dimmer, redder sky.
        let flux = insolation(luminositySolar: system.star.luminositySolar, distanceAu: planet.semiMajorAxisAu)
        let starColor = system.star.lightColor
        let brightness = Float(min(max(pow(flux, 0.25), 0.3), 1.4))
        let airColor = color3(atmosphere?.color, SIMD3(0.35, 0.6, 1)) * simd_mix(SIMD3(repeating: 1), starColor, SIMD3(repeating: 0.6)) * brightness
        let d = Float(daylight)
        sky.zenithColor = SIMD4(airColor * 0.45 * d * d + SIMD3(0.002, 0.003, 0.008), d)
        sky.horizonColor = SIMD4(simd_mix(airColor, starColor * brightness, SIMD3(repeating: 0.45)) * 0.8 * d + SIMD3(0.006, 0.008, 0.015),
                                 Float(hasAir ? 1 - 0.85 * daylight : 1))
        let ground = planet.surface.map { color3($0.palette.low, SIMD3(0.3, 0.35, 0.2)) } ?? SIMD3(0.35, 0.3, 0.25)
        sky.groundColor = SIMD4(ground * simd_mix(SIMD3(repeating: 1), starColor, SIMD3(repeating: 0.5)), 1)
        let limit = skyMagnitudeLimit(daylight: daylight, hasAtmosphere: hasAir)
        sky.sunColor = SIMD4(starColor * brightness, Float(limit))
        sky.viewport = SIMD4(Float(f.size.width) * f.scale, Float(f.size.height) * f.scale, f.scale, f.time)
        f.encoder.setDepthStencilState(pipelines.depthOff)
        f.encoder.setCullMode(.none)
        f.encoder.setRenderPipelineState(pipelines.sky)
        f.encoder.setFragmentBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        var starFrame = float4x4(frame)
        starFrame.columns.3.x = 1  // horizon on (read by skyStarVertex)
        // Nebulae only once the sky is dark enough to show them.
        if daylight < 0.35 { drawSkyNebulae(f, viewProjection: &viewProjection, sky: &sky, frame: starFrame) }
        drawSkyStars(f, viewProjection: &viewProjection, sky: &sky, frame: starFrame)
        drawLocalSky(f, system: system, planet: planet, frame: frame, viewProjection: &viewProjection, sky: &sky, limit: limit)
        publishSkyProjection(f, viewProjection: viewProjection, frame: float4x4(frame), horizon: true, limit: limit)
        world.sunAltitudeDeg = altitude * 180 / .pi
        world.sunAzimuthDeg = (atan2(-sun.x, sun.z) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        // -GSLookAtStar YES (screenshots): face the star once it is drawn.
        if world.lookAtStarOnce {
            world.lookAtStarOnce = false
            world.lookYaw = world.sunAzimuthDeg * .pi / 180
            world.lookPitch = min(1.4, max(-0.5, altitude))
        }
    }

    /// The planet's moons (lit discs with phase) and the other planets (points) brighter than the sky's limit.
    func drawLocalSky(_ f: WorldFrame, system: StarSystem, planet: Planet, frame: simd_double3x3,
                      viewProjection: inout simd_float4x4, sky: inout SkyUniforms, limit: Double) {
        // World (ecliptic) -> ICRS -> local horizon frame.
        let e = Self.eclipticFrame
        func column(_ c: SIMD4<Float>) -> SIMD3<Double> { SIMD3(Double(c.x), Double(c.y), Double(c.z)) }
        let toWorld = simd_double3x3(columns: (column(e.columns.0), column(e.columns.1), column(e.columns.2)))
        let toICRS = toWorld.transpose
        let local = frame * toICRS
        let bodies = localSkyBodies(system: system, planet: planet, days: world.days).filter { $0.magnitude <= limit + ($0.isMoon ? 3 : 0) }
        let moons = bodies.filter(\.isMoon).map { body -> SkyMoonRecord in
            let d = local * body.direction, s = local * body.toStar
            // Brightness of the lit side: full in darkness, fainter against a bright day sky.
            let brightness = Float(min(1.6, 0.6 + 0.25 * max(0, -body.magnitude - 5)))
            return SkyMoonRecord(direction: SIMD4(SIMD3<Float>(d), Float(body.angularRadius)),
                                 toStar: SIMD4(SIMD3<Float>(s), brightness), color: SIMD4(body.color, 1))
        }
        if !moons.isEmpty {
            var list = moons
            f.encoder.setRenderPipelineState(pipelines.skyMoon)
            f.encoder.setVertexBytes(&list, length: MemoryLayout<SkyMoonRecord>.stride * list.count, index: 0)
            f.encoder.setVertexBytes(&viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: list.count)
        }
        // Planets as stars: the star shader with directions already in the local frame (identity frame, horizon on).
        let points = bodies.filter { !$0.isMoon }.map { body in
            SkyStarRecord(direction: SIMD4(SIMD3<Float>(local * body.direction), Float(body.magnitude)), color: SIMD4(body.color, 1))
        }
        guard !points.isEmpty else { return }
        var list = points
        var identity = matrix_identity_float4x4
        identity.columns.3.x = 1
        f.encoder.setRenderPipelineState(pipelines.skyStar)
        f.encoder.setVertexBytes(&list, length: MemoryLayout<SkyStarRecord>.stride * list.count, index: 0)
        f.encoder.setVertexBytes(&viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        f.encoder.setVertexBytes(&sky, length: MemoryLayout<SkyUniforms>.stride, index: 2)
        f.encoder.setVertexBytes(&identity, length: MemoryLayout<simd_float4x4>.stride, index: 3)
        f.encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: list.count)
    }
}
