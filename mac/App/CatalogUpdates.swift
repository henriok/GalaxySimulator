import AppKit
import SwiftUI

/// Download and update of the full star catalog (docs/distribution-plan.md, step 3).
/// The app ships with a small starter catalog; the full one comes from the `catalog-latest` release.
@MainActor @Observable
final class CatalogUpdater {
    enum State: Equatable {
        case idle, checking, upToDate
        case available(CatalogReleaseManifest)
        case downloading(CatalogReleaseManifest, Double)
        case installed(String)
        case failed(String)
    }

    var state = State.idle {
        didSet { log("\(state)") }
    }
    /// Shows the download sheet.
    var presented = false
    @ObservationIgnored private var task: Task<Void, Never>?
    private let store: CatalogStore
    private let downloader: CatalogDownloader

    private static let lastCheckKey = "GSCatalogLastCheck"
    private static let declinedKey = "GSCatalogDeclinedVersion"

    init() {
        store = CatalogStore(bundled: Bundle.main.resourceURL?.appendingPathComponent("Catalog"))
        let override = UserDefaults.standard.string(forKey: "GSCatalogManifestURL").flatMap(URL.init(string:))
        downloader = CatalogDownloader(store: store, manifestURL: override ?? CatalogDownloader.defaultManifestURL)
    }

    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// After the catalog has loaded: drop older installed versions, then look for a newer catalog
    /// (always when only the starter is present, otherwise at most once a day).
    func launched(with source: CatalogStore.Resolved?) {
        if source?.source == .installed, let version = source?.version { store.prune(keeping: version) }
        guard source?.source != .launchArgument, !UserDefaults.standard.bool(forKey: "GSCatalogNoCheck") else { return }
        let starter = source?.source != .installed
        if !starter, let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < 86_400 { return }
        check(interactive: false, starter: starter)
    }

    /// "Sök efter ny stjärnkatalog…": `interactive` always shows the sheet with the result.
    func check(interactive: Bool, starter: Bool = false) {
        guard task == nil else { presented = true; return }
        state = .checking
        if interactive { presented = true }
        task = Task {
            defer { task = nil }
            do {
                let manifest = try await downloader.fetchManifest()
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                if let reason = manifest.incompatibility(appVersion: appVersion) {
                    state = .failed(reason); return
                }
                guard downloader.isNewer(manifest) else { state = .upToDate; return }
                state = .available(manifest)
                let declined = UserDefaults.standard.string(forKey: Self.declinedKey) == manifest.catalogVersion
                if interactive || starter || !declined { presented = true }
            } catch {
                state = .failed(String(localized: "Kunde inte nå katalogservern: \(error.localizedDescription)"))
            }
        }
    }

    func download(_ manifest: CatalogReleaseManifest) {
        guard downloader.hasSpace(for: manifest) else {
            state = .failed(String(localized: "Det behövs ungefär \(Self.size(manifest.requiredBytes)) ledigt utrymme för att installera katalogen."))
            return
        }
        state = .downloading(manifest, 0)
        task = Task {
            defer { task = nil }
            do {
                _ = try await downloader.install(manifest) { fraction in
                    Task { @MainActor in
                        if case .downloading(let m, _) = self.state { self.state = .downloading(m, fraction) }
                    }
                }
                state = .installed(manifest.catalogVersion)
            } catch is CancellationError {
                state = .available(manifest)
            } catch let error as URLError where error.code == .cancelled {
                state = .available(manifest)
            } catch let error as URLError where downloader.canResume(manifest) {
                state = .failed(String(localized: "Hämtningen avbröts (\(error.localizedDescription)). Den fortsätter där den slutade nästa gång."))
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() { task?.cancel() }

    /// A partial download of this version is saved and can continue where it stopped.
    func canResume(_ manifest: CatalogReleaseManifest) -> Bool { downloader.canResume(manifest) }

    func decline() {
        if case .available(let manifest) = state { UserDefaults.standard.set(manifest.catalogVersion, forKey: Self.declinedKey) }
        presented = false
    }

    /// Starts a fresh instance of the app and quits this one, so every view loads the new catalog.
    func relaunch() {
        presented = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            // Quit even when an open sheet would otherwise hold off a normal terminate.
            Task { @MainActor in if error == nil { exit(0) } }
        }
    }

    private func log(_ message: String) {
        FileHandle.standardError.write(Data("Catalog update: \(message)\n".utf8))
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

struct CatalogUpdateSheet: View {
    @Bindable var updater: CatalogUpdater
    let source: CatalogStore.Resolved?
    let starCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Stjärnkatalogen", systemImage: "sparkles").font(.title2.bold())
            Text(current).foregroundStyle(.secondary)
            content
        }
        .padding(24).frame(width: 460)
    }

    private var current: String {
        switch source?.source {
        case .installed: String(localized: "Installerad katalog \(source?.version ?? ""): \(starCount.formatted()) stjärnor.")
        case .launchArgument: String(localized: "Utvecklingskatalog: \(starCount.formatted()) stjärnor.")
        default: String(localized: "Appen använder startkatalogen: \(starCount.formatted()) stjärnor inom 50 ljusår, alla stjärnor synliga för blotta ögat och de namngivna.")
        }
    }

    @ViewBuilder private var content: some View {
        switch updater.state {
        case .idle, .checking:
            ProgressView("Söker efter ny katalog…")
            buttons { Button("Stäng") { updater.presented = false } }
        case .upToDate:
            Text("Du har den senaste katalogen.")
            buttons { Button("OK") { updater.presented = false }.keyboardShortcut(.defaultAction) }
        case .available(let manifest):
            Text("Hela katalogen \(manifest.catalogVersion) har \(manifest.totalStars.map { $0.formatted() } ?? "fler") stjärnor ut till cirka 4 600 ljusår. Nedladdningen är \(CatalogUpdater.size(manifest.archive.bytes)).")
            Text("Data: ESA/Gaia/DPAC, SIMBAD (CDS), NASA Exoplanet Archive · CC BY-SA 4.0").font(.caption).foregroundStyle(.secondary)
            buttons {
                Button("Inte nu") { updater.decline() }
                Button(updater.canResume(manifest) ? "Fortsätt hämtningen" : "Ladda ner") { updater.download(manifest) }
                    .keyboardShortcut(.defaultAction)
            }
        case .downloading(let manifest, let fraction):
            ProgressView(value: fraction) {
                Text(fraction < 1 ? "Laddar ner \(CatalogUpdater.size(Int64(Double(manifest.archive.bytes) * fraction))) av \(CatalogUpdater.size(manifest.archive.bytes))…"
                                  : "Kontrollerar och packar upp…")
            }
            buttons { Button("Avbryt") { updater.cancel() }.disabled(fraction >= 1) }
        case .installed(let version):
            Text("Katalogen \(version) är installerad. Starta om appen för att använda den.")
            buttons {
                Button("Senare") { updater.presented = false }
                Button("Starta om") { updater.relaunch() }.keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            Text(message).textSelection(.enabled)
            buttons {
                Button("Stäng") { updater.presented = false }
                Button("Försök igen") { updater.check(interactive: true) }
            }
        }
    }

    private func buttons<B: View>(@ViewBuilder _ content: () -> B) -> some View {
        HStack { Spacer(); content() }
    }
}
