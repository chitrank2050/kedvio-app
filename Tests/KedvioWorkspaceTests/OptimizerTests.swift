import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct OptimizerTests {
    /// Captured from `kedvio optimize status` (0.4.14), with the paths shortened.
    private let sample = """
        Kedvio 0.4.14 · /usr/local/bin/kedvio
        State: /Users/me/Library/Application Support/Kedvio
        Output optimizer opt-in marker: present (experimental)
        claude / output_hook: Drifted · enablement: enabled · Owned hook requires explicit rebinding to the selected core
        codex / managed_guidance: Configured · enablement: enabled · Managed guidance matches; agent use is not observed
        opencode / output_plugin: NotConfigured · enablement: enabled · No managed output plugin found
        claude / scoped_mcp: NotConfigured · enablement: unavailable · Scoped server configuration only; client invocation, authentication and activity are not established
        vscode / scoped_mcp: NotConfigured · enablement: unavailable · Scoped server configuration only; client invocation, authentication and activity are not established
        Configuration is not proof of activity. Collection consent is independent.
        """

    @Test func parsesEnabledAndDisabled() throws {
        let report = try OptimizerReport.parse(sample)
        #expect(report.version == "0.4.14")
        #expect(report.markerPresent)
        #expect(report.mechanisms.count == 5)
        #expect(report.outputMechanisms.map(\.client) == ["claude", "codex", "opencode"])
        #expect(report.outputMechanisms.map(\.state) == [.modified, .configured, .notConfigured])
        #expect(report.outputMechanisms[1].mechanism == "managed_guidance")
        #expect(report.outputMechanisms[1].detail == "Managed guidance matches; agent use is not observed")
        #expect(report.mechanisms[3].changeable == false)
        #expect(report.notes == ["Configuration is not proof of activity. Collection consent is independent."])
    }

    @Test func markerAbsentAndSnakeCaseStates() throws {
        let report = try OptimizerReport.parse(
            """
            Output optimizer opt-in marker: absent
            codex / managed_guidance: not_configured · enablement: enabled
            """)
        #expect(!report.markerPresent)
        #expect(report.mechanisms.first?.state == .notConfigured)
        #expect(report.mechanisms.first?.detail == "")
    }

    @Test func unknownLineThrowsWithLine() {
        let text = sample + "\nsomething: new the app has never seen"
        #expect(throws: OptimizerParseError(line: "something: new the app has never seen")) {
            try OptimizerReport.parse(text)
        }
        let message = OptimizerParseError(line: "x: y").errorDescription ?? ""
        #expect(message.contains("\"x: y\""))
    }

    @Test func emptyOutputThrows() {
        #expect(throws: OptimizerParseError(line: nil)) { try OptimizerReport.parse("") }
        #expect(throws: OptimizerParseError(line: nil)) { try OptimizerReport.parse("\n  \n") }
    }

    @Test func rowsPerClientWithReviewedChanges() throws {
        let rows = OptimizerClientRow.rows(try OptimizerReport.parse(sample))
        // App client order; scoped_mcp rows belong to MCP servers.
        #expect(rows.map(\.id) == ["codex", "claude", "opencode"])
        #expect(rows.map(\.status) == [.configured, .modified, .notConfigured])
        #expect(rows[0].changes.map(\.action) == ["disable-optimizer"])
        #expect(rows[1].changes.map(\.action) == ["enable-optimizer", "disable-optimizer"])
        #expect(rows[2].changes.map(\.action) == ["enable-optimizer"])
        #expect(rows[2].changes.first?.client == .openCode)
    }

    @Test func cardsNameThePathAndTheState() throws {
        let rows = OptimizerClientRow.rows(try OptimizerReport.parse(sample))
        #expect(
            rows.map(\.flow) == [
                ["Command", "Instructions", "Codex"], ["Bash", "Hook", "Claude Code"],
                ["Command", "Plugin", "OpenCode"],
            ])
        #expect(rows.map(\.word) == ["On", "Changed", "Not set up"])
        #expect(rows[2].summary == "A plugin would fold long command output")
    }

    @Test func foldsPerClientMatchCompression() {
        let day = Calendar.current.startOfDay(for: .now)
        func fold(_ client: String, _ input: Int, _ output: Int, failed: Bool = false) -> RecordedEvent {
            RecordedEvent(
                timestamp: day.addingTimeInterval(3_600), client: client, source: "fold", tool: "bash",
                inputBytes: input, measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output,
                failedOpen: failed)
        }
        let records = [fold("codex", 4_000, 400), fold("claude", 8_000, 800, failed: true)]
        let all = OptimizerFolds.of(records, range: [day])
        #expect(all.runs == 2 && all.before == 12_000 && all.after == 1_200 && all.failedOpen == 1)
        #expect(all.share == 0.1)
        let codex = OptimizerFolds.of(records, range: [day], client: "codex")
        #expect(codex.runs == 1 && codex.before == 4_000 && codex.failedOpen == 0)
        #expect(OptimizerFolds.of(records, range: [day], client: "opencode") == OptimizerFolds())
    }

    @Test func unavailableMechanismOffersNothing() throws {
        let report = try OptimizerReport.parse("codex / output_hook: NotConfigured · enablement: unavailable · Needs a newer client")
        let row = try #require(OptimizerClientRow.rows(report).first)
        #expect(row.status == .unavailable)
        #expect(row.changes.isEmpty)
    }

    @Test @MainActor func parseFailureReachesTheErrorCard() async throws {
        let reads = ScriptedRead("garbage the app cannot read")
        let state = OptimizerState(read: { try reads.next() })
        await state.refresh()
        #expect(state.report == nil)
        #expect(state.failure?.contains("garbage the app cannot read") == true)
    }

    @Test @MainActor func refreshFailureKeepsLastReport() async throws {
        let reads = ScriptedRead(sample)
        let state = OptimizerState(read: { try reads.next() })
        await state.refresh()
        #expect(state.report?.outputMechanisms.count == 3)
        reads.failing = true
        await state.refresh()
        #expect(state.report?.outputMechanisms.count == 3)
        #expect(state.status == .failed("Simulated failure."))
    }
}
