import Foundation
import simd

/// Solar radius in astronomical units (IAU nominal R☉ / au).
let solarRadiusAu = 0.00465047
/// Nominal solar effective temperature (K).
let solarTeffK = 5772.0

/// Physical parameters of a host star, from the catalog, a star pack or a survey file.
struct StellarParameters: Equatable, Sendable {
    var teffK: Double
    var luminositySolar: Double
    var radiusSolar: Double
    var massSolar: Double?
    var spectralClass: String?

    /// Builds a consistent set from whatever is known. Teff falls back to the spectral class, the
    /// luminosity to the absolute magnitude, then main-sequence relations; the radius comes from
    /// Stefan-Boltzmann (R = sqrt(L) (5772/Teff)^2).
    static func derive(teffK: Double?, spectralClass: String?, luminositySolar: Double?, massSolar: Double?,
                       absoluteMagnitude: Double?) -> StellarParameters {
        let teff = teffK.flatMap { $0 > 500 ? $0 : nil } ?? spectralClass.flatMap(teffFromSpectralClass)
            ?? massSolar.map { solarTeffK * pow($0, 0.505) } ?? solarTeffK
        var luminosity = luminositySolar.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        if luminosity == nil, let absolute = absoluteMagnitude { luminosity = pow(10, -0.4 * (absolute - sunAbsoluteMagnitude)) }
        if luminosity == nil, let mass = massSolar { luminosity = pow(mass, mass < 0.43 ? 2.3 : 4) }
        // Main sequence from Teff alone: L ∝ Teff^~7 near the Sun (rough, only a last resort).
        var l = min(max(luminosity ?? pow(teff / solarTeffK, 7), 1e-6), 1e7)
        var radius = stellarRadius(luminosity: l, teffK: teff)
        // Cool dwarfs: the catalog luminosity comes from M_G without a bolometric correction, which is far too
        // faint for M dwarfs (TRAPPIST-1: 7.5e-5 instead of 5.5e-4). Use the empirical dwarf radius for Teff and
        // make the luminosity consistent with it. Giants (large Stefan-Boltzmann radius) keep their values.
        if teff < 4000, radius < 0.75, !isGiantClass(spectralClass) {
            radius = coolDwarfRadius(teffK: teff)
            l = radius * radius * pow(teff / solarTeffK, 4)
        }
        return StellarParameters(teffK: teff, luminositySolar: l, radiusSolar: radius,
                                 massSolar: massSolar, spectralClass: spectralClass)
    }
}

/// Luminosity classes I–IV in an MK type ("F8Ib", "K0III"), so cool giants are not treated as dwarfs.
func isGiantClass(_ spectralClass: String?) -> Bool {
    guard let text = spectralClass else { return false }
    return text.contains("III") || text.contains("II") || text.contains("Ia") || text.contains("Ib") || text.contains("IV")
}

/// Main-sequence radius (R☉) for a cool dwarf from its Teff (Pecaut & Mamajek 2013: M0V 3850 K 0.59 ... M9V 2400 K 0.10).
func coolDwarfRadius(teffK: Double) -> Double {
    let table: [(Double, Double)] = [(2300, 0.10), (2400, 0.104), (2570, 0.114), (2680, 0.12), (2810, 0.137), (2990, 0.18),
                                     (3060, 0.196), (3210, 0.27), (3410, 0.39), (3560, 0.46), (3700, 0.53), (3850, 0.588), (4000, 0.63)]
    if teffK <= table[0].0 { return table[0].1 }
    for (a, b) in zip(table, table.dropFirst()) where teffK <= b.0 {
        return a.1 + (b.1 - a.1) * (teffK - a.0) / (b.0 - a.0)
    }
    return table.last!.1
}

extension StellarParameters {
    /// From catalog metadata (temperature_k, spectral_class, luminosity_solar, mass_solar, absolute_magnitude).
    init(metadata: StarMetadata) {
        let f = metadata.fields
        if metadata.id == "sun" {
            self = StellarParameters(teffK: solarTeffK, luminositySolar: 1, radiusSolar: 1, massSolar: 1, spectralClass: "G2V")
            return
        }
        self = .derive(teffK: Double(f["temperature_k"] ?? ""), spectralClass: f["spectral_class"].flatMap { $0.isEmpty ? nil : $0 },
                       luminositySolar: Double(f["luminosity_solar"] ?? ""), massSolar: Double(f["mass_solar"] ?? ""),
                       absoluteMagnitude: Double(f["absolute_magnitude"] ?? ""))
    }
}

/// R/R☉ = sqrt(L/L☉) (T☉/Teff)^2, clamped to 0.05 (late M dwarfs, brown-dwarf edge) ... 2000 (red supergiants).
func stellarRadius(luminosity: Double, teffK: Double) -> Double {
    let r = sqrt(max(luminosity, 0)) * pow(solarTeffK / max(teffK, 1000), 2)
    return min(max(r, 0.05), 2000)
}

/// Effective temperature for an MK spectral class ("G2V", "M5.5Ve", "A0mA1Va", "K"); nil when unreadable.
/// Main-sequence calibration (Pecaut & Mamajek 2013, rounded).
func teffFromSpectralClass(_ text: String) -> Double? {
    let classes: [Character: [Double]] = [
        // Teff at subtypes 0, 5 (and linear in between), next class's 0 follows.
        "O": [44_000, 41_000], "B": [31_000, 15_500], "A": [9_700, 8_100], "F": [7_200, 6_500],
        "G": [5_900, 5_600], "K": [5_250, 4_450], "M": [3_850, 3_050], "L": [2_200, 1_700], "T": [1_300, 1_000],
    ]
    let order: [Character] = ["O", "B", "A", "F", "G", "K", "M", "L", "T"]
    let trimmed = text.trimmingCharacters(in: .whitespaces).uppercased()
    guard let letter = trimmed.first(where: { classes[$0] != nil }), let position = order.firstIndex(of: letter),
          let table = classes[letter] else { return nil }
    let rest = trimmed.drop { $0 != letter }.dropFirst()
    let digits = rest.prefix { $0.isNumber || $0 == "." }
    let subtype = min(max(Double(digits) ?? 5, 0), 9.5)
    let next = position + 1 < order.count ? classes[order[position + 1]]![0] : table[1] * 0.8
    // Piecewise linear: 0 -> table[0], 5 -> table[1], 10 -> next class's 0.
    return subtype <= 5 ? table[0] + (table[1] - table[0]) * subtype / 5 : table[1] + (next - table[1]) * (subtype - 5) / 5
}

/// Linear RGB of a blackbody at `teffK`, normalised so the brightest channel is 1
/// (Tanner Helland's fit to the CIE colour-matching integrals, converted to linear light).
func blackbodyColor(teffK: Double) -> SIMD3<Float> {
    let t = min(max(teffK, 1000), 40_000) / 100
    let r = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
    let g = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
    let b = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
    let srgb = SIMD3<Double>(r, g, b).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)) / 255
    let linear = SIMD3<Float>(Float(pow(srgb.x, 2.2)), Float(pow(srgb.y, 2.2)), Float(pow(srgb.z, 2.2)))
    return linear / max(linear.max(), 1e-6)
}

/// The colour a star is *shown* in (disc, glow, companion), matching PlanetKit 0.14.1's `StarColor.display(kelvin:)`
/// so the system view and PlanetKit's close-ups agree: the normalised sRGB blackbody raised to 5 (2.2 for hot,
/// bluish stars), which pushes the pale hue towards the spectral-class colours. Lighting keeps `blackbodyColor`.
/// Mirrored because PlanetKit keeps `StarColor` internal.
func starDisplayColor(teffK: Double) -> SIMD3<Float> {
    let t = min(max(teffK, 1000), 40_000) / 100
    let r = t <= 66 ? 255 : 329.7 * pow(t - 60, -0.1332)
    let g = t <= 66 ? 99.47 * log(t) - 161.12 : 288.12 * pow(t - 60, -0.0755)
    let b = t >= 66 ? 255 : t <= 19 ? 0 : 138.52 * log(t - 10) - 305.04
    var c = SIMD3<Double>(r, g, b).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)) / 255
    c /= max(c.max(), 0.001)
    let e = c.z > c.x ? 2.2 : 5.0
    let tint = SIMD3<Float>(Float(pow(c.x, e)), Float(pow(c.y, e)), Float(pow(c.z, e)))
    return tint / max(tint.max(), 0.001)
}

/// Angular radius (radians) of a star of `radiusSolar` seen from `distanceAu`: atan(R / d).
func stellarAngularRadius(radiusSolar: Double, distanceAu: Double) -> Double {
    atan(radiusSolar * solarRadiusAu / max(distanceAu, 1e-6))
}

/// Insolation relative to Jorden's: L / a².
func insolation(luminositySolar: Double, distanceAu: Double) -> Double { luminositySolar / max(distanceAu * distanceAu, 1e-8) }

/// Equilibrium temperature (K) for Bond albedo 0.3, full redistribution: 255 K at 1 L☉, 1 AU.
func equilibriumTemperature(luminositySolar: Double, distanceAu: Double) -> Double {
    255 * pow(insolation(luminositySolar: luminositySolar, distanceAu: distanceAu), 0.25)
}

/// Light colour and strength for the planet and surface shading: blackbody colour, brightness from
/// insolation compressed like an eye adapting (a quarter power, so a red dwarf's dim light still reads).
func stellarLight(teffK: Double, insolation s: Double) -> SIMD3<Float> {
    blackbodyColor(teffK: teffK) * Float(min(max(pow(s, 0.25), 0.25), 1.6))
}

/// Angular radius (radians) of a nebula of physical semi-axis `radiusLy` at `distanceLy`.
func nebulaAngularRadius(radiusLy: Double, distanceLy: Double) -> Double {
    distanceLy <= radiusLy ? .pi / 2 : asin(radiusLy / distanceLy)
}

/// Galactic centre in ICRS light-years: 8178 pc (GRAVITY 2019) towards l = 0, b = 0.
let galacticCentrePositionLy = icrsVector(raDeg: 266.40499, decDeg: -28.93617) * 8178 * lyPerParsec
