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

extension JSONValue {
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var floats: [Float]? { if case .array(let a) = self { a.compactMap { $0.number.map(Float.init) } } else { nil } }
}
