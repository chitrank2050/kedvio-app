import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct BenchmarkReportTests {
    private let sample = """
        Kedvio Performance Benchmark
        Local measurements; synthetic compression candidate only, no client output is processed.

        status command: p50=10.776 ms, p95=10.852 ms
        plan command: p50=4.732 ms, p95=4.793 ms
        non-document hook: total p50/p95=4.693/6.178 ms, added-over-control p50/p95=1.565/4.226 ms
        synthetic shell-output folding candidate (bytes, not token estimates):
          repetitive: input=5120 B, candidate=100 B, reduced=5020 B (98.0%), transform p50/p95=0.001/0.001 ms
          unique: input=2624 B, candidate=2624 B, reduced=0 B (0.0%), transform p50/p95=0.002/0.002 ms
        experimental Claude hook (spawned process & in-process handler; offline synthetic payloads):
          repetitive: stdout reduction=5020 B (98.0%), in-process added p50/p95=9.908/10.245 ms, spawned process enabled p50/p95=13.855/15.380 ms
          mixed: stdout reduction=860 B (60.8%), in-process added p50/p95=9.982/10.737 ms, spawned process enabled p50/p95=13.882/16.405 ms
        metrics ledger (append/read/prune):
          10000 events (1840031 bytes): append p50/p95=29.261/29.646 ms, read=21.131/21.515 ms, prune=48.137/49.128 ms
        """

    @Test func readsTimingsFixturesAndLedger() throws {
        let report = try BenchmarkReport.parse(sample)
        #expect(report.timings.map(\.name) == ["Status command", "Plan command", "Hook start-up, added", "Claude hook, in process"])
        #expect(report.timings[0].p50 == 10.776)
        #expect(report.timings[2].p95 == 4.226)
        #expect(report.timings[3].p95 == 10.737)
        #expect(report.fixtures.map(\.name) == ["repetitive", "unique"])
        #expect(report.fixtures[0].output == 100)
        #expect(report.ledger.map(\.name) == ["10,000 events · append", "10,000 events · read", "10,000 events · prune"])
        #expect(report.ledger[1].p50 == 21.131)
    }

    @Test func benchmarkParseRejectsGarbage() {
        #expect(throws: BenchmarkReport.ParseError(line: "something else entirely")) {
            try BenchmarkReport.parse("something else entirely")
        }
        // A known section with a line it can't read names that line.
        let broken = "Kedvio Performance Benchmark\nmetrics ledger (append/read/prune):\n  100 events: append p50/p95=soon\n"
        #expect(throws: BenchmarkReport.ParseError(line: "100 events: append p50/p95=soon")) {
            try BenchmarkReport.parse(broken)
        }
        // A header with no figures under it is not a report.
        #expect(throws: BenchmarkReport.ParseError.self) { try BenchmarkReport.parse("Kedvio Performance Benchmark\n") }
        let message = CLIMessage.text(for: BenchmarkReport.ParseError(line: "x=1"))
        #expect(message.contains("“x=1”"))
    }

    @Test func figuresKeepTheUnitApart() {
        #expect(BenchmarkResults.figure(4.729) == "4.7")
        #expect(BenchmarkResults.figure(30.4) == "30")
        #expect(BenchmarkResults.figure(0.0004) == "<0.1")
        #expect(BenchmarkResults.ms(10.776) == "11 ms")
    }
}

@Suite struct DiagnosticsStateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func refreshTargetsVisibleTab() {
        #expect(DiagnosticsState.work(for: .doctor) == .runDoctor)
        #expect(DiagnosticsState.work(for: .integrations) == .readIntegrations)
        #expect(DiagnosticsState.work(for: .benchmark) == .runBenchmark)
    }

    @Test func pageStatusKeepsDataWhileRefreshingOrFailed() {
        let checked = now
        #expect(DiagnosticsState.pageStatus(running: true, hasData: false, failure: nil, checked: nil) == .none)
        #expect(DiagnosticsState.pageStatus(running: true, hasData: true, failure: nil, checked: checked) == .refreshing)
        #expect(DiagnosticsState.pageStatus(running: false, hasData: true, failure: "boom", checked: checked) == .failed("boom"))
        #expect(DiagnosticsState.pageStatus(running: false, hasData: true, failure: nil, checked: checked) == .checked(checked))
    }
}

@Suite struct DoctorChecksTests {
    private func report(_ json: String) throws -> DiagnosticsReport {
        try JSONDecoder().decode(DiagnosticsReport.self, from: Data(json.utf8))
    }

    private let failing = #"""
        {"clients":[{"id":"claude","name":"Claude Code CLI","version":"2.1.325","detected":true},
                    {"id":"opencode","name":"OpenCode CLI","version":null,"detected":false}],
         "runtimes":[{"name":"python","installed":true,"version":"Python 3.12.1","healthy":true},
                     {"name":"node","installed":false,"version":null,"healthy":false}],
         "tools":[{"id":"rtk","name":"RTK","installed":true,"version":"0.9.1","healthy":false},
                  {"id":"context7","name":"Context7","installed":true,"version":"4.0.6","healthy":true}],
         "issues":[{"tool_id":"rtk","description":"RTK Codex MCP entry missing from config (codex_mcp) [repairable]","kind":"Missing","repairable":true},
                   {"tool_id":"transcripts","description":"Claude Code 2.2 transcripts changed shape","kind":"Unverified"}]}
        """#

    @Test func groupsChecksWorstFirst() throws {
        let sections = DoctorSummary.sections(try report(failing))
        #expect(sections.map(\.category) == [.clients, .runtimes, .tools, .recording])
        let tools = sections[2].checks
        #expect(tools.first?.name == "RTK")
        #expect(tools.first?.status == .failed)
        #expect(tools.first?.detail == "Codex MCP entry missing from config")
        #expect(sections[1].checks.map(\.status) == [.off, .passed])
        #expect(sections[1].checks[1].version == "3.12.1")
        #expect(DoctorSummary.count(.failed, in: sections) == 1)
        #expect(DoctorSummary.count(.warning, in: sections) == 1)
    }

    @Test func oldStoredOutputsAreANoteNotABrokenTool() throws {
        let sections = DoctorSummary.sections(
            try report(
                #"""
                {"clients":[],"runtimes":[],"tools":[],"issues":[
                  {"tool_id":"artifacts","component":"store","kind":"ConfigDrift","repairable":true,
                   "description":"Artifact store has 4 artifacts older than 7 days"}]}
                """#))
        #expect(sections.first { $0.category == .tools }?.checks.isEmpty == true)
        let check = try #require(sections.first { $0.category == .recording }?.checks.first)
        #expect(check.status == .warning)
        #expect(check.name == "Stored artifacts")
        #expect(check.detail == "Has 4 artifacts older than 7 days")
        #expect(DoctorSummary.headline(sections).title == "1 thing worth a look")
        guard case .openArtifacts = DoctorFix.make(for: check, catalogue: []) else {
            Issue.record("Expected Open Artifacts")
            return
        }
    }

    @Test func damagedOutputLimitsOpenSettings() throws {
        let limits =
            #"{"tool_id":"artifacts","component":"limits","kind":"ConfigDrift","repairable":false,"description":"The saved limits in /r can't be read"}"#
        let store =
            #"{"tool_id":"artifacts","component":"store","kind":"ConfigDrift","repairable":true,"description":"Artifact store has 1 artifact older than 7 days"}"#
        for issues in [limits, limits + "," + store] {
            let sections = DoctorSummary.sections(try report(#"{"clients":[],"runtimes":[],"tools":[],"issues":[\#(issues)]}"#))
            let check = try #require(sections.first { $0.category == .recording }?.checks.first)
            #expect(check.detail?.hasPrefix("The saved limits can't be read, so nothing is deleted automatically") == true)
            #expect(check.detail?.contains("Has 1 artifact older than 7 days") == issues.contains("store"))
            guard case .openSavedOutputs = DoctorFix.make(for: check, catalogue: []) else {
                Issue.record("Expected Open Settings")
                return
            }
        }
    }

    @Test func headlineLeadsWithRepairsThenWarnings() throws {
        let sections = DoctorSummary.sections(try report(failing))
        let line = DoctorSummary.headline(sections)
        #expect(line.kind == .danger)
        #expect(line.title == "1 tool needs a repair")
        #expect(line.detail == "RTK")
        let calm = [
            DoctorSection(category: .clients, checks: [DoctorCheck(id: "c", name: "Codex", status: .passed)]),
            DoctorSection(category: .tools, checks: [DoctorCheck(id: "t", name: "Serena", status: .off)]),
        ]
        let ok = DoctorSummary.headline(calm)
        #expect(ok.title == "Everything checks out")
        #expect(ok.detail == "1 of 1 clients · 0 of 0 runtimes · 0 tools on, 1 off")
    }

    @Test func repairIsScoped() throws {
        let sections = DoctorSummary.sections(try report(failing))
        let check = try #require(sections[2].checks.first)
        let rtk = Tool(
            id: "rtk", name: "RTK", states: [.codex: .configured, .claude: .configured],
            supportedActions: [.repair])
        let fix = DoctorFix.make(for: check, catalogue: [rtk])
        guard case .tool(let request) = fix.review else {
            Issue.record("Expected a reviewed tool change, got \(fix)")
            return
        }
        #expect(request.action == .repair)
        #expect(request.entry.tool.id == "rtk")
        // The issue names Codex, so the repair is for Codex alone.
        #expect(request.clients == [.codex])
        let arguments = try ChangePreview.arguments(for: .tool(request))
        #expect(arguments.starts(with: ["--action", "repair-tool", "--tool-id", "rtk"]))
        // The read-only preview names the tool and never applies.
        let preview = DiagnosticsRepair.preview(tool: "rtk", name: "RTK")
        #expect(preview.arguments == ["repair", "--tool", "rtk", "--dry-run"])
        #expect(preview.readOnly)
        #expect(preview.followUp == nil)
        #expect(!preview.arguments.contains("--yes"))
    }

    @Test func repairFallsBackWithoutACatalogueEntry() throws {
        let sections = DoctorSummary.sections(try report(failing))
        let check = try #require(sections[2].checks.first)
        guard case .openTools = DoctorFix.make(for: check, catalogue: []) else {
            Issue.record("Expected Open Tools")
            return
        }
        let manual = DoctorCheck(
            id: "tool:x", name: "X", status: .failed, toolID: "x",
            issues: [.init(toolID: "x", description: "X config is invalid", repairable: false)])
        guard case .byHand = DoctorFix.make(for: manual, catalogue: []) else {
            Issue.record("Expected a fix by hand")
            return
        }
    }
}

@Suite struct ClientIntegrationsDecoding {
    @Test func decodesClientIntegrations() throws {
        let sample = #"""
            {"schema":1,"core_version":"0.4.14","executable":"/tmp/kedvio","root":"/tmp/Kedvio","management_schema":1,
             "management_actions":["install-core","repair-tool"],"operations":[],"cache_schema":1,
             "integrations":[
              {"client":"claude","mechanism":"output_hook","status":"drifted","enabled":true,"reconfigurable":true,
               "reason":"Owned hook requires explicit rebinding to the selected core","activity":null,
               "supported_actions":["enable-optimizer","disable-optimizer"]},
              {"client":"codex","mechanism":"managed_guidance","status":"configured","enabled":true,"reconfigurable":false,
               "reason":"Managed guidance matches; agent use is not observed","activity":null,
               "supported_actions":["enable-optimizer","disable-optimizer"]},
              {"client":"vscode","mechanism":"scoped_mcp","status":"not_configured","enabled":null,"reconfigurable":false,
               "reason":"Scoped server configuration only","activity":null,"supported_actions":["connect-mcp"]}],
             "consent":{"ordinary":"enabled","claude":"unavailable","codex":"not_enabled"}}
            """#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let report = try decoder.decode(ClientIntegrations.self, from: Data(sample.utf8))
        #expect(report.coreVersion == "0.4.14")
        #expect(report.integrations.map(\.clientName) == ["Claude Code", "Codex", "VS Code"])
        #expect(report.integrations[0].statusLabel == "Modified")
        #expect(report.optimizerStatus == "On")
        let groups = ClientIntegrationsView.groups(report)
        #expect(groups.optimizer.map(\.clientName) == ["Claude Code", "Codex"])
        #expect(groups.mcp.map(\.clientName) == ["VS Code"])
    }
}
