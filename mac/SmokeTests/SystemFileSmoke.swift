import Foundation
import PlanetCore

/// `.planetsystem` export and import (#34): Sol read from its bundled file, exported and read back gives the same
/// file, every body renders from the same spec, survey facts survive, moons are child bodies, and an edit to one body
/// changes only that body.
func systemFileSmoke(_ sol: StarSystem) throws {
    let document = sol.planetSystemDocument()
    try require(document.system.starId == "Sol" && document.system.id == "sol", "Sol exports as starId Sol, id sol")
    let data = try document.encoded()
    let decoded = try PlanetSystemDocument.decode(data)
    try require(decoded == document, "Sol .planetsystem decodes to the written document")
    let imported = StarSystem.imported(decoded.system)
    try require(imported.id == "sol" && imported.star.catalogId == "sun" && imported.star.name == "Solen", "Sol file maps to the bundled sol system")
    try require(imported.planets.map(\.id) == sol.planets.map(\.id), "Same planets in the same order")
    for (a, b) in zip(sol.planets, imported.planets) {
        try require(RenderContractBridge.spec(for: a, star: sol.star) == RenderContractBridge.spec(for: b, star: imported.star),
                    "\(a.id) renders from the same spec after import")
        try require(a.periodDays == b.periodDays && a.rotationHours == b.rotationHours && a.description == b.description
                    && a.northPole?.raDeg == b.northPole?.raDeg && a.type == b.type && a.surface?.seed == b.surface?.seed
                    && a.surface?.seaLevel == b.surface?.seaLevel && a.atmosphere?.thickness == b.atmosphere?.thickness
                    && a.surface?.continents.count == b.surface?.continents.count && (a.moons?.count ?? 0) == (b.moons?.count ?? 0),
                    "\(a.id) keeps its survey facts")
    }
    let moons = decoded.system.bodies.filter { $0.parentId == "earth" }
    try require(moons.count == 1 && moons[0].orbitKm.map { abs($0 - 384_400) < 1000 } == true, "Månen is a child body of Jorden in km")
    let reexported = try imported.planetSystemDocument().encoded()
    try require(reexported == data, "Re-export is byte-identical")
    // An edit in PlanetGen: only that body's spec changes in the app.
    var edited = decoded.system
    guard let mars = edited.bodies.firstIndex(where: { $0.id == "mars" }) else { try require(false, "Mars missing"); return }
    edited.bodies[mars].spec.waterCoverage = 0.4
    let after = StarSystem.imported(edited)
    for (a, b) in zip(imported.planets, after.planets) {
        let same = RenderContractBridge.spec(for: a, star: imported.star) == RenderContractBridge.spec(for: b, star: after.star)
        try require(same == (a.id != "mars"), "edit to Mars changes only Mars (\(a.id))")
    }
    print("PASS: .planetsystem round trip (\(decoded.system.bodies.count) bodies, \(data.count) bytes)")
    // GS_EXPORT_SOL=<path>: write the file, for the parity screenshots with it in the user's Systems folder.
    if let path = ProcessInfo.processInfo.environment["GS_EXPORT_SOL"] { try data.write(to: URL(fileURLWithPath: path)) }
}
