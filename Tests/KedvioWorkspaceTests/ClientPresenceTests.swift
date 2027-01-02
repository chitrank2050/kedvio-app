import Foundation
import Testing

@testable import KedvioWorkspace

struct ClientPresenceTests {
    private let home = URL(fileURLWithPath: "/Users/test")

    @Test func foundByHostApp() {
        let found = ClientPresence.installed(
            .claude, home: home,
            hasApp: { $0 == "com.anthropic.claudefordesktop" },
            hasFolder: { _ in false }, hasProgram: { _ in false })
        #expect(found)
    }

    @Test func foundByConfigFolder() {
        let found = ClientPresence.installed(
            .openCode, home: home, hasApp: { _ in false },
            hasFolder: { $0.path == "/Users/test/.config/opencode" }, hasProgram: { _ in false })
        #expect(found)
    }

    @Test func missingWhenNeitherExists() {
        for client in Client.allCases {
            #expect(
                !ClientPresence.installed(client, home: home, hasApp: { _ in false }, hasFolder: { _ in false }, hasProgram: { _ in false })
            )
        }
    }

    @Test func anotherClientsFolderDoesNotCount() {
        let found = ClientPresence.installed(
            .codex, home: home, hasApp: { _ in false },
            hasFolder: { $0.path == "/Users/test/.claude" }, hasProgram: { _ in false })
        #expect(!found)
    }

    /// Installed but never opened: there is no settings folder yet.
    @Test(arguments: [
        (Client.claude, "/Users/test/.local/bin/claude"), (.codex, "/opt/homebrew/bin/codex"),
        (.openCode, "/Users/test/.opencode/bin/opencode"),
    ])
    func foundByCommand(client: Client, program: String) {
        for other in Client.allCases {
            let found = ClientPresence.installed(
                other, home: home, hasApp: { _ in false }, hasFolder: { _ in false }, hasProgram: { $0 == program })
            #expect(found == (other == client))
        }
    }
}
