import CSQLite
import Foundation
import SystemForge

// Runs the forge over every star in metadata.sqlite and prints the distribution.
// Usage: forge-stats <metadata.sqlite>
// forge-stats <metadata.sqlite> <star id>... prints those stars' systems instead.
let path = CommandLine.arguments.dropFirst().first ?? "Catalog/metadata.sqlite"
let only = Set(CommandLine.arguments.dropFirst(2))
var db: OpaquePointer?
guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { fatalError("cannot open \(path)") }
var stmt: OpaquePointer?
let sql = "select id, temperature_k, luminosity_solar, mass_solar, spectral_class from stars"
guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { fatalError("bad query") }

var stars = 0, hosts = 0, planets = 0
var phys: [Character: Int] = [:], bio: [Character: Int] = [:], codes: [String: Int] = [:]
var lifeExamples: [String] = []
let start = Date()
while sqlite3_step(stmt) == SQLITE_ROW {
    let id = String(cString: sqlite3_column_text(stmt, 0))
    let teff = sqlite3_column_type(stmt, 1) == SQLITE_NULL ? 5000 : sqlite3_column_double(stmt, 1)
    let mass = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? max(0.1, pow(teff / 5772, 2)) : sqlite3_column_double(stmt, 3)
    let lum = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? pow(mass, 3.5) : sqlite3_column_double(stmt, 2)
    let sc = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(stmt, 4))
    if !only.isEmpty && !only.contains(id) { continue }
    let system = SystemForge.forge(StarInput(id: id, teffK: teff, luminositySolar: lum, massSolar: mass, spectralClass: sc))
    if !only.isEmpty {
        print("\(id) \(sc ?? "?") \(Int(teff)) K: \(system.planets.map { "\($0.fab) \(String(format: "%.2f AU %.1f R⊕ %.0f K", $0.orbitAU, $0.radiusEarth, $0.equilibriumK))" }.joined(separator: " | "))")
    }
    stars += 1
    if !system.planets.isEmpty { hosts += 1 }
    for p in system.planets {
        planets += 1
        let c = Array(p.fab)
        phys[c[0], default: 0] += 1
        bio[c[2], default: 0] += 1
        codes[p.fab, default: 0] += 1
        if c[2] != "A" && c[2] != "B" && lifeExamples.count < 12 { lifeExamples.append("\(id) #\(p.index) \(p.fab) \(String(format: "%.2f AU %.0f K", p.orbitAU, p.equilibriumK))") }
    }
}
sqlite3_finalize(stmt)
let secs = Date().timeIntervalSince(start)
print("stars \(stars), with planets \(hosts) (\(String(format: "%.1f", 100.0 * Double(hosts) / Double(stars))) %), planets \(planets), \(String(format: "%.2f", secs)) s")
print("F:", phys.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
print("B:", bio.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
print("top codes:", codes.sorted { $0.value > $1.value }.prefix(15).map { "\($0.key)=\($0.value)" }.joined(separator: " "))
print("complex/exotic life examples:"); lifeExamples.forEach { print("  \($0)") }
