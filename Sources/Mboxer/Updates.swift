import Sparkle
import SwiftUI

/// Updates from GitHub releases through Sparkle (S-156). Sparkle asks once, on the second launch, whether to check
/// automatically; until the user says yes or picks Check for Updates…, it makes no request.
@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false
    /// nil without build.sh's feed and signing key (debug and snapshot builds).
    private let controller: SPUStandardUpdaterController?

    private init() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil, Snapshot.dir == nil, PerfProbe.mode == nil else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    /// Starts the schedule. Not before the app's window is up: Sparkle's question holds the Welcome window back, and
    /// answering it would then close the only window, which quits the app.
    func start() { controller?.startUpdater() }

    var available: Bool { controller != nil }
    func check() { controller?.checkForUpdates(nil) }
    func setAutomatic(_ on: Bool) { controller?.updater.automaticallyChecksForUpdates = on }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = Updates.shared
    var body: some View {
        Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
    }
}
