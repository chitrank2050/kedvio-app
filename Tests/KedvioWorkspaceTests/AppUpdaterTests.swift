import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct AppUpdaterTests {
    /// A new app brings its own CLI, so it goes first.
    @Test func offersTheAppBeforeTheCLI() {
        #expect(UpdateOffer.next(app: "0.1.1", cli: "0.5.6") == .app("0.1.1"))
        #expect(UpdateOffer.next(app: nil, cli: "0.5.6") == .cli("0.5.6"))
        #expect(UpdateOffer.next(app: nil, cli: nil) == nil)
        #expect(UpdateOffer.app("0.1.1").title == "Update to 0.1.1")
        #expect(UpdateOffer.cli("0.5.6").title == "Update CLI to 0.5.6")
    }

    @Test func offersOnlyANewerCLIThatKedvioInstalled() {
        #expect(CLIInstaller.newer(than: "0.5.9", bundled: "0.5.10", own: true) == "0.5.10")
        #expect(CLIInstaller.newer(than: "0.5.10", bundled: "0.5.10", own: true) == nil)
        #expect(CLIInstaller.newer(than: "0.6.0", bundled: "0.5.10", own: true) == nil)
        // Homebrew's or Cargo's copy, an unknown version, and a build without a CLI.
        #expect(CLIInstaller.newer(than: "0.5.9", bundled: "0.5.10", own: false) == nil)
        #expect(CLIInstaller.newer(than: nil, bundled: "0.5.10", own: true) == nil)
        #expect(CLIInstaller.newer(than: "0.5.9", bundled: nil, own: true) == nil)
    }

    /// Tests and builds made on this Mac have no feed, so nothing starts and nothing goes online.
    @MainActor @Test func staysOffWithoutAFeed() {
        AppUpdater.shared.start()
        #expect(!AppUpdater.shared.available)
        #expect(AppUpdater.shared.newVersion == nil)
    }
}
