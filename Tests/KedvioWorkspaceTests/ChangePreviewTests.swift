import Foundation
import Testing

@testable import KedvioWorkspace

/// The reviewed-change path: what is planned, what a plan must echo, and how an apply ends.
@Suite("Change preview") struct ChangePreviewTests {
    /// A fake CLI: a shell script in a fresh folder, run in place of `kedvio`.
    private func fakeCLI(_ body: String) throws -> URL {
        let folder = scratch.appendingPathComponent("kedvio-fake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("kedvio")
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func request(_ json: String) throws -> ChangePreview.Response.Request {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ChangePreview.Response.Request.self, from: Data(json.utf8))
    }

    private var connect: MCPChange {
        MCPChange(action: .connect, client: "codex", clientName: "Codex", workspaceRoots: ["/repo"], artifactIDs: ["a1"])
    }

    @Test func argumentsPerRequest() throws {
        #expect(
            try ChangePreview.arguments(for: .recording(RecordingChange(enabled: true)))
                == ["--action", "set-output-recording", "--enabled", "true"])
        #expect(
            try ChangePreview.arguments(for: .prune(PruneChange(days: 14, maxMb: 512)))
                == ["--action", "prune-artifacts", "--days", "14", "--max-mb", "512"])
        #expect(
            try ChangePreview.arguments(for: .removeAll(RemoveAllChange(clients: [.codex, .claude])))
                == ["--action", "remove-all-managed", "--managed-client", "codex", "--managed-client", "claude"])
        let rtk = try #require(Tool.examples.first { $0.id == "rtk" })
        #expect(
            try ChangePreview.arguments(for: .setup(SetupChange(client: .claude, tools: [rtk])))
                == ["--action", "setup-client", "--client", "claude", "--tools", "rtk"])
        #expect(
            try ChangePreview.arguments(for: .mcp(connect))
                == ["--action", "connect-mcp", "--client", "codex", "--workspace-root", "/repo", "--artifact-id", "a1"])
        #expect(
            try ChangePreview.arguments(for: .mcp(MCPChange(action: .disconnect, client: "codex", clientName: "Codex")))
                == ["--action", "disconnect-mcp", "--client", "codex"])
        // Connecting without a workspace grant is never planned.
        #expect(throws: (any Error).self) {
            try ChangePreview.arguments(for: .mcp(MCPChange(action: .connect, client: "codex", clientName: "Codex")))
        }
        #expect(throws: (any Error).self) {
            try ChangePreview.arguments(for: .removeAll(RemoveAllChange(clients: [])))
        }
    }

    @Test func matchesAcceptsEcho() throws {
        let echo = try request(#"{"action":"connect-mcp","client":"codex","workspace_roots":["/repo"],"artifact_ids":["a1"]}"#)
        #expect(ChangePreview.matches(echo, .mcp(connect)))
        let recording = try request(#"{"action":"set-output-recording","enabled":true}"#)
        #expect(ChangePreview.matches(recording, .recording(RecordingChange(enabled: true))))
    }

    @Test func matchesRejectsWrongClient() throws {
        let other = try request(#"{"action":"connect-mcp","client":"claude","workspace_roots":["/repo"],"artifact_ids":["a1"]}"#)
        #expect(!ChangePreview.matches(other, .mcp(connect)))
        let widerGrant = try request(
            #"{"action":"connect-mcp","client":"codex","workspace_roots":["/repo","/home"],"artifact_ids":["a1"]}"#)
        #expect(!ChangePreview.matches(widerGrant, .mcp(connect)))
        let flipped = try request(#"{"action":"set-output-recording","enabled":false}"#)
        #expect(!ChangePreview.matches(flipped, .recording(RecordingChange(enabled: true))))
    }

    @MainActor @Test func expiredPreviewNeedsReview() async throws {
        let cli = try fakeCLI("exit 1")
        let preview = ChangePreview(id: "p1", executable: cli, expiresAt: Date().addingTimeInterval(-1), effects: [])
        let state = ReviewState(executable: cli)
        await state.apply(preview)
        #expect(state.needsReview)
        #expect(state.message == ChangePreview.expiredMessage)
        #expect(state.result == nil)
    }

    @MainActor @Test func loadSurfacesCLIRefusal() async throws {
        let cli = try fakeCLI(#"echo '{"schema":1,"error":{"code":"x","message":"x: Nope"}}'; exit 1"#)
        let state = ReviewState(executable: cli)
        await state.load(.recording(RecordingChange(enabled: true)))
        #expect(state.preview == nil)
        #expect(state.previewIssue == "Nope")
    }

    @MainActor @Test func applyTimeoutEndsUnconfirmed() async throws {
        // `manage apply` hangs past the injected timeout; `manage operation` has nothing to say.
        let cli = try fakeCLI(#"if [ "$2" = "apply" ]; then sleep 30; fi; exit 1"#)
        let preview = ChangePreview(id: "p1", executable: cli, expiresAt: Date().addingTimeInterval(600), effects: [])
        let state = ReviewState(executable: cli, applyTimeout: .seconds(1))
        let start = Date()
        await state.apply(preview)
        #expect(Date().timeIntervalSince(start) < 20)
        #expect(state.unconfirmed)
        #expect(state.message?.hasPrefix(ChangePreview.unconfirmedMessage) == true)
        #expect(!state.applying)
    }

    /// A record that still says "running" isn't a result: "Check again" stays until it is one.
    @MainActor @Test func aRunningChangeIsNotAResult() async throws {
        let cli = try fakeCLI(
            #"[ -e "$0.done" ] && s=completed || s=running; echo "{\"schema\":1,\"id\":\"p1\",\"status\":\"$s\",\"committed\":[]}""#)
        let preview = ChangePreview(id: "p1", executable: cli, expiresAt: Date().addingTimeInterval(600), effects: [])
        let state = ReviewState(executable: cli)
        await state.apply(preview)
        #expect(state.unconfirmed)
        #expect(state.result == nil)
        await state.checkAgain()
        #expect(state.unconfirmed)
        try Data().write(to: URL(fileURLWithPath: cli.path + ".done"))
        await state.checkAgain()
        #expect(!state.unconfirmed)
        #expect(state.result?.status == "completed")
    }

    @Test func noUnscopedRepair() throws {
        let arguments = DiagnosticsRepair.arguments(tool: "rtk")
        #expect(arguments.first == "repair")
        #expect(arguments.contains("--tool"))
        #expect(arguments.firstIndex(of: "--tool").map { arguments[$0 + 1] } == "rtk")
        // No source builds a `repair --yes` without naming a tool.
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/KedvioWorkspace")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "DiagnosticsView.swift" })
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains(#"["repair", "--yes"]"#), "\(file.lastPathComponent) runs an unscoped repair")
        }
    }
}
