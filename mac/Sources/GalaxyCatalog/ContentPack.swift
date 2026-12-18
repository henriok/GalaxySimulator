import Foundation

/// An optional, downloadable content pack (today only "koinon": the Koïnon world-building layer).
///
/// A pack is a directory with a `pack.json` manifest and its files. It is resolved in this order:
///   1. the `-GSPackDirectory-<id> <path>` launch argument or user default `GSPackDirectory-<id>` (development);
///   2. the newest complete version under `Application Support/Galaxy Simulator/Packs/<id>/<version>/`.
/// Without a pack the app shows no trace of it.
public struct ContentPack: Sendable, Equatable {
    public static let schemaVersion = 1
    public static let manifestName = "pack.json"

    public let id: String
    public let version: String
    public let directory: URL

    public func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// `pack.json` inside an installed pack.
    public struct Manifest: Codable, Sendable, Equatable {
        public let id: String
        public let packVersion: String
        public let schemaVersion: Int
        public let files: [String]
    }
}

/// Where packs are installed and how the active version is found.
public struct ContentPackStore: Sendable {
    public let id: String
    public let installRoot: URL
    public let arguments: [String]
    public let configuredDirectory: String?

    public init(id: String, installRoot: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments,
                configuredDirectory: String? = nil) {
        self.id = id
        self.installRoot = installRoot ?? Self.defaultRoot.appendingPathComponent(id, isDirectory: true)
        self.arguments = arguments
        self.configuredDirectory = configuredDirectory ?? UserDefaults.standard.string(forKey: "GSPackDirectory-\(id)")
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galaxy Simulator/Packs", isDirectory: true)
    }

    var overrideDirectory: URL? {
        let flag = "-GSPackDirectory-\(id)"
        let path = arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            ?? configuredDirectory
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// The manifest of a usable pack directory, or nil.
    public static func manifest(_ directory: URL, id: String) -> ContentPack.Manifest? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(ContentPack.manifestName)),
              let manifest = try? JSONDecoder().decode(ContentPack.Manifest.self, from: data),
              manifest.id == id, manifest.schemaVersion == ContentPack.schemaVersion,
              manifest.files.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) })
        else { return nil }
        return manifest
    }

    /// Installed versions, newest first.
    public func installedVersions() -> [ContentPack] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: installRoot.path) else { return [] }
        return names.filter { !$0.hasPrefix(".") }.compactMap { name -> ContentPack? in
            let directory = installRoot.appendingPathComponent(name, isDirectory: true)
            guard fm.fileExists(atPath: directory.appendingPathComponent(CatalogStore.completeMarker).path),
                  let manifest = Self.manifest(directory, id: id) else { return nil }
            return ContentPack(id: id, version: manifest.packVersion, directory: directory)
        }.sorted { CatalogStore.compareVersions($0.version, $1.version) == .orderedDescending }
    }

    /// The active pack, or nil when it is not installed.
    public func resolve() -> ContentPack? {
        if let directory = overrideDirectory, let manifest = Self.manifest(directory, id: id) {
            return ContentPack(id: id, version: manifest.packVersion, directory: directory)
        }
        return installedVersions().first
    }

    /// Moves an extracted pack into place and marks it complete.
    public func install(extracted: URL) throws -> ContentPack {
        guard let manifest = Self.manifest(extracted, id: id) else {
            throw CatalogError.invalid("Det hämtade paketet är ofullständigt")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: installRoot, withIntermediateDirectories: true)
        let target = installRoot.appendingPathComponent(manifest.packVersion, isDirectory: true)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: extracted, to: target)
        try Data().write(to: target.appendingPathComponent(CatalogStore.completeMarker))
        return ContentPack(id: id, version: manifest.packVersion, directory: target)
    }

    /// Removes every installed version (and leftovers) of the pack.
    public func uninstall() throws {
        if FileManager.default.fileExists(atPath: installRoot.path) { try FileManager.default.removeItem(at: installRoot) }
    }

    /// Deletes versions other than `version`.
    public func prune(keeping version: String) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: installRoot.path) else { return }
        for name in names where name != version { try? fm.removeItem(at: installRoot.appendingPathComponent(name)) }
    }
}
