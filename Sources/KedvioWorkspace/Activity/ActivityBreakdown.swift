import SwiftUI

/// Clients and Compression pages, built from the period's recorded events.
struct ActivityBreakdown: View {
    let report: ActivityReport
    let page: ActivityPage
    let catalogue: [Tool]
    /// The clients with output folding on, which count as set up even without tools.
    var agentsOn: [Client] = []
    var rtk: DashboardTotals.RTK? = nil
    /// RTK's own commands in this range, when the core lists them.
    var rtkCommands: [RecordedEvent]? = nil
    /// Opens the Optimizer page; the empty Compression page offers it when given.
    var openOptimizer: (() -> Void)? = nil
    let openAllEvents: () -> Void
    let openEvents: (String) -> Void

    var body: some View {
        if let records = report.recordedEvents {
            if records.count != report.eventCount {
                EmptyCard(
                    "Incomplete event details",
                    detail:
                        "The snapshot holds \(records.count.usFormatted()) records but the period report counts \(report.eventCount.usFormatted())."
                ) {
                    Button("Open Events", action: openAllEvents).buttonStyle(.kedvioSecondary)
                }
            } else if page == .clients {
                ClientActivityList(
                    records: records, commands: rtkCommands ?? [], days: report.days, catalogue: catalogue, agentsOn: agentsOn,
                    openEvents: openEvents)
            } else {
                CompressionPage(
                    records: records, rtk: rtk?.status == "available" ? rtk : nil,
                    commands: rtkCommands ?? [], range: report.days.map(\.date),
                    openOptimizer: openOptimizer, openEvents: openEvents)
            }
        } else {
            EmptyCard("Event details unavailable", detail: "This version of the CLI doesn't report events one by one.")
        }
    }
}

/// Compression page: figures for the range, savings by day beside the top sources, then one table
/// of everything that saved tokens in the range, most saved first. Every figure in the table belongs
/// to this range; RTK's all-time total is only a footnote in the strip.
private struct CompressionPage: View {
    let records: [RecordedEvent]
    let rtk: DashboardTotals.RTK?
    /// RTK's own commands in this range; empty when the core can't list them.
    let commands: [RecordedEvent]
    let range: [Date]
    let openOptimizer: (() -> Void)?
    let openEvents: (String) -> Void

    private typealias Breakdown = CompressionBreakdown

    var body: some View {
        let lines = Breakdown.lines(records: records, rtk: rtk, commands: commands, range: range)
        let hooks = Breakdown.hookRuns(records, range: range)
        if lines.isEmpty {
            EmptyCard(
                "No folded output in this range",
                detail: hooks > 0
                    ? "\(hooks.usFormatted()) \(hooks == 1 ? "command was" : "commands were") routed to RTK, but RTK reported no savings for these days."
                    : "Long command output appears here once Kedvio folds it for an agent.",
                ghost: .bars
            ) {
                if let openOptimizer {
                    Button("Open Optimizer", action: openOptimizer).buttonStyle(.kedvioSecondary)
                }
            }
        } else {
            let ranked = Breakdown.ranked(Breakdown.sources(lines: lines, commands: commands, range: range))
            VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                KPIStrip(Breakdown.figures(lines: lines, records: records, rtk: rtk, range: range))
                AdaptivePair {
                    KedvioCard("Savings by day") {
                        Text("Tokens saved")
                    } content: {
                        SourceDayChart(
                            range: range, points: Breakdown.daily(records: records, rtk: rtk, range: range),
                            order: lines.contains { $0.kind == .rtk } ? Self.series : [Breakdown.foldSeries],
                            palette: Self.palette)
                    }
                } trailing: {
                    KedvioCard("Top sources") {
                        Text("Tokens saved")
                    } content: {
                        RankedBars(segments: ranked.segments, order: ranked.order, unit: "token", palette: Self.palette)
                    }
                }
                KedvioCard("Per tool", flush: true) {
                    Text("This range")
                } content: {
                    CompressionTable(
                        lines: lines, hooks: Breakdown.hookCategories(records, range: range),
                        hookRuns: hooks, commands: Breakdown.topCommands(commands, range: range),
                        openEvents: openEvents)
                }
            }
        }
    }

    private static let series = [CompressionBreakdown.foldSeries, CompressionBreakdown.rtkSeries]
    private static let palette = [
        CompressionBreakdown.foldSeries: KedvioTheme.series[0],
        CompressionBreakdown.rtkSeries: KedvioTheme.series[1],
    ]
}

/// Savings by day on Overview's chart, with its bars/lines choice, split by Folding and RTK,
/// with the peak above and a key with each source's total below.
private struct SourceDayChart: View {
    let range: [Date]
    let points: [DayPoint]
    let order: [String]
    let palette: [String: Color]

    @AppStorage("usage.lines") private var lines = false
    @StateObject private var hover = WeekPointer()
    @StateObject private var pin = WeekPointer()

    var body: some View {
        let breakdown = UsageBreakdown(points: points, order: order, palette: palette)
        let peak = range.max { breakdown.total($0) < breakdown.total($1) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(
                    peak.map {
                        "Peak " + $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                            + " · ~" + KedvioFormat.compact(breakdown.total($0)) + " tokens"
                    } ?? " "
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).monospacedDigit()
                Spacer()
                SegmentedChoice(
                    options: [("Bars", false), ("Lines", true)], selection: $lines,
                    symbols: ["chart.bar.fill", "chart.xyaxis.line"]
                )
                .accessibilityLabel("Chart style")
            }
            StackedDailyChart(
                days: range.map { ActivityDay(date: $0, records: []) }, breakdown: breakdown, metric: .tokens,
                selected: $pin.day, hovered: $hover.day, height: 120, focus: hover.series, lines: lines)
            HStack(spacing: 16) {
                ForEach(breakdown.series) { series in
                    HStack(spacing: 5) {
                        Circle().fill(series.color).frame(width: 7, height: 7)
                        Text(series.name).foregroundStyle(KedvioTheme.inkSecondary)
                        Text("~" + KedvioFormat.compact(series.tokens)).fontWeight(.semibold).foregroundStyle(KedvioTheme.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(KedvioFont.caption).monospacedDigit()
        }
    }
}

extension UsageBreakdown {
    /// A breakdown from points already split by series, for charts that aren't Overview's.
    init(points: [DayPoint], order: [String], palette: [String: Color], calendar: Calendar = .current) {
        var values: [Date: [String: Int]] = [:]
        for point in points { values[calendar.startOfDay(for: point.day), default: [:]][point.series, default: 0] += point.value }
        series = order.map { name in
            UsageSeries(
                name: name, color: palette[name] ?? KedvioTheme.bar,
                tokens: points.filter { $0.series == name }.reduce(0) { $0 + $1.value }, events: 0)
        }
        self.values = values
        rtkBySeries = [:]
        rtkByDay = [:]
        unattributedRTK = 0
    }
}

/// The per-tool table: Tool, Runs, Before, After, Reduction (bar and percent), Saved, and Fail-open
/// only when something failed open. Before and After drop below `Layout.table`; compact rows are
/// two lines. RTK's row opens to its top commands in this range.
private struct CompressionTable: View {
    let lines: [CompressionBreakdown.Line]
    let hooks: [(String, Int)]
    let hookRuns: Int
    let commands: (rows: [CompressionBreakdown.Line], more: Int)
    let openEvents: (String) -> Void
    @StateObject private var rtkOpen = Disclosure()
    @Environment(\.pageWidth) private var pageWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Column = BreakdownTable.Column
    private let inset = KedvioTheme.Metric.cardPadding

    private var showsFailOpen: Bool { lines.contains { $0.failedOpen > 0 } }

    var body: some View {
        let layout = BreakdownTable.layout(pageWidth)
        VStack(alignment: .leading, spacing: 0) {
            if layout != .compact {
                header(layout).tableHeader().accessibilityHidden(true)
            }
            ForEach(Array(lines.enumerated()), id: \.element.name) { index, line in
                if index > 0 { divider() }
                if line.kind == .rtk {
                    rtkRows(line, layout: layout)
                } else {
                    TableRow {
                        openEvents(line.name)
                    } content: {
                        row(line, layout: layout, nested: false)
                    }
                    .help("Show \(line.name) events")
                    .accessibilityLabel(line.spoken)
                    .accessibilityHint("Shows events for this tool")
                }
            }
            if hookRuns > 0 { hookFootnote }
        }
        .monospacedDigit()
    }

    private func divider(indent: CGFloat = 0) -> some View {
        // Between rows the rule runs edge to edge, as under the header band; lines inside an
        // open row start at their text.
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
            .padding(.leading, indent > 0 ? inset + indent : 0).accessibilityHidden(true)
    }

    private func header(_ layout: KedvioTheme.Layout.Width) -> some View {
        HStack(spacing: KedvioTheme.Space.xl) {
            Text("Tool").frame(maxWidth: .infinity, alignment: .leading)
            Text("Runs").frame(width: Column.count, alignment: .trailing)
            if layout == .wide {
                Text("In").frame(width: Column.tokens, alignment: .trailing)
                Text("Out").frame(width: Column.tokens, alignment: .trailing)
            }
            Text("Reduction").frame(width: Column.bar + KedvioTheme.Space.m + Column.percent, alignment: .leading)
            Text("Saved").frame(width: Column.tokens, alignment: .trailing)
            if showsFailOpen { Text("Fail-open").frame(width: Column.count, alignment: .trailing) }
        }
        .lineLimit(1)
    }

    @ViewBuilder private func row(
        _ line: CompressionBreakdown.Line, layout: KedvioTheme.Layout.Width, nested: Bool,
        disclosure: Bool? = nil
    ) -> some View {
        if layout == .compact {
            HStack(spacing: KedvioTheme.Space.l) {
                name(
                    line, nested: nested, disclosure: disclosure,
                    detail: "\(line.runs.usFormatted()) \(line.runs == 1 ? "run" : "runs") · "
                        + (line.reduction.map { BreakdownTable.percent($0) + " smaller" } ?? "no reduction measured"))
                saved(line, strong: !nested)
            }
            .lineLimit(1)
            .frame(height: nested ? KedvioTheme.Metric.row : KedvioTheme.Metric.tableRowTall)
        } else {
            HStack(spacing: KedvioTheme.Space.xl) {
                name(line, nested: nested, disclosure: disclosure, detail: nested ? nil : line.subtitle)
                Text(line.runs.usFormatted()).font(KedvioFont.body).foregroundStyle(KedvioTheme.ink)
                    .frame(width: Column.count, alignment: .trailing)
                if layout == .wide {
                    size(line.tokensBefore).frame(width: Column.tokens, alignment: .trailing)
                    size(line.tokensAfter).frame(width: Column.tokens, alignment: .trailing)
                }
                HStack(spacing: KedvioTheme.Space.m) {
                    ShareBar(value: line.reduction ?? 0).frame(width: Column.bar).opacity(line.reduction == nil ? 0 : 1)
                    Text(BreakdownTable.percent(line.reduction)).font(KedvioFont.body)
                        .foregroundStyle(line.reduction == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
                        .frame(width: Column.percent, alignment: .leading)
                }
                saved(line, strong: !nested).frame(width: Column.tokens, alignment: .trailing)
                if showsFailOpen {
                    Text(line.kind == .fold ? line.failedOpen.usFormatted() : "")
                        .font(KedvioFont.body)
                        .foregroundStyle(line.failedOpen > 0 ? KedvioTheme.warning : KedvioTheme.inkTertiary)
                        .frame(width: Column.count, alignment: .trailing)
                }
            }
            .lineLimit(1)
            .frame(height: nested ? KedvioTheme.Metric.row : KedvioTheme.Metric.tableRowTall)
        }
    }

    private func name(_ line: CompressionBreakdown.Line, nested: Bool, disclosure: Bool?, detail: String?) -> some View {
        HStack(spacing: KedvioTheme.Space.m) {
            if nested { Color.clear.frame(width: Column.disclosure) }
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                HStack(spacing: KedvioTheme.Space.xs) {
                    Text(line.name).font(nested ? KedvioFont.body : KedvioFont.bodyMedium)
                        .foregroundStyle(nested ? KedvioTheme.inkSecondary : KedvioTheme.ink)
                        .truncationMode(.middle)
                    // After the name, so every tool's name starts at the same edge.
                    if let disclosure {
                        Image(systemName: "chevron.right").font(KedvioFont.disclosure)
                            .foregroundStyle(KedvioTheme.inkTertiary)
                            .rotationEffect(.degrees(disclosure ? 90 : 0))
                            .frame(width: Column.disclosure)
                            .accessibilityHidden(true)
                    }
                }
                if let detail {
                    Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }

    private func size(_ tokens: Int) -> some View {
        Text("~" + KedvioFormat.compact(tokens))
            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
    }

    private func saved(_ line: CompressionBreakdown.Line, strong: Bool) -> some View {
        Text(line.saved.map { "~" + KedvioFormat.compact($0) } ?? "—")
            .font(strong ? KedvioFont.bodyEmphasis : KedvioFont.body)
            .foregroundStyle(line.saved == nil ? KedvioTheme.inkTertiary : strong ? KedvioTheme.signal : KedvioTheme.inkSecondary)
    }

    /// RTK's row for this range, then its top commands in this range when opened.
    private func rtkRows(_ line: CompressionBreakdown.Line, layout: KedvioTheme.Layout.Width) -> some View {
        let canOpen = !commands.rows.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            TableRow {
                if canOpen {
                    withAnimation(KedvioMotion.animation(.disclosure, reduceMotion: reduceMotion)) { rtkOpen.on.toggle() }
                } else {
                    openEvents("rtk")
                }
            } content: {
                row(line, layout: layout, nested: false, disclosure: canOpen ? rtkOpen.on : nil)
            }
            .help(canOpen ? (rtkOpen.on ? "Hide RTK's top commands" : "Show RTK's top commands") : "Show RTK's commands")
            .accessibilityLabel(line.spoken)
            .accessibilityHint(canOpen ? "Shows or hides RTK's top commands" : "Shows RTK's commands")
            if rtkOpen.on {
                ForEach(commands.rows, id: \.name) { command in
                    divider(indent: Column.disclosure + KedvioTheme.Space.m)
                    TableRow {
                        openEvents("rtk")
                    } content: {
                        row(command, layout: layout, nested: true)
                    }
                    .help("Show RTK's commands")
                    .accessibilityLabel(command.spoken)
                }
                if commands.more > 0 {
                    divider(indent: Column.disclosure + KedvioTheme.Space.m)
                    Button {
                        openEvents("rtk")
                    } label: {
                        Text("\(commands.more.usFormatted()) more \(commands.more == 1 ? "command" : "commands") in Events")
                            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.accent)
                            .padding(.leading, inset + Column.disclosure + KedvioTheme.Space.m)
                            .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// The hook runs that routed commands to RTK, as a line under the table: their savings are
    /// RTK's, counted in its row.
    private var hookFootnote: some View {
        VStack(spacing: 0) {
            divider()
            HStack(spacing: KedvioTheme.Space.s) {
                Text("\(hookRuns.usFormatted()) \(hookRuns == 1 ? "rewrite" : "rewrites") routed commands to RTK")
                    .foregroundStyle(KedvioTheme.inkSecondary)
                if pageWidth >= KedvioTheme.Layout.regular {
                    ForEach(hooks.prefix(3), id: \.0) { TagChip("\($0.0) \($0.1.usFormatted())") }
                }
                Spacer(minLength: KedvioTheme.Space.m)
                if pageWidth >= KedvioTheme.Layout.table {
                    Text("Savings are included in the rtk row").foregroundStyle(KedvioTheme.inkTertiary)
                }
            }
            .font(KedvioFont.caption).lineLimit(1)
            .padding(.horizontal, inset)
            .frame(minHeight: KedvioTheme.Metric.row)
        }
    }
}

private final class Disclosure: ObservableObject {
    @Published var on = false
}

/// Figures behind the Compression page. Everything is limited to the range's days; RTK's
/// all-time totals appear only in the strip's footnote.
enum CompressionBreakdown {
    static let foldSeries = "Output folding"
    static let rtkSeries = "RTK"

    /// One line of the per-tool table.
    struct Line: Equatable {
        enum Kind: Equatable { case fold, rtk, command }
        let name: String
        let kind: Kind
        let runs: Int
        /// Bytes for a fold; RTK's token estimates otherwise.
        let before: Int
        let after: Int
        let saved: Int?
        var failedOpen = 0

        /// Sizes in tokens throughout, as on Events; folds are estimated at 4 bytes a token.
        var tokensBefore: Int { kind == .fold ? before / 4 : before }
        var tokensAfter: Int { kind == .fold ? after / 4 : after }

        /// Share of the output removed, 0…1; nil when nothing went in.
        var reduction: Double? { CompressionBreakdown.reductionPercent(before: before, after: after).map { $0 / 100 } }

        var subtitle: String { kind == .fold ? "Output folding" : "Command filtering" }

        var spoken: String {
            "\(name), \(runs) runs, " + (reduction.map { "\(BreakdownTable.percent($0)) smaller" } ?? "no reduction measured")
                + (saved.map { ", about \(KedvioFormat.compact($0)) tokens saved" } ?? "")
        }
    }

    /// Percent of the input removed, 0…100, never negative; nil (not NaN) when `before` is 0.
    static func reductionPercent(before: Int, after: Int) -> Double? {
        guard before > 0 else { return nil }
        return max(0, (1 - Double(after) / Double(before)) * 100)
    }

    /// Whether `date` falls on one of the range's days. An empty range admits everything.
    static func inRange(_ date: Date, _ range: [Date], calendar: Calendar = .current) -> Bool {
        guard !range.isEmpty else { return true }
        let day = calendar.startOfDay(for: date)
        return range.contains { calendar.startOfDay(for: $0) == day }
    }

    /// The table's lines, most tokens saved first: a line per folding tool, then RTK's line for
    /// this range from its daily ledger, or from its commands in the range when the core has no
    /// ledger days. RTK's all-time totals never enter the table.
    static func lines(
        records: [RecordedEvent], rtk: DashboardTotals.RTK?, commands: [RecordedEvent],
        range: [Date]
    ) -> [Line] {
        let folds = records.filter { $0.source != "rtk" && !$0.isToolCall && inRange($0.timestamp, range) }
        var lines = Dictionary(grouping: folds, by: \.toolName).map { name, events in
            Line(
                name: name, kind: .fold, runs: events.count,
                before: events.reduce(0) { $0 + $1.inputBytes }, after: events.reduce(0) { $0 + $1.outputBytes },
                saved: ActivityDay(date: .now, records: events).estimatedTokens,
                failedOpen: events.filter { $0.failedOpen == true }.count)
        }
        let inRangeCommands = commands.filter { inRange($0.timestamp, range) }
        if let dated = rtk?.ledger(in: range), dated.commands > 0 || dated.saved > 0 {
            // Sizes from the commands that report both, as Events counts them, so the two pages agree.
            let listed = !inRangeCommands.isEmpty
            lines.append(
                Line(
                    name: "rtk", kind: .rtk, runs: dated.commands,
                    before: listed ? inRangeCommands.compactMap(\.countedInputTokens).reduce(0, +) : dated.input,
                    after: listed ? inRangeCommands.compactMap(\.countedOutputTokens).reduce(0, +) : dated.output,
                    saved: dated.saved))
        } else if !inRangeCommands.isEmpty {
            lines.append(
                Line(
                    name: "rtk", kind: .rtk, runs: inRangeCommands.count,
                    before: inRangeCommands.compactMap(\.countedInputTokens).reduce(0, +),
                    after: inRangeCommands.compactMap(\.countedOutputTokens).reduce(0, +),
                    saved: inRangeCommands.compactMap(\.savedTokens).reduce(0, +)))
        }
        return lines.sorted { ($0.saved ?? 0, $1.name) > ($1.saved ?? 0, $0.name) }
    }

    /// RTK's commands in the range grouped by label, most saved first; the top five and how many more.
    static func topCommands(_ commands: [RecordedEvent], range: [Date], limit: Int = 5) -> (rows: [Line], more: Int) {
        let inside = commands.filter { inRange($0.timestamp, range) }
        let grouped: [String: [RecordedEvent]] = Dictionary(grouping: inside, by: \.displayName)
        let lines: [Line] = grouped.map { name, rows in
            let before: Int = rows.compactMap(\.countedInputTokens).reduce(0, +)
            let after: Int = rows.compactMap(\.countedOutputTokens).reduce(0, +)
            let saved: Int = rows.compactMap(\.savedTokens).reduce(0, +)
            return Line(name: name, kind: .command, runs: rows.count, before: before, after: after, saved: saved)
        }
        let ranked = lines.sorted { ($0.saved ?? 0, $1.name) > ($1.saved ?? 0, $0.name) }
        let shown = Array(ranked.prefix(limit))
        return (shown, ranked.count - shown.count)
    }

    /// Hook runs in the range: commands rewritten to go through RTK.
    static func hookRuns(_ records: [RecordedEvent], range: [Date]) -> Int {
        records.filter { $0.isHook && inRange($0.timestamp, range) }.count
    }

    /// Hook runs by command category, most first.
    static func hookCategories(_ records: [RecordedEvent], range: [Date]) -> [(String, Int)] {
        let labels = records.filter { $0.isHook && inRange($0.timestamp, range) }.compactMap(\.categoryLabel)
        return Dictionary(grouping: labels) { $0 }.map { ($0.key, $0.value.count) }
            .sorted { ($1.1, $0.0) < ($0.1, $1.0) }
    }

    /// What saved tokens, for the ranking: folding tools and RTK's commands (or RTK as one source
    /// when it lists no commands).
    static func sources(lines: [Line], commands: [RecordedEvent], range: [Date]) -> [(label: String, series: String, value: Int)] {
        var items: [(label: String, series: String, value: Int)] = lines.compactMap { line in
            guard line.kind == .fold, let saved = line.saved, saved > 0 else { return nil }
            return (line.name, foldSeries, saved)
        }
        let top = topCommands(commands, range: range, limit: .max).rows
        if !top.isEmpty {
            items += top.compactMap { ($0.saved ?? 0) > 0 ? ($0.name, rtkSeries, $0.saved ?? 0) : nil }
        } else if let rtk = lines.first(where: { $0.kind == .rtk }), let saved = rtk.saved, saved > 0 {
            items.append((rtk.name, rtkSeries, saved))
        }
        return items
    }

    /// The top `limit` sources by value; the rest fold into one "Other (n)" row per series, so the
    /// ranking never takes more than `limit + 1` rows.
    static func ranked(_ items: [(label: String, series: String, value: Int)], limit: Int = 5)
        -> (order: [String], segments: [BarSegment])
    {
        let sorted = items.sorted { $0.value != $1.value ? $0.value > $1.value : $0.label < $1.label }
        let kept = Array(sorted.prefix(limit))
        var segments = kept.map { BarSegment(label: $0.label, series: $0.series, value: $0.value) }
        var order = kept.map(\.label)
        let rest = sorted.dropFirst(kept.count)
        if !rest.isEmpty {
            let other = "Other (\(rest.count))"
            for series in [foldSeries, rtkSeries] {
                let sum = rest.filter { $0.series == series }.reduce(0) { $0 + $1.value }
                if sum > 0 { segments.append(BarSegment(label: other, series: series, value: sum)) }
            }
            order.append(other)
        }
        return (order, segments)
    }

    /// Tokens saved on each day of the range: folds from the ledger, RTK from its daily ledger.
    static func daily(
        records: [RecordedEvent], rtk: DashboardTotals.RTK?, range: [Date],
        calendar: Calendar = .current
    ) -> [DayPoint] {
        let folds = records.filter { $0.source != "rtk" && !$0.isToolCall && inRange($0.timestamp, range) }
        var points = Dictionary(grouping: folds) { calendar.startOfDay(for: $0.timestamp) }
            // Estimated the same way as the table's fold lines, so the key's total matches the figures.
            .map { DayPoint(day: $0.key, series: foldSeries, value: ActivityDay(date: $0.key, records: $0.value).estimatedTokens ?? 0) }
        if rtk?.ledger(in: range) != nil, let byDay = rtk?.savedByDay {
            points += range.compactMap { day in
                byDay[calendar.startOfDay(for: day)].map { DayPoint(day: day, series: rtkSeries, value: $0) }
            }
        }
        return points
    }

    /// The strip: tokens saved in the range (RTK's all-time total as its footnote), fold reduction,
    /// folded outputs and, when RTK ran, its commands in the range.
    static func figures(lines: [Line], records: [RecordedEvent], rtk: DashboardTotals.RTK?, range: [Date]) -> [KPICell] {
        let folds = lines.filter { $0.kind == .fold }
        let rtkLine = lines.first { $0.kind == .rtk }
        let saved = lines.compactMap(\.saved).reduce(0, +)
        let input = folds.reduce(0) { $0 + $1.before }
        let output = folds.reduce(0) { $0 + $1.after }
        let reduction = reductionPercent(before: input, after: output)
        let runs = folds.reduce(0) { $0 + $1.runs }
        let foldSaved = folds.compactMap(\.saved).reduce(0, +)
        var cells = [
            KPICell(
                "Tokens saved", value: KedvioFormat.compact(saved),
                note: rtkLine.map { "Folding ~\(KedvioFormat.compact(foldSaved)) · RTK ~\(KedvioFormat.compact($0.saved ?? 0))" }
                    ?? "From folded bytes",
                valueTint: saved > 0 ? KedvioTheme.signal : nil,
                help: "Estimated tokens kept out of the model in this range."),
            // Overview's figure: same label, same one-decimal percent.
            KPICell(
                "Fold reduction",
                value: reduction.map { ($0 / 100).formatted(.percent.precision(.fractionLength(1)).locale(KedvioFormat.us)) },
                note: input > 0 ? "\(KedvioFormat.bytes(input)) in → \(KedvioFormat.bytes(output)) out" : "No folds in this range"),
            KPICell(
                "Folded outputs", value: runs.usFormatted(),
                note: folds.count == 1 ? "1 tool" : "\(folds.count) tools"),
        ]
        if let rtkLine {
            cells.append(
                KPICell(
                    "RTK commands", value: rtkLine.runs.usFormatted(),
                    note: rtkLine.saved.map { "~\(KedvioFormat.compact($0)) tokens saved" }))
        }
        return cells
    }
}
