import Sparkle
import SwiftUI

/// The one update worth showing. A new app brings its own CLI, so it goes first.
enum UpdateOffer: Equatable {
    case app(String)
    case cli(String)

    static func next(app: String?, cli: String?) -> UpdateOffer? {
        app.map(UpdateOffer.app) ?? cli.map(UpdateOffer.cli)
    }

    var title: String {
        switch self {
        case .app(let version): "Update to \(version)"
        case .cli(let version): "Update CLI to \(version)"
        }
    }
}

/// Looks for new versions of the app. Sparkle fetches, checks and installs them and shows its own
/// window, but only when asked: the daily check just makes the Update buttons appear.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()

    @Published private(set) var newVersion: String?
    /// False while Sparkle is busy, when it would ignore a press.
    @Published private(set) var ready = false
    @Published private var controller: SPUStandardUpdaterController?
    @AppStorage("checkForAppUpdates") var automatic = true

    /// Only released builds have a feed; one built on this Mac never goes online or replaces itself.
    var available: Bool { controller != nil }

    /// Checks now and once a day. Sparkle's own schedule would wait for an answer to the first version
    /// it found, and miss any later one, so it is off in Info.plist.
    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$ready)
        self.controller = controller
        _ = Task {
            while true {
                if automatic { controller.updater.checkForUpdateInformation() }
                try await Task.sleep(for: .seconds(86_400))
            }
        }
    }

    /// Opens Sparkle's window: what's new and Install, or that this is the newest version.
    func check() { controller?.checkForUpdates(nil) }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { newVersion = item.displayVersionString }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) { newVersion = nil }

    func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if choice == .skip { newVersion = nil }
    }
}

/// Shown only while there is something to update: in the sidebar and in the menu bar panel.
struct UpdateButton: View {
    @ObservedObject var state: WorkspaceState
    @ObservedObject private var updater = AppUpdater.shared
    var iconOnly = false
    var before: () -> Void = {}
    /// Where a CLI update that failed is explained.
    let failed: () -> Void

    var body: some View {
        if let offer = UpdateOffer.next(app: updater.newVersion, cli: state.newerCLI) {
            let title = state.updatingCLI ? "Updating CLI…" : offer.title
            Button {
                switch offer {
                case .app:
                    before()
                    updater.check()
                case .cli:
                    Task {
                        await state.updateCLI()
                        if state.updateCLIIssue != nil { failed() }
                    }
                }
            } label: {
                HStack(spacing: KedvioTheme.Space.s) {
                    Image(systemName: "arrow.down.circle.fill").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.accent)
                        .accessibilityHidden(true)
                    if !iconOnly { Text(title).lineLimit(1) }
                }
            }
            .buttonStyle(KedvioSecondaryButtonStyle(small: true, fullWidth: true))
            .disabled(state.updatingCLI || (updater.newVersion != nil && !updater.ready))
            .accessibilityLabel(title)
            .help(title)
        }
    }
}

/// Kedvio › Check for Updates…, where Mac apps keep it.
struct UpdateCommand: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        if updater.available { Button("Check for Updates…") { updater.check() }.disabled(!updater.ready) }
    }
}
