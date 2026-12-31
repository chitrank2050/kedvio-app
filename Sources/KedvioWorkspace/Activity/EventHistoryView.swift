import SwiftUI

final class EventHistoryFilter: ObservableObject {
    /// What a row records: a folded output, a command RTK filtered, an RTK hook rewriting a
    /// shell command, or an MCP tool call. "All" is every row that carries savings; rewrites only
    /// route a command to RTK, whose own row then carries the sizes, and tool calls add to the
    /// conversation rather than save, so each has a tab of its own.
    enum Kind: String, CaseIterable, Hashable {
        case all, folds, commands, hooks, toolCalls
    }
    enum Order: String, CaseIterable {
        case newest = "Newest first"
        case input = "Largest input"
        case output = "Largest output"
    }
    @Published var query = ""
    @Published var order = Order.newest
    @Published var day: Date?
    @Published var tool: String?
    @Published var client: String?

    @Published var kind = Kind.all
    /// Hides folds and RTK commands that saved nothing (cached reads, empty output, a command
    /// RTK passed through), so the table leads with what earned its keep. On by default and
    /// remembered between launches; not part of Clear, which resets only what you chose this
    /// visit. Rewrites and tool calls never save, so their tabs ignore it. Failed-open folds
    /// stay listed: they need attention whatever they saved.
    @Published var hideZero = UserDefaults.standard.object(forKey: EventHistoryFilter.hideZeroKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(hideZero, forKey: Self.hideZeroKey) }
    }
    static let hideZeroKey = "events.hideZeroSavings"

    /// Whether the filter would hide `row` under `kind`.
    func hidesAsZero(_ row: RecordedEvent, kind: Kind) -> Bool {
        hideZero && kind != .hooks && kind != .toolCalls && !row.isHook && !row.isToolCall
            && row.failedOpen != true && !row.rtkExcluded && (row.savedTokens ?? 0) <= 0
    }

    var isFiltered: Bool { day != nil || tool != nil || client != nil || !query.isEmpty || kind != .all }

    func clear() {
        day = nil
        tool = nil
        client = nil
        query = ""
        kind = .all
    }

    init(day: Date?) { self.day = day }

    func matching(_ events: [RecordedEvent]) -> [RecordedEvent] {
        matching(events, kind: kind)
    }

    /// Rows that pass every filter but the kind, for the kind tabs' counts.
    /// How many rows the zero filter is holding back from the chosen tab.
    func hiddenAsZero(_ events: [RecordedEvent]) -> Int {
        guard hideZero else { return 0 }
        return matching(events, kind: kind, showingZero: true).filter { hidesAsZero($0, kind: kind) }.count
    }

    func matching(_ events: [RecordedEvent], kind: Kind, showingZero: Bool = false) -> [RecordedEvent] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = events.filter { row in
            includes(row, kind: kind) && (showingZero || !hidesAsZero(row, kind: kind))
                && (search.isEmpty
                    || [row.toolName, row.displayName, row.clientName, row.source, row.localTime, row.categoryLabel ?? ""]
                        .contains { $0.localizedCaseInsensitiveContains(search) })
        }
        guard order != .newest else { return results }
        return results.sorted { a, b in
            let lhs = order == .input ? a.inputSize : a.outputSize
            let rhs = order == .input ? b.inputSize : b.outputSize
            return (lhs, a.timestamp, a.id) > (rhs, b.timestamp, b.id)
        }
    }

    private func includes(_ row: RecordedEvent, kind: Kind) -> Bool {
        (day.map { Calendar.current.isDate($0, inSameDayAs: row.timestamp) } ?? true)
            && (tool == nil || tool == row.toolName)
            && (client == nil || client == row.clientName)
            && {
                switch kind {
                case .all: !row.isHook && !row.isToolCall
                case .folds: !row.isHook && !row.isRTKCommand && !row.isToolCall
                case .commands: row.isRTKCommand
                case .hooks: row.isHook
                case .toolCalls: row.isToolCall
                }
            }()
    }
}

extension RecordedEvent {
    var toolName: String { tool ?? source }
    static let rtkCommandSource = "rtk-command"
    var clientName: String {
        Client.allCases.first { $0.coreID == client }?.rawValue ?? client ?? (isRTKCommand ? "Unknown" : "Unspecified")
    }
    /// A command RTK filtered, from RTK's own history: tokens, not bytes, and a label.
    var isRTKCommand: Bool { source == Self.rtkCommandSource }
    /// What the row is called: the command's label for RTK rows, the tool otherwise.
    var displayName: String { commandLabel ?? toolName }
    /// Comparable size for sorting: bytes, or about four bytes per RTK token.
    var inputSize: Int { isRTKCommand ? (measuredInputTokens ?? 0) * 4 : inputBytes }
    var outputSize: Int { isRTKCommand ? (measuredOutputTokens ?? 0) * 4 : outputBytes }
    var localTime: String {
        timestamp.formatted(
            .dateTime.month(.abbreviated).day(.twoDigits).hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).second(.twoDigits))
    }
    var input: String { inputBytes.formatted(.byteCount(style: .decimal)) }
    var output: String { outputBytes.formatted(.byteCount(style: .decimal)) }
    /// An RTK hook run: a shell command rewritten to go through RTK. Its sizes are the command's.
    var isHook: Bool { source == "rtk" }
    /// An MCP tool call recorded by a client hook: server in `tool`, tool in `commandCategory`.
    var isToolCall: Bool { source == "mcp" }
    /// The command category worth showing; "other" and an absent category say nothing.
    var categoryLabel: String? {
        guard let category = commandCategory, !category.isEmpty, category != "other" else { return nil }
        return category.replacingOccurrences(of: "_", with: " ")
    }
    /// Share of the output a fold or RTK command removed; nil for hooks and empty input.
    var reduction: Double? {
        if isRTKCommand {
            guard let input = measuredInputTokens, input > 0 else { return nil }
            return 1 - Double(measuredOutputTokens ?? 0) / Double(input)
        }
        guard !isHook, !isToolCall, inputBytes > 0 else { return nil }
        return 1 - Double(outputBytes) / Double(inputBytes)
    }
}

struct EventHistoryView: View {
    @ObservedObject var filter: EventHistoryFilter
    @FocusState private var searchFocused: Bool
    let events: [RecordedEvent]?
    let days: [ActivityDay]
    let total: Int
    let wide: Bool
    /// Width of the whole page, for the table's column choice.
    var width: CGFloat = 0
    /// Whether savings are being recorded, so an empty page doesn't ask for it again.
    var recordingOn = false
    /// Whether this core lists RTK's own commands (0.4.5 and later).
    var hasRTKHistory = true
    /// RTK's commands are missing because reading them failed, not because the core is old.
    var rtkUnread = false
    /// Opens Settings at recording, offered when nothing has been recorded at all.
    var openRecording: (() -> Void)? = nil

    @Environment(\.pageGutter) private var gutter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let events {
                let rows = filter.matching(events)
                SummaryTabs(tabs: kindTabs(events), selection: $filter.kind)
                filterBar(events: events)
                let hidden = filter.hiddenAsZero(events)
                let recorded = events.filter { !$0.isRTKCommand && !$0.isToolCall }.count
                if !rows.isEmpty || recorded != total {
                    let count = Text(
                        resultCount(
                            showing: rows.count, available: events.filter(inKind).count,
                            hidden: hidden, recorded: recorded))
                    // The hint goes first when both don't fit on one line.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            count
                            Spacer(minLength: 8)
                            if !rows.isEmpty { Text("Open a row for its sizes and where the record came from") }
                        }
                        count.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).monospacedDigit()
                }
                if rows.isEmpty {
                    ContentUnavailableView {
                        Label(
                            events.isEmpty
                                ? (total == 0 ? "No recorded events" : "No event details available")
                                : hidden > 0 ? "Nothing saved here" : "No matching events", systemImage: "clock")
                    } description: {
                        if events.isEmpty && total == 0 {
                            Text(
                                recordingOn
                                    ? "Each fold and command appears here after a new session runs one."
                                    : "Turn on recording in Settings to see each fold and command.")
                        } else if hidden > 0 {
                            Text(
                                "\(hidden.usFormatted()) \(hidden == 1 ? "event" : "events") saved no tokens and \(hidden == 1 ? "is" : "are") hidden."
                            )
                        }
                    } actions: {
                        if hidden > 0 { Button("Show events that saved nothing") { filter.hideZero = false } }
                        if filter.isFiltered { Button("Clear filters") { filter.clear() } }
                        if events.isEmpty && total == 0, !recordingOn, let openRecording {
                            Button("Recording settings", action: openRecording)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .modifier(ActivityCard())
                } else {
                    EventHistoryTable(
                        rows: rows, wide: min(width - gutter * 2, KedvioTheme.Metric.contentMax) >= EventHistoryTable.fullWidth,
                        grouped: filter.order == .newest, kind: filter.kind)
                }
            } else {
                ContentUnavailableView("Local event details unavailable", systemImage: "clock")
            }
        }
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The shared content column, so this page lines up with its context line.
        .pageColumn(top: false)  // the page's first row above already clears the focus rings
        .onAppear { searchFocused = true }
    }

    private func resultCount(showing: Int, available: Int, hidden: Int, recorded: Int) -> String {
        let noun =
            switch filter.kind {
            case .all: showing == 1 && available == 1 ? "fold or command" : "folds and commands"
            case .hooks: available == 1 ? "rewrite" : "rewrites"
            case .toolCalls: available == 1 ? "tool call" : "tool calls"
            default: available == 1 ? "event" : "events"
            }
        let count = showing == available ? showing.usFormatted() : "\(showing.usFormatted()) of \(available.usFormatted())"
        var parts = ["Showing \(count) \(noun)"]
        if hidden > 0 { parts.append("\(hidden.usFormatted()) that saved nothing hidden") }
        if recorded != total {
            let periodNoun = total == 1 ? "event" : "events"
            parts.append("\(total.usFormatted()) Kedvio \(periodNoun) in the period report")
        }
        return parts.joined(separator: " · ")
    }

    /// Whether a row belongs to the chosen tab's family, ignoring the other filters.
    private func inKind(_ row: RecordedEvent) -> Bool {
        switch filter.kind {
        case .hooks: row.isHook
        case .toolCalls: row.isToolCall
        default: !row.isHook && !row.isToolCall
        }
    }

    private func filterBar(events: [RecordedEvent]) -> some View {
        // Keep sort at the trailing edge on wide pages. Wrap the controls on narrow pages.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchField.frame(width: 240)
                chips(events)
                Spacer(minLength: 0)
                sortMenu
            }
            .frame(minWidth: 820)
            VStack(alignment: .leading, spacing: 8) {
                searchField.frame(maxWidth: .infinity)
                // Chips wrap onto a second line rather than running off the edge.
                WrappingRow(spacing: 6) {
                    chipItems(events)
                    sortMenu
                }
            }
        }
    }

    /// All, folds, RTK commands and rewrites, counted under every other filter so the tabs
    /// always add up: All is folds plus RTK commands.
    private func kindTabs(_ events: [RecordedEvent]) -> [SummaryTab<EventHistoryFilter.Kind>] {
        // Every event counts in the tab figures, hidden zero-savings rows included, so a tab's
        // reduction matches Compression's; the toggle only hides rows in the table.
        let rows = filter.matching(events, kind: .all, showingZero: true)
        let folds = rows.filter { !$0.isRTKCommand }
        let commands = rows.filter(\.isRTKCommand)
        let hooks = filter.matching(events, kind: .hooks)
        let percent = { (value: Double) in value.formatted(.percent.precision(.fractionLength(1)).locale(KedvioFormat.us)) + " smaller" }
        // Folds that grew an output count against the ones that shrank it, as on Compression.
        let foldSaved = ActivityDay(date: .now, records: folds).estimatedTokens ?? 0
        let input = folds.reduce(0) { $0 + $1.inputBytes }
        let output = folds.reduce(0) { $0 + $1.outputBytes }
        let commandIn = commands.compactMap(\.countedInputTokens).reduce(0, +)
        let commandOut = commands.compactMap(\.countedOutputTokens).reduce(0, +)
        let commandSaved = commands.compactMap(\.savedTokens).reduce(0, +)
        let saved = foldSaved + commandSaved
        let categories = Dictionary(grouping: hooks.compactMap(\.categoryLabel)) { $0 }
            .map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(3)
            .map { "\($0.0) \($0.1.usFormatted())" }.joined(separator: " · ")
        let clients = Set(rows.filter { $0.client != nil }.map(\.clientName)).count
        var commandDetail = rtkUnread ? "Couldn't be read" : "Listed by Kedvio CLI 0.4.5 and later"
        if hasRTKHistory {
            commandDetail =
                commands.isEmpty
                ? "None in this range"
                : (["~\(KedvioFormat.compact(commandSaved)) saved"]
                    + (commandIn > 0 ? [percent(1 - Double(commandOut) / Double(commandIn))] : []))
                    .joined(separator: " · ")
        }
        var tabs: [SummaryTab<EventHistoryFilter.Kind>] = [
            SummaryTab(
                value: .all, label: "Folds and commands", figure: KedvioFormat.compact(rows.count),
                unit: rows.count == 1 ? "event" : "events",
                detail: "~\(KedvioFormat.compact(saved)) tokens saved · \(clients) \(clients == 1 ? "client" : "clients")"),
            SummaryTab(
                value: .folds, label: "Folded outputs", figure: KedvioFormat.compact(folds.count),
                unit: folds.count == 1 ? "fold" : "folds",
                detail: input > 0
                    ? "~\(KedvioFormat.compact(foldSaved)) saved · \(percent(1 - Double(output) / Double(input)))" : "Nothing folded"),
            SummaryTab(
                value: .commands, label: "RTK commands", figure: KedvioFormat.compact(commands.count),
                unit: commands.count == 1 ? "command" : "commands",
                detail: commandDetail),
            SummaryTab(
                value: .hooks, label: "Rewrites", figure: KedvioFormat.compact(hooks.count),
                unit: hooks.count == 1 ? "rewrite" : "rewrites",
                detail: categories.isEmpty ? "Hook routing commands to RTK" : categories),
        ]
        // Only once a client hook has recorded a call: `kedvio metrics tool-calls enable`.
        if events.contains(where: \.isToolCall) {
            let calls = filter.matching(events, kind: .toolCalls)
            let added = calls.reduce(0) { $0 + $1.inputBytes } / 4
            let failed = calls.filter { $0.toolFailed == true }.count
            tabs.append(
                SummaryTab(
                    value: .toolCalls, label: "Tool calls", figure: KedvioFormat.compact(calls.count),
                    unit: calls.count == 1 ? "call" : "calls",
                    detail: calls.isEmpty
                        ? "None in this range"
                        : (["~\(KedvioFormat.compact(added)) tokens added"] + (failed > 0 ? ["\(failed.usFormatted()) failed"] : []))
                            .joined(separator: " · ")))
        }
        return tabs
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            TextField("Search tool, client or time", text: $filter.query)
                .textFieldStyle(.plain).focused($searchFocused)
            if !filter.query.isEmpty {
                Button {
                    filter.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain).foregroundStyle(KedvioTheme.inkTertiary).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: KedvioTheme.Metric.control)
        .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                .strokeBorder(ControlEdge(active: searchFocused ? KedvioTheme.accent : nil), lineWidth: searchFocused ? 1.5 : 1)
        }
    }

    /// Hide or show rows that saved nothing. Tinted while it hides, like a chosen filter.
    private var zeroToggle: some View {
        let applies = filter.kind != .hooks && filter.kind != .toolCalls
        let on = filter.hideZero && applies
        return Button {
            filter.hideZero.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "eye.slash" : "eye").font(KedvioFont.glyphSmall)
                Text("Hide zero savings").lineLimit(1)
            }
            .font(on ? KedvioFont.control.weight(.semibold) : KedvioFont.control)
            .foregroundStyle(on ? KedvioTheme.ink : KedvioTheme.inkSecondary)
            .padding(.horizontal, 10)
            .frame(height: KedvioTheme.Metric.control)
            .modifier(FilterChipSurface(active: on))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!applies)
        .opacity(applies ? 1 : 0.5)
        .help(
            applies
                ? (filter.hideZero
                    ? "On: folds and RTK commands that saved no tokens are hidden, such as cached reads, empty output or commands RTK passed through unchanged. Failed-open folds stay listed. Click to show them. Kedvio remembers your choice."
                    : "Off: every fold and RTK command is listed, including ones that saved nothing. Click to hide those. Kedvio remembers your choice.")
                : "Rewrites and tool calls never save tokens, so this filter doesn't apply on this tab."
        )
        .accessibilityLabel("Hide zero savings")
        .accessibilityValue(filter.hideZero ? "On" : "Off")
        .accessibilityAddTraits(filter.hideZero ? .isSelected : [])
    }

    private func chips(_ events: [RecordedEvent]) -> some View {
        HStack(spacing: 6) { chipItems(events) }.fixedSize()
    }

    @ViewBuilder private func chipItems(_ events: [RecordedEvent]) -> some View {
        FilterMenu(
            title: filter.day.map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? "All days",
            active: filter.day != nil
        ) {
            Button("All days") { filter.day = nil }
            Divider()
            ForEach(days.reversed()) { day in
                Button("\(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(day.events.usFormatted())") {
                    filter.day = day.date
                }
                .disabled(day.events == 0)
            }
        }
        FilterMenu(title: filter.tool ?? "All tools", active: filter.tool != nil) {
            Button("All tools") { filter.tool = nil }
            Divider()
            ForEach(Set(events.map(\.toolName)).sorted(), id: \.self) { name in Button(name) { filter.tool = name } }
        }
        FilterMenu(title: filter.client ?? "All clients", active: filter.client != nil) {
            Button("All clients") { filter.client = nil }
            Divider()
            ForEach(Set(events.map(\.clientName)).sorted(), id: \.self) { name in Button(name) { filter.client = name } }
        }
        zeroToggle
        if filter.isFiltered {
            Button("Clear") { filter.clear() }
                .buttonStyle(.kedvioGhost)
        }
    }

    private var sortMenu: some View {
        FilterMenu(title: filter.order.rawValue, active: false, symbol: "arrow.up.arrow.down") {
            ForEach(EventHistoryFilter.Order.allCases, id: \.self) { order in Button(order.rawValue) { filter.order = order } }
        }
    }
}

/// A capsule menu for one filter dimension; tinted when a value is chosen. Long values truncate
/// in the middle so a tool or client name never pushes the bar wider than 160pt per chip.
private struct FilterMenu<Content: View>: View {
    let title: String
    let active: Bool
    var symbol: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(KedvioFont.glyphSmall) }
                Text(title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(KedvioFont.disclosure).foregroundStyle(KedvioTheme.inkTertiary)
            }
            .font(active ? KedvioFont.control.weight(.semibold) : KedvioFont.control)
            .foregroundStyle(active ? KedvioTheme.ink : KedvioTheme.inkSecondary)
            .padding(.horizontal, 10)
            .frame(height: KedvioTheme.Metric.control)
            .frame(maxWidth: 160)
            .modifier(FilterChipSurface(active: active))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        // Hug the label: a menu button otherwise takes all the width it is offered.
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// The ground of a filter chip, shared by the filter menus and the Folds only toggle: the same 28pt
/// control height and 8pt radius as the search field beside them.
private struct FilterChipSurface: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
        content
            .background(active ? KedvioTheme.accentSoft : KedvioTheme.control, in: shape)
            .overlay { shape.strokeBorder(ControlEdge(active: active ? KedvioTheme.accentLine : nil)) }
    }
}
