import Foundation
#if canImport(CSQLite)
import CSQLite
#else
import SQLite3
#endif

/// A star catalogue pack (.gspack, format version 1): one read-only SQLite file with `info`, `stars` and `aliases`.
/// See docs/file-formats.md. Star ids are global ("gaia-dr4-<source_id>" for Gaia stars), so overlapping packs merge.
public final class StarPack: @unchecked Sendable {
    public static let fileExtension = "gspack"
    public static let formatVersion = 1

    public struct Info: Sendable, Equatable {
        public let id: String
        public let title: String
        public let summary: String
        public let description: String?
        public let version: String
        public let author: String?
        public let source: String?
        public let license: String?
        public let category: String?
        public let starCount: Int
        public let maxDistanceLy: Double
        public let spectralCounts: [String: Int]
        /// Nebulae in the optional `nebulae` table (0 for star-only packs).
        public let nebulaCount: Int
        public let nebulaCounts: [String: Int]
        public let minAppVersion: String?

        init(_ values: [String: String]) throws {
            guard values["format"] == "gspack", values["format_version"] == String(StarPack.formatVersion) else {
                throw CatalogError.invalid(String(localized: "Filen är inte ett stjärnpaket i version \(StarPack.formatVersion)"))
            }
            guard let id = values["id"], let title = values["title"], let count = values["star_count"].flatMap(Int.init) else {
                throw CatalogError.invalid(String(localized: "Stjärnpaketet saknar id, titel eller antal"))
            }
            self.id = id; self.title = title; starCount = count
            summary = values["summary"] ?? ""
            description = values["description"]; version = values["version"] ?? "1"
            author = values["author"]; source = values["source"]; license = values["license"]; category = values["category"]
            maxDistanceLy = values["max_distance_ly"].flatMap(Double.init) ?? 0
            spectralCounts = values["spectral_counts"].flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
            nebulaCount = values["nebula_count"].flatMap(Int.init) ?? 0
            nebulaCounts = values["nebula_counts"].flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
            minAppVersion = values["min_app_version"]
        }
    }

    /// One nebula row (optional `nebulae` table): ICRS light-year position, full extents, display fields.
    public struct Nebula: Sendable, Equatable {
        public let id: String
        public let name: String
        public let type: String
        public let raDeg: Double
        public let decDeg: Double
        public let position: SIMD3<Double>
        public let distanceLy: Double
        public let distanceErrLy: Double
        public let distanceSource: String
        public let distanceReliable: Bool
        public let size: SIMD3<Double>
        public let sizeSource: String
        public let shell: Bool
        public let seed: UInt32
        public let aliases: [String]
    }

    /// The pack's nebulae, in file order; empty without a `nebulae` table. Invalid rows are skipped.
    public func nebulae() throws -> [Nebula] {
        guard info.nebulaCount > 0 else { return [] }
        return try query("SELECT * FROM nebulae", []).compactMap { row in
            func number(_ key: String) -> Double? { row[key].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
            guard let id = row["id"], let name = row["name"], let type = row["type"],
                  let ra = number("ra_deg"), let dec = number("dec_deg"),
                  let x = number("x_ly"), let y = number("y_ly"), let z = number("z_ly"), let distance = number("distance_ly"),
                  let sx = number("size_x_ly"), let sy = number("size_y_ly"), let sz = number("size_z_ly"),
                  sx > 0, sy > 0, sz > 0 else { return nil }
            let aliases = row["aliases"].flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            return Nebula(id: id, name: name, type: type, raDeg: ra, decDeg: dec, position: SIMD3(x, y, z),
                          distanceLy: distance, distanceErrLy: number("distance_err_ly") ?? 0,
                          distanceSource: row["distance_source"] ?? "", distanceReliable: row["distance_reliable"] == "1",
                          size: SIMD3(sx, sy, sz), sizeSource: row["size_source"] ?? "", shell: row["shell"] == "1",
                          seed: row["seed"].flatMap { UInt32(exactly: Double($0) ?? -1) } ?? 0, aliases: aliases)
        }
    }

    /// One star row, ready for merging into the render catalogue.
    public struct Star: Sendable {
        public let id: String
        public let position: SIMD3<Double>
        public let distance: Float
        public let magnitude: Float?
        public let rgba: UInt32
        public let reliable: Bool
        public let named: Bool
        public let extinction: Float
    }

    public let url: URL
    public let info: Info
    private let database: OpaquePointer
    private let lock = NSLock()

    public init(url: URL) throws {
        var handle: OpaquePointer?
        let uri = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?mode=ro&immutable=1"
        guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            throw CatalogError.invalid(String(localized: "Stjärnpaketet kunde inte öppnas"))
        }
        self.url = url
        database = handle
        hasMetadata = try !Self.rows(handle, lock: lock,
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'star_metadata'", []).isEmpty
        info = try Info([:].merging(try Self.rows(handle, lock: lock, "SELECT key, value FROM info", []).compactMap { row in
            row["key"].flatMap { key in row["value"].map { (key, $0) } }
        }, uniquingKeysWith: { $1 }))
    }

    /// Reads only the info table (Finder previews, library listings).
    public static func info(at url: URL) throws -> Info { try StarPack(url: url).info }

    /// World-building fields of one star (optional columns `affiliation`, `colony_class`, `homeworld`, `description`).
    public struct WorldTag: Sendable, Equatable {
        public let name: String?
        public let affiliation: String?
        public let colonyClass: String?
        public let homeworld: Bool
        public let description: String?
    }

    /// Stars with world-building fields, by id; empty for packs without those columns.
    public func worldTags() throws -> [String: WorldTag] {
        let columns = Set(try query("PRAGMA table_info(stars)", []).compactMap { $0["name"] })
        guard columns.isSuperset(of: ["affiliation", "colony_class", "homeworld", "description"]) else { return [:] }
        var result: [String: WorldTag] = [:]
        for row in try query("""
            SELECT id, name, affiliation, colony_class, homeworld, description FROM stars
            WHERE affiliation IS NOT NULL OR colony_class IS NOT NULL OR homeworld = 1
            """, []) {
            guard let id = row["id"] else { continue }
            result[id] = WorldTag(name: row["name"], affiliation: row["affiliation"], colonyClass: row["colony_class"],
                                  homeworld: row["homeworld"] == "1", description: row["description"])
        }
        return result
    }

    /// Label colours per affiliation (info key `affiliation_colors`, a JSON object of "#rrggbb").
    public var affiliationColors: [String: String] {
        guard let json = infoValue("affiliation_colors")?.data(using: .utf8),
              let colors = try? JSONDecoder().decode([String: String].self, from: json) else { return [:] }
        return colors
    }

    private func infoValue(_ key: String) -> String? {
        (try? query("SELECT value FROM info WHERE key = ?", [key]))?.first?["value"]
    }

    deinit { sqlite3_close(database) }

    /// All stars, in file order.
    public func stars() throws -> [Star] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "SELECT id, x_ly, y_ly, z_ly, distance_ly, apparent_magnitude, color_hex, distance_reliable, name, extinction_ag_mag FROM stars"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CatalogError.invalid(String(localized: "Stjärnpaketet har fel format: \(String(cString: sqlite3_errmsg(database)))"))
        }
        defer { sqlite3_finalize(statement) }
        var result: [Star] = []
        result.reserveCapacity(info.starCount)
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) else { continue }
            let position = SIMD3(sqlite3_column_double(statement, 1), sqlite3_column_double(statement, 2), sqlite3_column_double(statement, 3))
            let distance = Float(sqlite3_column_double(statement, 4))
            guard position.x.isFinite, position.y.isFinite, position.z.isFinite, distance.isFinite, distance >= 0 else { continue }
            let magnitude = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : Float(sqlite3_column_double(statement, 5))
            let hex = sqlite3_column_text(statement, 6).map { String(cString: $0) } ?? "#d7e7ff"
            let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0xd7e7ff
            let rgba = ((rgb >> 16) & 255) | (((rgb >> 8) & 255) << 8) | ((rgb & 255) << 16) | (255 << 24)
            let named = sqlite3_column_type(statement, 8) != SQLITE_NULL && sqlite3_column_bytes(statement, 8) > 0
            let extinction = Float(max(0, min(49, sqlite3_column_double(statement, 9))))
            result.append(Star(id: id, position: position, distance: distance,
                               magnitude: magnitude.flatMap { $0.isFinite ? $0 : nil }, rgba: rgba,
                               reliable: sqlite3_column_int(statement, 7) != 0, named: named,
                               extinction: extinction.isFinite ? extinction : 0))
        }
        return result
    }

    private let hasMetadata: Bool

    /// Additive annotations can refer to stars owned by the base or a different pack.
    public func metadataFlags() throws -> [String: UInt32] {
        guard hasMetadata else { return [:] }
        return Dictionary(uniqueKeysWithValues: try query("SELECT star_id, render_flags FROM star_metadata", []).compactMap {
            guard let id = $0["star_id"], let flags = $0["render_flags"].flatMap(UInt32.init) else { return nil }
            return (id, flags & 31)
        })
    }

    /// Applies all source fields, including explicit nulls, without changing render ownership.
    public func annotate(_ metadata: StarMetadata) throws -> StarMetadata {
        guard hasMetadata, let json = try query("SELECT fields_json FROM star_metadata WHERE star_id = ?", [metadata.id])
            .first?["fields_json"], let data = json.data(using: .utf8),
              let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return metadata }
        var fields = metadata.fields
        let proper = fields["common_name"].flatMap { $0.isEmpty ? nil : $0 }
        for (key, value) in values {
            if value is NSNull { fields.removeValue(forKey: key) }
            else { fields[key] = String(describing: value) }
        }
        // A pack's own name for a star that already has a proper (IAU) name is kept as its pack name (rank 2).
        if let proper, let given = fields["common_name"], !given.isEmpty, given != proper {
            fields["pack_name"] = given
            fields["common_name"] = proper
        }
        let aliases = try query("SELECT alias FROM metadata_aliases WHERE star_id = ? ORDER BY priority, alias", [metadata.id])
            .compactMap { $0["alias"] }
        let merged = Array(NSOrderedSet(array: aliases + metadata.aliases)).compactMap { $0 as? String }
        return StarMetadata(index: metadata.index, id: metadata.id,
                            name: StarMetadata.displayName(fields: fields, aliases: merged, id: metadata.id),
                            fields: fields, aliases: merged)
    }

    /// Inspector metadata in the base catalogue's field names, so the existing UI shows pack stars unchanged.
    public func metadata(id: String, index: Int) throws -> StarMetadata? {
        guard var row = try query("SELECT * FROM stars WHERE id = ?", [id]).first else { return nil }
        let aliases = try query("SELECT alias FROM aliases WHERE star_id = ? ORDER BY priority, alias", [id]).compactMap { $0["alias"] }
        if let name = row["name"] { row["common_name"] = name }
        if row["catalog_name"] == nil, id.hasPrefix("gaia-dr4-") {
            row["catalog_name"] = "Gaia DR4 " + id.dropFirst(9)
            row["source_id"] = String(id.dropFirst(9)); row["gaia_dr4_id"] = row["source_id"]
        }
        row["source_type"] = row["source"].map { $0 == "gaia_dr4" ? "Gaia DR4" : $0 } ?? "Stjärnpaket"
        row["layer"] = info.title
        if let pc = row["distance_ly"].flatMap(Double.init) { row["distance_pc"] = String(pc / 3.261563777) }
        let name = StarMetadata.displayName(fields: row, aliases: aliases, id: id)
        return try annotate(StarMetadata(index: index, id: id, name: name, fields: row, aliases: aliases))
    }

    /// Ids of stars matching a name, catalogue name or alias (case-insensitive substring).
    public func search(_ text: String, limit: Int) throws -> [String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty pattern would be LIKE '%%' and match every star in the pack.
        guard !text.isEmpty, limit > 0 else { return [] }
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let like = "%" + escaped + "%"
        // Gaia ids: "Gaia DR4 123", "DR4 123" or the bare source id.
        let digits = text.split(separator: " ").last.map(String.init) ?? text
        let gaiaId = digits.allSatisfy(\.isNumber) && digits.count >= 6 ? "gaia-dr4-" + digits : ""
        let annotationMatches: [String]
        if hasMetadata {
            annotationMatches = try query("""
                SELECT star_id FROM star_metadata WHERE star_id = ?
                  OR json_extract(fields_json, '$.common_name') LIKE ? ESCAPE '\\'
                  OR json_extract(fields_json, '$.constellation_name') LIKE ? ESCAPE '\\'
                  OR json_extract(fields_json, '$.catalog_name') LIKE ? ESCAPE '\\'
                  OR star_id IN (SELECT star_id FROM metadata_aliases WHERE alias LIKE ? ESCAPE '\\')
                ORDER BY star_id LIMIT ?
                """, [gaiaId, like, like, like, like, String(limit)]).compactMap { $0["star_id"] }
        } else { annotationMatches = [] }
        let matches = try query("""
            SELECT id FROM stars WHERE id = ? OR name LIKE ? ESCAPE '\\' OR catalog_name LIKE ? ESCAPE '\\'
              OR id IN (SELECT star_id FROM aliases WHERE alias LIKE ? ESCAPE '\\')
            ORDER BY CASE WHEN name = ? COLLATE NOCASE THEN 0 ELSE 1 END, distance_ly LIMIT ?
            """, [gaiaId, like, like, like, text, String(limit)]).compactMap { $0["id"] }
        return Array(NSOrderedSet(array: matches + annotationMatches)).compactMap { $0 as? String }.prefix(limit).map { $0 }
    }

    private func query(_ sql: String, _ arguments: [String]) throws -> [[String: String]] {
        try Self.rows(database, lock: lock, sql, arguments)
    }

    private static func rows(_ database: OpaquePointer, lock: NSLock, _ sql: String, _ arguments: [String]) throws -> [[String: String]] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CatalogError.invalid(String(localized: "Stjärnpaketet har fel format: \(String(cString: sqlite3_errmsg(database)))"))
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in arguments.enumerated() { sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) }
        var rows: [[String: String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: String] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                if let value = sqlite3_column_text(statement, column) {
                    row[String(cString: sqlite3_column_name(statement, column))] = String(cString: value)
                }
            }
            rows.append(row)
        }
        return rows
    }
}
