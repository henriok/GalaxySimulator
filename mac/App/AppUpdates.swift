import Sparkle
import SwiftUI

/// App updates through Sparkle: the feed (`SUFeedURL`) is `appcast.xml` on the fixed GitHub release `appcast`, signed
/// with the EdDSA key whose public half is `SUPublicEDKey` in Info.plist. Sparkle checks once a day by itself
/// (after asking the user on the second launch); "Sök efter uppdateringar…" checks now.
@MainActor
final class AppUpdates {
    static let shared = AppUpdates()
    let controller: SPUStandardUpdaterController

    private init() {
        // Development builds (no feed key in the bundle, or run from DerivedData) never start the updater.
        let configured = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        let development = Bundle.main.bundlePath.contains("/DerivedData/")
        controller = SPUStandardUpdaterController(startingUpdater: configured && !development,
                                                  updaterDelegate: nil, userDriverDelegate: nil)
    }
}

struct CheckForUpdatesButton: View {
    var body: some View {
        Button("Sök efter uppdateringar…") { AppUpdates.shared.controller.checkForUpdates(nil) }
    }
}
