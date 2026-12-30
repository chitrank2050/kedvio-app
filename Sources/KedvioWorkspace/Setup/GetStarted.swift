import AppKit
import SwiftUI

/// How `SetupState` reads the CLI. The app uses `live`; tests pass a fake CLI.
struct SetupReaders: Sendable {
    var locate: @Sendable () throws -> URL
    var settings: @Sendable () async throws -> MeasurementSettings
    var integrations: @Sendable () async throws -> ClientIntegrations

    static let live = SetupReaders(
        locate: { try CoreCatalogue.resolveExecutable() },
        settings: { try await MeasurementSettings.load() },
        integrations: { try await ClientIntegrations.load() }
    )
}

/// What first run needs to know, read fresh on each visit: is there a CLI, is recording on, which
/// agents are on. Every step is the person's to take; this only reads. A read that fails keeps the
/// CLI's words in `problem`, so "couldn't read" never looks like "off".
@MainActor
final class SetupState: ObservableObject {
    enum Recording: Equatable { case on, off, unknown }

    @Published private(set) var cli: URL?
    /// Nil when the CLI is missing or its settings couldn't be read; see `problem`.
    @Published private(set) var recording: Bool?
    @Published private(set) var transcripts: Bool?
    /// The agents whose output optimizer is configured. Nil until read, or when the read failed.
    @Published private(set) var agentsOn: [Client]?
    /// Why the last read failed, in the CLI's words. Nil when everything was read.
    @Published private(set) var problem: String?
    @Published private(set) var checked = false
    @Published private(set) var waited = false
    /// At launch, the CLI was there but no agent was on, so Kedvio had nothing to measure and
    /// setup shows. Read once, so turning the last agent off later doesn't swap the window.
    @Published private(set) var noAgentAtLaunch = false
    @Published var installing = false
    @Published var installIssue: String?
    /// Why the last update failed; the CLI that was there still works.
    @Published private(set) var updateIssue: String?
    /// After an install: whether a login shell finds `kedvio`. Nil until checked.
    @Published private(set) var onPath: Bool?

    private let readers: SetupReaders

    init(readers: SetupReaders = .live) {
        self.readers = readers
    }

    var recordingState: Recording {
        switch recording {
        case true?: .on
        case false?: .off
        case nil: .unknown
        }
    }

    func refresh() async {
        do {
            cli = try readers.locate()
        } catch {
            // No CLI is a state, not a failure: setup offers to install it.
            cli = nil
        }
        guard cli != nil else {
            recording = nil
            transcripts = nil
            agentsOn = nil
            problem = nil
            checked = true
            return
        }
        var issues: [String] = []
        // Side by side: the window waits for both, so a slow CLI costs one timeout, not two.
        async let settingsRead = readers.settings()
        async let integrationsRead = readers.integrations()
        do {
            let settings = try await settingsRead
            recording = settings.outputRecording
            transcripts = settings.claude.report?.enabled == true || settings.codex.report?.enabled == true
        } catch {
            recording = nil
            transcripts = nil
            issues.append(Self.message(for: error))
        }
        do {
            let report = try await integrationsRead
            let on = Self.agentsOn(in: report)
            agentsOn = on
            // Once the window has opened, setup doesn't take it back: Get started says the same there.
            if !checked && !waited { noAgentAtLaunch = on.isEmpty }
        } catch {
            agentsOn = nil
            issues.append(Self.message(for: error))
        }
        let unique = issues.filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        problem = unique.isEmpty ? nil : unique.joined(separator: " ")
        checked = true
    }

    /// The launch check has had its moment: past it the window opens rather than stay blank.
    func wait(_ time: Duration = .seconds(1)) async {
        try? await Task.sleep(for: time)
        waited = true
    }

    /// Setup turned an agent on, so the gate no longer holds the window.
    func agentTurnedOn() { noAgentAtLaunch = false }

    /// Whether a login shell finds the CLI, for a CLI that was already there.
    func checkPath() async {
        guard cli != nil else { return }
        onPath = await CLIInstaller.onShellPath()
    }

    func install() async -> Bool {
        installing = true
        defer { installing = false }
        do {
            _ = try await Task.detached(priority: .userInitiated) { try CLIInstaller.install() }.value
            installIssue = nil
            await refresh()
            onPath = await CLIInstaller.onShellPath()
            return true
        } catch {
            installIssue = CLIMessage.text(for: error)
            return false
        }
    }

    /// Replaces an older CLI with the app's own; history and tools stay.
    func update(replacing version: String) async {
        installing = true
        defer { installing = false }
        do {
            try await Task.detached(priority: .userInitiated) { try CLIInstaller.update(replacing: version) }.value
            updateIssue = nil
            await refresh()
        } catch {
            updateIssue = CLIMessage.text(for: error)
        }
    }

    /// The agents with Kedvio's optimizer configured, in the app's order.
    nonisolated static func agentsOn(in report: ClientIntegrations) -> [Client] {
        Client.allCases.filter { client in
            report.integrations.contains {
                $0.client == client.coreID && $0.mechanism != "scoped_mcp" && $0.status == "configured"
            }
        }
    }

    private static func message(for error: Error) -> String {
        let text = CLIMessage.text(for: error)
        return text.isEmpty ? "" : "Couldn't read Kedvio's settings: " + text
    }
}

// MARK: - Get started

/// Overview before the first savings: a header that says what Kedvio is waiting for, then only
/// the steps still open, each with its one action. It leaves on its own once anything is measured.
struct GetStartedCard: View {
    @ObservedObject var setup: SetupState
    @ObservedObject var workspace: WorkspaceState
    @StateObject private var sheet = GetStartedSheet()
    @AppStorage("getStarted.hidden") private var hidden = false

    private var agentsOn: [Client] { setup.agentsOn ?? [] }

    /// It leads the Overview until the first savings, RTK's included, or until it is hidden.
    /// Without a CLI it always shows: it is the page's only way forward. `events` is nil while no
    /// report has loaded; only a loaded one can say there are no savings yet.
    nonisolated static func shows(onOverview: Bool, checked: Bool, cliInstalled: Bool, hidden: Bool,
                                  events: Int?, saved: Int) -> Bool {
        guard onOverview, checked else { return false }
        if !cliInstalled { return true }
        return !hidden && events == 0 && saved == 0
    }

    var body: some View {
        KedvioCard(nil) {
            VStack(alignment: .leading, spacing: 0) {
                header
                if setup.cli == nil {
                    divider
                    GetStartedRow(symbol: "terminal", title: "The kedvio command is missing",
                                  subtitle: "Overview reads everything through it.") {
                        Button("Finish setup") { FirstRunGate.open() }.buttonStyle(.kedvioPrimary)
                    }
                } else {
                    if setup.agentsOn?.isEmpty == true {
                        divider
                        GetStartedRow(symbol: "bolt", title: "No agent is on",
                                      subtitle: "Savings come from an agent's commands.") {
                            Button("Open Optimizer") { workspace.section = .optimizer }.buttonStyle(.kedvioPrimary)
                        }
                    }
                    if setup.recording == false {
                        divider
                        GetStartedRow(symbol: "chart.bar.xaxis", title: "Record savings is off",
                                      subtitle: "Without it, Overview has nothing to show.") {
                            Button("Turn on") { sheet.recordingReview = RecordingChange(enabled: true) }
                                .buttonStyle(.kedvioPrimary)
                        }
                    }
                    divider
                    GetStartedRow(symbol: "shippingbox", title: "Add tools", optional: true,
                                  subtitle: "Map, Outline and more, set up per agent.") {
                        Button("Open Tools") { workspace.section = .tools }.buttonStyle(.kedvioSecondary)
                    }
                }
                if let problem = setup.problem {
                    InlineError(problem) { Task { await setup.refresh() } }.padding(.top, KedvioTheme.Space.m)
                }
            }
        }
        .sheet(item: $sheet.recordingReview) { change in
            ChangeReview(change: .recording(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) {
                await setup.refresh()
            }
            .kedvioSheet()
        }
        .task { await setup.refresh() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: KedvioTheme.Space.l) {
            ZStack {
                Circle().fill(KedvioTheme.accentSoft)
                Image(systemName: "hourglass").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.accent)
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                Text("Waiting for your first savings").font(KedvioFont.cardTitle).foregroundStyle(KedvioTheme.ink)
                Text(Self.headline(agentsOn: agentsOn))
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: KedvioTheme.Space.l)
            if setup.cli != nil {
                Button { hidden = true } label: {
                    Image(systemName: "xmark").font(KedvioFont.glyphSmall)
                }
                .buttonStyle(.kedvioGhostSmall)
                .help("Hide this. Settings › General brings it back.")
                .accessibilityLabel("Hide Get started")
            }
        }
        .padding(.bottom, KedvioTheme.Space.l)
    }

    /// One sentence: which agents are on, and what makes the first savings appear.
    nonisolated static func headline(agentsOn: [Client]) -> String {
        guard !agentsOn.isEmpty else { return "Savings appear here after an agent runs a command through Kedvio." }
        let names = agentsOn.map(\.rawValue).formatted(.list(type: .and))
        return "On for \(names). Savings appear after a new session runs a command."
    }

    private var divider: some View {
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator).padding(.leading, 36)
    }
}

/// One open step: a glyph, the step and why it matters, and its action.
private struct GetStartedRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var optional = false
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: KedvioTheme.Space.l) {
            Image(systemName: symbol).font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs + 1) {
                HStack(spacing: KedvioTheme.Space.s) {
                    Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                    if optional {
                        Text("Optional").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    }
                }
                Text(subtitle).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing
        }
        .frame(minHeight: KedvioTheme.Metric.rowTall)
    }
}

@MainActor
private final class GetStartedSheet: ObservableObject {
    @Published var recordingReview: RecordingChange?
}
