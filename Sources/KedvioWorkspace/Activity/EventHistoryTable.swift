import SwiftUI

/// The Events table, laid out like a request log: one line per event, a time to the second, the
/// client by icon and name, then figures right-aligned in tabular digits. Each kind tab gets the
/// columns its rows can fill, so no column sits empty.
struct EventHistoryTable: View {
    let rows: [RecordedEvent]
    let wide: Bool
    var grouped = true
    /// The kind tab chosen above the table. RTK rewrites have no output to measure and tool calls
    /// add text rather than save it, so each has columns of its own.
    var kind = EventHistoryFilter.Kind.all
    /// Worked out once for all rows: asking per cell made every row scan every event.
    private let statusColumn: TableColumnWidth

    init(rows: [RecordedEvent], wide: Bool, grouped: Bool = true, kind: EventHistoryFilter.Kind = .all) {
        self.rows = rows
        self.wide = wide
        self.grouped = grouped
        self.kind = kind
        // Wide enough for the longest status on screen: "Failed open" and "No savings" need 96, "Saved" 60.
        statusColumn = TableColumnWidth(
            min: rows.contains { $0.failedOpen == true || ($0.savedTokens ?? 0) <= 0 && ($0.reduction ?? 0) >= 0 } ? 96 : 60)
    }

    @StateObject private var inspection = EventInspection()
    @FocusState private var focusedEvent: RecordedEvent.ID?

    /// Content width from which every column shows; below it rows fold into one Event column.
    static let fullWidth: CGFloat = 980

    // Columns are sized to what they hold. Width left over becomes even gaps between them, so a
    // right-aligned figure never sits far from its neighbour; past a comfortable gap the rest goes
    // to the tool column. The header and every row use the same widths, so labels sit over values.
    private let time = TableColumnWidth(min: 84)
    private let client = TableColumnWidth(min: 112)
    private let name = TableColumnWidth(min: 140)
    private let kindColumn = TableColumnWidth(min: 52)
    private let figure = TableColumnWidth(min: 76, alignment: .trailing)
    private let reductionColumn = TableColumnWidth(min: 92, alignment: .trailing)
    private let durationColumn = TableColumnWidth(min: 76, alignment: .trailing)
    private let routedColumn = TableColumnWidth(min: 76)
    private let second = TableColumnWidth(min: 150)
    private static let minGap: CGFloat = 16
    @StateObject private var measured = TableWidth()

    /// The wide layout's columns, in order, for the chosen tab.
    private var columns: [TableColumnWidth] {
        if showsCalls { return [time, client, name, second, figure, figure, kindColumn] }
        if showsHooks { return [time, client, name, figure, figure, figure, routedColumn] }
        return [time, client, name] + (showsKind ? [kindColumn] : []) + [figure, figure, reductionColumn, figure]
            + (showsDuration ? [durationColumn] : []) + [statusColumn]
    }

    private var spare: CGFloat {
        let cols = columns
        return max(0, measured.width - inset * 2 - cols.reduce(0) { $0 + $1.min } - Self.minGap * CGFloat(cols.count - 1))
    }

    /// The gap between columns: the minimum plus an even share of the spare width, so the first
    /// column starts at the left edge, the last ends at the right and no gap is wider than another.
    private var spacing: CGFloat {
        (Self.minGap + spare / CGFloat(columns.count - 1)).rounded(.down)
    }

    /// A column's width: what it holds. ponytail: all spare width goes to the gaps.
    private func width(_ column: TableColumnWidth) -> CGFloat { column.min }

    private let inset: CGFloat = 16
    private let rowHeight: CGFloat = 36
    private let narrowRowHeight: CGFloat = 44
    private let dayHeight: CGFloat = 32

    private var showsSizes: Bool { kind != .hooks && kind != .toolCalls }
    private var showsCalls: Bool { kind == .toolCalls }
    private var showsHooks: Bool { kind == .hooks }
    /// Kind only where folds and RTK commands mix; duration only where RTK commands appear (folds have none).
    private var showsKind: Bool { kind == .all }
    private var showsDuration: Bool { kind != .folds }

    private var sections: [(day: Date, events: [RecordedEvent])] {
        guard grouped else { return [(Date.distantPast, rows)] }
        let calendar = Calendar.current
        var order: [Date] = []
        var buckets: [Date: [RecordedEvent]] = [:]
        for event in rows {
            let day = calendar.startOfDay(for: event.timestamp)
            if buckets[day] == nil { order.append(day) }
            buckets[day, default: []].append(event)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    /// The list's height, added up rather than measured: measuring a lazy list feeds back into its
    /// own layout, and every row has the same height.
    private func contentHeight(_ sections: [(day: Date, events: [RecordedEvent])]) -> CGFloat {
        let rule = CGFloat(rows.count - sections.count)
        return CGFloat(rows.count) * (wide ? rowHeight : narrowRowHeight) + rule + (grouped ? CGFloat(sections.count) * dayHeight : 0)
    }

    var body: some View {
        let sections = sections
        VStack(spacing: 0) {
            header
                .tableHeader()
                .environment(\.rowInset, inset)
                .accessibilityHidden(true)
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections, id: \.day) { section in
                        Section {
                            ForEach(section.events) { event in
                                // One view per event: a second, conditional one makes the lazy list
                                // build every row to count them.
                                VStack(spacing: 0) {
                                    TableRow {
                                        inspection.event = event
                                    } content: {
                                        eventRow(event)
                                    }
                                    .focused($focusedEvent, equals: event.id)
                                    .accessibilityLabel(rowLabel(event))
                                    .accessibilityHint("Shows event details")
                                    if event.id != section.events.last?.id {
                                        Rectangle().fill(KedvioTheme.hairline).frame(height: 1)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                        } header: {
                            if grouped { dayHeader(section.day, section.events) }
                        }
                    }
                }
            }
            // The card hugs its rows and only scrolls once they outgrow the page.
            .frame(maxHeight: contentHeight(sections))
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityLabel("Recorded events")
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { measured.width = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in measured.width = width }
            }
        }
        .modifier(WorkspaceSurface())
        .clipShape(RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
        .sheet(item: $inspection.event) { EventRecordDetails(event: $0).kedvioSheet() }
    }

    @ViewBuilder private var header: some View {
        HStack(spacing: spacing) {
            if wide {
                column("Time").cell(time, width(time))
                column("Client").cell(client, width(client))
                if showsCalls {
                    column("Server").cell(name, width(name))
                    column("Tool").cell(second, width(second))
                    column("Response").cell(figure, width(figure))
                    column("Duration").cell(figure, width(figure))
                    column("Status").cell(kindColumn, width(kindColumn))
                } else if showsHooks {
                    column("Command").cell(name, width(name))
                    column("Before").cell(figure, width(figure))
                    column("After").cell(figure, width(figure))
                    column("Added").cell(figure, width(figure))
                    column("Routed to").cell(routedColumn, width(routedColumn))
                } else {
                    column(kind == .commands ? "Command" : "Tool").cell(name, width(name))
                    if showsKind { column("Kind").cell(kindColumn, width(kindColumn)) }
                    column("In").cell(figure, width(figure))
                        .help("Tokens. RTK's own count for its commands; about 4 bytes per token for a fold.")
                    column("Out").cell(figure, width(figure))
                    column("Reduction").cell(reductionColumn, width(reductionColumn))
                    column("Saved").cell(figure, width(figure))
                    if showsDuration { column("Duration").cell(durationColumn, width(durationColumn)) }
                    column("Status").cell(statusColumn, width(statusColumn))
                }
            } else {
                column("Event").frame(maxWidth: .infinity, alignment: .leading)
                if showsSizes { column("Saved").frame(width: 72, alignment: .trailing) }
                if showsCalls { column("Response").frame(width: 72, alignment: .trailing) }
            }
        }
    }

    private func column(_ title: String) -> some View {
        Text(title).lineLimit(1)
    }

    /// A slim band per day: the date, its count split by kind and what its rows saved.
    private func dayHeader(_ day: Date, _ events: [RecordedEvent]) -> some View {
        let saved = events.compactMap(\.savedTokens).reduce(0, +)
        let commands = events.filter(\.isRTKCommand).count
        let hooks = events.filter(\.isHook).count
        let calls = events.filter(\.isToolCall).count
        let folds = events.count - commands - hooks - calls
        let title =
            Calendar.current.isDateInToday(day)
            ? "Today"
            : Calendar.current.isDateInYesterday(day)
                ? "Yesterday"
                : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        var facts = ["\(events.count.usFormatted()) \(events.count == 1 ? "event" : "events")"]
        let kinds = [
            (folds, "fold", "folds"), (commands, "RTK command", "RTK commands"), (hooks, "rewrite", "rewrites"),
            (calls, "tool call", "tool calls"),
        ]
        .filter { $0.0 > 0 }
        if kinds.count > 1 || (kinds.count == 1 && kinds[0].1 != "fold") {
            facts = kinds.map { "\($0.0.usFormatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
        }
        let label = HStack(spacing: 8) {
            Text(title).fontWeight(.medium).foregroundStyle(KedvioTheme.inkSecondary)
            Text(facts.joined(separator: " · ")).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        }
        return HStack(spacing: spacing) {
            if wide && !showsCalls {
                // A subtotal row: the day where the text columns are, its totals under their own columns.
                let lead = [time, client, name] + (showsKind ? [kindColumn] : [])
                label.frame(width: lead.reduce(0) { $0 + width($1) } + spacing * CGFloat(lead.count - 1), alignment: .leading)
                if showsHooks {
                    let before = events.map(\.inputBytes).reduce(0, +)
                    let after = events.map(\.outputBytes).reduce(0, +)
                    Text(Self.byteCount(before)).cell(figure, width(figure))
                    Text(Self.byteCount(after)).cell(figure, width(figure))
                    Text("+" + Self.byteCount(max(0, after - before))).foregroundStyle(KedvioTheme.inkTertiary).cell(figure, width(figure))
                } else {
                    let counts = events.filter { !$0.rtkExcluded }.compactMap(\.tokenCounts)
                    let estimated = counts.contains(where: \.estimated)
                    let input = counts.map(\.input).reduce(0, +)
                    let output = counts.map(\.output).reduce(0, +)
                    Text(counts.isEmpty ? "–" : RecordedEvent.tokens(input, estimated)).cell(figure, width(figure))
                    Text(counts.isEmpty ? "–" : RecordedEvent.tokens(output, estimated)).cell(figure, width(figure))
                    Text(input > 0 ? "\(Int((Double(input - output) / Double(input) * 100).rounded()))%" : "")
                        .cell(reductionColumn, width(reductionColumn))
                    Text(saved > 0 ? "~" + KedvioFormat.compact(saved) + " tok" : "–")
                        .foregroundStyle(saved > 0 ? KedvioTheme.signal : KedvioTheme.inkFaint)
                        .cell(figure, width(figure))
                }
                Spacer(minLength: 0)
            } else {
                label
                Spacer()
                if saved > 0 {
                    Text("~\(KedvioFormat.compact(saved)) saved").font(KedvioFont.footnote).foregroundStyle(KedvioTheme.signal)
                }
            }
        }
        .font(KedvioFont.body)
        .foregroundStyle(KedvioTheme.inkSecondary)
        .lineLimit(1)
        .monospacedDigit()
        .padding(.horizontal, inset)
        .frame(height: dayHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(KedvioTheme.surface))
        .overlay(alignment: .bottom) { Rectangle().fill(KedvioTheme.hairline).frame(height: 1) }
    }

    @ViewBuilder private func eventRow(_ event: RecordedEvent) -> some View {
        HStack(spacing: spacing) {
            if wide {
                Text(event.timestamp.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).second(.twoDigits)))
                    .foregroundStyle(KedvioTheme.inkTertiary)
                    .lineLimit(1)
                    .cell(time, width(time))
                    .help(event.timestamp.formatted(.dateTime.weekday(.wide).day().month().hour().minute().second()))
                clientCell(event).cell(client, width(client))
                if showsCalls {
                    Text(event.toolName).fontWeight(.medium).foregroundStyle(KedvioTheme.ink)
                        .lineLimit(1).truncationMode(.middle)
                        .cell(name, width(name))
                    Text(event.commandCategory ?? "–").font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                        .cell(second, width(second))
                    responseCell(event).cell(figure, width(figure))
                    Text(event.durationMs.map(Self.duration) ?? "–")
                        .foregroundStyle(KedvioTheme.inkSecondary).lineLimit(1)
                        .cell(figure, width(figure))
                    CallStatus(failed: event.toolFailed == true).cell(kindColumn, width(kindColumn))
                } else if showsHooks {
                    Text(event.categoryLabel ?? "Shell command")
                        .foregroundStyle(event.categoryLabel == nil ? KedvioTheme.inkSecondary : KedvioTheme.ink)
                        .lineLimit(1)
                        .cell(name, width(name))
                    Text(Self.byteCount(event.inputBytes)).lineLimit(1).cell(figure, width(figure))
                    Text(Self.byteCount(event.outputBytes)).lineLimit(1).cell(figure, width(figure))
                    Text(
                        event.outputBytes >= event.inputBytes
                            ? "+" + Self.byteCount(event.outputBytes - event.inputBytes)
                            : "−" + Self.byteCount(event.inputBytes - event.outputBytes)
                    )
                    .foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                    .cell(figure, width(figure))
                    KindBadge(event: event, showsException: false, asRoute: true).cell(routedColumn, width(routedColumn))
                } else {
                    toolCell(event).cell(name, width(name))
                    if showsKind { KindBadge(event: event, showsException: false).cell(kindColumn, width(kindColumn)) }
                    let sizes = event.tokenSizes
                    figureText(sizes?.input).cell(figure, width(figure))
                    figureText(sizes?.output).cell(figure, width(figure))
                    ReductionCell(reduction: event.reduction).cell(reductionColumn, width(reductionColumn))
                    savedCell(event).cell(figure, width(figure))
                    if showsDuration {
                        let ms = event.durationMs.flatMap { $0 > 0 ? $0 : nil }
                        Text(ms.map(Self.duration) ?? "–")
                            .foregroundStyle(ms == nil ? KedvioTheme.inkFaint : KedvioTheme.inkSecondary)
                            .lineLimit(1)
                            .cell(durationColumn, width(durationColumn))
                    }
                    SavingStatus(event: event).cell(statusColumn, width(statusColumn))
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(showsHooks ? (event.categoryLabel ?? "Shell command") : event.displayName)
                        .fontWeight(.medium).foregroundStyle(KedvioTheme.ink)
                        .lineLimit(1).truncationMode(.middle)
                    Text(
                        "\(event.clientName) · \(event.timestamp.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits)))"
                    )
                    .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsSizes { savedCell(event).frame(width: 72, alignment: .trailing) }
                if showsCalls { responseCell(event).frame(width: 72, alignment: .trailing) }
            }
        }
        .font(KedvioFont.body)
        .monospacedDigit()
        .padding(.horizontal, inset)
        .frame(height: wide ? rowHeight : narrowRowHeight)
        .contentShape(Rectangle())
    }

    /// The client's icon and name; RTK commands no rewrite lines up with say "Unknown".
    private func clientCell(_ event: RecordedEvent) -> some View {
        let unknown = event.isRTKCommand && event.client == nil
        return HStack(spacing: 7) {
            if unknown {
                Image(systemName: "questionmark").font(KedvioFont.disclosure).foregroundStyle(KedvioTheme.inkTertiary)
                    .frame(width: 16, height: 16)
                    .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                ClientIcon(name: event.clientName, size: 16)
            }
            Text(event.clientName).foregroundStyle(unknown ? KedvioTheme.inkTertiary : KedvioTheme.ink)
                .lineLimit(1).truncationMode(.tail)
        }
        .help(
            unknown
                ? "Client unknown. RTK's history doesn't say which app ran this, and no Claude Code rewrite lines up with it. Usually Codex running an approved command outside its sandbox, or rtk run from a terminal."
                : event.clientName)
    }

    /// The tool or command, with its category after it in grey when it adds something.
    private func toolCell(_ event: RecordedEvent) -> some View {
        HStack(spacing: 6) {
            // The name keeps its room; the grey category gives way first.
            Text(event.displayName).foregroundStyle(KedvioTheme.ink)
                .lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let category = event.categoryLabel,
                event.isRTKCommand && !(event.commandLabel ?? "").hasPrefix(category)
            {
                Text(category).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
            }
        }
    }

    /// A figure in the table's ink, or a faint dash when there is none.
    private func figureText(_ value: String?) -> some View {
        Text(value ?? "–").foregroundStyle(value == nil ? KedvioTheme.inkFaint : KedvioTheme.ink).lineLimit(1)
    }

    /// "184 B", "2.1 kB".
    static func byteCount(_ bytes: Int) -> String {
        bytes < 1000 ? "\(bytes) B" : KedvioFormat.bytes(bytes)
    }

    /// "350 ms", "9.3 s", "2m 38s".
    static func duration(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        if ms < 60_000 {
            return (Double(ms) / 1000).formatted(.number.precision(.fractionLength(ms < 10_000 ? 1 : 0)).locale(KedvioFormat.us)) + " s"
        }
        let seconds = ms / 1000
        return "\(seconds / 60)m \(seconds % 60)s"
    }

    /// What a tool call's response added: about four bytes per token.
    private func responseCell(_ event: RecordedEvent) -> some View {
        Text(event.inputBytes > 0 ? "~" + KedvioFormat.compact(event.inputBytes / 4) + " tok" : "–")
            .foregroundStyle(event.inputBytes > 0 ? KedvioTheme.ink : KedvioTheme.inkTertiary)
            .lineLimit(1)
            .help(event.inputBytes > 0 ? KedvioFormat.bytes(event.inputBytes) + " of text" : "")
    }

    /// Saved tokens in the signal colour, as a ledger's money column; a dash for nothing saved.
    private func savedCell(_ event: RecordedEvent) -> some View {
        let saved = event.savedTokens ?? 0
        return Text(event.savedTokens == nil ? "" : saved == 0 ? "–" : "~" + KedvioFormat.compact(saved) + " tok")
            .foregroundStyle(saved == 0 ? KedvioTheme.inkTertiary : KedvioTheme.signal)
            .lineLimit(1)
    }

    private func rowLabel(_ event: RecordedEvent) -> String {
        var parts = [event.displayName, event.clientName, event.localTime]
        if event.isRTKCommand {
            parts.append("RTK command")
            if let input = event.measuredInputTokens, let output = event.measuredOutputTokens {
                parts += ["input \(input.usFormatted()) tokens", "output \(output.usFormatted()) tokens"]
            }
            if let saved = event.savedTokens { parts.append("about \(saved.usFormatted()) tokens saved") }
        } else if event.isHook {
            parts.append("RTK command rewrite" + (event.categoryLabel.map { ", \($0)" } ?? ""))
        } else if event.isToolCall {
            parts.append("MCP tool call" + (event.commandCategory.map { " \($0)" } ?? ""))
            if event.inputBytes > 0 { parts.append("response about \((event.inputBytes / 4).usFormatted()) tokens") }
            if let ms = event.durationMs { parts.append("took \(Self.duration(ms))") }
            if event.toolFailed == true { parts.append("failed") }
        } else {
            parts += ["input \(KedvioFormat.bytes(event.inputBytes))", "output \(KedvioFormat.bytes(event.outputBytes))"]
            if let saved = event.savedTokens { parts.append("about \(saved.usFormatted()) tokens saved") }
        }
        return parts.joined(separator: ", ")
    }
}

/// A fold's reduction: a short bar and the percentage. Green when the fold removed at least half,
/// plain below that, the warning colour when the output grew; blank when there is nothing to measure.
struct ReductionCell: View {
    let reduction: Double?

    var body: some View {
        if let reduction {
            let tint = reduction < 0 ? KedvioTheme.warning : KedvioTheme.ink
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    MeterTrack()
                    Capsule().fill(reduction < 0 ? KedvioTheme.warning : KedvioTheme.signal.opacity(0.85))
                        .frame(width: 32 * min(max(abs(reduction), 0.04), 1))
                }
                .frame(width: 32, height: 4)
                .accessibilityHidden(true)
                Text(label(reduction))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .frame(minWidth: 36, alignment: .trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                reduction <= -1
                    ? "Grew \(label(reduction).dropLast()) times"
                    : (reduction < 0 ? "Grew " : "Reduced ")
                        + abs(reduction).formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us)))
        } else {
            // Nothing to compare (no input): a placeholder keeps the column's width in the row.
            Text("–").foregroundStyle(KedvioTheme.inkFaint)
                .accessibilityLabel("No reduction")
        }
    }

    /// A percentage, or for output at least twice the input the growth factor ("14×"), which
    /// stays short where "-1,300%" would wrap.
    private func label(_ reduction: Double) -> String {
        guard reduction <= -1 else {
            return reduction.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))
        }
        return (1 - reduction).formatted(.number.precision(.fractionLength(0...1)).locale(KedvioFormat.us)) + "×"
    }
}

/// What a row records, as a small badge: Fold, RTK, Rewrite or Tool call. Exceptions (failed
/// open, a failed call, output that grew) take the warning tint and say so instead.
struct KindBadge: View {
    let event: RecordedEvent
    /// Off in the table, where the Status column already says when a row went wrong.
    var showsException = true
    /// On a rewrite row, shows where the command went (RTK) instead of the row's own kind.
    var asRoute = false

    private var exception: String? {
        guard showsException else { return nil }
        if event.failedOpen == true { return "Failed open" }
        if event.isToolCall, event.toolFailed == true { return "Failed" }
        if let reduction = event.reduction, reduction < 0 { return "Grew" }
        return nil
    }

    private var kind: String {
        asRoute
            ? "RTK"
            : event.isHook || event.source == "rtk" ? "Rewrite" : event.isRTKCommand ? "RTK" : event.isToolCall ? "Tool call" : "Fold"
    }

    /// The kind's own hue: savings in the signal green, RTK's commands in the input blue, tool
    /// calls in the accent, rewrites (bookkeeping, not savings) neutral.
    private var tint: Color? {
        if exception != nil { return KedvioTheme.warning }
        if asRoute { return KedvioTheme.dataInput }
        if event.isHook || event.source == "rtk" { return nil }
        if event.isRTKCommand { return KedvioTheme.dataInput }
        if event.isToolCall { return KedvioTheme.accent }
        return KedvioTheme.signal
    }

    var body: some View {
        let warning = exception != nil
        HStack(spacing: 4) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : event.symbol)
                .font(KedvioFont.disclosure)
            Text(exception ?? kind)
        }
        .font(KedvioFont.badge)
        .foregroundStyle(tint ?? KedvioTheme.inkSecondary)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(
            (tint ?? KedvioTheme.inkTertiary).opacity(tint == nil ? 0.08 : 0.12),
            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder((tint ?? KedvioTheme.inkTertiary).opacity(tint == nil ? 0.25 : 0.35))
        }
        .help(warning ? "\(kind): \(exception ?? "")" : "")
        .accessibilityElement(children: .combine)
    }
}

/// What a fold or RTK command came to, as a dot and a word: Saved, No savings, Not counted, or a problem.
struct SavingStatus: View {
    let event: RecordedEvent

    private var state: (word: String, dot: Color, alert: Bool) {
        if event.failedOpen == true { return ("Failed open", KedvioTheme.warning, true) }
        if let reduction = event.reduction, reduction < 0 { return ("Grew", KedvioTheme.warning, true) }
        if event.rtkExcluded { return ("Not counted", KedvioTheme.inkFaint, false) }
        if (event.savedTokens ?? 0) > 0 { return ("Saved", KedvioTheme.signal, false) }
        return ("No savings", KedvioTheme.inkFaint, false)
    }

    var body: some View {
        let state = state
        HStack(spacing: 6) {
            Circle().fill(state.dot).frame(width: 6, height: 6)
            Text(state.word).foregroundStyle(state.alert ? KedvioTheme.warning : KedvioTheme.inkSecondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A tool call's outcome as a dot and a word, the way a request log shows status.
struct CallStatus: View {
    let failed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(failed ? KedvioTheme.warning : KedvioTheme.signal).frame(width: 6, height: 6)
            Text(failed ? "Failed" : "Completed")
                .foregroundStyle(failed ? KedvioTheme.warning : KedvioTheme.inkSecondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

extension RecordedEvent {
    /// In and out in tokens: RTK's own count for its commands, about 4 bytes per token (marked "~")
    /// for a fold; nil for rewrites and tool calls, which have no output to compare.
    var tokenSizes: (input: String, output: String)? {
        tokenCounts.map { (Self.tokens($0.input, $0.estimated), Self.tokens($0.output, $0.estimated)) }
    }

    /// The numbers behind `tokenSizes`; `estimated` when they come from bytes.
    var tokenCounts: (input: Int, output: Int, estimated: Bool)? {
        if isRTKCommand {
            guard let input = measuredInputTokens, let output = measuredOutputTokens else { return nil }
            return (input, output, false)
        }
        if isHook || isToolCall { return nil }
        return (inputBytes / 4, outputBytes / 4, true)
    }

    static func tokens(_ count: Int, _ estimated: Bool) -> String {
        (estimated ? "~" : "") + KedvioFormat.compact(count) + " tok"
    }

    /// Row symbol: a terminal for RTK rows, a plug-in piece for tool calls, a fold otherwise.
    var symbol: String {
        isHook || isRTKCommand ? "terminal" : isToolCall ? "puzzlepiece.extension" : "arrow.down.right.and.arrow.up.left"
    }

    /// Sizes that go into a total; none for a command RTK leaves out of its own.
    var countedInputTokens: Int? { rtkExcluded ? nil : measuredInputTokens }
    var countedOutputTokens: Int? { rtkExcluded ? nil : measuredOutputTokens }

    /// Estimated tokens kept out of the model: RTK's estimate for its commands, bytes ÷ 4 for a
    /// fold; none for hook runs.
    var savedTokens: Int? {
        if isRTKCommand { return rtkExcluded ? nil : rtkSavedTokens }
        guard source != "rtk", !isToolCall, inputBytes > outputBytes else { return nil }
        return (inputBytes - outputBytes) / 4
    }
}

private final class EventInspection: ObservableObject {
    @Published var event: RecordedEvent?
}

private struct EventRecordDetails: View {
    let event: RecordedEvent
    @Environment(\.dismiss) private var dismiss

    private var ratio: Double? { event.reduction }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: event.symbol)
                    .font(KedvioFont.glyphLarge)
                    .foregroundStyle(
                        event.isRTKCommand || event.isHook
                            ? KedvioTheme.dataInput
                            : event.isToolCall ? KedvioTheme.accent : KedvioTheme.signal
                    )
                    .frame(width: 36, height: 36)
                    .background(
                        KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.displayName).font(KedvioFont.sheetTitle).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    Text("\(event.clientName) · \(event.timestamp.formatted(date: .abbreviated, time: .standard))")
                        .foregroundStyle(KedvioTheme.inkSecondary)
                }
            }
            if let ratio {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(ratio.formatted(.percent.precision(.fractionLength(1)).locale(KedvioFormat.us)))
                            .font(KedvioFont.metric)
                        Text(ratio >= 0 ? "smaller than the original" : "larger than the original")
                            .foregroundStyle(KedvioTheme.inkSecondary)
                    }
                    // Same hues as the table's reduction bar: green when it shrank, the warning colour when it grew.
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            MeterTrack()
                            Capsule().fill(ratio < 0 ? KedvioTheme.warning : KedvioTheme.signal.opacity(0.85))
                                .frame(width: proxy.size.width * min(max(abs(ratio), 0.02), 1))
                        }
                    }
                    .frame(height: 6)
                }
                .modifier(ActivityCard(inset: 14))
            }
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                if event.isRTKCommand { rtkDetails } else if event.isToolCall { toolCallDetails } else { ledgerDetails }
            }
            .modifier(ActivityCard(inset: 14))
            Text(note)
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            Button("Done") { dismiss() }
                .buttonStyle(.kedvioPrimary)
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(22)
        .frame(width: 440)
    }

    private var note: String {
        if event.rtkExcluded {
            return "RTK leaves outputs this large out of its totals, because clients cut them short anyway. Kedvio doesn't count it either."
        }
        if event.isRTKCommand {
            return "From RTK's own command history, read-only. Token figures are RTK's estimates; arguments and paths are never read."
        }
        if event.isToolCall {
            return
                "Recorded by Kedvio's hook in the client after the call finished: the server, the tool, the size of the text the response added, the duration and whether it failed. Arguments and response content are never stored."
        }
        return event.isHook
            ? "RTK hook runs route a shell command through RTK; the sizes are the command's text. RTK records its savings in its own history, listed under RTK commands. Read from Kedvio's local metrics ledger; no command text is kept."
            : "Read from Kedvio's local metrics ledger: sizes and timing only, never the output itself."
    }

    @ViewBuilder private var rtkDetails: some View {
        detail("Kind", "Command filtered by RTK")
        if let category = event.categoryLabel { detail("Category", category) }
        if let input = event.measuredInputTokens { detail("Input", "\(Self.tokens(input))") }
        if let output = event.measuredOutputTokens { detail("Output", "\(Self.tokens(output))") }
        if let saved = event.savedTokens { detail("Saved", "~\(Self.tokens(saved))", tint: KedvioTheme.signal) }
        if let ms = event.durationMs, ms > 0 { detail("Ran for", EventHistoryTable.duration(ms)) }
        if event.client == "codex" { detail("Client", "Codex (Kedvio's private RTK database)") }
    }

    @ViewBuilder private var toolCallDetails: some View {
        detail("Kind", "MCP tool call")
        detail("Server", event.toolName)
        if let tool = event.commandCategory { detail("Tool", tool) }
        detail("Response", event.inputBytes > 0 ? "~\(Self.tokens((event.inputBytes / 4))) · \(byteDetail(event.inputBytes))" : "No text")
        if let ms = event.durationMs { detail("Took", EventHistoryTable.duration(ms)) }
        detail("Result", event.toolFailed == true ? "Failed" : "Completed")
    }

    @ViewBuilder private var ledgerDetails: some View {
        detail("Kind", event.isHook ? "Command rewrite by RTK" : "Output fold")
        detail("Source", Self.sourceName(event.source))
        if let category = event.categoryLabel { detail("Category", category) }
        detail(
            event.isHook ? "Command" : "Input",
            (event.isHook ? "" : "~\(Self.tokens((event.inputBytes / 4))) · ") + byteDetail(event.inputBytes))
        detail(
            event.isHook ? "Rewritten" : "Output",
            (event.isHook ? "" : "~\(Self.tokens((event.outputBytes / 4))) · ") + byteDetail(event.outputBytes))
        if let saved = event.savedTokens { detail("Saved", "~\(Self.tokens(saved)) (bytes ÷ 4)", tint: KedvioTheme.signal) }
        if let tokens = event.measuredInputTokens { detail("Measured input", Self.tokens(tokens)) }
        if let tokens = event.measuredOutputTokens { detail("Measured output", Self.tokens(tokens)) }
        if event.failedOpen == true { detail("Fail-open", "Original output passed through unchanged") }
    }

    static func tokens(_ n: Int) -> String { "\(n.usFormatted()) \(n == 1 ? "token" : "tokens")" }

    /// The ledger's source id in words; unknown ids pass through as they are.
    static func sourceName(_ source: String) -> String {
        switch source {
        case "rtk": "RTK hook"
        case "optimizer": "Kedvio output folding"
        case "outline": "Kedvio Outline"
        case "mcp": "Kedvio MCP hook"
        default: source.prefix(1).uppercased() + source.dropFirst()
        }
    }

    /// "4.2 kB · 4,213 bytes" above 1 KB; the exact count alone below it, where both would read the same.
    private func byteDetail(_ bytes: Int) -> String {
        bytes < 1000 ? "\(bytes.usFormatted()) bytes" : "\(KedvioFormat.bytes(bytes)) · \(bytes.usFormatted()) bytes"
    }

    private func detail(_ label: String, _ value: String, tint: Color = KedvioTheme.ink) -> some View {
        GridRow {
            Text(label).foregroundStyle(KedvioTheme.inkSecondary)
            Text(value).foregroundStyle(tint).monospacedDigit().textSelection(.enabled)
        }
    }
}

/// A table column's width: what its content needs and a cap. Past the minimums HStack shares the
/// slack out, so on a wide window every column breathes and only the uncapped name column grows
/// without limit, instead of one column swallowing all the room.
struct TableColumnWidth {
    let min: CGFloat
    var alignment: Alignment = .leading
}

/// The table's measured width, which every column's share is worked out from.
final class TableWidth: ObservableObject {
    @Published var width: CGFloat = 0
}

extension View {
    func cell(_ column: TableColumnWidth, _ width: CGFloat) -> some View {
        frame(width: width, alignment: column.alignment)
    }
}
