import Foundation
import PlanetCore

/// The app's survey view types (surface geography, bands, rings, atmosphere) read from a PlanetKit spec (#34).
/// The spec is what renders; these feed the info panels, the surface view's terrain and the system view's
/// schematic rings and glow, so every view tells the same story as the file.
enum SpecSurvey {
    static func rgb(_ c: SIMD3<Float>) -> [Float] { [c.x, c.y, c.z] }

    /// Galaxy Simulator's visual atmosphere scale (Earth 0.6), kept by the legacy conversion, else from density.
    static func atmosphere(_ s: PlanetSpec, _ ext: [String: JSONValue]) -> Planet.Atmosphere? {
        let thickness = ext["galaxySimulator.atmosphereThickness"]?.number.map(Float.init)
            ?? 0.6 * max(s.atmosphereDensity, 0).squareRoot()
        guard thickness > 0 || s.cloudCoverage > 0 else { return nil }
        return .init(color: rgb(s.atmosphereColor), thickness: thickness, cloudCover: s.cloudCoverage,
                     cloudColor: rgb(s.cloudColor))
    }

    static func bands(_ s: PlanetSpec) -> Planet.Bands? {
        guard s.fab.isGiant else { return nil }
        let storms = s.features.filter { $0.kind == .storm }.compactMap { f -> Planet.Storm? in
            guard let c = f.shape.center, c.count >= 2 else { return nil }
            return .init(name: f.name, lat: c[0], lon: c[1], sizeDeg: f.shape.extentDeg ?? 10,
                         color: f.color.map(rgb) ?? [0.8, 0.5, 0.4], note: f.note)
        }
        return .init(count: s.bandCount ?? 8, colors: (s.bandColors ?? [s.atmosphereColor]).map(rgb),
                     turbulence: s.bandTurbulence ?? 0.3, storms: storms)
    }

    static func rings(_ s: PlanetSpec) -> Planet.Rings? {
        guard s.hasRings else { return nil }
        return .init(innerRadius: s.ringInnerRadii, outerRadius: s.ringOuterRadii,
                     color: rgb(s.ringColor ?? SIMD3(0.85, 0.8, 0.7)), opacity: s.ringOpacity ?? 0.6,
                     gaps: s.ringGaps ?? [], note: s.ringNote)
    }

    /// Solid bodies only. Sea level: stored by the legacy conversion, else from the spec's water.
    static func surface(_ s: PlanetSpec, _ ext: [String: JSONValue]) -> Surface? {
        guard !s.fab.isGiant else { return nil }
        let seaLevel = ext["galaxySimulator.seaLevel"]?.number ?? (s.waterCoverage > 0.01 ? 0 : -1)
        let ocean = seaLevel > -0.99
        let cap = s.features.first { $0.kind == .iceCap }
        return Surface(
            seed: ext["galaxySimulator.terrainSeed"]?.number.map { Int($0) } ?? Int(truncatingIfNeeded: s.seed % 1_000_000_007),
            seaLevel: seaLevel,
            oceanFraction: ocean ? Double(s.waterCoverage) : nil, roughness: Double(s.roughness ?? 0.4),
            craters: Double(s.craterDensity),
            palette: .init(oceanDeep: ocean ? rgb(s.oceanColor) : nil,
                           oceanShallow: ocean ? s.shallowOceanColor.map(rgb) : nil,
                           low: rgb(s.rockColor), high: rgb(s.highlandColor ?? s.rockColor * 1.4)),
            iceCaps: cap.map { .init(lat: $0.latitudeDeg ?? 70, color: $0.color.map(rgb) ?? [0.95, 0.97, 1], note: $0.note) },
            continents: s.features.filter { $0.kind == .landmass }.map {
                .init(name: $0.name, elevation: $0.elevation ?? 0.3, note: $0.note ?? "", blobs: $0.shape.blobs ?? [])
            },
            ranges: s.features.filter { $0.kind == .range }.map {
                .init(name: $0.name, height: $0.height ?? 0.5, widthDeg: $0.widthDeg ?? 3, note: $0.note ?? "",
                      points: $0.shape.path ?? [])
            },
            regions: s.features.filter { $0.kind == .region }.compactMap { f -> Surface.Region? in
                guard let c = f.shape.center, c.count >= 2 else { return nil }
                return .init(name: f.name, biome: f.biome ?? "", lat: c[0], lon: c[1], extentDeg: f.shape.extentDeg ?? 10, note: f.note)
            })
    }
}

extension SpecSurvey {
    static func vec(_ c: [Float]?) -> SIMD3<Float>? { c.flatMap { $0.count >= 3 ? SIMD3($0[0], $0[1], $0[2]) : nil } }

    /// The other direction, for planets the app invents (archive and forged): their look written into the spec as
    /// PlanetKit fields and features, so PlanetKit draws what the surface view and the panels describe.
    static func write(atmosphere a: Planet.Atmosphere?, bands: Planet.Bands?, rings: Planet.Rings?, surface: Surface?,
                      to s: inout PlanetSpec, extensions ext: inout [String: JSONValue]) {
        if let a {
            s.atmosphereColor = vec(a.color) ?? s.atmosphereColor
            s.atmosphereDensity = GalaxySimulatorLegacyDensity.density(thickness: a.thickness)
            s.cloudCoverage = a.cloudCover
            if let c = vec(a.cloudColor) { s.cloudColor = c }
            ext["galaxySimulator.atmosphereThickness"] = .double(Double(a.thickness))
        }
        if let b = bands {
            s.bandCount = b.count
            s.bandColors = b.colors.compactMap(vec)
            s.bandTurbulence = b.turbulence
            for (i, st) in b.storms.enumerated() {
                s.features.append(PlanetFeature(id: "storm-\(i + 1)", kind: .storm, name: st.name, note: st.note,
                                                shape: .init(center: [st.lat, st.lon], extentDeg: st.sizeDeg), color: vec(st.color)))
            }
        }
        if let r = rings {
            s.hasRings = true; s.ringInnerRadii = r.innerRadius; s.ringOuterRadii = r.outerRadius
            s.ringColor = vec(r.color); s.ringOpacity = r.opacity; s.ringGaps = r.gaps; s.ringNote = r.note
        }
        guard let sf = surface else { return }
        ext["galaxySimulator.seaLevel"] = .double(sf.seaLevel)
        ext["galaxySimulator.terrainSeed"] = .int(Int64(sf.seed))
        s.waterCoverage = sf.hasOcean ? Float(sf.oceanFraction ?? 0.6) : 0
        s.roughness = Float(sf.roughness)
        if let c = sf.craters { s.craterDensity = Float(c) }
        s.rockColor = vec(sf.palette.low) ?? s.rockColor
        s.highlandColor = vec(sf.palette.high)
        if let c = vec(sf.palette.oceanDeep) { s.oceanColor = c }
        s.shallowOceanColor = vec(sf.palette.oceanShallow)
        if let cap = sf.iceCaps {
            s.features.append(PlanetFeature(id: "ice-caps", kind: .iceCap, name: "Polarisar", note: cap.note,
                                            color: vec(cap.color), latitudeDeg: cap.lat))
            s.iceCoverage = Float(1 - sin(min(abs(cap.lat), 90) * .pi / 180))
        } else { s.iceCoverage = 0 }
        for (i, c) in sf.continents.enumerated() {
            s.features.append(PlanetFeature(id: "land-\(i + 1)", kind: .landmass, name: c.name, note: c.note,
                                            shape: .init(blobs: c.blobs), elevation: c.elevation))
        }
        for (i, r) in sf.ranges.enumerated() {
            s.features.append(PlanetFeature(id: "range-\(i + 1)", kind: .range, name: r.name, note: r.note,
                                            shape: .init(path: r.points), height: r.height, widthDeg: r.widthDeg))
        }
        for (i, r) in sf.regions.enumerated() {
            s.features.append(PlanetFeature(id: "region-\(i + 1)", kind: .region, name: r.name, note: r.note,
                                            shape: .init(center: [r.lat, r.lon], extentDeg: r.extentDeg), biome: r.biome))
        }
    }
}

/// PlanetKit's atmosphere density (Earth = 1) from Galaxy Simulator's visual thickness (Earth = 0.6), as PlanetForge's
/// legacy conversion maps it, so invented planets and converted files agree.
enum GalaxySimulatorLegacyDensity {
    static func density(thickness t: Float) -> Float { let r = max(t, 0) / 0.6; return min(r * r, 10) }
}

extension JSONValue {
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var floats: [Float]? { if case .array(let a) = self { a.compactMap { $0.number.map(Float.init) } } else { nil } }
}
