import AppKit
import SwiftUI

/// Install, update and remove an optional content pack (today: the Koïnon world).
@MainActor @Observable
final class PackUpdater {
    enum State: Equatable {
        case idle, checking
        case available(PackReleaseManifest)
        case downloading(PackReleaseManifest, Double)
        case installed(String)
        case failed(String)
    }

    let id: String
    var state = State.idle
    var presented = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored let store: ContentPackStore
    @ObservationIgnored private let downloader: PackDownloader

    init(id: String) {
        self.id = id
        store = ContentPackStore(id: id)
        let override = UserDefaults.standard.string(forKey: "GSPackManifestURL-\(id)").flatMap(URL.init(string:))
        downloader = PackDownloader(store: store, manifestURL: override)
    }

    var installed: ContentPack? { store.resolve() }
    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// "Tillägg…": shows the window and looks for the newest version.
    func open() {
        presented = true
        check()
    }

    func check() {
        guard task == nil else { return }
        state = .checking
        task = Task {
            defer { task = nil }
            do {
                let manifest = try await downloader.fetchManifest()
                if let reason = manifest.incompatibility(appVersion: appVersion) { state = .failed(reason); return }
                state = installed != nil && !downloader.isNewer(manifest) ? .idle : .available(manifest)
            } catch {
                state = .failed("Kunde inte nå paketservern: \(error.localizedDescription)")
            }
        }
    }

    func download(_ manifest: PackReleaseManifest) {
        state = .downloading(manifest, 0)
        task = Task {
            defer { task = nil }
            do {
                let pack = try await downloader.install(manifest) { fraction in
                    Task { @MainActor in
                        if case .downloading(let m, _) = self.state { self.state = .downloading(m, fraction) }
                    }
                }
                state = .installed(pack.version)
            } catch is CancellationError {
                state = .available(manifest)
            } catch let error as URLError where error.code == .cancelled {
                state = .available(manifest)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() { task?.cancel() }

    func uninstall() {
        do { try store.uninstall(); state = .installed("") }
        catch { state = .failed("Paketet kunde inte tas bort: \(error.localizedDescription)") }
    }

    func relaunch() {
        presented = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in if error == nil { exit(0) } }
        }
    }
}

/// "Tillägg": the optional Koïnon world (a fictional setting layered on the real sky).
struct PackSheet: View {
    @Bindable var updater: PackUpdater
    /// The pack the running app has loaded (changes need a restart).
    let loaded: ContentPack?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Tillägg", systemImage: "puzzlepiece.extension").font(.title2.bold())
            Text("Koïnon-världen").font(.headline)
            Text("En påhittad värld ovanpå den riktiga stjärnhimlen: stjärnkartan med hemvärldar, kolonier och tillhörigheter, deras nebulosor och vilka stjärnor som syns från hemvärldarna. Utan tillägget visar appen bara den verkliga himlen (med Solen och Solbornas kolonier).")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(loaded.map { "Installerat: version \($0.version)." } ?? "Inte installerat.").font(.callout)
            content
        }
        .padding(24).frame(width: 480)
    }

    @ViewBuilder private var content: some View {
        switch updater.state {
        case .idle:
            buttons {
                if loaded != nil { Button("Ta bort", role: .destructive) { updater.uninstall() } }
                Button("Stäng") { updater.presented = false }.keyboardShortcut(.defaultAction)
            }
        case .checking:
            ProgressView("Söker efter tillägget…")
            buttons { Button("Stäng") { updater.presented = false } }
        case .available(let manifest):
            Text("\(loaded == nil ? "Tillgängligt" : "Ny version"): \(manifest.packVersion), \(PackUpdater.size(manifest.archive.bytes)).")
            buttons {
                if loaded != nil { Button("Ta bort", role: .destructive) { updater.uninstall() } }
                Button("Inte nu") { updater.presented = false }
                Button(loaded == nil ? "Installera" : "Uppdatera") { updater.download(manifest) }.keyboardShortcut(.defaultAction)
            }
        case .downloading(let manifest, let fraction):
            ProgressView(value: fraction) { Text("Laddar ner \(PackUpdater.size(manifest.archive.bytes))…") }
            buttons { Button("Avbryt") { updater.cancel() }.disabled(fraction >= 1) }
        case .installed(let version):
            Text(version.isEmpty ? "Tillägget är borttaget. Starta om appen." : "Version \(version) är installerad. Starta om appen för att använda den.")
            buttons {
                Button("Senare") { updater.presented = false }
                Button("Starta om") { updater.relaunch() }.keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            Text(message).textSelection(.enabled)
            buttons {
                Button("Stäng") { updater.presented = false }
                Button("Försök igen") { updater.check() }
            }
        }
    }

    private func buttons<B: View>(@ViewBuilder _ content: () -> B) -> some View { HStack { Spacer(); content() } }
}

extension PackUpdater {
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
