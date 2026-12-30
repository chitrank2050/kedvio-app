import Foundation
import Testing
@testable import KedvioWorkspace

struct ClientPresenceTests {
    private let home = URL(fileURLWithPath: "/Users/test")

    @Test func foundByHostApp() {
        let found = ClientPresence.installed(.claude, home: home,
                                             hasApp: { $0 == "com.anthropic.claudefordesktop" },
                                             hasFolder: { _ in false })
        #expect(found)
    }

    @Test func foundByConfigFolder() {
        let found = ClientPresence.installed(.openCode, home: home, hasApp: { _ in false },
                                             hasFolder: { $0.path == "/Users/test/.config/opencode" })
        #expect(found)
    }

    @Test func missingWhenNeitherExists() {
        for client in Client.allCases {
            #expect(!ClientPresence.installed(client, home: home, hasApp: { _ in false }, hasFolder: { _ in false }))
        }
    }

    @Test func anotherClientsFolderDoesNotCount() {
        let found = ClientPresence.installed(.codex, home: home, hasApp: { _ in false },
                                             hasFolder: { $0.path == "/Users/test/.claude" })
        #expect(!found)
    }
}
