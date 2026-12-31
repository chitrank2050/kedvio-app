import SwiftUI

/// One row of `kedvio mcp list --json`.
struct MCPEntry: Decodable, Hashable {
    let client: String
    let clientName: String
    let tool: String
    let toolName: String
    let status: String

    /// Decodes the CLI's snake_case list.
    static func decode(_ data: Data) throws -> [MCPEntry] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([MCPEntry].self, from: data)
    }

    /// Kedvio's own scoped server, as opposed to a managed catalogue server.
    var isKedvio: Bool { tool == MCPCatalogue.kedvioTool }
    var isInstalled: Bool { MCPServerState(status) != .notInstalled }
}

/// What the page says about one server in one client.
enum MCPServerState: Equatable {
    case active, disabled, missing, invalid, notInstalled
    case other(String)

    init(_ status: String) {
        switch status.lowercased().replacingOccurrences(of: " ", with: "_") {
        case "active": self = .active
        case "disabled": self = .disabled
        case "missing": self = .missing
        case "invalid_config": self = .invalid
        case "not_installed": self = .notInstalled
        default: self = .other(status)
        }
    }

    var word: String {
        switch self {
        case .active: "Active"
        case .disabled: "Disabled"
        case .missing: "Missing"
        case .invalid: "Invalid config"
        case .notInstalled: "Not installed"
        case .other(let raw): raw.replacingOccurrences(of: "_", with: " ").capitalizedFirst
        }
    }

    var dot: StatusDot.State {
        switch self {
        case .active: .live
        case .disabled, .notInstalled: .off
        case .missing: .warning
        case .invalid, .other: .failed
        }
    }
}

/// One client's servers, in the app's one client order.
struct MCPClientGroup: Identifiable, Equatable {
    let id: String
    let name: String
    /// Managed servers the client has in its config, switched on or off.
    let servers: [MCPEntry]
    /// Catalogue servers this client could have but doesn't.
    let available: [MCPEntry]
    var activeCount: Int { servers.filter { MCPServerState($0.status) == .active }.count }
}

/// Pure logic for the MCP servers page: grouping, wording and the request behind each action.
enum MCPCatalogue {
    static let kedvioTool = "kedvio"

    /// The client's name without the CLI's " CLI" suffix ("Codex CLI" → "Codex").
    static func clientName(_ name: String) -> String {
        name.hasSuffix(" CLI") ? String(name.dropLast(4)) : name
    }

    /// Managed servers grouped per client, Codex, Claude Code, OpenCode first, then the CLI's order.
    static func groups(_ entries: [MCPEntry]) -> [MCPClientGroup] {
        let managed = entries.filter { !$0.isKedvio }
        var order: [String] = []
        for entry in managed where !order.contains(entry.client) { order.append(entry.client) }
        let ranked = order.enumerated()
            .sorted { (Client.rank($0.element), $0.offset) < (Client.rank($1.element), $1.offset) }
            .map(\.element)
        return ranked.map { client in
            let rows = managed.filter { $0.client == client }
            return MCPClientGroup(
                id: client, name: clientName(rows.first?.clientName ?? client),
                servers: rows.filter(\.isInstalled), available: rows.filter { !$0.isInstalled })
        }
    }

    /// "3 servers across 2 clients": installed servers and the clients that have any.
    static func subtitle(_ groups: [MCPClientGroup]) -> String {
        let servers = Set(groups.flatMap { $0.servers.map(\.tool) }).count
        let clients = groups.filter { !$0.servers.isEmpty }.count
        guard servers > 0 else { return "No MCP servers are installed in any client yet." }
        return "\(servers) server\(servers == 1 ? "" : "s") across \(clients) client\(clients == 1 ? "" : "s")."
    }

    /// Clients the Kedvio server can be connected to here: the app's clients plus any the CLI
    /// already reports a Kedvio entry for (VS Code, Cursor and the like).
    static func kedvioClients(_ entries: [MCPEntry]) -> [(id: String, name: String, entry: MCPEntry?)] {
        let scoped = entries.filter(\.isKedvio)
        var rows: [(id: String, name: String, entry: MCPEntry?)] = Client.allCases.map { client in
            (client.coreID, client.rawValue, scoped.first { $0.client == client.coreID })
        }
        for entry in scoped where !rows.contains(where: { $0.id == entry.client }) {
            rows.append((entry.client, clientName(entry.clientName), entry))
        }
        return rows
    }

    /// True when nothing is installed anywhere and Kedvio's own server is connected nowhere.
    static func isEmpty(_ entries: [MCPEntry]) -> Bool {
        !entries.contains { $0.isInstalled }
    }

    /// Every change the page offers.
    enum Operation: Equatable {
        case connect(root: String), disconnect
        case enable, disable, restore, keepOff, check
        case compact, uncompact
    }

    /// What an action opens: the reviewed plan sheet, or the command sheet with a confirm step.
    enum Request {
        case review(MCPChange)
        case command(CommandAction)
    }

    /// The request for `operation` on `tool` (nil for client-wide operations) in `client`.
    /// Connect and disconnect have reviewed plan actions; the CLI has no plan for the rest, so they
    /// run through `CommandSheet` with the exact command and a confirm button.
    static func request(
        _ operation: Operation, client: String, clientName: String,
        tool: String? = nil, toolName: String? = nil
    ) -> Request {
        let server = toolName ?? tool ?? ""
        let target = tool ?? ""
        switch operation {
        case .connect(let root):
            return .review(MCPChange(action: .connect, client: client, clientName: clientName, workspaceRoots: [root]))
        case .disconnect:
            return .review(MCPChange(action: .disconnect, client: client, clientName: clientName))
        case .enable:
            return .command(
                CommandAction(
                    title: "Enable \(server) in \(clientName)",
                    detail: "\(clientName) loads this server's tools again in new sessions.",
                    arguments: ["mcp", "enable", target, "--client", client], confirmTitle: "Enable"))
        case .disable:
            return .command(
                CommandAction(
                    title: "Disable \(server) in \(clientName)",
                    detail: "The server stays installed; \(clientName) stops loading its tools, which saves context tokens.",
                    arguments: ["mcp", "disable", target, "--client", client], confirmTitle: "Disable"))
        case .restore:
            return .command(
                CommandAction(
                    title: "Restore \(server) in \(clientName)",
                    detail: "Adds the server back to \(clientName)'s configuration from Kedvio's receipt.",
                    arguments: ["mcp", "enable", target, "--client", client], confirmTitle: "Restore"))
        case .keepOff:
            return .command(
                CommandAction(
                    title: "Keep \(server) off in \(clientName)",
                    detail: "Records that the server is off on purpose, so doctor and repair leave it alone.",
                    arguments: ["mcp", "disable", target, "--client", client], confirmTitle: "Keep off"))
        case .check:
            return .command(
                CommandAction(
                    title: "Check \(server)",
                    detail: "Starts the configured \(server) command for \(clientName) and reports whether it answers. Nothing is changed.",
                    arguments: ["mcp", "check", target, "--client", client], readOnly: true))
        case .compact:
            return .command(
                CommandAction(
                    title: "Compact schemas in \(clientName)",
                    detail:
                        "Shortens the tool metadata embedded in \(clientName)'s JSON config so sessions start with fewer tokens. The original is backed up first.",
                    arguments: ["mcp", "compact", "--client", client], confirmTitle: "Compact"))
        case .uncompact:
            return .command(
                CommandAction(
                    title: "Restore schemas in \(clientName)",
                    detail: "Puts back the original tool schemas from Kedvio's backup.",
                    arguments: ["mcp", "uncompact", "--client", client], confirmTitle: "Restore"))
        }
    }

    /// The row action for a server's state: the one change that moves it, if any.
    static func primaryOperation(for state: MCPServerState) -> Operation? {
        switch state {
        case .active: .disable
        case .disabled: .enable
        case .missing: .restore
        case .invalid, .notInstalled, .other: nil
        }
    }

    /// The command that turns MCP call recording on or off in one client.
    static func recording(_ on: Bool, client: String, clientName: String) -> CommandAction {
        CommandAction(
            title: on ? "Record MCP calls in \(clientName)" : "Stop recording MCP calls in \(clientName)",
            detail: on
                ? "Adds a hook to \(clientName) that records each MCP call's server, tool, response size and time. Never the arguments or the response."
                : "Removes the recording hook from \(clientName). Calls already recorded stay on this Mac.",
            arguments: ["metrics", "tool-calls", on ? "enable" : "disable", "--client", client],
            confirmTitle: on ? "Turn on" : "Turn off")
    }

    /// Installed servers other than Kedvio's, in client order.
    static func servers(_ entries: [MCPEntry]) -> [(tool: String, name: String, entries: [MCPEntry])] {
        let managed = entries.filter { !$0.isKedvio && $0.isInstalled }
        var order: [String] = []
        for entry in managed where !order.contains(entry.tool) { order.append(entry.tool) }
        return order.map { tool in
            let rows = managed.filter { $0.tool == tool }.sorted { Client.rank($0.client) < Client.rank($1.client) }
            return (tool, rows.first?.toolName ?? tool, rows)
        }
    }

    /// `kedvio mcp check` knows Context7 only and needs a client where it is switched on.
    static func canCheck(_ entry: MCPEntry) -> Bool {
        entry.tool == "context7" && MCPServerState(entry.status) == .active
    }

    /// The page's header status: refreshing or failed over data on screen, else the checked time.
    static func status(hasData: Bool, refreshing: Bool, failure: String?, checked: Date?) -> PageStatus {
        if refreshing, hasData { return .refreshing }
        if let failure, hasData { return .failed(failure) }
        return checked.map(PageStatus.checked) ?? .none
    }
}

@MainActor
final class MCPState: ObservableObject {
    @Published private(set) var entries: [MCPEntry]?
    /// The CLI's words for the last failed read; shown as the error card, or as header status
    /// over the last list.
    @Published private(set) var failure: String?
    @Published private(set) var checked: Date?
    @Published private(set) var refreshing = false
    @Published var command: CommandAction?
    @Published var review: MCPChange?
    /// Which clients record MCP calls ("claude" → true); nil until read.
    @Published private(set) var recording: [String: Bool]?
    /// Reads the list; the CLI unless a test supplies its own.
    private let read: @Sendable () async throws -> [MCPEntry]
    private let readRecording: @Sendable () async throws -> String

    init(
        read: @escaping @Sendable () async throws -> [MCPEntry] = MCPState.readCLI,
        recording: @escaping @Sendable () async throws -> String = { "" }
    ) {
        self.read = read
        readRecording = recording
    }

    nonisolated static func readRecordingCLI() async throws -> String {
        try await KedvioCLI.text(["metrics", "tool-calls", "status"], timeout: .read)
    }

    /// "claude: off\ncodex: on" → ["claude": false, "codex": true].
    nonisolated static func parseRecording(_ text: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].contains(" ") else { continue }
            result[parts[0]] = parts[1].lowercased().hasPrefix("on") || parts[1].lowercased().hasPrefix("enabled")
        }
        return result
    }

    nonisolated static func readCLI() async throws -> [MCPEntry] {
        try await KedvioCLI.decode([MCPEntry].self, ["mcp", "list", "--json"], timeout: .read)
    }

    var status: PageStatus {
        MCPCatalogue.status(hasData: entries != nil, refreshing: refreshing, failure: failure, checked: checked)
    }

    /// Keeps the last list on screen while it reads again; only the first read shows skeletons.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            entries = try await read()
            if let text = try? await readRecording(), !text.isEmpty { recording = Self.parseRecording(text) }
            failure = nil
            checked = Date()
        } catch is CancellationError {
            return
        } catch {
            failure = CLIMessage.text(for: error)
        }
    }

    func open(_ request: MCPCatalogue.Request) {
        switch request {
        case .review(let change): review = change
        case .command(let action): command = action
        }
    }
}

/// What one server's responses cost in the range: calls, tokens they added, size and failures.
struct MCPCallFigures: Equatable {
    var calls = 0, bytes = 0, failed = 0, slowestMs = 0
    var tokens: Int { bytes / 4 }
    var averageBytes: Int { calls > 0 ? bytes / calls : 0 }

    /// Calls in `range` grouped by server; the CLI names the server in `tool`.
    nonisolated static func of(_ calls: [RecordedEvent], range: [Date]) -> [String: MCPCallFigures] {
        let calendar = Calendar.current
        let days = Set(range)
        var result: [String: MCPCallFigures] = [:]
        for call in calls where days.isEmpty || days.contains(calendar.startOfDay(for: call.timestamp)) {
            let key = (call.tool ?? "other").lowercased()
            result[key, default: .init()].calls += 1
            result[key, default: .init()].bytes += call.inputBytes
            if call.toolFailed == true { result[key, default: .init()].failed += 1 }
            result[key, default: .init()].slowestMs = max(result[key]?.slowestMs ?? 0, call.durationMs ?? 0)
        }
        return result
    }
}

/// MCP servers: what their responses add to the context, which clients load each one, and where
/// Kedvio's own server is connected.
struct MCPServersView: View {
    /// The sidebar's name for this page, shown as its title.
    static let title = "MCP servers"
    @ObservedObject var state: MCPState
    @ObservedObject var week: ActivityState
    @ObservedObject var month: ActivityState
    @ObservedObject var dashboard: DashboardState
    @ObservedObject var workspace: WorkspaceState
    @StateObject private var open = OpenRows()
    @Environment(\.pageWidth) private var pageWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Column = BreakdownTable.Column
    private let inset = KedvioTheme.Metric.cardPadding

    private var current: ActivityState { dashboard.range == 7 ? week : month }
    private var figures: [String: MCPCallFigures]? {
        current.report.map { MCPCallFigures.of($0.toolCalls ?? [], range: $0.days.map(\.date)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                    RangeRow(blurb: "What MCP servers add to your context,", report: current.report, range: $dashboard.range) {
                    } refresh: {
                        RefreshButton(busy: state.refreshing || current.loading) { Task { await refresh() } }
                    }
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pageColumn(bottomGutter: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Tab reaches the cards below the fold before the footer.
            .focusSection()
            PageFooter {
                Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
                CommandChip(command: "mcp list")
                CommandChip(command: "metrics tool-calls status")
                Spacer()
                FooterNote("Configs are backed up before every change")
            }
        }
        .background(KedvioTheme.canvas)
        .background {
            Button("Refresh") { Task { await refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .task { if state.entries == nil { await state.refresh() } }
        .task(id: dashboard.range) { await current.refresh(ifNeeded: true) }
        .sheet(item: $state.command) { action in
            CommandSheet(action: action) { await state.refresh() }.kedvioSheet()
        }
        .sheet(item: $state.review) { change in
            ChangeReview(change: .mcp(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) {
                await state.refresh()
            }
            .kedvioSheet()
        }
    }

    private func refresh() async {
        async let list: Void = state.refresh()
        async let activity: Void = current.refresh()
        _ = await (list, activity)
    }

    @ViewBuilder private var content: some View {
        if let entries = state.entries {
            let servers = MCPCatalogue.servers(entries)
            let used = servers.filter { $0.entries.contains { MCPServerState($0.status) == .active } }
            let off = servers.filter { server in !used.contains { $0.tool == server.tool } }
            cost(used)
            if !servers.isEmpty {
                KedvioCard("Servers", flush: true) {
                    schemasMenu(entries)
                } content: {
                    table(used + off)
                }
            } else {
                EmptyCard("No MCP servers installed", detail: "Add Codebase Memory, Context7 or Serena from Tools.") {
                    Button("Open Tools") { workspace.section = .tools }.buttonStyle(.kedvioSecondary)
                }
            }
            kedvioServer(entries)
        } else if let failure = state.failure {
            ErrorCard("Couldn't read MCP servers", message: failure) { Task { await state.refresh() } }
        } else {
            SkeletonRows(count: 4, tall: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading " + Self.title)
        }
    }

    // MARK: Response cost

    /// The page's own card: what MCP responses added, and the switch that records them.
    private func cost(_ used: [(tool: String, name: String, entries: [MCPEntry])]) -> some View {
        let recording = state.recording ?? [:]
        let clients = Client.allCases.filter { recording[$0.coreID] != nil }
        let on = clients.filter { recording[$0.coreID] == true }
        let figures = figures ?? [:]
        let total = figures.values.reduce(into: MCPCallFigures()) {
            $0.calls += $1.calls
            $0.bytes += $1.bytes
            $0.failed += $1.failed
            $0.slowestMs = max($0.slowestMs, $1.slowestMs)
        }
        let detail =
            on.isEmpty
            ? "Not recorded yet"
            : "Recording in " + on.map(\.rawValue).formatted(.list(type: .and)) + (total.calls == 0 ? " · no calls in this range" : "")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KedvioTheme.Space.m) {
                Image(systemName: "gauge.with.dots.needle.50percent").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkSecondary)
                    .frame(width: 20, height: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Response cost").font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                    Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                }
                Spacer(minLength: 8)
                StatusPill(on.isEmpty ? .neutral : .ok, on.isEmpty ? "Recording off" : "Recording")
            }
            if total.calls > 0 {
                CardRule()
                HStack(alignment: .top, spacing: KedvioTheme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("~" + KedvioFormat.compact(total.tokens)).font(KedvioFont.metric).foregroundStyle(KedvioTheme.ink)
                        Text("Tokens added by responses").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                        Text(
                            "\(total.calls.usFormatted()) \(total.calls == 1 ? "call" : "calls") · \(total.failed.usFormatted()) failed"
                                + (total.slowestMs > 0 ? " · slowest \(EventHistoryTable.duration(total.slowestMs))" : "")
                        )
                        .font(KedvioFont.footnote).foregroundStyle(total.failed > 0 ? KedvioTheme.warning : KedvioTheme.inkTertiary)
                        .padding(.top, 2)
                    }
                    .fixedSize()
                    VStack(spacing: 12) {
                        ForEach(figures.sorted { $0.value.tokens > $1.value.tokens }.prefix(4), id: \.key) { key, value in
                            share(used.first { $0.tool == key }?.name ?? key, tokens: value.tokens, of: total.tokens)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .monospacedDigit()
            } else {
                Text(
                    "Every MCP response lands in the agent's context. Recording keeps each call's server, tool, size and time, never what was sent or returned."
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            ForEach(clients) { client in
                CardRule()
                let isOn = recording[client.coreID] == true
                HStack(spacing: KedvioTheme.Space.m) {
                    ClientIcon(name: client.rawValue, size: 20)
                    Text(client.rawValue).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                    Text(isOn ? "Recording" : "Off").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    Spacer(minLength: 8)
                    Button(isOn ? "Turn off" : "Turn on") {
                        state.command = MCPCatalogue.recording(!isOn, client: client.coreID, clientName: client.rawValue)
                    }
                    .buttonStyle(.kedvioSecondarySmall)
                    .accessibilityLabel("\(isOn ? "Stop recording" : "Record") MCP calls in \(client.rawValue)")
                }
            }
        }
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
    }

    /// Set like `Meter`: name and tokens over a 4 pt bar.
    private func share(_ name: String, tokens: Int, of total: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 4)
                Text("~" + KedvioFormat.compact(tokens)).fontWeight(.semibold).foregroundStyle(KedvioTheme.ink)
            }
            .font(KedvioFont.caption).lineLimit(1)
            ShareBar(value: total > 0 ? Double(tokens) / Double(total) : 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Servers table

    private func schemasMenu(_ entries: [MCPEntry]) -> some View {
        // Codex keeps its servers in TOML, which holds no schemas to shrink.
        let groups = MCPCatalogue.groups(entries).filter { !$0.servers.isEmpty && $0.id != Client.codex.coreID }
        return Menu {
            ForEach(groups) { group in
                Section(group.name) {
                    Button("Compact schemas…") { state.open(MCPCatalogue.request(.compact, client: group.id, clientName: group.name)) }
                    Button("Restore original schemas…") {
                        state.open(MCPCatalogue.request(.uncompact, client: group.id, clientName: group.name))
                    }
                }
            }
        } label: {
            HStack(spacing: KedvioTheme.Space.xs) {
                Text("Schemas")
                Image(systemName: "chevron.down").font(KedvioFont.disclosure)
            }
        }
        .menuStyle(.button).buttonStyle(.kedvioGhostSmall).menuIndicator(.hidden).fixedSize()
        .help("Shrink or restore the tool metadata a client's config embeds")
        .opacity(groups.isEmpty ? 0 : 1).disabled(groups.isEmpty).accessibilityHidden(groups.isEmpty)
    }

    private func clientWidth(_ layout: KedvioTheme.Layout.Width) -> CGFloat { layout == .wide ? 92 : 32 }

    private func table(_ servers: [(tool: String, name: String, entries: [MCPEntry])]) -> some View {
        let layout = BreakdownTable.layout(pageWidth)
        let counted = !(figures ?? [:]).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if layout != .compact {
                HStack(spacing: KedvioTheme.Space.xl) {
                    Text("Server").frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Client.allCases) { client in
                        Group {
                            if layout == .wide {
                                Text(client.rawValue)
                            } else {
                                ClientIcon(name: client.rawValue, size: 16).help(client.rawValue)
                            }
                        }
                        .frame(width: clientWidth(layout))
                    }
                    if counted {
                        Text("Calls").frame(width: Column.count, alignment: .trailing)
                        Text("Added").frame(width: Column.tokens, alignment: .trailing)
                        Text("Avg reply").frame(width: Column.tokens, alignment: .trailing)
                    }
                }
                .lineLimit(1).tableHeader().accessibilityHidden(true)
            }
            ForEach(Array(servers.enumerated()), id: \.element.tool) { index, server in
                if index > 0 { divider() }
                row(server, figures?[server.tool.lowercased()], layout: layout, counted: counted)
                if open.ids.contains(server.tool) { detail(server) }
            }
            if layout != .compact, !counted || servers.contains(where: { figures?[$0.tool.lowercased()] == nil }) {
                divider()
                Text(
                    state.recording?.values.contains(true) == true
                        ? "A dash means no recorded calls in this range. OpenCode has no recording hook yet."
                        : "Calls and cost appear once recording is on. OpenCode has no recording hook yet."
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .padding(.horizontal, inset).frame(minHeight: KedvioTheme.Metric.row)
            }
        }
        .monospacedDigit()
    }

    private func divider(indent: CGFloat = 0) -> some View {
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
            .padding(.leading, indent > 0 ? inset + indent : 0).accessibilityHidden(true)
    }

    private func row(
        _ server: (tool: String, name: String, entries: [MCPEntry]), _ figures: MCPCallFigures?,
        layout: KedvioTheme.Layout.Width, counted: Bool
    ) -> some View {
        let isOpen = open.ids.contains(server.tool)
        let isOff = !server.entries.contains { MCPServerState($0.status) == .active }
        let tool = workspace.catalogue.first { $0.id == server.tool }
        return TableRow {
            withAnimation(KedvioMotion.animation(.disclosure, reduceMotion: reduceMotion)) {
                open.ids.formSymmetricDifference([server.tool])
            }
        } content: {
            HStack(spacing: KedvioTheme.Space.xl) {
                VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                    HStack(spacing: KedvioTheme.Space.xs) {
                        Text(server.name).font(KedvioFont.bodyMedium).foregroundStyle(isOff ? KedvioTheme.inkSecondary : KedvioTheme.ink)
                        Image(systemName: "chevron.right").font(KedvioFont.disclosure).foregroundStyle(KedvioTheme.inkTertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                        if isOff { StatusPill(.neutral, "Switched off").padding(.leading, KedvioTheme.Space.xs) }
                    }
                    Text(tool?.role ?? server.tool).font(KedvioFont.caption)
                        .foregroundStyle(isOff ? KedvioTheme.inkTertiary : KedvioTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if layout != .compact {
                    ForEach(Client.allCases) { client in
                        MCPGlyph(entry: server.entries.first { $0.client == client.coreID }, client: client.rawValue)
                            .frame(width: clientWidth(layout))
                    }
                    if counted {
                        figure(figures.map { $0.calls.usFormatted() }).frame(width: Column.count, alignment: .trailing)
                        figure(figures.map { "~" + KedvioFormat.compact($0.tokens) }).frame(width: Column.tokens, alignment: .trailing)
                        figure(figures.map { KedvioFormat.bytes($0.averageBytes) }).frame(width: Column.tokens, alignment: .trailing)
                    }
                }
            }
            .lineLimit(1)
            .frame(height: KedvioTheme.Metric.tableRowTall)
        }
        .help(isOpen ? "Hide clients" : "Show clients")
        .accessibilityLabel(server.name)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    private func figure(_ text: String?) -> some View {
        Text(text ?? "—").font(KedvioFont.body).foregroundStyle(text == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
    }

    /// One line per client: its state and the change that moves it.
    private func detail(_ server: (tool: String, name: String, entries: [MCPEntry])) -> some View {
        VStack(spacing: 0) {
            ForEach(server.entries, id: \.self) { entry in
                divider(indent: KedvioTheme.Space.xl)
                let name = MCPCatalogue.clientName(entry.clientName)
                let serverState = MCPServerState(entry.status)
                HStack(spacing: KedvioTheme.Space.m) {
                    ClientIcon(name: name, size: 16)
                    Text(name).font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary).frame(width: 92, alignment: .leading)
                    Text(serverState == .active ? "On" : serverState == .disabled ? "Off" : serverState.word).font(KedvioFont.caption)
                        .foregroundStyle(
                            serverState.dot == .warning
                                ? KedvioTheme.warning : serverState.dot == .failed ? KedvioTheme.danger : KedvioTheme.inkTertiary)
                    Spacer(minLength: 8)
                    actions(entry, client: entry.client, clientName: name, serverState: serverState)
                }
                .padding(.leading, inset + KedvioTheme.Space.xl).padding(.trailing, inset)
                .frame(minHeight: KedvioTheme.Metric.row)
            }
        }
        .transition(.opacity)
    }

    @ViewBuilder private func actions(_ entry: MCPEntry, client: String, clientName: String, serverState: MCPServerState) -> some View {
        let request = { (operation: MCPCatalogue.Operation) in
            MCPCatalogue.request(operation, client: client, clientName: clientName, tool: entry.tool, toolName: entry.toolName)
        }
        HStack(spacing: KedvioTheme.Space.m) {
            if MCPCatalogue.canCheck(entry) {
                Button("Check") { state.open(request(.check)) }
                    .buttonStyle(.kedvioGhostSmall)
                    .help("Start the configured command and see whether it answers. Nothing is changed.")
            }
            if serverState == .missing {
                Menu("Fix") {
                    Button("Restore…") { state.open(request(.restore)) }
                    Button("Keep off…") { state.open(request(.keepOff)) }
                }
                .menuStyle(.button).buttonStyle(.kedvioSecondarySmall).fixedSize()
                .help("Missing from \(clientName)'s config without being switched off in Kedvio")
            } else if let operation = MCPCatalogue.primaryOperation(for: serverState) {
                Button(operation == .disable ? "Turn off" : "Turn on") { state.open(request(operation)) }
                    .buttonStyle(.kedvioSecondarySmall)
                    .help(
                        operation == .disable
                            ? "Stop \(clientName) loading this server's tools" : "Load this server's tools again in \(clientName)"
                    )
                    .accessibilityLabel("\(operation == .disable ? "Turn off" : "Turn on") \(entry.toolName) in \(clientName)")
            }
        }
    }

    // MARK: Kedvio server

    /// Kedvio's own server: one line per client, connected or not, each changed through a reviewed plan.
    private func kedvioServer(_ entries: [MCPEntry]) -> some View {
        let rows = MCPCatalogue.kedvioClients(entries)
        let connected = rows.filter { $0.entry != nil }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KedvioTheme.Space.m) {
                Image(systemName: "server.rack").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkSecondary)
                    .frame(width: 20, height: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kedvio server").font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                    Text("\(connected) of \(rows.count) connected").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
                Spacer(minLength: 8)
            }
            Text("Lets a client read the folders you choose, and nothing else. The client starts it and stops it.")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            ForEach(rows, id: \.id) { row in
                CardRule()
                HStack(spacing: KedvioTheme.Space.m) {
                    ClientIcon(name: row.name, size: 20)
                    Text(row.name).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                    Text(
                        row.entry.map { MCPServerState($0.status) == .active ? "Connected" : MCPServerState($0.status).word }
                            ?? "Not connected"
                    )
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    Spacer(minLength: 8)
                    if row.entry != nil {
                        Button("Disconnect") {
                            state.open(MCPCatalogue.request(.disconnect, client: row.id, clientName: row.name))
                        }
                        .buttonStyle(.kedvioSecondarySmall)
                        .help("Review removing Kedvio's server from \(row.name)")
                    } else {
                        Button("Connect") { connect(client: row.id, name: row.name) }
                            .buttonStyle(.kedvioSecondarySmall)
                            .help("Choose a folder, then review adding Kedvio's server to \(row.name)")
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
    }

    private func connect(client: String, name: String) {
        guard let folder = PathPicker.choose(directory: true) else { return }
        state.open(MCPCatalogue.request(.connect(root: folder), client: client, clientName: name))
    }
}

@MainActor
private final class OpenRows: ObservableObject {
    @Published var ids: Set<String> = []
}

/// A server's state in one client, as the Tools table marks it.
private struct MCPGlyph: View {
    let entry: MCPEntry?
    let client: String

    var body: some View {
        let state = entry.map { MCPServerState($0.status) } ?? .notInstalled
        let look: (String, Color) =
            switch state {
            case .active: ("checkmark", KedvioTheme.signal)
            case .disabled: ("pause", KedvioTheme.inkTertiary)
            case .missing: ("exclamationmark.triangle.fill", KedvioTheme.warning)
            case .notInstalled: ("minus", KedvioTheme.inkFaint)
            case .invalid, .other: ("xmark.octagon", KedvioTheme.danger)
            }
        Image(systemName: look.0).font(KedvioFont.glyphSmall).foregroundStyle(look.1)
            .help("\(client): \(state.word)")
            .accessibilityLabel("\(client): \(state.word)")
    }
}

extension String {
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
