import Foundation
import GalaxyCatalog

let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Catalog", isDirectory: true)
do {
    let start = Date()
    let catalog = try Catalog(directory: directory)
    print("Validated \(catalog.stars.count) stars in \(String(format: "%.2f", Date().timeIntervalSince(start))) seconds")
    for name in ["Ran", "Proxima Centauri", "Sirius", "V* W Cep"] {
        let hits = try catalog.search(name)
        print("\(name): \(hits.first?.name ?? "NO MATCH")")
        guard !hits.isEmpty else { throw CatalogError.invalid("Missing reference star: \(name)") }
    }
} catch {
    fputs("Catalog validation failed: \(error.localizedDescription)\n", stderr)
    exit(1)
}
