import Foundation
import simd

/// v0.9.1: star physics, skies from other systems, nebula sizes, on-demand systems.
func skySmoke(root: URL, catalog: Catalog) throws {
    func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    // Radius from L and Teff: the Sun is 1 R☉; 100 L☉ at 5772 K is 10 R☉; a 2886 K star at 1 L☉ is 4 R☉.
    try require(abs(stellarRadius(luminosity: 1, teffK: solarTeffK) - 1) < 1e-9, "Solar radius from L, Teff")
    try require(abs(stellarRadius(luminosity: 100, teffK: solarTeffK) - 10) < 1e-9, "Radius scales with sqrt(L)")
    try require(abs(stellarRadius(luminosity: 1, teffK: solarTeffK / 2) - 4) < 1e-9, "Radius scales with Teff^-2")
    // Angular size: Solen from Jorden 0.533° diameter.
    let sunDiameter = 2 * degrees(stellarAngularRadius(radiusSolar: 1, distanceAu: 1))
    try require(abs(sunDiameter - 0.533) < 0.003, "Solen from Jorden \(sunDiameter)°")
    // TRAPPIST-1 (catalog metadata; cool-dwarf calibration) from planet e at 0.02925 AU.
    let trappistIndex = try renderIndex(catalog, "gaia-dr4-2635476908753563008")
    guard let trappist = try catalog.metadata(at: trappistIndex) else { try require(false, "TRAPPIST-1 missing"); return }
    let t1 = StellarParameters(metadata: trappist)
    let t1Diameter = 2 * degrees(stellarAngularRadius(radiusSolar: t1.radiusSolar, distanceAu: 0.02925))
    try require(t1.teffK < 2700 && t1.radiusSolar > 0.1 && t1.radiusSolar < 0.13, "TRAPPIST-1 Teff \(t1.teffK) R \(t1.radiusSolar)")
    try require(t1Diameter > 1.9 && t1Diameter < 2.5, "TRAPPIST-1 from e \(t1Diameter)°")
    let red = blackbodyColor(teffK: t1.teffK), white = blackbodyColor(teffK: solarTeffK)
    try require(red.x == 1 && red.z < 0.2 && white.z > 0.75, "Blackbody colours")
    try require(abs(equilibriumTemperature(luminositySolar: 1, distanceAu: 1) - 255) < 1e-9, "Equilibrium temperature")
    // Planetless on-demand system: zero planets, the catalog Teff.
    let lonely = StarSystem.starOnly(id: "star-\(trappistIndex)", name: "Test", renderIndex: trappistIndex, catalogId: trappist.id,
                                     stellar: t1, positionLy: catalog.stars[trappistIndex].position)
    try require(lonely.planets.isEmpty && lonely.star.teffK == t1.teffK && lonely.originLy == catalog.stars[trappistIndex].position,
                "Planetless system")
    // Forged systems: deterministic, FAB-coded, every planet with a look; the Sun's forge is not Solsystemet.
    let forgedA = StarSystem.forged(id: "star-\(trappistIndex)", name: "Test", renderIndex: trappistIndex, catalogId: "forge-test-k",
                                    stellar: StellarParameters(teffK: 4800, luminositySolar: 0.35, radiusSolar: 0.85, massSolar: 0.78, spectralClass: "K2V"),
                                    positionLy: .zero)
    let forgedB = StarSystem.forged(id: "star-\(trappistIndex)", name: "Test", renderIndex: trappistIndex, catalogId: "forge-test-k",
                                    stellar: StellarParameters(teffK: 4800, luminositySolar: 0.35, radiusSolar: 0.85, massSolar: 0.78, spectralClass: "K2V"),
                                    positionLy: .zero)
    try require(forgedA.planets.map(\.fab) == forgedB.planets.map(\.fab) && forgedA.planets.map(\.semiMajorAxisAu) == forgedB.planets.map(\.semiMajorAxisAu),
                "Forged system is deterministic")
    var forgedPlanets = 0
    for n in 0..<400 {
        let s = StarSystem.forged(id: "f\(n)", name: "F\(n)", renderIndex: nil, catalogId: "forge-test-\(n)",
                                  stellar: StellarParameters(teffK: 3200 + Double(n % 40) * 80, luminositySolar: 0.01 + Double(n % 20) * 0.1,
                                                             radiusSolar: 1, massSolar: nil, spectralClass: nil), positionLy: .zero)
        try require(s.planets.isEmpty || (s.forged && s.generated), "Forged flag")
        for p in s.planets {
            forgedPlanets += 1
            guard let fab = p.fab, fab.count == 3 else { try require(false, "Planet without FAB code"); continue }
            let giant = "QRSTUVW".contains(fab.first!)
            try require(giant ? (p.bands != nil && p.surface == nil) : (p.surface != nil && p.bands == nil), "Look for \(fab)")
            try require(!Planet.fabPhysicalTitle(fab.first!).hasPrefix("Okänd"), "Title for \(fab)")
            try require(!fab.hasSuffix("F"), "B:F is narrative only (\(fab))")
        }
    }
    try require(forgedPlanets > 500, "Forge produced \(forgedPlanets) planets for 400 stars")
    // Sky magnitudes: Sirius from Sol -1.46; the Sun from alpha Cen about 0.4-0.5; host star excluded.
    let sol = skyStars(catalog.stars, originLy: .zero)
    let siriusIndex = try renderIndex(catalog, "simbad-8399845"), alphaCenIndex = try renderIndex(catalog, "simbad-3396054")
    let polarisIndex = try renderIndex(catalog, "simbad-317713")
    let sirius = sol.first { $0.renderIndex == siriusIndex }, sun = sol.first { $0.renderIndex == 0 }
    try require(sirius.map { abs($0.magnitude + 1.46) < 0.02 } == true && sun == nil, "Sirius from Sol \(sirius?.magnitude ?? .nan)")
    try require(sol.count > 8000, "Sky star count \(sol.count)")
    let alphaCen = catalog.stars[alphaCenIndex].position
    let fromCen = skyStars(catalog.stars, originLy: alphaCen)
    let sunFromCen = fromCen.first { $0.renderIndex == 0 }
    try require(sunFromCen.map { $0.magnitude > 0.35 && $0.magnitude < 0.55 } == true && !fromCen.contains { $0.renderIndex == alphaCenIndex },
                "Sun from alpha Cen \(sunFromCen?.magnitude ?? .nan)")
    // Sun from alpha Cen lies in Cassiopeia (RA ~ 2h20m, Dec ~ +60.8°), opposite alpha Cen's direction.
    if let d = sunFromCen?.direction {
        let dec = degrees(asin(d.z)), ra = (degrees(atan2(d.y, d.x)) + 360).truncatingRemainder(dividingBy: 360)
        try require(abs(dec - 60.8) < 1 && abs(ra - 39.9) < 2, "Sun from alpha Cen at RA \(ra) Dec \(dec)")
    }
    // Polaris near the north celestial pole (ICRS +z) from Sol; in Jorden's frame its altitude is the latitude.
    if let polaris = sol.first(where: { $0.renderIndex == polarisIndex }) {
        try require(degrees(acos(polaris.direction.z)) < 1, "Polaris near NCP")
        let m = horizonMatrix(pole: SIMD3(0, 0, 1), rotationAngle: 2, latDeg: 57.7, lonDeg: 12)
        try require(abs(degrees(asin((m * polaris.direction).y)) - 57.7) < 1, "Polaris altitude from Göteborg")
    } else { try require(false, "Polaris missing from Sol's sky") }
    // Galactic centre from Sol is Sgr A*; from Niva it is GC - Niva.
    let gc = galacticDirections(originLy: .zero).centre
    try require(simd_dot(gc, galacticCentre) > 0.99999, "Galactic centre from Sol")
    let koinon = try loadKoinon(root, catalog)
    if let niva = koinon.first(where: { $0.name == "Niva" }) {
    let nivaPosition = SIMD3(niva.positionLy[0], niva.positionLy[1], niva.positionLy[2])
    let gcNiva = galacticDirections(originLy: nivaPosition).centre
    try require(abs(simd_length(gcNiva) - 1) < 1e-9 && simd_dot(gcNiva, simd_normalize(galacticCentrePositionLy - nivaPosition)) > 0.99999,
                "Galactic centre from Niva")
    // Niva's system from koinon.json, its sky from position_ly: Solen shows up in the direction of the Sun.
    let nivaSystem = StarSystem.starOnly(id: "koinon-\(niva.id)", name: niva.name, renderIndex: nil, catalogId: nil, koinonId: niva.id,
                                         stellar: StellarParameters(koinon: niva), positionLy: nivaPosition)
    try require(nivaSystem.planets.isEmpty && abs(nivaSystem.star.teffK - (niva.teffK ?? 0)) < 1, "Niva system")
    let sunFromNiva = skyStars(catalog.stars, originLy: nivaPosition, limit: 30).first { $0.renderIndex == 0 }
    try require(sunFromNiva.map { simd_dot($0.direction, -simd_normalize(nivaPosition)) > 0.99999 } == true, "Solen direction from Niva")
    } else { try require(!koinonPrivate, "Niva missing from the private chart") }
    // Nebula angular size = size / distance: halving the distance doubles the (small) angle.
    let a = nebulaAngularRadius(radiusLy: 1, distanceLy: 1000), b = nebulaAngularRadius(radiusLy: 1, distanceLy: 500)
    try require(abs(b / a - 2) < 1e-4 && abs(a - 0.001) < 1e-6, "Nebula angular size scaling")
    if let orion = try NebulaCatalog.load(root.appendingPathComponent("mac/Catalog/nebulae.json")).first(where: { $0.name.contains("Orion") }) {
        let items = skyNebulae([orion], originLy: .zero) { _ in true }
        let near = skyNebulae([orion], originLy: SIMD3(orion.positionLy[0], orion.positionLy[1], orion.positionLy[2]) * 0.5) { _ in true }
        if let far = items.first, let close = near.first { try require(abs(close.angularRadius / far.angularRadius - 2) < 0.05, "Orion size from halfway") }
    }
    print("PASS: sky (Solen \(String(format: "%.3f", sunDiameter))°, TRAPPIST-1 from e \(String(format: "%.2f", t1Diameter))°, "
          + "Sirius \(String(format: "%.2f", sirius?.magnitude ?? .nan)), Solen from α Cen \(String(format: "%.2f", sunFromCen?.magnitude ?? .nan)), \(sol.count) sky stars)")
}
