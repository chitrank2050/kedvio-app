import Foundation
import SwiftUI
import Testing

@testable import KedvioWorkspace

/// The two change sheets: what their state objects do, the copy they show, and that every reviewed
/// action is checked against the CLI by the contract script.
@Suite("Change flows") @MainActor struct ChangeFlowTests {
    /// A fake CLI: a shell script in a fresh folder, run in place of `kedvio`.
    private func fakeCLI(_ body: String) throws -> URL {
        let folder = scratch.appendingPathComponent("kedvio-flow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("kedvio")
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func tool(_ id: String) throws -> Tool { try #require(Tool.examples.first { $0.id == id }) }

    /// One request of every kind, with the variants whose copy differs.
    private func samples() throws -> [ReviewRequest] {
        let context7 = try tool("context7")
        let rtk = try tool("rtk")
        return [
            .tool(ToolChangeRequest(entry: Entry(tool: context7, client: .codex), action: .install)),
            .tool(ToolChangeRequest(entry: Entry(tool: context7, client: .claude), action: .remove)),
            .tool(ToolChangeRequest(entry: Entry(tool: context7, client: .claude), action: .rollback)),
            .tool(ToolChangeRequest(entry: Entry(tool: context7, client: .claude), action: .update)),
            .tool(ToolChangeRequest(entry: Entry(tool: context7, client: .claude), action: .repair)),
            .recording(RecordingChange(enabled: true)),
            .recording(RecordingChange(enabled: false)),
            .optimizer(OptimizerChange(client: .codex, enabled: true)),
            .optimizer(OptimizerChange(client: .openCode, enabled: false)),
            .setup(SetupChange(client: .claude, tools: [rtk, context7])),
            .prune(PruneChange(days: 14, maxMb: 512)),
            .removeAll(RemoveAllChange(clients: [.codex, .claude])),
            .transcripts(TranscriptChange(client: .claude)),
            .transcripts(TranscriptChange(client: .codex)),
            .transcripts(TranscriptChange(client: .claude, enabled: false)),
            .mcp(MCPChange(action: .connect, client: "claude", clientName: "Claude Code", workspaceRoots: ["/repo"])),
            .mcp(MCPChange(action: .disconnect, client: "vscode", clientName: "VS Code")),
        ]
    }

    // MARK: Command sheet

    @Test func reportsFailureRecognisesNonZeroExit() async throws {
        #expect(
            CommandRunState.phase(after: .failure(CLIError(.failed(status: 1), message: "No release found.")))
                == .failed("No release found."))
        // A real run: exit 1 shows the CLI's own words, never the stdout that came before them.
        let cli = try fakeCLI(#"echo "Checking for updates..."; echo "Error during update: simulated failure" >&2; exit 1"#)
        let state = CommandRunState(
            action: CommandAction(
                title: "Check", detail: "", arguments: ["update", "--check"],
                readOnly: true), executable: cli)
        await state.run(state.action)
        #expect(state.phase == .failed("Simulated failure."))
        #expect(!state.isRunning)
    }

    @Test func reportsFailureIgnoresWarningsOnSuccess() async throws {
        let cli = try fakeCLI(#"echo "warning: slow mirror"; echo "error: none of this matters on exit 0"; echo "Updated 2 tools"; exit 0"#)
        let state = CommandRunState(
            action: CommandAction(
                title: "Update", detail: "", arguments: ["update"],
                confirmTitle: "Update all"), executable: cli)
        await state.run(state.action)
        #expect(state.phase == .done("warning: slow mirror\nerror: none of this matters on exit 0\nUpdated 2 tools"))
        // A cancelled run is not a failure to show.
        #expect(CommandRunState.phase(after: .failure(CancellationError())) == nil)
    }

    @Test func commandSheetWriteNeedsConfirm() {
        let write = CommandAction(
            title: "Connect", detail: "", arguments: ["mcp", "connect", "--client", "claude"],
            confirmTitle: "Connect")
        #expect(CommandRunState(action: write).phase == .awaitingConfirm)
        let check = CommandAction(title: "Check", detail: "", arguments: ["mcp", "check", "rtk"], readOnly: true)
        #expect(CommandRunState(action: check).phase == .running)
        // A write waiting for its confirm can always be closed.
        #expect(!CommandRunState(action: write).dismissDisabled)
    }

    @Test func commandTimeouts() {
        let read = CommandAction(title: "", detail: "", arguments: ["update", "--check"], readOnly: true)
        #expect(CommandRunState.timeout(for: read) == .slowRead)
        #expect(CommandRunState.timeout(for: CommandAction(title: "", detail: "", arguments: ["update"])) == .heavy)
        #expect(CommandRunState.timeout(for: CommandAction(title: "", detail: "", arguments: ["learn", "--yes"])) == .heavy)
        #expect(CommandRunState.timeout(for: CommandAction(title: "", detail: "", arguments: ["mcp", "connect"])) == .write)
        var custom = CommandAction(title: "", detail: "", arguments: ["mcp", "connect"])
        custom.timeout = .seconds(5)
        #expect(CommandRunState.timeout(for: custom) == .seconds(5))
    }

    @Test func outputLineCount() {
        #expect(CommandRunState.lineCount("") == 0)
        #expect(CommandRunState.lineCount("one") == 1)
        #expect(CommandRunState.lineCount("one\n\nthree") == 3)
    }

    /// A long line that wraps needs as much room as the same text split over lines, up to the limit.
    @Test func outputBoxFitsWrappedLines() {
        func height(_ output: String) -> CGFloat {
            NSHostingView(rootView: CommandOutput(output: output).frame(width: 400)).fittingSize.height
        }
        let word = "saved outputs are deleted "
        #expect(height(String(repeating: word, count: 8)) > height(word) + 20)
        #expect(height(String(repeating: word, count: 400)) == height(String(repeating: "line\n", count: 400)))
    }

    // MARK: Review sheet copy

    @Test func reviewTitlesAreSentenceCase() throws {
        // Proper nouns that keep their capitals after the first word.
        let names = Set(
            ["Kedvio", "MCP", "RTK", "VS", "Code", "Claude", "Codex", "OpenCode"]
                + Tool.examples.flatMap { $0.name.split(separator: " ").map(String.init) })
        for request in try samples() {
            let words = request.title.split(separator: " ").dropFirst()
            for word in words where word.first?.isUppercase == true {
                #expect(names.contains(String(word)), "\(request.title): \(word)")
            }
            #expect(!request.title.hasSuffix("."))
            #expect(!request.title.contains("!"))
            #expect(!request.title.hasPrefix("Review "), "\(request.title) restates the sheet")
        }
    }

    @Test func destructiveSubjectsSayWhatIsRemoved() throws {
        let destructive = try samples().filter(\.destructive)
        #expect(destructive.count == 3)
        for request in destructive {
            #expect(request.subject.hasPrefix("Removes "), "\(request.title): \(request.subject)")
            #expect(["Remove", "Disconnect"].contains(request.confirmTitle))
        }
        let removeAll = try #require(destructive.first { $0.action == "remove-all-managed" })
        #expect(removeAll.subject.contains("Codex") && removeAll.subject.contains("Claude Code"))
    }

    @Test func contractScriptCoversEveryAction() throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("check-cli-contract.py")
        let text = try String(contentsOf: script, encoding: .utf8)
        let actions = Set(try samples().map(\.action)).union(ToolChange.allCases.map(\.rawValue))
        #expect(actions.count == 15)
        for action in actions {
            #expect(text.contains("\"\(action)\""), "check-cli-contract.py does not check \(action)")
        }
    }

    // MARK: Plans

    @Test func effectsGroupBySentence() {
        let effects: [ChangePreview.Effect] = [
            .init(change: "Install Context7", path: "/s/tools", network: true),
            .init(change: "Adjust PATH", path: "/h/.zshrc", network: false),
            .init(change: "Install Context7", path: "/s/cache", network: false),
            .init(change: "Adjust PATH", path: "/h/.zshrc", network: false),
            .init(change: "Keep backups", path: nil, network: false),
        ]
        let groups = ChangePreview.groups(effects)
        #expect(groups.map(\.change) == ["Install Context7", "Adjust PATH", "Keep backups"])
        #expect(groups[0].paths == ["/s/tools", "/s/cache"] && groups[0].network)
        #expect(groups[1].paths == ["/h/.zshrc"] && !groups[1].network)
        #expect(groups[2].paths.isEmpty)
        #expect(ChangePreview.summary(groups) == "3 changes across 3 paths")
        #expect(ChangePreview.summary([groups[2]]) == "1 change")
    }

    @Test func pruneEchoMustMatchLimits() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let echo = try decoder.decode(
            ChangePreview.Response.Request.self,
            from: Data(#"{"action":"prune-artifacts","days":14,"max_mb":512}"#.utf8))
        #expect(ChangePreview.matches(echo, .prune(PruneChange(days: 14, maxMb: 512))))
        #expect(!ChangePreview.matches(echo, .prune(PruneChange(days: 7, maxMb: 512))))
        #expect(!ChangePreview.matches(echo, .prune(PruneChange(days: 14, maxMb: 100))))
    }

    // MARK: Review state

    private let plan =
        #"{"schema":1,"id":"p1","expires_at":4102444800,"request":{"action":"set-output-recording","enabled":true},"effects":[{"change":"Enable future local output recording","network":false,"path":"/s/metrics.enabled"}]}"#
    private let completed = #"{"schema":1,"id":"p1","status":"completed","committed":["metrics_enabled"],"message":null}"#

    @Test func reviewStagesThroughApply() async throws {
        let cli = try fakeCLI(
            """
            case "$2" in
              plan) echo '\(plan)' ;;
              apply) echo '\(completed)' ;;
              *) exit 1 ;;
            esac
            """)
        let state = ReviewState(executable: cli)
        #expect(state.stage == .loading)
        await state.load(.recording(RecordingChange(enabled: true)))
        #expect(state.stage == .review)
        #expect(state.stage.step == 0)
        let preview = try #require(state.preview)
        await state.apply(preview)
        #expect(state.stage == .result)
        #expect(state.stage.step == 2)
        #expect(state.result?.committed == ["metrics_enabled"])
        #expect(ReviewOutcome.title(for: "completed") == "Change applied")
        #expect(ReviewOutcome.words("metrics_enabled") == "Metrics enabled")
    }

    @Test func reviewRefusedAndStale() async throws {
        let refused = try fakeCLI(
            #"echo '{"schema":1,"error":{"code":"tool_not_owned","message":"tool_not_owned: no eligible owned installation"}}'"#)
        let state = ReviewState(executable: refused)
        await state.load(.recording(RecordingChange(enabled: true)))
        #expect(state.stage == .refused("No eligible owned installation"))

        let stale = try fakeCLI(
            """
            case "$2" in
              plan) echo '\(plan)' ;;
              *) echo '{"schema":1,"error":{"code":"stale_plan","message":"stale_plan: changed"}}'; exit 1 ;;
            esac
            """)
        let review = ReviewState(executable: stale)
        await review.load(.recording(RecordingChange(enabled: true)))
        await review.apply(try #require(review.preview))
        #expect(review.stage == .expired(ChangePreview.staleMessage))
        // "Review again" reloads the plan.
        await review.load(.recording(RecordingChange(enabled: true)))
        #expect(review.stage == .review)
    }

    @Test func unconfirmedApplyChecksAgain() async throws {
        let cli = try fakeCLI(
            """
            case "$2" in
              apply) sleep 10 ;;
              operation) if [ -f "$0.done" ]; then echo '\(completed)'; else echo "record locked" >&2; exit 1; fi ;;
            esac
            """)
        let preview = ChangePreview(id: "p1", executable: cli, expiresAt: Date().addingTimeInterval(600), effects: [])
        let state = ReviewState(executable: cli, applyTimeout: .seconds(1))
        await state.apply(preview)
        #expect(state.stage == .unconfirmed)
        #expect(state.detail == "Record locked.")
        try Data().write(to: URL(fileURLWithPath: cli.path + ".done"))
        await state.checkAgain()
        #expect(state.stage == .result)
        #expect(state.detail == nil)
        #expect(!state.checking)
    }
}
