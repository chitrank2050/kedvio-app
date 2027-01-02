import Foundation
import Testing

@testable import KedvioWorkspace

/// Claude Code and Codex can keep their settings outside the usual folders.
struct ClientFolderTests {
    private func root(recording folder: String?) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("receipts"), withIntermediateDirectories: true)
        try folder?.write(to: root.appendingPathComponent("receipts/folder-claude"), atomically: true, encoding: .utf8)
        return root
    }

    @Test func theFolderTheCLIRecordedIsUsed() throws {
        let moved = try root(recording: "/work/claude")
        defer { try? FileManager.default.removeItem(at: moved) }
        #expect(ClientFolder.path("claude", root: moved, home: "/Users/test") == "/work/claude")
        #expect(ClientFolder.path("codex", root: moved, home: "/Users/test") == "/Users/test/.codex")
    }

    @Test func withoutAUsableRecordItIsTheUsualOne() throws {
        for record in [nil, "", "work/claude"] {
            let usual = try root(recording: record)
            defer { try? FileManager.default.removeItem(at: usual) }
            #expect(ClientFolder.path("claude", root: usual, home: "/Users/test") == "/Users/test/.claude")
        }
    }

    @Test func onlyTheMovedFolderShowsTheClientIsHere() throws {
        let moved = try root(recording: "/work/claude")
        defer { try? FileManager.default.removeItem(at: moved) }
        func installed(with folder: String) -> Bool {
            ClientPresence.installed(
                .claude, home: URL(fileURLWithPath: "/Users/test"), root: moved, hasApp: { _ in false }, hasFolder: { $0.path == folder },
                hasProgram: { _ in false })
        }
        #expect(installed(with: "/work/claude"))
        #expect(!installed(with: "/Users/test/.claude"))
    }

    @Test func settingsAreReadFromTheFolder() throws {
        let folder = try root(recording: nil)
        defer { try? FileManager.default.removeItem(at: folder) }
        try #"{"autoCompactWindow": 120000}"#
            .write(to: folder.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        try "model_auto_compact_token_limit = 90_000\n"
            .write(to: folder.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        #expect(ClientSettings.claude(folder: folder.path).autoCompactWindow == 120_000)
        #expect(ClientSettings.codexCompactLimit(folder: folder.path) == 90_000)
    }

    @Test func aMovedFolderSaysHowToAllowItAgain() {
        let text = ContextWindowState.refreshIssue(
            "Source root differs from transcript consent; disable and reset before changing it.", client: .codex)
        #expect(text.contains("kedvio metrics transcripts --client codex reset"))
        #expect(ContextWindowState.refreshIssue("Timed out", client: .codex) == "Timed out")
    }

    @Test func historyIsReadFromTheSameHome() {
        let home = URL(fileURLWithPath: "/Users/test")
        #expect(KedvioPaths.root(override: nil, home: home).path == "/Users/test/Library/Application Support/Kedvio")
        #expect(KedvioPaths.root(override: "", home: home).path == "/Users/test/Library/Application Support/Kedvio")
        #expect(KedvioPaths.root(override: "/work/kedvio", home: home).path == "/work/kedvio")
    }
}
