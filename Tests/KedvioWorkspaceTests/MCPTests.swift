import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct MCPTests {
    /// Captured from `kedvio mcp list --json` (0.4.14), trimmed, plus a connected Kedvio server
    /// and a missing entry so every state is covered.
    private let sample = #"""
        [
          {"client": "opencode", "client_name": "OpenCode CLI", "tool": "serena", "tool_name": "Serena", "status": "disabled"},
          {"client": "claude", "client_name": "Claude Code CLI", "tool": "codebase-memory", "tool_name": "Codebase Memory", "status": "not_installed"},
          {"client": "claude", "client_name": "Claude Code CLI", "tool": "context7", "tool_name": "Context7", "status": "active"},
          {"client": "codex", "client_name": "Codex CLI", "tool": "context7", "tool_name": "Context7", "status": "not_installed"},
          {"client": "codex", "client_name": "Codex CLI", "tool": "serena", "tool_name": "Serena", "status": "missing"},
          {"client": "vscode", "client_name": "VS Code", "tool": "kedvio", "tool_name": "Kedvio", "status": "active"}
        ]
        """#

    private func entries() throws -> [MCPEntry] { try MCPEntry.decode(Data(sample.utf8)) }

    @Test func decodesMCPList() throws {
        let list = try entries()
        #expect(list.count == 6)
        #expect(list[0] == MCPEntry(client: "opencode", clientName: "OpenCode CLI", tool: "serena", toolName: "Serena", status: "disabled"))
        #expect(MCPServerState(list[1].status) == .notInstalled)
        #expect(MCPServerState("invalid_config") == .invalid)
        #expect(MCPServerState("weird_state").word == "Weird state")
        #expect(list[5].isKedvio)
    }

    @Test func groupsByClient() throws {
        let groups = MCPCatalogue.groups(try entries())
        // The app's client order, not the CLI's, and Kedvio's own server never counts as managed.
        #expect(groups.map(\.id) == ["codex", "claude", "opencode"])
        #expect(groups.map(\.name) == ["Codex", "Claude Code", "OpenCode"])
        #expect(groups[0].servers.map(\.tool) == ["serena"])
        #expect(groups[0].available.map(\.tool) == ["context7"])
        #expect(groups[1].activeCount == 1)
        #expect(MCPCatalogue.subtitle(groups) == "2 servers across 3 clients.")
        #expect(MCPCatalogue.subtitle([]) == "No MCP servers are installed in any client yet.")
    }

    @Test func kedvioServerRowsIncludeOtherConnectedClients() throws {
        let rows = MCPCatalogue.kedvioClients(try entries())
        #expect(rows.map(\.id) == ["codex", "claude", "opencode", "vscode"])
        #expect(rows.last?.entry != nil)
        #expect(rows.first?.entry == nil)
    }

    @Test func emptyOnlyWhenNothingInstalled() throws {
        #expect(MCPCatalogue.isEmpty([]))
        let fresh = [MCPEntry(client: "codex", clientName: "Codex CLI", tool: "serena", toolName: "Serena", status: "not_installed")]
        #expect(MCPCatalogue.isEmpty(fresh))
        #expect(!MCPCatalogue.isEmpty(try entries()))
    }

    @Test func connectUsesReviewedPlan() {
        guard case .review(let connect) = MCPCatalogue.request(.connect(root: "/tmp/work"), client: "codex", clientName: "Codex") else {
            Issue.record("connect must be a reviewed plan")
            return
        }
        #expect(connect.action == .connect)
        #expect(connect.client == "codex")
        #expect(connect.workspaceRoots == ["/tmp/work"])
        guard case .review(let disconnect) = MCPCatalogue.request(.disconnect, client: "vscode", clientName: "VS Code") else {
            Issue.record("disconnect must be a reviewed plan")
            return
        }
        #expect(disconnect.action == .disconnect)
        #expect(disconnect.workspaceRoots.isEmpty)

        let commands: [MCPCatalogue.Operation] = [.enable, .disable, .restore, .keepOff, .check, .compact, .uncompact]
        for operation in commands {
            guard case .command = MCPCatalogue.request(operation, client: "codex", clientName: "Codex", tool: "serena", toolName: "Serena")
            else {
                Issue.record("\(operation) has no plan action and must use the command sheet")
                continue
            }
        }
    }

    @Test func commandActionsNeedConfirm() {
        let writes: [(MCPCatalogue.Operation, [String])] = [
            (.enable, ["mcp", "enable", "serena", "--client", "codex"]),
            (.disable, ["mcp", "disable", "serena", "--client", "codex"]),
            (.restore, ["mcp", "enable", "serena", "--client", "codex"]),
            (.keepOff, ["mcp", "disable", "serena", "--client", "codex"]),
            (.compact, ["mcp", "compact", "--client", "codex"]),
            (.uncompact, ["mcp", "uncompact", "--client", "codex"]),
        ]
        for (operation, arguments) in writes {
            guard
                case .command(let action) = MCPCatalogue.request(
                    operation, client: "codex", clientName: "Codex", tool: "serena", toolName: "Serena")
            else {
                Issue.record("expected a command for \(operation)")
                continue
            }
            #expect(action.arguments == arguments)
            #expect(!action.readOnly, "\(operation) writes, so it must wait for a click")
            #expect(action.confirmTitle != "Run", "\(operation) needs its own confirm title")
            #expect(action.followUp == nil, "commands are never chained")
        }
        guard
            case .command(let check) = MCPCatalogue.request(
                .check, client: "claude", clientName: "Claude Code", tool: "context7", toolName: "Context7")
        else {
            Issue.record("check must be a command")
            return
        }
        #expect(check.readOnly)
        #expect(check.arguments == ["mcp", "check", "context7", "--client", "claude"])
    }

    @Test func rowActionFollowsState() throws {
        #expect(MCPCatalogue.primaryOperation(for: .active) == .disable)
        #expect(MCPCatalogue.primaryOperation(for: .disabled) == .enable)
        #expect(MCPCatalogue.primaryOperation(for: .missing) == .restore)
        #expect(MCPCatalogue.primaryOperation(for: .invalid) == nil)
        let list = try entries()
        #expect(MCPCatalogue.canCheck(list[2]))
        #expect(!MCPCatalogue.canCheck(list[0]))
    }

    @Test func headerStatusKeepsDataWhileRefreshingOrFailing() {
        let date = Date(timeIntervalSince1970: 1_000)
        #expect(MCPCatalogue.status(hasData: true, refreshing: true, failure: nil, checked: date) == .refreshing)
        #expect(MCPCatalogue.status(hasData: true, refreshing: false, failure: "boom", checked: date) == .failed("boom"))
        #expect(MCPCatalogue.status(hasData: true, refreshing: false, failure: nil, checked: date) == .checked(date))
        // No data yet: the skeleton or error card carries the state, the header stays quiet.
        #expect(MCPCatalogue.status(hasData: false, refreshing: true, failure: nil, checked: nil) == PageStatus.none)
        #expect(MCPCatalogue.status(hasData: false, refreshing: false, failure: "boom", checked: nil) == PageStatus.none)
    }

    @Test func recordingStatusParses() {
        #expect(MCPState.parseRecording("claude: off\ncodex: on\n") == ["claude": false, "codex": true])
        #expect(MCPState.parseRecording("Recording hooks: none").isEmpty)
    }

    @Test func recordingCommandsNameTheClient() {
        #expect(
            MCPCatalogue.recording(true, client: "claude", clientName: "Claude Code").arguments
                == ["metrics", "tool-calls", "enable", "--client", "claude"])
        #expect(
            MCPCatalogue.recording(false, client: "codex", clientName: "Codex").arguments
                == ["metrics", "tool-calls", "disable", "--client", "codex"])
    }

    @Test func callFiguresGroupByServer() {
        let now = Date()
        let call = { (tool: String, bytes: Int, failed: Bool, ms: Int) in
            RecordedEvent(
                timestamp: now, client: "claude", source: "mcp", tool: tool, inputBytes: bytes,
                measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 0, failedOpen: false,
                durationMs: ms, toolFailed: failed)
        }
        let figures = MCPCallFigures.of(
            [
                call("context7", 4000, false, 300), call("context7", 2000, true, 900),
                call("codebase-memory", 800, false, 50),
            ], range: [])
        #expect(figures["context7"] == MCPCallFigures(calls: 2, bytes: 6000, failed: 1, slowestMs: 900))
        #expect(figures["context7"]?.tokens == 1500)
        #expect(figures["codebase-memory"]?.averageBytes == 800)
    }

    @Test @MainActor func refreshFailureKeepsLastList() async throws {
        let list = try entries()
        let reads = ScriptedRead(list)
        let state = MCPState(read: { try reads.next() })
        #expect(state.status == PageStatus.none)

        await state.refresh()
        #expect(state.entries?.count == 6)
        #expect(state.failure == nil)
        guard case .checked = state.status else {
            Issue.record("expected Checked, got \(state.status)")
            return
        }

        // The CLI fails now: the list stays, the header carries the CLI's own words.
        reads.failing = true
        await state.refresh()
        #expect(state.entries?.count == 6)
        #expect(state.failure == "Simulated failure.")
        #expect(state.status == .failed("Simulated failure."))

        // And recovers.
        reads.failing = false
        await state.refresh()
        #expect(state.failure == nil)
    }

    @Test @MainActor func firstFailureHasNoData() async {
        let reads = ScriptedRead([MCPEntry]())
        reads.failing = true
        let state = MCPState(read: { try reads.next() })
        await state.refresh()
        #expect(state.entries == nil)
        #expect(state.failure == "Simulated failure.")
        #expect(!state.refreshing)
    }
}

/// A read that returns `value`, or fails the way the CLI does (non-zero exit, a stderr line)
/// while `failing` is set. In memory, so these tests start no processes.
final class ScriptedRead<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let value: Value
    private var _failing = false
    var failing: Bool {
        get { lock.withLock { _failing } }
        set { lock.withLock { _failing = newValue } }
    }

    init(_ value: Value) { self.value = value }

    func next() throws -> Value {
        if failing { throw CLIError(.failed(status: 1), message: "simulated failure") }
        return value
    }
}
