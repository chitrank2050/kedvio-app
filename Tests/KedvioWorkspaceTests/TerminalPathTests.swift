import Foundation
import Testing

@testable import KedvioWorkspace

struct TerminalPathTests {
    private let home = URL(fileURLWithPath: "/Users/test")
    private func fix(_ shell: String, cli: String = "/Users/test/.local/bin/kedvio", files: [String: String] = [:]) -> String? {
        TerminalPath.fix(cli: URL(fileURLWithPath: cli), home: home, shell: shell) { files[$0.path] }
    }

    @Test func aNewAccountGetsALineForItsShell() {
        #expect(fix("/bin/zsh") == #"echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc"#)
        #expect(fix("/bin/bash") == #"echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bash_profile"#)
        #expect(fix("/bin/zsh", files: ["/Users/test/.zshrc": "alias ll='ls -l'"]) != nil)
    }

    @Test func aShellThatAlreadyLooksThereNeedsNothing() {
        #expect(fix("/bin/zsh", files: ["/Users/test/.zshrc": "export PATH=~/.local/bin:$PATH"]) == nil)
        #expect(fix("/bin/zsh", files: ["/Users/test/.zprofile": #". "$HOME/.local/bin/env""#]) == nil)
    }

    @Test func otherShellsAndInstallsAreLeftAlone() {
        #expect(fix("/opt/homebrew/bin/fish") == nil)
        #expect(fix("/bin/zsh", cli: "/opt/homebrew/bin/kedvio") == nil)
    }

    @Test func aHomeBehindALinkCounts() throws {
        let real = scratch.appendingPathComponent("kedvio-home-\(UUID().uuidString)")
        let link = scratch.appendingPathComponent("kedvio-link-\(UUID().uuidString)")
        defer { for url in [link, real] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.createDirectory(at: real.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try Data().write(to: real.appendingPathComponent(".local/bin/kedvio"))
        let cli = link.appendingPathComponent(".local/bin/kedvio").resolvingSymlinksInPath()
        #expect(TerminalPath.fix(cli: cli, home: link, shell: "/bin/zsh") { _ in nil } != nil)
    }
}
