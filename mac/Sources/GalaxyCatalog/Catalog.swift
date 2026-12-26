import Foundation
import CryptoKit
#if canImport(CSQLite)
import CSQLite
#else
import SQLite3
#endif

public enum CatalogError: Error, LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

public struct RenderStar: Sendable {
    public let position: SIMD3<Double>
    public let distance: Float
    public let magnitude: Float?
    public let rgba: UInt32
    public let flags: UInt32
    public let index: UInt32
    /// Earth-line G-band extinction A_G (mag), 0 when unknown; used by the "Jämn täthet" M_G0 rule.
    public var extinction: Float = 0

    public init(position: SIMD3<Double>, distance: Float, magnitude: Float?, rgba: UInt32, flags: UInt32, index: UInt32,
                extinction: Float = 0) {
        self.position = position; self.distance = distance; self.magnitude = magnitude
        self.rgba = rgba; self.flags = flags; self.index = index; self.extinction = extinction
    }

    /// Bits 8...31 of `flags`: membership of loaded catalogue layers (bit 8 = the base catalogue, then one per star pack).
    public static let layerShift: UInt32 = 8
    public var layers: UInt32 { flags >> Self.layerShift }
    public func with(flags: UInt32, index: UInt32? = nil) -> RenderStar {
        RenderStar(position: position, distance: distance, magnitude: magnitude, rgba: rgba, flags: flags,
                   index: index ?? self.index, extinction: extinction)
    }
    public var reliableDistance: Bool { flags & 1 != 0 }
    public var labelable: Bool { flags & 2 != 0 }
    public var commonName: Bool { flags & 4 != 0 }
    public var isSun: Bool { flags & 8 != 0 }
    /// Exoplanet host, Koinon link or corridor member: never removed by "Jämn täthet" (v0.8.0).
    public var alwaysKept: Bool { flags & 16 != 0 }
}

public struct StarMetadata: Sendable {
    public let index: Int
    public let id: String
    public let name: String
    public let fields: [String: String]
    public let aliases: [String]

    /// Extra naked-eye observers with Swedish labels, in display order (from an optional content pack; the Sun
    /// always comes first from the catalog's own `visible_from` / `apparent_mag_sun`).
    nonisolated(unsafe) public static var observers: [(key: String, label: String)] = []
    /// Magnitudes (<= 6.5) from the pack's observers, by catalog id.
    nonisolated(unsafe) public static var packVisibility: [String: [String: Double]] = [:]

    /// "Synlig från" text: observers with m <= 6.5 and their apparent magnitude, or nil if none.
    public var visibleFromDescription: String? {
        var parts: [String] = []
        if (fields["visible_from"] ?? "").split(separator: ",").contains("sun") {
            parts.append(Double(fields["apparent_mag_sun"] ?? "").map { String(localized: "Solen/Jorden (\(String(format: "%.1f", $0)) mag)") } ?? String(localized: "Solen/Jorden"))
        }
        // Observer names come from optional catalogue data, never from the public app binary.
        let visibleObservers = (fields["visible_from"] ?? "").split(separator: ",").map(String.init)
        for key in visibleObservers.sorted() where key != "sun" {
            if let magnitude = fields["apparent_mag_" + key].flatMap(Double.init) {
                let label = fields["observer_name_" + key] ?? Self.observers.first(where: { $0.key == key })?.label ?? key.capitalized
                parts.append("\(label) (\(String(format: "%.1f", magnitude)) mag)")
            }
        }
        let pack = Self.packVisibility[id] ?? [:]
        for observer in Self.observers {
            guard let magnitude = pack[observer.key] else { continue }
            parts.append("\(observer.label) (\(String(format: "%.1f", magnitude)) mag)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Display name from the name fields and aliases (StarNames' order); only for showing, never for seeds.
    public static func displayName(fields: [String: String], aliases: [String], id: String) -> String {
        StarNames.display(properName: fields["common_name"], packName: fields["pack_name"], designation: fields["constellation_name"],
                          catalogName: fields["catalog_name"], aliases: aliases, id: id)
    }
}

private struct Manifest: Decodable {
    struct FileInfo: Decodable { let bytes: Int; let sha256: String }
    let schemaVersion: Int
    let totalStars: Int
    let recordBytes: Int
    let coordinateSystem: String
    let positionUnit: String
    let files: [String: FileInfo]
}

/// Immutable render data and serialized, read-only SQLite access.
public final class Catalog {
    public let stars: [RenderStar]
    private let database: OpaquePointer
    private let lock = NSLock()

    public init(directory: URL) throws {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
        guard manifest.schemaVersion == 1, manifest.recordBytes == 48,
              manifest.totalStars > 0, manifest.totalStars <= Int(UInt32.max),
              manifest.coordinateSystem == "equatorial-cartesian", manifest.positionUnit == "light_year" else {
            throw CatalogError.invalid("Unsupported catalog format")
        }
        var binary = Data()
        for name in ["stars.bin", "metadata.sqlite"] {
            guard let expected = manifest.files[name] else { throw CatalogError.invalid("Missing manifest entry: \(name)") }
            let data = try Data(contentsOf: directory.appendingPathComponent(name), options: .mappedIfSafe)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard data.count == expected.bytes, digest == expected.sha256 else {
                throw CatalogError.invalid("Catalog checksum mismatch: \(name)")
            }
            if name == "stars.bin" { binary = data }
        }
        guard binary.count == 24 + manifest.totalStars * 48,
              Array(binary.prefix(8)) == Array("GALAXY01".utf8) else {
            throw CatalogError.invalid("Invalid binary header or length")
        }
        stars = try binary.withUnsafeBytes { bytes in
            func u32(_ offset: Int) -> UInt32 { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
            func u64(_ offset: Int) -> UInt64 { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
            guard u32(8) == 1, u32(12) == 48, u64(16) == UInt64(manifest.totalStars) else {
                throw CatalogError.invalid("Inconsistent binary header")
            }
            var result: [RenderStar] = []
            result.reserveCapacity(manifest.totalStars)
            for index in 0..<manifest.totalStars {
                let offset = 24 + index * 48
                let position = SIMD3(Double(bitPattern: u64(offset)), Double(bitPattern: u64(offset + 8)), Double(bitPattern: u64(offset + 16)))
                let distance = Float(bitPattern: u32(offset + 24))
                let magnitude = Float(bitPattern: u32(offset + 28))
                let rgba = u32(offset + 32), flags = u32(offset + 36)
                let extinction = Float(bitPattern: u32(offset + 44))
                guard position.x.isFinite, position.y.isFinite, position.z.isFinite,
                      distance.isFinite, distance >= 0, magnitude.isFinite || magnitude.isNaN,
                      u32(offset + 40) == UInt32(index), extinction.isFinite, extinction >= 0, extinction < 50, flags & ~31 == 0 else {
                    throw CatalogError.invalid("Invalid render record: \(index)")
                }
                result.append(RenderStar(position: position, distance: distance,
                                         magnitude: magnitude.isNaN ? nil : magnitude,
                                         rgba: rgba, flags: flags, index: UInt32(index), extinction: extinction))
            }
            return result
        }
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(directory.appendingPathComponent("metadata.sqlite").path,
                                    &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw CatalogError.invalid("Cannot open metadata database")
        }
        database = handle
        // All stored properties are initialized; deinit owns the handle even on failure.
        let check = try query("PRAGMA quick_check")
        let version = try query("PRAGMA user_version")
        let count = try query("SELECT COUNT(*) AS count, MIN(render_index) AS first, MAX(render_index) AS last FROM stars")
        guard check.first?["quick_check"] == "ok", version.first?["user_version"] == "1",
              count.first?["count"] == String(stars.count), count.first?["first"] == "0",
              count.first?["last"] == String(stars.count - 1) else {
            throw CatalogError.invalid("Metadata schema or record count mismatch")
        }
    }

    deinit { sqlite3_close(database) }

    public func metadata(at index: Int) throws -> StarMetadata? {
        guard stars.indices.contains(index) else { return nil }
        guard let fields = try query("SELECT * FROM stars WHERE render_index = ?", arguments: [String(index)]).first,
              let id = fields["id"] else { return nil }
        let aliases = try query("SELECT alias FROM aliases WHERE render_index = ? ORDER BY priority, alias", arguments: [String(index)]).compactMap { $0["alias"] }
        return StarMetadata(index: index, id: id, name: StarMetadata.displayName(fields: fields, aliases: aliases, id: id),
                            fields: fields, aliases: aliases)
    }

    /// Render indices of catalog ids (the stable key across catalog builds; render indices are not).
    public func renderIndices(ids: [String]) throws -> [String: Int] {
        var result: [String: Int] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 500) {
            let part = Array(ids[chunk..<min(chunk + 500, ids.count)])
            let marks = Array(repeating: "?", count: part.count).joined(separator: ",")
            for row in try query("SELECT id, render_index FROM stars WHERE id IN (\(marks))", arguments: part) {
                if let id = row["id"], let raw = row["render_index"], let index = Int(raw) { result[id] = index }
            }
        }
        return result
    }

    /// Catalog id of every render index, in render order.
    public func allIds() throws -> [String] {
        var ids = Array(repeating: "", count: stars.count)
        for row in try query("SELECT render_index, id FROM stars") {
            if let raw = row["render_index"], let index = Int(raw), ids.indices.contains(index) { ids[index] = row["id"] ?? "" }
        }
        return ids
    }

    public func search(_ text: String, limit: Int = 20) throws -> [StarMetadata] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, limit > 0 else { return [] }
        // Bound parameters keep catalog IDs and user-entered SQL metacharacters harmless.
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        let matches = try query("""
            SELECT s.render_index FROM stars s
            WHERE common_name LIKE ? ESCAPE '\\' OR constellation_name LIKE ? ESCAPE '\\'
              OR catalog_name LIKE ? ESCAPE '\\' OR source_id = ? OR 'Gaia DR3 ' || source_id = ? COLLATE NOCASE
              OR EXISTS (SELECT 1 FROM aliases a WHERE a.render_index = s.render_index AND a.alias LIKE ? ESCAPE '\\')
            ORDER BY CASE WHEN common_name = ? COLLATE NOCASE OR constellation_name = ? COLLATE NOCASE THEN 0
                          WHEN catalog_name = ? COLLATE NOCASE OR source_id = ? THEN 1
                          WHEN EXISTS (SELECT 1 FROM aliases a WHERE a.render_index = s.render_index
                                       AND (a.alias = ? COLLATE NOCASE OR a.alias = '* ' || ? COLLATE NOCASE
                                            OR a.alias = 'V* ' || ? COLLATE NOCASE)) THEN 2 ELSE 3 END,
                     distance_ly, render_index LIMIT ?
            """, arguments: ["%" + escaped + "%", "%" + escaped + "%", "%" + escaped + "%", text, text, "%" + escaped + "%",
                              text, text, text, text, text, text, text, String(min(limit, 100))])
        return try matches.compactMap { row in
            guard let raw = row["render_index"], let index = Int(raw) else { return nil }
            return try metadata(at: index)
        }
    }

    private func query(_ sql: String, arguments: [String] = []) throws -> [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CatalogError.invalid("Metadata query failed: \(String(cString: sqlite3_errmsg(database)))")
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in arguments.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else {
                throw CatalogError.invalid("Cannot bind metadata query")
            }
        }
        var rows: [[String: String]] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            var row: [String: String] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                if let value = sqlite3_column_text(statement, column) {
                    row[String(cString: sqlite3_column_name(statement, column))] = String(cString: value)
                }
            }
            rows.append(row)
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw CatalogError.invalid("Cannot read metadata result") }
        return rows
    }
}
