import Foundation
import Testing

@testable import KedvioWorkspace

/// The Tools page: grouping, what needs a look, the version, each client's steps and Add tools.
@Suite("Tools") struct ToolsTests {
    /// Shaped like `kedvio manage query --kind tools --json` 0.4.14 after decoding: RTK set up in
    /// Codex and drifted in Claude Code, Serena recorded in Claude Code, Context7 nowhere,
    /// Ponytail (a plugin) offered for two clients only.
    private var catalogue: [Tool] {
        [
            Tool(
                id: "context7", name: "Context7",
                states: [.codex: .missing, .claude: .missing, .openCode: .missing],
                supportedActions: [.install],
                unavailableReasons: [
                    .remove: "No receipt-owned installation or configuration needs manual inspection",
                    .repair: "Repair requires an owned installation at the catalog version",
                ],
                catalogVersion: "4.0.6"),
            Tool(
                id: "rtk", name: "RTK (Rust Token Killer)",
                states: [.codex: .configured, .claude: .drifted, .openCode: .missing],
                supportedActions: [.install, .update, .repair, .remove],
                currentVersion: "0.48.0", catalogVersion: "0.49.0"),
            Tool(
                id: "serena", name: "Serena",
                states: [.codex: .missing, .claude: .recorded, .openCode: .custom],
                disabled: [.openCode], switchable: [.claude, .openCode], supportedActions: [.install], catalogVersion: "1.7.0"),
            Tool(
                id: "ponytail", name: "Ponytail", states: [.codex: .missing, .claude: .missing],
                supportedActions: [.install], catalogVersion: "1.0.0", requiresClientExecutable: true),
        ]
    }

    @Test func versionNumberParses() {
        #expect(ToolsLogic.versionNumber("kedvio 0.4.14 (abc)") == "0.4.14")
        #expect(ToolsLogic.versionNumber("kedvio 0.4.14") == "0.4.14")
        #expect(ToolsLogic.versionNumber("kedvio v1.2") == "1.2")
        #expect(ToolsLogic.versionNumber("command not found") == nil)
        #expect(ToolsLogic.versionNumber("") == nil)
        #expect(ToolsLogic.versionNumber("kedvio 1..2") == nil)
        // The workspace's own reader keeps its current contract for the plain line.
        #expect(WorkspaceState.versionNumber("kedvio 0.4.14") == "0.4.14")
    }

    @Test func updatedCLIIsCheckedAgainAtOnce() {
        let old = Date(timeIntervalSince1970: 1)
        let new = Date(timeIntervalSince1970: 2)
        #expect(!WorkspaceState.isStale(checked: .now, written: old, now: old))
        #expect(WorkspaceState.isStale(checked: .now, written: old, now: new))
        #expect(WorkspaceState.isStale(checked: .now, written: old, now: nil))
        #expect(WorkspaceState.isStale(checked: .now.addingTimeInterval(-301), written: old, now: old))
        #expect(WorkspaceState.isStale(checked: nil, written: nil, now: nil))
    }

    @Test func groupsByUse() {
        // Configured, drifted and recorded count; custom does not when switched off there.
        let groups = ToolsLogic.groups(catalogue)
        #expect(groups.table.map(\.id) == ["rtk", "serena"])
        #expect(groups.switchedOff.isEmpty)
        #expect(groups.notSetUp.map(\.id) == ["context7", "ponytail"])
        // Unreadable is not "not set up": it stays in the table, where the problem shows.
        let unreadable = Tool(id: "x", name: "X", states: [.codex: .unknown])
        #expect(ToolsLogic.groups([unreadable]).table.map(\.id) == ["x"])
    }

    @Test func attentionCountsEachToolOnce() {
        // RTK both changed in Claude Code and has an update: one tool, two reasons.
        #expect(ToolsLogic.problem(catalogue[1]) == "Changed in Claude Code")
        #expect(ToolsLogic.attention(catalogue) == (count: 1, note: "1 changed, missing or unreadable, 1 update"))
        #expect(ToolsLogic.problem(catalogue[2]) == nil)
        #expect(ToolsLogic.attention([catalogue[2]]) == (count: 0, note: "No changes or updates"))
    }

    /// A plugin the clients dropped must not look like one that was never set up.
    @Test func droppedPluginNeedsAttention() {
        var plugin = catalogue[3]
        #expect(!ToolsLogic.isLost(plugin) && ToolsLogic.problem(plugin) == nil)
        plugin.recordedVersion = "1.0.0"
        #expect(ToolsLogic.isLost(plugin) && ToolsLogic.problem(plugin) == "Missing from every client")
        #expect(ToolsLogic.attention([plugin]).count == 1)
        #expect(ToolsLogic.stripText(plugin) == "Kedvio installed it, but no client has it now")
        #expect(ToolsLogic.steps(for: plugin, in: .claude) == [.change(.install)])
        // Still in one client: a choice, not a loss.
        let kept = Tool(id: "ponytail", name: "Ponytail", states: [.codex: .configured, .claude: .missing], recordedVersion: "1.0.0")
        #expect(!ToolsLogic.isLost(kept))
    }

    /// The rule behind every count of tools: sidebar, menu bar, Overview, Clients and Tools.
    @Test func oneRuleForInUse() {
        #expect(catalogue.filter(\.isActive).map(\.id) == ["rtk", "serena"])
    }

    @Test func stepsPerClient() {
        let rtk = catalogue[1]
        let serena = catalogue[2]
        #expect(ToolsLogic.steps(for: rtk, in: .codex) == [.change(.remove), .change(.repair)])
        #expect(ToolsLogic.steps(for: rtk, in: .claude).isEmpty)
        #expect(ToolsLogic.steps(for: rtk, in: .openCode) == [.change(.install)])
        // A server switches on and off; one that is off is never offered a second install.
        #expect(ToolsLogic.steps(for: serena, in: .claude) == [.turnOff])
        #expect(ToolsLogic.steps(for: serena, in: .openCode) == [.turnOn])
        // Update and Rollback cover every client, so they belong to the tool.
        #expect(ToolsLogic.wideClient(.update, for: rtk) == .codex)
        #expect(ToolsLogic.wideClient(.rollback, for: rtk) == nil)
    }

    @Test func turnsOnOneClientOrAll() {
        let all = Tool(
            id: "context7", name: "Context7", states: [.codex: .missing, .claude: .missing, .openCode: .configured],
            disabled: Set(Client.allCases), supportedActions: [.install])
        #expect(ToolsLogic.groups([all]).switchedOff.map(\.id) == ["context7"])
        #expect(ToolsLogic.turnOnClients(all) == Client.allCases)
        #expect(ToolsLogic.switchCommand(all, on: true, clients: Client.allCases).arguments == ["mcp", "enable", "context7"])
        #expect(
            ToolsLogic.switchCommand(all, on: false, clients: [.claude]).arguments
                == ["mcp", "disable", "context7", "--client", "claude"])
        // Off in two of three: the CLI can't do exactly those two, so the strip lists the clients.
        let two = Tool(id: "x", name: "X", states: all.states, disabled: [.codex, .claude])
        #expect(ToolsLogic.turnOnClients(two).isEmpty)
    }

    @Test func addToolsOnlyWhenSomethingIsMissing() {
        #expect(ToolsLogic.canAdd(catalogue))
        let off = Tool(id: "x", name: "X", states: [.codex: .missing], disabled: [.codex], supportedActions: [.install])
        #expect(!ToolsLogic.canAdd([off]))
    }

    /// A switched-off tool's update counts in Need attention, so its strip has to name it.
    @Test func switchedOffToolNamesItsUpdate() {
        var tool = Tool(
            id: "context7", name: "Context7", states: [.codex: .missing], disabled: [.codex],
            currentVersion: "4.0.6", catalogVersion: "4.9.15")
        #expect(ToolsLogic.attention([tool]).note == "1 update")
        #expect(ToolsLogic.stripText(tool) == "Looks up library docs and examples · 4.9.15 is available")
        tool.currentVersion = "4.9.15"
        #expect(ToolsLogic.stripText(tool) == "Looks up library docs and examples")
    }

    @Test func versionShowsUpdate() {
        #expect(ToolsLogic.version(catalogue[1]) == (text: "0.48.0", newer: "0.49.0"))
        #expect(ToolsLogic.version(catalogue[0]) == (text: "4.0.6", newer: nil))
        var plugin = catalogue[3]
        plugin.recordedVersion = "1.0.0"
        #expect(ToolsLogic.version(plugin) == (text: "1.0.0", newer: nil))
        #expect(ToolsLogic.isNewer("1.10.0", than: "1.9.0"))
        #expect(!ToolsLogic.isNewer("1.9.0", than: "1.9.0"))
        #expect(catalogue[1].shortName == "RTK")
    }

    @Test @MainActor func setupRequestHasTools() {
        let model = SetupModel(client: .codex)
        #expect(model.change(catalogue: catalogue, sample: false) == nil)
        model.selectAll(catalogue: catalogue, sample: false)
        // Context7 and Serena are missing in Codex; Ponytail needs the client executable; RTK is set up.
        #expect(model.selected == ["context7", "serena"])
        model.selected = ["context7", "rtk", "ponytail"]
        let change = model.change(catalogue: catalogue, sample: false)
        #expect(change?.client == .codex)
        #expect(change?.tools.map(\.id) == ["context7"])
        #expect(SetupModel.unavailableReason(catalogue[1], client: .codex, sample: false) == "Configured")
        #expect(SetupModel.unavailableReason(catalogue[3], client: .openCode, sample: false) == "Not offered for OpenCode")
        model.client = .claude
        model.selectAll(catalogue: catalogue, sample: false)
        #expect(model.change(catalogue: catalogue, sample: false)?.tools.map(\.id) == ["context7"])
    }
}
