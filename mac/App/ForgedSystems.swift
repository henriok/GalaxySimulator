import Foundation
import PlanetForge

/// Bridges PlanetKit's PlanetForge (FAB codes from stellar parameters) to the app's system model, so every catalog
/// star gets a deterministic planetary system. Same star id + generator version = same system everywhere.
extension StarSystem {
    static func forged(id: String, name: String, renderIndex: Int?, catalogId: String,
                       stellar: StellarParameters, positionLy: SIMD3<Double>) -> StarSystem {
        var base = starOnly(id: id, name: name, renderIndex: renderIndex, catalogId: catalogId,
                            stellar: stellar, positionLy: positionLy)
        let input = StarInput(id: catalogId, teffK: stellar.teffK, luminositySolar: stellar.luminositySolar,
                              massSolar: stellar.massSolar ?? estimatedMass(stellar), spectralClass: stellar.spectralClass)
        let forged = PlanetForge.forge(input)
        guard !forged.planets.isEmpty else { return base }
        let planets = forged.planets.map { Planet.forged($0, host: name, starMassSolar: input.massSolar).withSpec(starId: catalogId) }
        let star = base.star
        base = StarSystem(id: id, name: "\(name)-systemet", star: star, planets: planets)
        // Belts and debris disks the forge itself does not make (ForgedMoons); known belts by name replace them later.
        base.belts = ForgedMoons.belts(planets: planets, star: star, seed: stableHash(catalogId))
        base.generated = true
        base.forged = true
        base.originLy = positionLy
        return base
    }

    /// Main-sequence mass from luminosity when the catalog has none (L ∝ M^4, M^2.3 for M dwarfs).
    private static func estimatedMass(_ s: StellarParameters) -> Double {
        let l = max(s.luminositySolar, 1e-6)
        return min(max(l < 0.03 ? pow(l / 0.23, 1 / 2.3) : pow(l, 0.25), 0.08), 60)
    }
}
