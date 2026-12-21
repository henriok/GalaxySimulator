// Converts Galaxy Simulator's retired system files (schema_version 1) to PlanetKit `.planetsystem` (#34).
// Usage: swift run --package-path mac system-convert <in.json>... --out <directory>
import Foundation
import PlanetCore
import PlanetForge

var inputs: [String] = [], output: String?
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    if argument == "--out" { output = arguments.next() } else { inputs.append(argument) }
}
guard let output, !inputs.isEmpty else {
    FileHandle.standardError.write(Data("usage: system-convert <in.json>... --out <directory>\n".utf8)); exit(2)
}
let directory = URL(fileURLWithPath: output, isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for path in inputs {
    let source = URL(fileURLWithPath: path)
    let json = try Data(contentsOf: source)
    var system = try GalaxySimulatorLegacy.system(from: json)
    // The survey's measured orbital periods are not in the format (derived there from Kepler III); the app keeps
    // them as an extension so orbits stay exactly where they were.
    let legacy = try JSONSerialization.jsonObject(with: json) as? [String: Any]
    for planet in legacy?["planets"] as? [[String: Any]] ?? [] {
        guard let id = planet["id"] as? String, let period = planet["period_days"] as? Double,
              let index = system.bodies.firstIndex(where: { $0.id == id }) else { continue }
        system.bodies[index].extensions["galaxySimulator.periodDays"] = .double(period)
        // The survey's terrain seed drives the app's surface-view terrain only; PlanetKit keeps its render-contract
        // seed (star id + body id), so the body draws as it did and as PlanetGen's catalogue does.
        if let surface = planet["surface"] as? [String: Any], let seed = surface["seed"] as? Int {
            system.bodies[index].extensions["galaxySimulator.terrainSeed"] = .int(Int64(seed))
            system.bodies[index].spec.seed = PlanetSeed.derive(starId: system.starId ?? "", bodyId: id)
        }
    }
    // The written file must read back to the same system (lossless, seeds bit-exact).
    let document = PlanetSystemDocument(system: system)
    let data = try document.encoded()
    guard try PlanetSystemDocument.decode(data).system == system else {
        FileHandle.standardError.write(Data("\(path): does not round-trip\n".utf8)); exit(1)
    }
    let target = directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
        .appendingPathExtension(PlanetSystemDocument.fileExtension)
    try data.write(to: target, options: .atomic)
    print("\(source.lastPathComponent) -> \(target.lastPathComponent): \(system.bodies.count) bodies, "
          + "\(system.bodies.reduce(0) { $0 + $1.spec.features.count }) features")
}
