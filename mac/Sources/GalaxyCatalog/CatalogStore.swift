import Foundation

/// Where the star catalog lives (docs/distribution-plan.md, step 1).
///
/// The star data (`stars.bin`, `metadata.sqlite`, `manifest.json`) is resolved in this order:
///   1. the `-GSCatalogDirectory <path>` launch argument, or the same user default (development, tests and
///      the private Koinon catalog on the author's machine: `defaults write se.wannheden.galaxysimulator GSCatalogDirectory <path>`);
///   2. the newest installed catalog under `Application Support/Galaxy Simulator/Catalog/<version>/`
///      (downloaded from the `catalog-latest` release);
///   3. the starter catalog in the app bundle.
/// The small JSON layers (Koinon, nebulae, planets, systems) always come from the bundle.
public struct CatalogStore: Sendable {
    public enum Source: String, Sendable { case launchArgument, installed, bundled }
    public struct Resolved: Sendable, Equatable {
        public let directory: URL
        public let source: Source
        public let version: String?
    }

    /// The catalog schema this app reads (manifest `schemaVersion`).
    public static let schemaVersion = 1
    public static let argument = "-GSCatalogDirectory"
    /// File name of the per-version marker written when an installed catalog is complete.
    public static let completeMarker = ".complete"

    public let bundled: URL?
    public let installRoot: URL
    public let arguments: [String]
    /// Persistent override (user default `GSCatalogDirectory`); the launch argument wins over it.
    public let configuredDirectory: String?

    public init(bundled: URL?, installRoot: URL = CatalogStore.defaultInstallRoot,
                arguments: [String] = ProcessInfo.processInfo.arguments,
                configuredDirectory: String? = UserDefaults.standard.string(forKey: "GSCatalogDirectory")) {
        self.bundled = bundled
        self.installRoot = installRoot
        self.arguments = arguments
        self.configuredDirectory = configuredDirectory
    }

    public static var defaultInstallRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galaxy Simulator/Catalog", isDirectory: true)
    }

    /// The directory given with `-GSCatalogDirectory`, if any.
    public var launchArgumentDirectory: URL? {
        let path: String?
        if let i = arguments.firstIndex(of: Self.argument), arguments.indices.contains(i + 1) { path = arguments[i + 1] }
        else { path = configuredDirectory }
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Installed catalog versions, newest first: complete, readable schema, all files present.
    public func installedVersions() -> [(version: String, directory: URL)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: installRoot.path) else { return [] }
        return names.filter { !$0.hasPrefix(".") }.compactMap { name -> (String, URL)? in
            let directory = installRoot.appendingPathComponent(name, isDirectory: true)
            guard fm.fileExists(atPath: directory.appendingPathComponent(Self.completeMarker).path),
                  Self.isUsable(directory) else { return nil }
            return (name, directory)
        }.sorted { Self.compareVersions($0.0, $1.0) == .orderedDescending }
    }

    /// The active catalog, or nil when there is none at all.
    public func resolve() -> Resolved? {
        if let directory = launchArgumentDirectory, Self.isUsable(directory) {
            return Resolved(directory: directory, source: .launchArgument, version: nil)
        }
        if let newest = installedVersions().first {
            return Resolved(directory: newest.directory, source: .installed, version: newest.version)
        }
        if let bundled, Self.isUsable(bundled) {
            return Resolved(directory: bundled, source: .bundled, version: nil)
        }
        return nil
    }

    /// True when the directory has the three catalog files and a manifest of a readable schema.
    /// Checksums are verified when the catalog is opened (`Catalog(directory:)`).
    public static func isUsable(_ directory: URL) -> Bool {
        let fm = FileManager.default
        for name in ["manifest.json", "stars.bin", "metadata.sqlite"]
        where !fm.fileExists(atPath: directory.appendingPathComponent(name).path) { return false }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let schema = object["schemaVersion"] as? Int else { return false }
        return schema == schemaVersion
    }

    /// Version strings like 2026.12.08 or 2026.12.08.1 compared numerically per component.
    public static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// Moves a verified, extracted catalog into place as `version` and marks it complete.
    /// Older versions are kept until `prune(keeping:)` runs after the new one has loaded once.
    public func install(extracted: URL, version: String) throws {
        let fm = FileManager.default
        guard Self.isUsable(extracted) else { throw CatalogError.invalid(String(localized: "Den hämtade katalogen är ofullständig")) }
        _ = try Catalog(directory: extracted)  // checksums, header and metadata schema
        try fm.createDirectory(at: installRoot, withIntermediateDirectories: true)
        let target = installRoot.appendingPathComponent(version, isDirectory: true)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: extracted, to: target)
        try Data().write(to: target.appendingPathComponent(Self.completeMarker))
    }

    /// Deletes installed versions other than `version` (and incomplete leftovers).
    public func prune(keeping version: String) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: installRoot.path) else { return }
        // Leftovers: older versions, staging directories, resume data for versions no longer offered.
        for name in names where name != version && (!name.hasPrefix(".") || name.hasPrefix(".staging-") || name.hasPrefix(".resume-")) {
            try? fm.removeItem(at: installRoot.appendingPathComponent(name))
        }
    }
}
