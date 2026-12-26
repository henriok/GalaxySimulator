import AppMoverKit
import Sparkle
import SwiftUI

/// App updates through Sparkle: the feed (`SUFeedURL`) is `appcast.xml` on the fixed GitHub release `appcast`, signed
/// with the EdDSA key whose public half is `SUPublicEDKey` in Info.plist. Sparkle checks once a day by itself
/// (after asking the user on the second launch); "Sök efter uppdateringar…" checks now.
///
/// Startup order: AppMoverKit first offers to move the app into /Applications. Only when that is settled (and this
/// process is not the one being replaced) does Sparkle start, and only from a location it can actually update.
@MainActor
final class AppUpdates {
    static let shared = AppUpdates()
    let controller: SPUStandardUpdaterController
    private var started = false

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// Called once from `applicationDidFinishLaunching`.
    func start() async {
        // Release profiling in DerivedData must not block on an installation prompt.
        guard !Self.isDevelopment else { return }
        let outcome = await AppMover.moveIfNecessary()
        // The installed copy has been launched and this process is quitting.
        guard outcome != .installed else { return }
        guard Self.canUpdate else { return }
        do {
            try controller.updater.start()
            started = true
        } catch {
            NSLog("Sparkle did not start: \(error.localizedDescription)")
        }
    }

    func checkForUpdates() {
        guard started else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Uppdateringar är inte tillgängliga")
            alert.informativeText = Self.isDevelopment
                ? String(localized: "Utvecklingsbyggen uppdateras inte automatiskt.")
                : String(localized: "Flytta Galaxy Simulator till mappen Program och öppna appen igen för att kunna uppdatera den.")
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }

    /// Development builds (no feed key, or run from DerivedData) never start the updater.
    private static var isDevelopment: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") == nil
            || Bundle.main.bundlePath.contains("/DerivedData/")
    }

    /// Bare Sparkle has no read-only guard of its own: refuse disk images, App Translocation and unwritable folders.
    private static var canUpdate: Bool {
        guard !isDevelopment else { return false }
        let bundle = Bundle.main.bundleURL
        if bundle.path.contains("/AppTranslocation/") { return false }
        if let values = try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]), values.volumeIsReadOnly == true {
            return false
        }
        return FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
    }
}

struct CheckForUpdatesButton: View {
    var body: some View {
        Button("Sök efter uppdateringar…") { AppUpdates.shared.checkForUpdates() }
    }
}
