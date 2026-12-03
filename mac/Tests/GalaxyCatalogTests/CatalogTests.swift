import XCTest
import Foundation
import CryptoKit
@testable import GalaxyCatalog

final class CatalogTests: XCTestCase {
    private var directory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Catalog")
    }

    func testReferenceStarsAndLiteralSearch() throws {
        let catalog = try Catalog(directory: directory)
        XCTAssertEqual(catalog.stars.count, 118375)
        for name in ["Ran", "Proxima Centauri", "Sirius", "V* W Cep"] {
            XCTAssertFalse(try catalog.search(name).isEmpty, name)
        }
        XCTAssertTrue(try catalog.search("% ' OR 1=1 --").isEmpty)
        XCTAssertTrue(try catalog.search(" ").isEmpty)
        XCTAssertNil(try catalog.metadata(at: -1))
        let sun = try XCTUnwrap(catalog.stars.first { $0.isSun })
        XCTAssertEqual(sun.position, SIMD3<Double>(repeating: 0))
        XCTAssertEqual(try catalog.metadata(at: Int(sun.index))?.id, "sun")
        let proxima = try XCTUnwrap(catalog.search("Proxima Centauri").first)
        let id = try XCTUnwrap(proxima.fields["source_id"])
        XCTAssertEqual(try catalog.search("Gaia DR3 " + id).first?.id, proxima.id)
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
