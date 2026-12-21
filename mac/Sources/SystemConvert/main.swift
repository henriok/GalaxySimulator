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
    let system = try GalaxySimulatorLegacy.system(from: Data(contentsOf: source))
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
