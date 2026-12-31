import AppKit
import SwiftUI

// MARK: - Logic

/// One change a client's line offers for a tool.
enum ToolStep: Hashable {
    /// Opens the reviewed plan.
    case change(ToolChange)
    /// The client loads an installed MCP server again, or stops loading it; it stays installed.
    case turnOn, turnOff

    var title: String {
        switch self {
        case .change(let change): change.verb
        case .turnOn: "Turn on"
        case .turnOff: "Turn off"
        }
    }
}

/// The Tools page's pure logic: grouping, what needs a look, the version and each client's
/// steps. Views only lay these out.
enum ToolsLogic {
    /// A registration that is present: unless it is switched off, the tool is in use there.
    nonisolated static let inUseStates: Set<Configuration> = [.configured, .recorded, .drifted, .custom]

    /// The table's tools (in use, or unreadable and so needing a look), then those installed but
    /// switched off everywhere, then those not set up; each keeps the catalogue's order.
    nonisolated static func groups(_ tools: [Tool]) -> (table: [Tool], switchedOff: [Tool], notSetUp: [Tool]) {
        let idle = tools.filter { !$0.isActive && !$0.states.values.contains(.unknown) }
        return (
            tools.filter { $0.isActive || $0.states.values.contains(.unknown) },
            idle.filter { !$0.disabled.isEmpty }, idle.filter(\.disabled.isEmpty)
        )
    }

    /// A plugin Kedvio installed that every client has since dropped. Only plugins can be told apart
    /// from a tool never set up: their recorded version comes from Kedvio's own install record.
    nonisolated static func isLost(_ tool: Tool) -> Bool {
        tool.recordedVersion != nil && tool.disabled.isEmpty && !tool.states.isEmpty
            && tool.states.values.allSatisfy { $0 == .missing }
    }

    /// What is wrong with a tool's registrations, in a few words; nil when nothing is.
    nonisolated static func problem(_ tool: Tool) -> String? {
        if isLost(tool) { return "Missing from every client" }
        func names(_ state: Configuration) -> String {
            Client.allCases.filter { tool.states[$0] == state && !tool.disabled.contains($0) }
                .map(\.rawValue).formatted(.list(type: .and))
        }
        let unreadable = names(.unknown)
        let changed = names(.drifted)
        return !unreadable.isEmpty ? "Can't read " + unreadable : !changed.isEmpty ? "Changed in " + changed : nil
    }

    /// How many tools need a look, and why: "1 changed or unreadable, 2 updates".
    nonisolated static func attention(_ tools: [Tool]) -> (count: Int, note: String) {
        let problems = tools.filter { problem($0) != nil }
        let updates = tools.filter { version($0).newer != nil }
        let parts = [
            problems.isEmpty ? nil : "\(problems.count) changed, missing or unreadable",
            updates.isEmpty ? nil : "\(updates.count) update\(updates.count == 1 ? "" : "s")",
        ].compactMap { $0 }
        return (Set((problems + updates).map(\.id)).count, parts.isEmpty ? "No changes or updates" : parts.joined(separator: ", "))
    }

    /// Whether Add tools has anything to offer: a tool not installed in some client. One that is
    /// only switched off is turned on from its strip instead.
    nonisolated static func canAdd(_ tools: [Tool], sample: Bool = false) -> Bool {
        tools.contains { tool in
            (sample || tool.supportedActions.contains(.install))
                && tool.states.contains { $0.value == .missing && !tool.disabled.contains($0.key) }
        }
    }

    /// Numeric comparison, so 1.10 is newer than 1.9.
    nonisolated static func isNewer(_ catalogue: String?, than installed: String?) -> Bool {
        guard let catalogue, let installed else { return false }
        return catalogue.compare(installed, options: .numeric) == .orderedDescending
    }

    /// The version beside a tool's name (installed, else recorded, else the catalogue's), and the
    /// newer catalogue version when there is one.
    nonisolated static func version(_ tool: Tool) -> (text: String?, newer: String?) {
        (
            tool.currentVersion ?? tool.recordedVersion ?? tool.catalogVersion,
            isNewer(tool.catalogVersion, than: tool.currentVersion) ? tool.catalogVersion : nil
        )
    }

    /// A strip's line: what the tool does, and its update, which has no version column there.
    nonisolated static func stripText(_ tool: Tool) -> String {
        [
            isLost(tool) ? "Kedvio installed it, but no client has it now" : tool.role ?? tool.name,
            version(tool).newer.map { "\($0) is available" },
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    /// The strict CLI version: the first dotted number in `kedvio --version`'s line
    /// ("kedvio 0.4.14 (abc)" → "0.4.14"); nil when there is none.
    nonisolated static func versionNumber(_ line: String) -> String? {
        for word in line.split(whereSeparator: \.isWhitespace) {
            let token = word.hasPrefix("v") ? word.dropFirst() : word[...]
            let parts = token.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
                return String(token)
            }
        }
        return nil
    }

    /// What one client's line offers, the likeliest step first. Update and Rollback change every
    /// client at once, so they belong to the tool and never appear here. `sample` offers everything.
    nonisolated static func steps(for tool: Tool, in client: Client, sample: Bool = false) -> [ToolStep] {
        func offers(_ change: ToolChange) -> Bool {
            (sample || tool.supportedActions.contains(change))
                && !change.clients(for: Entry(tool: tool, client: client)).isEmpty
        }
        let off = tool.disabled.contains(client)
        var steps: [ToolStep] = []
        if off { steps.append(.turnOn) } else if tool.switchable.contains(client) { steps.append(.turnOff) }
        if !off, offers(.install) { steps.append(.change(.install)) }
        if offers(.remove) { steps.append(.change(.remove)) }
        if offers(.repair) { steps.append(.change(.repair)) }
        return steps
    }

    /// The client a tool-wide change (Update, Roll back) is reviewed from; nil when the CLI
    /// doesn't offer it.
    nonisolated static func wideClient(_ change: ToolChange, for tool: Tool, sample: Bool = false) -> Client? {
        guard sample || tool.supportedActions.contains(change) else { return nil }
        return Client.allCases.first { !change.clients(for: Entry(tool: tool, client: $0)).isEmpty }
    }

    /// The clients a strip's one Turn on covers: the only one it is off in, or every client when it
    /// is off in all of them, because the CLI switches one client or all. Otherwise none, and the
    /// strip lists each client instead.
    nonisolated static func turnOnClients(_ tool: Tool) -> [Client] {
        let off = Client.allCases.filter(tool.disabled.contains)
        return off.count == 1 || off == Client.allCases ? off : []
    }

    /// The command behind Turn on and Turn off, for one client or for all of them.
    nonisolated static func switchCommand(_ tool: Tool, on: Bool, clients: [Client]) -> CommandAction {
        let names = clients.map(\.rawValue).formatted(.list(type: .and))
        let title = on ? "Turn on" : "Turn off"
        let several = clients.count > 1
        return CommandAction(
            title: "\(title) \(tool.shortName) in \(names)",
            detail: on
                ? "New sessions load its tools again."
                : "It stays installed. New sessions stop loading its tools, which saves context tokens.",
            arguments: ["mcp", on ? "enable" : "disable", tool.id] + (several ? [] : clients.flatMap { ["--client", $0.coreID] }),
            confirmTitle: title)
    }
}

// MARK: - Page

/// The tools whose rows are open.
@MainActor
final class ToolsPageModel: ObservableObject {
    @Published var open: Set<String> = []
}

/// Tools, laid out like the Activity pages: the range row, figures, one table of what is in use,
/// then an outlined strip for each tool that is off.
struct ToolsView: View {
    /// The sidebar's name for this page, shown as its title.
    static let title = "Tools"
    @ObservedObject var state: WorkspaceState
    @ObservedObject var week: ActivityState
    @ObservedObject var month: ActivityState
    /// The range, RTK's commands and Events, shared with the Activity pages.
    @ObservedObject var dashboard: DashboardState
    @StateObject private var page = ToolsPageModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageWidth) private var pageWidth

    private typealias Column = BreakdownTable.Column
    private let inset = KedvioTheme.Metric.cardPadding

    private var catalogue: [Tool] { state.sample ? Tool.examples : state.catalogue }
    private var current: ActivityState { dashboard.range == 7 ? week : month }

    /// Sheets fit the window: the content width plus at least the narrow sidebar.
    private var sheetWidth: CGFloat {
        SheetScaffold<EmptyView, EmptyView>.width(for: .medium, window: pageWidth + KedvioTheme.Metric.sidebarNarrow)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                        RangeRow(blurb: "What each tool does in your clients,", report: current.report, range: $dashboard.range) {
                        } refresh: {
                            RefreshButton(busy: state.loading || current.loading, help: refreshHelp) { Task { await refresh() } }
                        }
                        content
                            .onAppear { reveal(proxy) }
                            .onChange(of: state.selection?.id) { _, _ in reveal(proxy) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pageColumn(bottomGutter: true)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Tab reaches the cards below the fold before the footer.
                .focusSection()
            }
            PageFooter {
                Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
                CommandChip(command: "manage query --kind tools --json")
                CommandChip(command: "doctor")
                Spacer()
                FooterNote("Nothing changes until you confirm it")
            }
        }
        .background(KedvioTheme.canvas)
        .background {
            Button("Refresh") { Task { await refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .task { await state.refresh(ifNeeded: true) }
        .task(id: dashboard.range) { await current.refresh(ifNeeded: true) }
        .task(id: current.report?.checkedAt) {
            guard let report = current.report, dashboard.sourceDate != report.checkedAt else { return }
            await dashboard.loadSources(for: report) { current.report?.checkedAt == report.checkedAt }
        }
        .sheet(item: $state.sheet) { sheet in
            Group {
                switch sheet {
                case .add:
                    SetupFlowView(state: state, width: sheetWidth)
                case .review(let change):
                    ChangeReview(change: .tool(change), sample: state.sample, width: sheetWidth) {
                        await state.refresh()
                    }
                case .command(let action):
                    CommandSheet(action: action) { await state.refresh() }
                }
            }
            .kedvioSheet()
        }
        .alert("Choose a CLI executable", isPresented: $state.invalidClientExecutable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The selected file must be a runnable command-line executable.")
        }
    }

    private var refreshHelp: String {
        state.lastChecked.map { "Checked " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Refresh tools (⌘R)"
    }

    private func refresh() async {
        async let tools: Void = state.refresh()
        async let activity: Void = current.refresh()
        _ = await (tools, activity)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if state.loading && catalogue.isEmpty || !state.sample && state.lastChecked == nil && state.issue == nil {
            SkeletonRows(count: 4, tall: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading " + Self.title)
        } else if let issue = state.issue, catalogue.isEmpty {
            ErrorCard("Couldn't read the tool catalogue", message: issue) { Task { await state.refresh() } }
                .disabled(state.loading)
        } else if catalogue.isEmpty {
            EmptyCard("The catalogue is empty", detail: "The Kedvio CLI reported no tools it can set up.") {
                Button("Check again") { Task { await state.refresh() } }.buttonStyle(.kedvioSecondary)
            }
        } else {
            let groups = ToolsLogic.groups(catalogue)
            let usage = Dictionary(uniqueKeysWithValues: catalogue.compactMap { tool in self.usage(tool).map { (tool.id, $0) } })
            if groups.table.isEmpty {
                EmptyCard(
                    "No tools in use",
                    detail: groups.notSetUp.isEmpty
                        ? "Every tool is switched off. Turn one on below." : "Set one up in a client and it appears here."
                ) {
                    if ToolsLogic.canAdd(catalogue, sample: state.sample) {
                        Button("Add tools") { state.sheet = .add([]) }.buttonStyle(.kedvioPrimary)
                    }
                }
            } else {
                KPIStrip(figures(groups, usage))
                KedvioCard("In use", flush: true) {
                    if ToolsLogic.canAdd(catalogue, sample: state.sample) {
                        SectionLink("Add tools") { state.sheet = .add([]) }
                    } else {
                        Text("This range")
                    }
                } content: {
                    table(groups.table, usage)
                }
            }
            ForEach(
                groups.notSetUp.filter(ToolsLogic.isLost) + groups.switchedOff
                    + groups.notSetUp.filter { !ToolsLogic.isLost($0) }
            ) { strip($0).id($0.id) }
        }
    }

    /// Opens the row another page pointed at (menu bar, Overview) and brings it into view.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let selection = state.selection else { return }
        page.open.insert(selection.tool.id)
        state.selection = nil
        withAnimation(reduceMotion ? nil : KedvioMotion.page) { proxy.scrollTo(selection.tool.id, anchor: .center) }
    }

    private func figures(_ groups: (table: [Tool], switchedOff: [Tool], notSetUp: [Tool]), _ usage: [String: Usage]) -> [KPICell] {
        let used = catalogue.filter(\.isActive)
        let clients = Client.allCases.filter { client in used.contains { $0.isActive(in: client) } }
        let attention = ToolsLogic.attention(catalogue)
        let notSetUp = groups.notSetUp.filter { !ToolsLogic.isLost($0) }.count
        let idle = [
            groups.switchedOff.isEmpty ? nil : "\(groups.switchedOff.count) switched off",
            notSetUp == 0 ? nil : "\(notSetUp) not set up",
        ].compactMap { $0 }
        let rtk = usage["rtk"]
        return [
            KPICell(
                "Tools in use", value: used.count.usFormatted(),
                note: idle.isEmpty ? "Every tool Kedvio offers" : idle.joined(separator: ", ")),
            KPICell(
                "Tokens saved by RTK", value: rtk.map { saved($0.saved ?? 0) },
                note: rtk.map { "\($0.runs.usFormatted()) \($0.runs == 1 ? "command" : "commands")" } ?? "Nothing read yet",
                valueTint: (rtk?.saved ?? 0) > 0 ? KedvioTheme.signal : nil, help: "Open Compression"
            ) {
                dashboard.navigate(to: .compression)
                state.section = .activity
            },
            KPICell(
                "Clients covered", value: clients.count.usFormatted(),
                note: clients.map(\.rawValue).joined(separator: ", ")),
            KPICell(
                "Need attention", value: attention.count.usFormatted(), note: attention.note,
                valueTint: attention.count > 0 ? KedvioTheme.warning : nil),
        ]
    }

    private func saved(_ tokens: Int) -> String { tokens > 0 ? "~" + KedvioFormat.compact(tokens) : "0" }

    private func role(_ tool: Tool) -> String? { tool.role }

    // MARK: Table

    /// Built like Compression's per-tool table: most saved first, then the catalogue's order.
    private func table(_ tools: [Tool], _ usage: [String: Usage]) -> some View {
        let layout = BreakdownTable.layout(pageWidth)
        let ranked = tools.enumerated().sorted {
            (-(usage[$0.element.id]?.saved ?? 0), $0.offset) < (-(usage[$1.element.id]?.saved ?? 0), $1.offset)
        }.map(\.element)
        return VStack(alignment: .leading, spacing: 0) {
            if layout != .compact { header(layout).tableHeader().accessibilityHidden(true) }
            ForEach(Array(ranked.enumerated()), id: \.element.id) { index, tool in
                if index > 0 { divider() }
                row(tool, usage[tool.id], layout: layout).id(tool.id)
                if page.open.contains(tool.id) { detail(tool, usage[tool.id]) }
            }
            if layout != .compact, ranked.contains(where: { usage[$0.id] == nil }), current.report != nil {
                divider()
                Text("A dash under Runs means Kedvio has no count for that tool.")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .padding(.horizontal, inset)
                    .frame(minHeight: KedvioTheme.Metric.row)
            }
        }
        .monospacedDigit()
    }

    private func divider(indent: CGFloat = 0) -> some View {
        // Between rows the rule runs edge to edge, as under the header band; lines inside an
        // open row start at their text.
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
            .padding(.leading, indent > 0 ? inset + indent : 0).accessibilityHidden(true)
    }

    /// Names when the table is wide; the clients' icons when it isn't.
    private func clientWidth(_ layout: KedvioTheme.Layout.Width) -> CGFloat { layout == .wide ? 92 : 32 }

    private func header(_ layout: KedvioTheme.Layout.Width) -> some View {
        HStack(spacing: KedvioTheme.Space.xl) {
            Text("Tool").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Client.allCases) { client in
                Group {
                    if layout == .wide { Text(client.rawValue) } else { ClientIcon(name: client.rawValue, size: 16).help(client.rawValue) }
                }
                .frame(width: clientWidth(layout))
            }
            Text("Runs").frame(width: Column.count, alignment: .trailing)
            Text("Saved").frame(width: Column.tokens, alignment: .trailing)
            Text("Version").frame(width: Column.tokens, alignment: .trailing)
        }
        .lineLimit(1)
    }

    private func row(_ tool: Tool, _ usage: Usage?, layout: KedvioTheme.Layout.Width) -> some View {
        let open = page.open.contains(tool.id)
        let version = ToolsLogic.version(tool)
        let on = Client.allCases.filter { tool.isActive(in: $0) }
        return TableRow {
            withAnimation(KedvioMotion.animation(.disclosure, reduceMotion: reduceMotion)) {
                page.open.formSymmetricDifference([tool.id])
            }
        } content: {
            HStack(spacing: KedvioTheme.Space.xl) {
                name(tool, open: open)
                if layout == .compact {
                    HStack(spacing: KedvioTheme.Space.xs) { ForEach(on) { ClientIcon(name: $0.rawValue, size: 16) } }
                } else {
                    ForEach(Client.allCases) { client in
                        StateGlyph(entry: Entry(tool: tool, client: client)).frame(width: clientWidth(layout))
                    }
                    figure(usage.map { $0.runs.usFormatted() }, KedvioTheme.ink).frame(width: Column.count, alignment: .trailing)
                }
                // Compact has no header, so a bare dash there would mean nothing.
                if layout != .compact || usage?.saved != nil {
                    figure(usage?.saved.map(saved), (usage?.saved ?? 0) > 0 ? KedvioTheme.signal : KedvioTheme.inkTertiary, strong: true)
                        .frame(width: Column.tokens, alignment: .trailing)
                }
                if layout != .compact {
                    Text(version.text ?? "—").font(KedvioFont.caption)
                        .foregroundStyle(version.newer == nil ? KedvioTheme.inkSecondary : KedvioTheme.warning)
                        .frame(width: Column.tokens, alignment: .trailing)
                        .help(
                            version.newer.map { "\($0) is available" }
                                ?? (tool.currentVersion == nil && tool.recordedVersion != nil
                                    ? "The version Kedvio installed. The client may have updated it since." : ""))
                }
            }
            .lineLimit(1)
            .frame(height: KedvioTheme.Metric.tableRowTall)
        }
        .help(open ? "Hide clients" : "Show clients")
        .accessibilityLabel(
            [
                tool.shortName, ToolsLogic.problem(tool), "on in " + on.map(\.rawValue).formatted(.list(type: .and)),
                usage.map { "\($0.runs) runs" }, version.text.map { "version " + $0 },
            ]
            .compactMap { $0 }.joined(separator: ", ")
        )
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityHint("Shows or hides its clients")
    }

    private func name(_ tool: Tool, open: Bool) -> some View {
        let problem = ToolsLogic.problem(tool)
        return VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
            HStack(spacing: KedvioTheme.Space.xs) {
                Text(tool.shortName).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                Image(systemName: "chevron.right").font(KedvioFont.disclosure).foregroundStyle(KedvioTheme.inkTertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: Column.disclosure)
                    .accessibilityHidden(true)
            }
            if let detail = problem ?? role(tool) {
                Text(detail).font(KedvioFont.caption)
                    .foregroundStyle(problem == nil ? KedvioTheme.inkTertiary : KedvioTheme.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }

    private func figure(_ text: String?, _ tint: Color, strong: Bool = false) -> some View {
        Text(text ?? "—").font(strong && text != nil ? KedvioFont.bodyEmphasis : KedvioFont.body)
            .foregroundStyle(text == nil ? KedvioTheme.inkTertiary : tint)
    }

    // MARK: Inside a row

    private static let nest = Column.disclosure + KedvioTheme.Space.m

    private func detail(_ tool: Tool, _ usage: Usage?) -> some View {
        VStack(spacing: 0) {
            ForEach(Client.allCases.filter { tool.states[$0] != nil }) { clientLine(Entry(tool: tool, client: $0)) }
            if let newer = ToolsLogic.version(tool).newer, let client = ToolsLogic.wideClient(.update, for: tool, sample: state.sample) {
                wideLine("Version \(newer) is available", .update, tool: tool, client: client)
            }
            if let client = ToolsLogic.wideClient(.rollback, for: tool, sample: state.sample) {
                wideLine("The previous version is still on this Mac", .rollback, tool: tool, client: client)
            }
            if let usage, usage.runs > 0 {
                line { SectionLink("\(usage.runs.usFormatted()) \(usage.noun) in Events") { showEvents(tool, usage) } }
            }
        }
        .rowActions(width: 72)
        // One block that fades in once the rows below have moved, and out before they move back,
        // so the lines never draw over the next row mid-animation.
        .transition(
            reduceMotion
                ? .identity
                : .asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.12)),
                    removal: .opacity.animation(.easeOut(duration: 0.06)))
        )
        .clipped()
    }

    /// One 40 pt line inside an open row, indented as Compression's nested rows are.
    private func line<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            divider(indent: Self.nest)
            // Body for each line's label, as Compression's nested rows; states stay caption.
            HStack(spacing: KedvioTheme.Space.m, content: content)
                .font(KedvioFont.body)
                .padding(.leading, inset + Self.nest)
                .padding(.trailing, inset)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
        }
    }

    private static let menuWidth: CGFloat = 24
    /// Fits "Claude Code", so the states line up under each other.
    private static let clientName: CGFloat = 92

    /// A change that covers every client at once.
    private func wideLine(_ text: String, _ change: ToolChange, tool: Tool, client: Client) -> some View {
        line {
            Text(text).foregroundStyle(KedvioTheme.inkSecondary).lineLimit(1)
            Spacer(minLength: KedvioTheme.Space.m)
            Button(change.verb) { review(change, tool: tool, client: client) }
                .buttonStyle(.kedvioSecondarySmall).disabled(state.loading)
                .accessibilityLabel("\(change.verb) \(tool.shortName)")
            // Keeps the buttons of lines without a menu in the same column.
            Color.clear.frame(width: Self.menuWidth, height: 1)
        }
    }

    private func clientLine(_ entry: Entry) -> some View {
        let steps = ToolsLogic.steps(for: entry.tool, in: entry.client, sample: state.sample)
        // Only states a person may need explained; the rest explain themselves on hover.
        let explain = [.drifted, .unknown, .custom].contains(entry.display)
        return line {
            ClientIcon(name: entry.client.rawValue, size: 16)
            Text(entry.client.rawValue).foregroundStyle(KedvioTheme.inkSecondary).lineLimit(1)
                .frame(width: Self.clientName, alignment: .leading)
            Text(explain ? entry.display.explanation : StateGlyph.word(entry))
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1).help(entry.display.explanation)
            Spacer(minLength: KedvioTheme.Space.m)
            if let first = steps.first {
                Button(first.title) { perform(first, entry) }
                    .buttonStyle(.kedvioSecondarySmall)
                    .accessibilityLabel("\(first.title) \(entry.title)")
            } else if entry.display == .drifted || entry.display == .unknown {
                // The CLI changes nothing it can't vouch for; its doctor checks and repairs these.
                Button("Open Diagnostics") { state.section = .diagnostics }
                    .buttonStyle(.kedvioSecondarySmall)
                    .accessibilityLabel("Open Diagnostics for \(entry.title)")
            }
            if steps.count > 1 {
                more(entry.title) {
                    ForEach(steps.dropFirst(), id: \.self) { step in
                        Button(step.title + "…") { perform(step, entry) }
                    }
                }
            } else {
                Color.clear.frame(width: Self.menuWidth, height: 1)
            }
        }
        .disabled(state.loading)
        .accessibilityElement(children: .contain)
    }

    private func more<Items: View>(_ title: String, @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) {
            Image(systemName: "ellipsis").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkSecondary)
                .frame(width: Self.menuWidth, height: KedvioTheme.Metric.controlSmall)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More for \(title)")
        .accessibilityLabel("More for \(title)")
    }

    // MARK: Strips

    /// A tool that isn't in use, in the strip Clients uses for a quiet client.
    private func strip(_ tool: Tool) -> some View {
        let off = !tool.disabled.isEmpty
        let turnOn = ToolsLogic.turnOnClients(tool)
        let pill = ToolsLogic.isLost(tool) ? StatusPill(.warn, "Missing") : StatusPill(.neutral, off ? "Switched off" : "Not set up")
        return ClientStrip(
            name: tool.shortName, symbol: tool.workspaceSymbol,
            pill: pill, text: ToolsLogic.stripText(tool)
        ) {
            HStack(spacing: KedvioTheme.Space.m) {
                if turnOn.isEmpty {
                    Menu(off ? "Turn on" : "Set up") { clientSteps(tool) }
                        .menuStyle(.button).buttonStyle(.kedvioSecondarySmall).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel((off ? "Turn on " : "Set up ") + tool.shortName)
                } else {
                    Button("Turn on") { run(tool, on: true, clients: turnOn) }
                        .buttonStyle(.kedvioSecondarySmall)
                        .accessibilityLabel("Turn on " + tool.shortName)
                    more(tool.shortName) { clientSteps(tool) }
                }
            }
            .disabled(state.loading)
        }
        .accessibilityElement(children: .contain)
    }

    /// Every client's steps in one menu: "Turn on in Codex…", "Remove from OpenCode…".
    private func clientSteps(_ tool: Tool) -> some View {
        ForEach(Client.allCases.filter { tool.states[$0] != nil }) { client in
            ForEach(ToolsLogic.steps(for: tool, in: client, sample: state.sample), id: \.self) { step in
                Button("\(step.title) \(step == .change(.remove) ? "from" : "in") \(client.rawValue)…") {
                    perform(step, Entry(tool: tool, client: client))
                }
            }
        }
    }

    // MARK: Changes

    /// Nothing runs from here: every step opens a sheet to confirm.
    private func perform(_ step: ToolStep, _ entry: Entry) {
        switch step {
        case .change(let change): review(change, tool: entry.tool, client: entry.client)
        case .turnOn: run(entry.tool, on: true, clients: [entry.client])
        case .turnOff: run(entry.tool, on: false, clients: [entry.client])
        }
    }

    private func review(_ change: ToolChange, tool: Tool, client: Client) {
        state.prepareReview(ToolChangeRequest(entry: Entry(tool: tool, client: client), action: change))
    }

    private func run(_ tool: Tool, on: Bool, clients: [Client]) {
        state.sheet = .command(ToolsLogic.switchCommand(tool, on: on, clients: clients))
    }

    // MARK: Usage

    /// What a tool did in the range: RTK's own ledger, output Kedvio folded for the tool, or for an
    /// MCP server the calls Kedvio's client hooks recorded. Nil when nothing counts its runs.
    private struct Usage {
        let runs: Int
        let saved: Int?
        let noun: String
        let kind: EventHistoryFilter.Kind
    }

    private func usage(_ tool: Tool) -> Usage? {
        guard !state.sample, let report = current.report else { return nil }
        let key = tool.id.lowercased()
        let records = report.recordedEvents ?? []
        if key == "rtk" {
            // Compression's own sum, so the two pages can't disagree.
            guard let sources = dashboard.sources else { return nil }
            let summary = sources.totals?.rtkSummary
            let line = CompressionBreakdown.lines(
                records: [], rtk: summary?.status == "available" ? summary : nil,
                commands: sources.rtkCommands(in: report.days, rewrites: records, until: report.checkedAt) ?? [],
                range: report.days.map(\.date)
            ).first
            return Usage(runs: line?.runs ?? 0, saved: line?.saved ?? 0, noun: "commands", kind: .commands)
        }
        let folds = records.filter { !$0.isHook && !$0.isRTKCommand && $0.toolName.lowercased() == key }
        if !folds.isEmpty {
            return Usage(runs: folds.count, saved: folds.compactMap(\.savedTokens).reduce(0, +), noun: "events", kind: .folds)
        }
        let calls = (report.toolCalls ?? []).filter { $0.toolName.lowercased() == key }
        return calls.isEmpty ? nil : Usage(runs: calls.count, saved: nil, noun: "calls", kind: .toolCalls)
    }

    private func showEvents(_ tool: Tool, _ usage: Usage) {
        let filter = EventHistoryFilter(day: nil)
        filter.tool = tool.id.lowercased()
        filter.kind = usage.kind
        // Not `showEvents`: its way back names the Activity page last open, not this one.
        dashboard.navigate(to: .events)
        dashboard.filter = filter
        state.section = .activity
    }
}

/// Sheets presented over the Tools page: the Add tools flow, a reviewed change for one tool, or a
/// command to confirm.
enum WorkspaceSheet: Identifiable {
    case add([Entry])
    case review(ToolChangeRequest)
    case command(CommandAction)

    var id: String {
        switch self {
        case .add: "add"
        case .review(let request): "review:\(request.id)"
        case .command(let action): "command:\(action.id)"
        }
    }
}

/// One client's state for a tool as a glyph that carries its meaning by shape as well as colour:
/// configured ✓, drifted ⚠, custom ○, missing —, switched off ‖, unreadable ⊗.
private struct StateGlyph: View {
    let entry: Entry

    private var look: (symbol: String, tint: Color) {
        switch entry.display {
        case .configured, .recorded: ("checkmark", KedvioTheme.signal)
        case .drifted: ("exclamationmark.triangle.fill", KedvioTheme.warning)
        case .custom: ("checkmark.circle", KedvioTheme.inkSecondary)
        case .missing: ("minus", KedvioTheme.inkFaint)
        case .disabled: ("pause", KedvioTheme.inkTertiary)
        case .unknown: ("xmark.octagon", KedvioTheme.danger)
        case .unsupported: ("minus", KedvioTheme.inkFaint)
        }
    }

    /// The state in a word or two, as the line inside a tool's row says it.
    static func word(_ entry: Entry) -> String {
        switch entry.display {
        case .configured, .recorded: "On"
        case .custom: "On, set up outside Kedvio"
        case .drifted: "Changed"
        case .disabled: "Switched off"
        case .missing: "Not set up"
        case .unknown: "Can't read"
        case .unsupported: "Not offered"
        }
    }

    var body: some View {
        Image(systemName: look.symbol).font(KedvioFont.glyphSmall).foregroundStyle(look.tint)
            .help("\(entry.client.rawValue): \(Self.word(entry))")
            .accessibilityLabel("\(entry.client.rawValue), \(Self.word(entry))")
    }
}
