import XCTest
import Foundation
import CryptoKit
@testable import GalaxyCatalog

final class CatalogTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    /// GS_CATALOG_DIR selects a full (public or private) catalog; otherwise the bundled starter is tested.
    private var directory: URL {
        ProcessInfo.processInfo.environment["GS_CATALOG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? repository.appendingPathComponent("mac/Catalog")
    }

    private var isStarter: Bool { ProcessInfo.processInfo.environment["GS_CATALOG_DIR"] == nil }
    private var isPrivate: Bool { ProcessInfo.processInfo.environment["KOINON_PRIVATE"] == "1" && !isStarter }

    func testReferenceStarsAndLiteralSearch() throws {
        let catalog = try Catalog(directory: directory)
        if isStarter {
            // Offline starter: everything within 50 ly, naked-eye stars and named stars.
            XCTAssertGreaterThan(catalog.stars.count, 8_000)
            XCTAssertLessThan(catalog.stars.count, 20_000)
        } else {
            XCTAssertGreaterThan(catalog.stars.count, isPrivate ? 300_000 : 100_000)
            XCTAssertLessThan(catalog.stars.count, 700_000)
        }
        for name in ["Ran", "Proxima Centauri", "Sirius", "Mizar", "Barnard's Star"] {
            XCTAssertFalse(try catalog.search(name).isEmpty, name)
        }
        XCTAssertTrue(try catalog.search("% ' OR 1=1 --").isEmpty)
        XCTAssertTrue(try catalog.search(" ").isEmpty)
        XCTAssertNil(try catalog.metadata(at: -1))
        let sirius = try XCTUnwrap(catalog.search("Sirius").first { $0.fields["common_name"] == "Sirius" })
        XCTAssertTrue(sirius.visibleFromDescription?.hasPrefix("Solen/Jorden") ?? false)
        let homeworldSky = try catalog.search("Gaia DR4").filter { $0.fields["layer"] == "homeworld_sky" }
        for star in homeworldSky { XCTAssertNotNil(star.visibleFromDescription, star.id) }
        let bubbleStars = catalog.stars.filter { $0.distance > 700 && ($0.magnitude ?? 0) > 12 }
        if isPrivate {
            // Tapered Gaia bubbles around the Koinon homeworlds (about 10,400 stars, densest at the centre).
            XCTAssertGreaterThan(bubbleStars.count, 5_000)
        } else {
            // Public catalogs carry no homeworld layers or homeworld magnitudes.
            XCTAssertTrue(homeworldSky.isEmpty)
            let columns = Array(sirius.fields.keys)
            XCTAssertTrue(columns.contains("apparent_mag_sun"))
            XCTAssertFalse(columns.contains { $0.hasPrefix("apparent_mag_") && $0 != "apparent_mag_sun" }, "\(columns)")
        }
        let sun = try XCTUnwrap(catalog.stars.first { $0.isSun })
        XCTAssertEqual(sun.position, SIMD3<Double>(repeating: 0))
        XCTAssertEqual(try catalog.metadata(at: Int(sun.index))?.id, "sun")
        let proxima = try XCTUnwrap(catalog.search("Proxima Centauri").first)
        let id = try XCTUnwrap(proxima.fields["source_id"])
        XCTAssertEqual(try catalog.search("Gaia DR3 " + id).first?.id, proxima.id)
        // An exact SIMBAD designation ("* del Cep") ranks before a component that only contains it ("* del Cep B").
        XCTAssertEqual(try catalog.search("del Cep").first?.fields["constellation_name"], "Delta Cephei")
    }

    func testDenebIdentityAndDistanceQuality() throws {
        let catalog = try Catalog(directory: directory)
        let deneb = try XCTUnwrap(catalog.search("Deneb").first)
        XCTAssertEqual(deneb.fields["common_name"], "Deneb")
        XCTAssertEqual(deneb.fields["constellation_name"], "Alfa Cygni")
        for alias in ["Alfa Cygni", "Alpha Cygni", "α Cygni", "* alf Cyg", "HD 197345", "HIP 102098"] {
            XCTAssertEqual(try catalog.search(alias).first?.id, deneb.id, alias)
        }
        XCTAssertEqual(deneb.fields["distance_source"], "simbad_parallax")
        XCTAssertEqual(deneb.fields["distance_reliable"], "0")
        XCTAssertFalse(catalog.stars[deneb.index].reliableDistance)
        XCTAssertEqual(try XCTUnwrap(Double(deneb.fields["distance_ly"] ?? "")), 1411.961, accuracy: 1)
    }

    func testCuratedNamedStarsAndComponents() throws {
        let catalog = try Catalog(directory: directory)
        for (name, alias) in [("Betelgeuse", "Alpha Orionis"), ("Antares", "Alpha Scorpii"),
                              ("Canopus", "Alpha Carinae"), ("Polaris", "Alpha Ursae Minoris")] {
            let star = try XCTUnwrap(catalog.search(name).first { $0.fields["common_name"] == name })
            XCTAssertEqual(try catalog.search(alias).first?.id, star.id)
            XCTAssertEqual(star.fields["source_type"], "simbad_supplement")
            XCTAssertEqual(star.fields["distance_reliable"], "0")
        }
        let rigel = try XCTUnwrap(catalog.search("Rigel").first { $0.fields["common_name"] == "Rigel" })
        XCTAssertEqual(try catalog.search("HIP 24436").first { $0.id == rigel.id }?.id, rigel.id)
        XCTAssertEqual(rigel.id, "simbad-771345")
        let candidate = try XCTUnwrap(catalog.search("Gaia DR3 3206991473643150464").first)
        XCTAssertNotEqual(candidate.fields["common_name"], "Rigel")
        XCTAssertNotEqual(candidate.id, rigel.id)
        XCTAssertTrue(candidate.aliases.contains("* bet Ori B"))
    }

    func testWGSNBrightReferenceNames() throws {
        let catalog = try Catalog(directory: directory)
        let referenceURL = repository.appendingPathComponent("data/named_stars_reference.json")
        let data = try Data(contentsOf: referenceURL)
        let reference = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(reference["stars"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 30)
        for entry in entries {
            let name = try XCTUnwrap(entry["name"] as? String)
            let identity = try XCTUnwrap(entry["identifier"] as? String)
            let metadata = try XCTUnwrap(catalog.search(name).first { $0.fields["common_name"] == name }, name)
            XCTAssertTrue(metadata.aliases.contains(identity), identity)
            XCTAssertEqual(metadata.fields["distance_source"], "simbad_parallax")
        }
    }

    func testMetadataCountMismatchRejected() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        for name in ["manifest.json", "stars.bin", "metadata.sqlite"] {
            try FileManager.default.copyItem(at: directory.appendingPathComponent(name), to: temporary.appendingPathComponent(name))
        }
        let manifestURL = temporary.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        // A valid binary with a deliberately wrong metadata schema exercises init cleanup.
        let metadataURL = temporary.appendingPathComponent("metadata.sqlite")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [metadataURL.path, "DELETE FROM stars WHERE render_index = 0;"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let metadata = try Data(contentsOf: metadataURL)
        var files = try XCTUnwrap(manifest["files"] as? [String: Any])
        files["metadata.sqlite"] = ["bytes": metadata.count, "sha256": SHA256.hash(data: metadata).map { String(format: "%02x", $0) }.joined()]
        manifest["files"] = files
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        XCTAssertThrowsError(try Catalog(directory: temporary))
    }

    func testCorruptAndTruncatedBinaryRejected() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        for name in ["manifest.json", "stars.bin", "metadata.sqlite"] {
            try FileManager.default.copyItem(at: directory.appendingPathComponent(name), to: temporary.appendingPathComponent(name))
        }
        let binaryURL = temporary.appendingPathComponent("stars.bin")
        var binary = try Data(contentsOf: binaryURL)
        binary[30] ^= 1
        try binary.write(to: binaryURL)
        XCTAssertThrowsError(try Catalog(directory: temporary))
        binary.removeLast()
        try binary.write(to: binaryURL)
        // Update the checksum to exercise structural validation independently.
        let manifestURL = temporary.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        var files = try XCTUnwrap(manifest["files"] as? [String: Any])
        files["stars.bin"] = ["bytes": binary.count, "sha256": SHA256.hash(data: binary).map { String(format: "%02x", $0) }.joined()]
        manifest["files"] = files
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        XCTAssertThrowsError(try Catalog(directory: temporary))
    }
}
