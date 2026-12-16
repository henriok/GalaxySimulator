import Foundation
import QuickLookUI
import SQLite3
import UniformTypeIdentifiers

/// Finder Quick Look for .gspack star packs: title, description and numbers from the `info` table, plus a small
/// top-down map of the stars. Reads the SQLite file directly (no dependency on the app).
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let pack = try PackSummary(url: request.fileURL)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 720, height: 640)) { reply in
            reply.stringEncoding = .utf8
            return Data(pack.html.utf8)
        }
    }
}

struct PackSummary {
    var info: [String: String] = [:]
    var points: [(x: Double, y: Double, color: String)] = []

    init(url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { sqlite3_close(db) }
        func each(_ sql: String, _ body: (OpaquePointer) -> Void) {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW { body(statement) }
        }
        func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
        each("SELECT key, value FROM info") { info[text($0, 0)] = text($0, 1) }
        guard info["format"] == "gspack" else { throw CocoaError(.fileReadCorruptFile) }
        // An even sample of up to 4000 stars, projected on the galactic plane-ish x/y.
        let count = Int(info["star_count"] ?? "") ?? 0
        let step = max(1, count / 4000)
        each("SELECT x_ly, y_ly, color_hex FROM stars WHERE rowid % \(step) = 0 LIMIT 4000") {
            points.append((sqlite3_column_double($0, 0), sqlite3_column_double($0, 1), text($0, 2)))
        }
    }

    private func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    var html: String {
        let count = Int(info["star_count"] ?? "") ?? 0
        let distance = Double(info["max_distance_ly"] ?? "") ?? 0
        let extent = max(1, points.map { max(abs($0.x), abs($0.y)) }.max() ?? 1)
        let dots = points.map { p in
            let cx = 160 + p.x / extent * 150, cy = 160 - p.y / extent * 150
            return "<circle cx='\(String(format: "%.1f", cx))' cy='\(String(format: "%.1f", cy))' r='0.9' fill='\(escape(p.color))'/>"
        }.joined()
        var rows: [(String, String)] = [("Stjärnor", count.formatted()), ("Räckvidd", "\(Int(distance).formatted()) ljusår")]
        for (key, title) in [("category", "Kategori"), ("source", "Källa"), ("author", "Upphov"), ("version", "Version"),
                             ("license", "Licens"), ("created", "Skapad"), ("id", "Id")] {
            if let value = info[key], !value.isEmpty { rows.append((title, value)) }
        }
        let table = rows.map { "<tr><th>\(escape($0.0))</th><td>\(escape($0.1))</td></tr>" }.joined()
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{margin:0;padding:28px;background:#0b0d1a;color:#e8e8f2;font:14px -apple-system,sans-serif}
        h1{font-size:22px;margin:0 0 6px} p{color:#b9bcd6;line-height:1.45;margin:6px 0}
        .wrap{display:flex;gap:24px;align-items:flex-start;margin-top:18px}
        svg{background:radial-gradient(circle,#1d1f45,#0b0d1a 70%);border-radius:12px;flex:none}
        th{text-align:left;color:#8d90b5;font-weight:500;padding:3px 14px 3px 0;vertical-align:top} td{padding:3px 0}
        .tag{display:inline-block;background:#5a4fd8;color:#fff;border-radius:4px;padding:2px 7px;font-size:11px;font-weight:700;letter-spacing:.06em}
        </style></head><body>
        <span class="tag">GALAXY SIMULATOR · STJÄRNKATALOG</span>
        <h1>\(escape(info["title"] ?? "Stjärnkatalog"))</h1>
        <p>\(escape(info["summary"] ?? ""))</p>
        \(info["description"].map { "<p>\(escape($0))</p>" } ?? "")
        <div class="wrap"><svg width="320" height="320" viewBox="0 0 320 320">\(dots)<circle cx="160" cy="160" r="2.5" fill="#ffe9a8"/></svg>
        <table>\(table)</table></div>
        <p style="margin-top:18px;font-size:12px">Öppna filen i Galaxy Simulator för att lägga till katalogen i kartan.</p>
        </body></html>
        """
    }
}
