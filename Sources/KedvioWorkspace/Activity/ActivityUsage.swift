import SwiftUI

// The Overview's usage views: a stacked daily chart split by tool or client
// with a legend list beside it, an hour-of-week heatmap and a calendar of daily savings.

/// The measure the Overview chart draws.
enum UsageMetric: String, CaseIterable {
    case tokens = "Tokens saved"
    case events = "Events"
}

/// How the Overview chart's columns are divided.
enum UsageSplit: String, CaseIterable {
    case tool = "Tool"
    case client = "Client"
}

/// One entity in the split chart: its colour and period totals.
struct UsageSeries: Identifiable {
    let name: String
    let color: Color
    let tokens: Int
    let events: Int
    /// Bytes measured before and after folding, over this series' fold events.
    var inputBytes = 0
    var outputBytes = 0
    var id: String { name }

    /// How much smaller its folded output was; nil without byte measurements.
    var reduction: Double? { inputBytes > 0 ? 1 - Double(outputBytes) / Double(inputBytes) : nil }
}

/// Per-day values for each series. Colours follow the entity, not its rank: series are ordered by
/// identity (client order, then known tools, then name), so a filter never repaints a survivor.
/// Past four entities the first three stay named and the rest fold into "Other".
struct UsageBreakdown {
    let series: [UsageSeries]
    /// Day → series name → value in the chosen metric.
    let values: [Date: [String: Int]]
    /// RTK's own daily estimate folded into each series, by series name. Hook events carry no
    /// savings, so a tool split puts it all on rtk; a client split shares each day's estimate by
    /// that day's RTK rewrites per client.
    let rtkBySeries: [String: Int]
    /// The same estimate by day, as far as it was placed in a series.
    let rtkByDay: [Date: Int]
    /// RTK's estimate on days with no rewrite to say which client it came from.
    let unattributedRTK: Int

    static let otherName = "Other"
    static let rtkName = "rtk"

    /// `rtkSaved` is RTK's estimate by day; hook events carry no savings, so it fills the rtk
    /// series in a tokens-by-tool chart. Only days in `range` count.
    init(
        events: [RecordedEvent], metric: UsageMetric, split: UsageSplit,
        rtkSaved: [Date: Int] = [:], range: [Date] = [], commands: [RecordedEvent] = []
    ) {
        let calendar = Calendar.current
        let key: (RecordedEvent) -> String = split == .tool ? { $0.toolName } : { $0.clientName }
        let grouped = Dictionary(grouping: events, by: key)
        let inRange = Set(range)
        let rtkDays = rtkSaved.filter { inRange.contains($0.key) && $0.value > 0 }
        // Raw series name → day → RTK estimate placed there.
        var placed: [String: [Date: Int]] = [:]
        var unplaced = 0
        // Placed for both metrics, so the legend's "saved" matches Clients; only tokens chart it.
        do {
            if split == .tool {
                if !rtkDays.isEmpty { placed[Self.rtkName] = rtkDays }
            } else if !commands.isEmpty {
                // Each RTK command names its client, as on Clients; the rest stays unsplit.
                for command in commands {
                    let day = calendar.startOfDay(for: command.timestamp)
                    guard inRange.isEmpty || inRange.contains(day), let saved = command.savedTokens, saved > 0 else { continue }
                    if command.client != nil {
                        placed[command.clientName, default: [:]][day, default: 0] += saved
                    } else {
                        unplaced += saved
                    }
                }
            } else {
                let rewrites = Dictionary(grouping: events.filter(\.isHook)) { calendar.startOfDay(for: $0.timestamp) }
                for (day, saved) in rtkDays {
                    let byClient = Dictionary(grouping: rewrites[day] ?? [], by: \.clientName).mapValues(\.count)
                    let count = byClient.values.reduce(0, +)
                    guard count > 0 else {
                        unplaced += saved
                        continue
                    }
                    // Floor each share; the rounding remainder goes to the busiest client.
                    var given = 0
                    for (client, n) in byClient {
                        let share = saved * n / count
                        placed[client, default: [:]][day] = share
                        given += share
                    }
                    if let top = byClient.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
                        placed[top, default: [:]][day, default: 0] += saved - given
                    }
                }
            }
        }
        unattributedRTK = unplaced
        let toolOrder = ["outline", "rtk", "markitdown", "context7", "serena", "codebase-memory"]
        let names = Set(grouped.keys).union(placed.keys).sorted { a, b in
            let rank: (String) -> Int = { name in
                split == .client
                    ? Client.allCases.firstIndex { $0.rawValue == name } ?? Client.allCases.count
                    : toolOrder.firstIndex(of: name) ?? toolOrder.count
            }
            return (rank(a), a) < (rank(b), b)
        }
        let palette = KedvioTheme.series
        let named = names.count > palette.count ? Array(names.prefix(palette.count - 1)) : names
        let folded = Set(names.dropFirst(named.count))
        let label: (String) -> String = { folded.contains($0) ? Self.otherName : $0 }

        func tokens(_ records: [RecordedEvent]) -> Int {
            ActivityDay(date: .now, records: records).estimatedTokens ?? 0
        }
        var values: [Date: [String: Int]] = [:]
        let byDay = Dictionary(grouping: events) { calendar.startOfDay(for: $0.timestamp) }
        for (day, records) in byDay {
            let bySeries = Dictionary(grouping: records) { label(key($0)) }
            values[day] = bySeries.mapValues { metric == .tokens ? tokens($0) : $0.count }
        }
        var rtkBySeries: [String: Int] = [:]
        var rtkByDay: [Date: Int] = [:]
        for (name, days) in placed {
            for (day, saved) in days where saved > 0 {
                if metric == .tokens { values[day, default: [:]][label(name), default: 0] += saved }
                rtkBySeries[label(name), default: 0] += saved
                rtkByDay[day, default: 0] += saved
            }
        }
        self.rtkBySeries = rtkBySeries
        self.rtkByDay = rtkByDay
        let seriesTokens: (String) -> Int = { name in
            tokens(grouped[name] ?? []) + (placed[name]?.values.reduce(0, +) ?? 0)
        }
        func bytes(_ records: [RecordedEvent]) -> (Int, Int) {
            let measured = records.filter { !$0.isHook && $0.inputBytes > 0 }
            return (measured.map(\.inputBytes).reduce(0, +), measured.map(\.outputBytes).reduce(0, +))
        }
        var series = named.enumerated().map { index, name in
            let (input, output) = bytes(grouped[name] ?? [])
            return UsageSeries(
                name: name, color: palette[index], tokens: seriesTokens(name),
                events: grouped[name]?.count ?? 0, inputBytes: input, outputBytes: output)
        }
        if !folded.isEmpty {
            let rest = folded.flatMap { grouped[$0] ?? [] }
            let (input, output) = bytes(rest)
            series.append(
                UsageSeries(
                    name: Self.otherName, color: KedvioTheme.bar,
                    tokens: folded.map(seriesTokens).reduce(0, +), events: rest.count,
                    inputBytes: input, outputBytes: output))
        }
        self.series = series
        self.values = values
    }

    func total(_ day: Date) -> Int { values[day]?.values.reduce(0, +) ?? 0 }
}

/// The Overview chart card: metric and split controls, the stacked columns with a legend list
/// beside them, then one line for the day under the pointer or the pinned day.
struct UsageChartCard: View {
    let report: ActivityReport
    let pinned: ActivityDay
    @Binding var selected: Date?
    let height: CGFloat
    var rtkSaved: [Date: Int] = [:]
    /// RTK's commands in range, each tied to its client where RTK knows it.
    var commands: [RecordedEvent] = []
    let openEvents: () -> Void

    @AppStorage("usage.metric") private var metric = UsageMetric.tokens
    @AppStorage("usage.split") private var split = UsageSplit.tool
    @AppStorage("usage.lines") private var lines = false
    @StateObject private var pointer = WeekPointer()

    var body: some View {
        let events = report.recordedEvents ?? []
        let breakdown = UsageBreakdown(
            events: events, metric: metric, split: split,
            rtkSaved: rtkSaved, range: report.days.map(\.date), commands: commands)
        let preview = report.days.first { $0.date == pointer.day } ?? pinned
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    metricControl
                    styleControl
                    Spacer(minLength: 12)
                    splitControl
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        metricControl
                        styleControl
                    }
                    splitControl
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    chart(breakdown)
                    // As tall as the chart and its day labels; a longer list scrolls.
                    UsageLegend(
                        breakdown: breakdown, metric: metric, focus: $pointer.series,
                        maxHeight: height + 38
                    )
                    .frame(width: 248)
                }
                .frame(minWidth: 640)
                VStack(alignment: .leading, spacing: 16) {
                    chart(breakdown)
                    UsageLegend(breakdown: breakdown, metric: metric, focus: $pointer.series)
                }
            }
            Rectangle().fill(KedvioTheme.hairline).frame(height: 1).padding(.horizontal, -16)
            dayLine(preview, breakdown: breakdown)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
    }

    private var metricControl: some View {
        SegmentedChoice(options: UsageMetric.allCases.map { ($0.rawValue, $0) }, selection: $metric)
            .accessibilityLabel("Chart measure")
    }

    /// Bars stack each day's series; lines draw each series on its own, to compare trends.
    private var styleControl: some View {
        SegmentedChoice(
            options: [("Bars", false), ("Lines", true)], selection: $lines,
            symbols: ["chart.bar.fill", "chart.xyaxis.line"]
        )
        .accessibilityLabel("Chart style")
    }

    private var splitControl: some View {
        HStack(spacing: 8) {
            Text("Split by").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
            SegmentedChoice(options: UsageSplit.allCases.map { ($0.rawValue, $0) }, selection: $split)
                .accessibilityLabel("Split by")
        }
    }

    private func chart(_ breakdown: UsageBreakdown) -> some View {
        StackedDailyChart(
            days: report.days, breakdown: breakdown, metric: metric,
            selected: $selected, hovered: $pointer.day, height: height,
            focus: pointer.series, lines: lines
        )
        .frame(maxWidth: .infinity)
    }

    private func dayLine(_ day: ActivityDay, breakdown: UsageBreakdown) -> some View {
        let parts = breakdown.series.compactMap { series -> String? in
            guard let value = breakdown.values[day.date]?[series.name], value > 0 else { return nil }
            return "\(series.name) \(KedvioFormat.compact(value))"
        }
        return HStack(spacing: 10) {
            Image(systemName: "calendar").foregroundStyle(KedvioTheme.inkTertiary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                Text(
                    ([report.detail(of: day, rtk: rtkSaved)] + (parts.count > 1 ? [parts.joined(separator: " · ")] : [])).joined(
                        separator: " · ")
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            // The same link as "View all" on Recent events: one style for "go to the rows".
            SectionLink("View events", action: openEvents)
                .help("Show events for " + pinned.date.formatted(.dateTime.month(.abbreviated).day()))
        }
    }
}

/// Stacked columns, one per day, with a three-step value axis. The first series sits at the
/// base; segments are parted by a 2pt surface gap. The pinned day is full strength, the rest
/// slightly dimmed, and the pinned total is printed on its cap.
struct StackedDailyChart: View {
    let days: [ActivityDay]
    let breakdown: UsageBreakdown
    let metric: UsageMetric
    @Binding var selected: Date?
    @Binding var hovered: Date?
    let height: CGFloat
    /// A series picked out from the legend: drawn at full strength, the others faded back.
    var focus: String? = nil
    /// One smoothed line per series instead of stacked columns; the columns stay as hit targets.
    var lines = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var reveal = ChartReveal()

    private let axisWidth: CGFloat = 34

    var body: some View {
        let peak = niceCeiling(
            lines
                ? days.flatMap { breakdown.values[$0.date]?.values.map { $0 } ?? [] }.max() ?? 0
                : days.map { breakdown.total($0.date) }.max() ?? 0)
        let pinned = selected ?? days.last { breakdown.total($0.date) > 0 }?.date ?? days.last?.date
        let active = hovered ?? pinned
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                axis(peak)
                ZStack(alignment: .bottom) {
                    gridlines
                    if lines { linePlot(peak: peak, active: active) }
                    HStack(alignment: .bottom, spacing: days.count > 14 ? 3 : 8) {
                        ForEach(days) { day in
                            column(day, peak: peak, pinned: pinned == day.date, active: active == day.date)
                        }
                    }
                }
                .frame(height: height)
            }
            HStack(spacing: days.count > 14 ? 3 : 8) {
                Color.clear.frame(width: axisWidth)
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    // An overlay, so sparse labels never widen the chart past its columns.
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 14, maxHeight: 14)
                        .overlay {
                            if showsLabel(index) {
                                Text(label(index))
                                    .font(KedvioFont.footnote).monospacedDigit()
                                    .fontWeight(day.date == active ? .semibold : .regular)
                                    .foregroundStyle(day.date == active ? KedvioTheme.ink : KedvioTheme.inkTertiary)
                                    .lineLimit(1).fixedSize()
                            }
                        }
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 18)
        .background(ChartWindowObserver { if !reduceMotion { reveal.play() } })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(metric == .tokens ? "Daily tokens saved by \(breakdown.series.count) series" : "Daily events")
    }

    private func column(_ day: ActivityDay, peak: Int, pinned: Bool, active: Bool) -> some View {
        let total = breakdown.total(day.date)
        let segments = breakdown.series.compactMap { series -> (UsageSeries, Int)? in
            guard let value = breakdown.values[day.date]?[series.name], value > 0 else { return nil }
            return (series, value)
        }
        let barHeight = CGFloat(total) / CGFloat(max(peak, 1)) * height
        return Button {
            selected = day.date
        } label: {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if lines {
                    Color.clear
                } else if total > 0 {
                    VStack(spacing: 2) {
                        ForEach(Array(segments.reversed().enumerated()), id: \.element.0.id) { index, segment in
                            let share = CGFloat(segment.1) / CGFloat(total)
                            UnevenRoundedRectangle(
                                topLeadingRadius: index == 0 ? 3 : 0, bottomLeadingRadius: 0,
                                bottomTrailingRadius: 0, topTrailingRadius: index == 0 ? 3 : 0,
                                style: .continuous
                            )
                            .fill(segment.0.color)
                            .opacity(focus.map { $0 == segment.0.name ? 1 : 0.18 } ?? (pinned || active ? 1 : 0.62))
                            .frame(height: max(2, share * barHeight - (segments.count > 1 ? 2 : 0)))
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: focus)
                    .overlay(alignment: .top) {
                        if pinned {
                            Text(KedvioFormat.compact(total))
                                .font(KedvioFont.footnote.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(KedvioTheme.ink)
                                .fixedSize()
                                .offset(y: -16)
                        }
                    }
                    .scaleEffect(x: 1, y: reduceMotion ? 1 : reveal.progress, anchor: .bottom)
                } else {
                    Capsule().fill(KedvioTheme.inkFaint).frame(height: 1)
                }
            }
            .frame(maxWidth: days.count > 14 ? 14 : 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                active && hovered != nil ? KedvioTheme.hover : .clear,
                in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = day.date } else if hovered == day.date { hovered = nil }
        }
        .help(help(day, segments: segments))
        .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(help(day, segments: segments))
        .accessibilityAddTraits(pinned ? .isSelected : [])
    }

    /// Each series as a smooth line with a faint fill, x at its day's column centre. Curves bend
    /// only between points (control points level with each end), so they never overshoot a value.
    private func linePlot(peak: Int, active: Date?) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = days.count > 14 ? 3 : 8
            let n = CGFloat(max(days.count, 1))
            let slot = (proxy.size.width - gap * (n - 1)) / n
            let x = { (i: Int) in CGFloat(i) * (slot + gap) + slot / 2 }
            let y = { (v: Int) in proxy.size.height * (1 - CGFloat(v) / CGFloat(max(peak, 1))) }
            let activeIndex = days.firstIndex { $0.date == active }
            ZStack(alignment: .topLeading) {
                if let i = activeIndex {
                    Rectangle().fill(KedvioTheme.hairlineStrong).frame(width: 1).offset(x: x(i))
                }
                ForEach(breakdown.series.reversed()) { series in
                    let points = days.indices.map { CGPoint(x: x($0), y: y(breakdown.values[days[$0].date]?[series.name] ?? 0)) }
                    let curve = Self.smooth(points)
                    let faded = focus.map { $0 != series.name } ?? false
                    Group {
                        if let first = points.first, let last = points.last {
                            Path { area in
                                area.addPath(curve)
                                area.addLine(to: CGPoint(x: last.x, y: proxy.size.height))
                                area.addLine(to: CGPoint(x: first.x, y: proxy.size.height))
                                area.closeSubpath()
                            }
                            .fill(series.color.opacity(0.14))
                            .opacity(reduceMotion ? 1 : reveal.progress)
                        }
                        curve.trim(from: 0, to: reduceMotion ? 1 : reveal.progress)
                            .stroke(series.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        if let i = activeIndex, let value = breakdown.values[days[i].date]?[series.name], value > 0 {
                            Circle().fill(series.color).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(KedvioTheme.surface, lineWidth: 2))
                                .position(points[i])
                        }
                    }
                    .opacity(faded ? 0.18 : 1)
                }
            }
            .animation(.easeOut(duration: 0.15), value: focus)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func smooth(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (a, b) in zip(points, points.dropFirst()) {
            let mid = (a.x + b.x) / 2
            path.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
        }
        return path
    }

    private func help(_ day: ActivityDay, segments: [(UsageSeries, Int)]) -> String {
        let unit = metric == .tokens ? "tokens" : "events"
        guard !segments.isEmpty else { return "\(day.date.formatted(.dateTime.month(.abbreviated).day())): none" }
        return segments.map { "\($0.0.name) \($0.1.usFormatted()) \(unit)" }.joined(separator: " · ")
    }

    private func axis(_ peak: Int) -> some View {
        VStack(alignment: .trailing) {
            Text(KedvioFormat.compact(peak))
            Spacer()
            Text(KedvioFormat.compact(peak / 2))
            Spacer()
            Text("0")
        }
        .font(KedvioFont.footnote).monospacedDigit()
        .foregroundStyle(KedvioTheme.inkTertiary)
        .frame(width: axisWidth, height: height + 12, alignment: .trailing)
        .offset(y: 6)
        .accessibilityHidden(true)
    }

    private var gridlines: some View {
        VStack(spacing: 0) {
            dashed
            Spacer()
            dashed
            Spacer()
            Rectangle().fill(KedvioTheme.line).frame(height: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var dashed: some View {
        Line().stroke(KedvioTheme.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1)
    }

    /// Rounds the peak up to 1, 2 or 5 times a power of ten, so the axis reads in round steps.
    private func niceCeiling(_ value: Int) -> Int {
        guard value > 0 else { return 1 }
        var magnitude = 1
        while magnitude * 10 <= value { magnitude *= 10 }
        for step in [1, 2, 5, 10] where step * magnitude >= value { return step * magnitude }
        return 10 * magnitude
    }

    private func showsLabel(_ index: Int) -> Bool {
        guard days.count > 7 else { return true }
        return index == 0 || index == days.count - 1 || (index % 5 == 0 && days.count - 1 - index > 2)
    }

    private func label(_ index: Int) -> String {
        let date = days[index].date
        return days.count > 7 ? date.formatted(.dateTime.day().month(.twoDigits)) : date.formatted(.dateTime.weekday(.abbreviated))
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

/// The chart's legend as a ranking list: swatch, name and value, a share bar in the series
/// colour, then one grey line of detail. Resting on a row picks its series out in the chart.
/// Given a height, a longer list scrolls, fading at whichever edge has more rows past it.
struct UsageLegend: View {
    let breakdown: UsageBreakdown
    let metric: UsageMetric
    @Binding var focus: String?
    var maxHeight: CGFloat? = nil

    @StateObject private var edges = ScrollEdges()

    var body: some View {
        if let maxHeight {
            // A list that fits is drawn as it is; only a longer one scrolls and fades.
            ViewThatFits(in: .vertical) {
                list
                scrolling(maxHeight)
            }
            // A fixed height, so "fits" is measured against it; with only a maximum the list always fit.
            .frame(height: maxHeight, alignment: .top)
        } else {
            list
        }
    }

    private func scrolling(_ maxHeight: CGFloat) -> some View {
        ScrollView(.vertical) {
            list.background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .named(ScrollEdges.space)), initial: true) { _, frame in
                        edges.update(frame)
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .coordinateSpace(name: ScrollEdges.space)
        .frame(maxHeight: maxHeight)
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in edges.viewport = height }
            }
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(edges.top ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(edges.bottom ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(
                    height: 28)
            }
        }
    }

    private var list: some View {
        let series = breakdown.series
        let value: (UsageSeries) -> Int = { metric == .tokens ? $0.tokens : $0.events }
        let total = max(series.map(value).reduce(0, +), 1)
        let peak = max(series.map(value).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(series.sorted { value($0) > value($1) }) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(item.color).frame(width: 8, height: 8)
                        Text(item.name).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(KedvioFormat.compact(value(item))).font(KedvioFont.bodyEmphasis).monospacedDigit()
                            .foregroundStyle(KedvioTheme.ink)
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            MeterTrack()
                            Capsule().fill(item.color)
                                .frame(width: max(3, proxy.size.width * CGFloat(value(item)) / CGFloat(peak)))
                        }
                    }
                    .frame(height: 3)
                    Text(detail(item, share: Double(value(item)) / Double(total)))
                        .font(KedvioFont.footnote).monospacedDigit()
                        .foregroundStyle(KedvioTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(
                    focus == item.name ? KedvioTheme.control : .clear,
                    in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface - 2, style: .continuous)
                )
                .opacity(focus == nil || focus == item.name ? 1 : 0.55)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { focus = item.name } else if focus == item.name { focus = nil }
                }
                .animation(.easeOut(duration: 0.12), value: focus)
                .accessibilityElement(children: .combine)
            }
            // A few stray tokens aren't worth a note; a real gap is.
            if breakdown.unattributedRTK * 100 >= breakdown.unattributedRTK + breakdown.rtkByDay.values.reduce(0, +),
                breakdown.unattributedRTK > 0
            {
                Text("RTK's ~\(KedvioFormat.compact(breakdown.unattributedRTK)) saved isn't tied to a client")
                    .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.top, 6)
            }
        }
    }

    /// Count, the other measure, size reduction, then share.
    private func detail(_ item: UsageSeries, share: Double) -> String {
        let percent = share < 0.01 && share > 0 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))
        let estimate = breakdown.rtkBySeries[item.name] ?? 0
        var parts: [String] = []
        if metric == .tokens {
            parts.append(item.events == 1 ? "1 event" : "\(item.events.usFormatted()) events")
        } else {
            parts.append(item.tokens > 0 ? "~\(KedvioFormat.compact(item.tokens)) saved" : "no measured savings")
        }
        if estimate > 0 {
            parts.append(item.name == UsageBreakdown.rtkName ? "RTK estimate" : "incl. ~\(KedvioFormat.compact(estimate)) RTK estimate")
        }
        if let reduction = item.reduction {
            parts.append(
                "\(abs(reduction).formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))) \(reduction < 0 ? "larger" : "smaller")"
            )
        }
        parts.append("\(percent) of \(metric == .tokens ? "savings" : "events")")
        return parts.joined(separator: " · ")
    }
}

/// Whether a scrolled list has rows hidden past its top or bottom edge.
@MainActor
final class ScrollEdges: ObservableObject {
    static let space = "legend.scroll"
    @Published var top = true
    @Published var bottom = true
    var viewport: CGFloat = 0 { didSet { update(frame) } }
    private var frame = CGRect.zero

    /// Where the list sits before any scrolling; the scroll view may inset it from zero.
    private var rest: CGFloat?

    func update(_ frame: CGRect) {
        self.frame = frame
        rest = max(rest ?? frame.minY, frame.minY)
        let top = frame.minY >= (rest ?? 0) - 1
        let bottom = viewport <= 0 || frame.maxY <= viewport + 1
        if top != self.top { self.top = top }
        if bottom != self.bottom { self.bottom = bottom }
    }
}

// MARK: - Heatmaps

/// Four steps of one hue over the empty-cell ground, light to dark; never a rainbow.
private enum HeatScale {
    static func color(_ level: Int) -> Color {
        level == 0 ? KedvioTheme.chartBase : KedvioTheme.accent.opacity([0, 0.28, 0.5, 0.75, 1][min(level, 4)])
    }

    /// Quartile levels of the non-zero values, so one busy day does not wash out the rest.
    static func levels(_ values: [Int]) -> (Int) -> Int {
        let sorted = values.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return { _ in 0 } }
        let cut = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * q))] }
        let (a, b, c) = (cut(0.25), cut(0.5), cut(0.75))
        return { value in value <= 0 ? 0 : value <= a ? 1 : value <= b ? 2 : value <= c ? 3 : 4 }
    }

    static var legend: some View {
        HStack(spacing: 3) {
            Text("Less").padding(.trailing, 3)
            ForEach(0..<5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color(level)).frame(width: 9, height: 9)
                    .overlay {
                        if level == 0 {
                            RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(ControlEdge(quiet: .clear))
                        }
                    }
            }
            Text("More").padding(.leading, 3)
        }
        .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        .accessibilityHidden(true)
    }
}

private let weekdayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

/// Monday-first weekday index (0…6) of a date.
private func weekdayIndex(_ date: Date) -> Int {
    (Calendar.current.component(.weekday, from: date) + 5) % 7
}

/// A point the pointer rests on in a chart or heatmap, and what the popover says about it.
@MainActor
final class HoverPoint: ObservableObject {
    @Published var id: Int?
    var title = ""
    var detail = ""

    func enter(_ id: Int, title: String, detail: String) {
        self.title = title
        self.detail = detail
        self.id = id
    }

    func leave(_ id: Int) { if self.id == id { self.id = nil } }

    /// The cell an arrow key goes to: the latest one first, then its neighbours, stopping at the ends.
    nonisolated static func step(from id: Int?, by offset: Int, in cells: [HeatCell]) -> HeatCell? {
        guard let id, let index = cells.firstIndex(where: { $0.id == id }) else { return cells.last }
        return cells[min(max(index + offset, 0), cells.count - 1)]
    }
}

/// A heatmap cell with something in it, in reading order.
struct HeatCell: Equatable {
    let id: Int
    let title: String
    let detail: String
}

/// Lets the arrow keys go through a heatmap's filled cells, with the same popover the pointer gets.
private struct HeatKeys: ViewModifier {
    let point: HoverPoint
    let cells: [HeatCell]
    let active: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(active && !cells.isEmpty, interactions: .activate)
            .focused($focused)
            .onMoveCommand { move($0 == .left || $0 == .up ? -1 : 1) }
            .onChange(of: focused) { _, focused in
                if focused { move(0) } else { point.id = nil }
            }
    }

    private func move(_ offset: Int) {
        guard let cell = HoverPoint.step(from: point.id, by: offset, in: cells) else { return }
        point.enter(cell.id, title: cell.title, detail: cell.detail)
    }
}

/// The hovered cell's bounds, published so the popover can sit above it outside the grid.
struct HoverAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// A small raised card over a data point: what it is in emphasis, its figures underneath.
struct DataPopover: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
            Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous).strokeBorder(ControlEdge()) }
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Shows `point`'s popover above the cell that published its bounds through `HoverAnchorKey`,
    /// kept inside this view's width. `reach` is half the widest popover the chart shows.
    func hoverPopover(_ point: HoverPoint, reach: CGFloat = 110) -> some View {
        overlayPreferenceValue(HoverAnchorKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor, point.id != nil {
                    let rect = proxy[anchor]
                    DataPopover(title: point.title, detail: point.detail)
                        .alignmentGuide(.leading) { _ in 0 }
                        .position(x: min(max(rect.midX, reach), proxy.size.width - reach), y: rect.minY - 30)
                }
            }
        }
    }
}

private struct CellSize: ViewModifier {
    let rowHeight: CGFloat?
    func body(content: Content) -> some View {
        if let rowHeight {
            content.frame(maxWidth: .infinity).frame(height: rowHeight)
        } else {
            content.aspectRatio(1, contentMode: .fit).frame(maxWidth: 18)
        }
    }
}

/// One full-width heatmap with two views: the calendar of the last year's days, or the selected
/// range by weekday and hour. Either one shows tokens saved or events. Resting on a cell opens a
/// popover with its date and figures.
struct ActivityHeatmap: View {
    enum View: String, CaseIterable {
        case calendar = "Calendar"
        case hours = "By hour"
    }
    enum Measure: String, CaseIterable {
        case tokens = "Tokens"
        case events = "Events"
    }

    let events: [RecordedEvent]
    /// RTK's own commands in this range; their savings count in By hour.
    var commands: [RecordedEvent] = []
    let checkedAt: Date
    /// RTK's estimate by day, added to the calendar's tokens.
    var rtkSaved: [Date: Int] = [:]
    nonisolated static let weeks = 53

    @AppStorage("heatmap.view") private var view = View.calendar
    @AppStorage("heatmap.measure") private var measure = Measure.tokens
    @StateObject private var store = CalendarStore()
    @StateObject private var point = HoverPoint()

    var body: some SwiftUI.View {
        KedvioCard("Activity") {
            HStack(spacing: 8) {
                SegmentedChoice(options: View.allCases.map { ($0.rawValue, $0) }, selection: $view)
                    .accessibilityLabel("Heatmap view")
                SegmentedChoice(options: Measure.allCases.map { ($0.rawValue, $0) }, selection: $measure)
                    .accessibilityLabel("Heatmap measure")
            }
        } content: {
            // Both views are laid out at once, at the taller one's height; only the selected one
            // shows. Switching therefore never moves the cards below.
            SteadyStack {
                Group {
                    if let daily = store.daily {
                        calendar(daily)
                    } else if store.unreadable {
                        Text("Couldn't read the history for this calendar.").font(KedvioFont.caption)
                            .foregroundStyle(KedvioTheme.inkSecondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .shown(view == .calendar)
                hours.shown(view == .hours)
            }
            .hoverPopover(point)
        }
        .task(id: checkedAt) {
            let daily = await Self.load(until: checkedAt)
            store.daily = daily
            store.unreadable = daily == nil
        }
        .onChange(of: view) { point.id = nil }
    }

    private func value(_ figures: (tokens: Int, events: Int)?) -> Int {
        measure == .tokens ? figures?.tokens ?? 0 : figures?.events ?? 0
    }

    private func figures(_ value: (tokens: Int, events: Int)?) -> String {
        guard let value, value.tokens > 0 || value.events > 0 else { return "No activity" }
        let events = "\(value.events.usFormatted()) \(value.events == 1 ? "event" : "events")"
        return value.tokens > 0 ? "\(KedvioFormat.compact(value.tokens)) tokens saved · \(events)" : events
    }

    /// One square; ringed while the pointer rests on it.
    /// `rowHeight` stretches the cell to its column's width at that height; without it the cell is
    /// a square of at most 18pt.
    private func cell(_ id: Int, level: Int, hidden: Bool = false, rowHeight: CGFloat? = nil, title: String, detail: String) -> some SwiftUI
        .View
    {
        shape(id, level: level, hidden: hidden)
            .modifier(CellSize(rowHeight: rowHeight))
            .anchorPreference(key: HoverAnchorKey.self, value: .bounds) { point.id == id ? $0 : nil }
            .onHover { inside in
                guard !hidden, level > 0 else {
                    point.leave(id)
                    return
                }
                if inside { point.enter(id, title: title, detail: detail) } else { point.leave(id) }
            }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue(detail)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityHidden(hidden || level == 0)
    }

    private func shape(_ id: Int, level: Int, hidden: Bool) -> some SwiftUI.View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(hidden ? Color.clear : HeatScale.color(level))
            .overlay {
                if level == 0 && !hidden {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(ControlEdge(quiet: .clear))
                }
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(point.id == id ? KedvioTheme.ink.opacity(0.7) : .clear, lineWidth: 1.5)
            }
    }

    // MARK: Calendar

    private func calendar(_ recorded: [Date: (tokens: Int, events: Int)]) -> some SwiftUI.View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: checkedAt)
        let firstMonday = Self.firstDay(until: checkedAt)
        var daily = recorded
        for (date, saved) in rtkSaved where date >= firstMonday && date <= today && saved > 0 {
            daily[date] = ((daily[date]?.tokens ?? 0) + saved, daily[date]?.events ?? 0)
        }
        let columns = (0..<Self.weeks).map { week in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: firstMonday) }
        }
        let level = HeatScale.levels(daily.values.map(value))
        let total = daily.values.reduce(0) { $0 + (measure == .tokens ? $1.tokens : $1.events) }
        let activeDays = daily.values.count { value($0) > 0 }
        func title(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) }
        let filled = columns.enumerated().flatMap { week, days in
            days.enumerated().compactMap { row, date in
                date <= today && value(daily[date]) > 0
                    ? HeatCell(id: week * 7 + row, title: title(date), detail: figures(daily[date])) : nil
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Color.clear.frame(width: 28, height: 1)
                    ForEach(Array(columns.enumerated()), id: \.offset) { index, days in
                        let first = days.first ?? today
                        // The first column's month is left out when the next one's name would run into it.
                        let starts =
                            calendar.component(.day, from: first) <= 7
                            || index == 0 && columns[2].first.map { calendar.isDate($0, equalTo: first, toGranularity: .month) } == true
                        Text(starts ? first.formatted(.dateTime.month(.abbreviated)) : "")
                            .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                            .fixedSize().frame(width: 1, alignment: .leading)
                            .accessibilityHidden(true)
                    }
                }
                ForEach(0..<7, id: \.self) { row in
                    GridRow {
                        Text(row % 2 == 0 ? weekdayLabels[row] : "").font(KedvioFont.footnote)
                            .foregroundStyle(KedvioTheme.inkTertiary).frame(width: 28, alignment: .leading)
                            .accessibilityHidden(true)
                        ForEach(Array(columns.enumerated()), id: \.offset) { week, days in
                            let date = days[row]
                            cell(
                                week * 7 + row, level: level(value(daily[date])), hidden: date > today,
                                title: title(date),
                                detail: figures(daily[date]))
                        }
                    }
                }
            }
            .modifier(HeatKeys(point: point, cells: filled, active: view == .calendar))
            Spacer(minLength: 0)
            HStack {
                Text(
                    measure == .tokens
                        ? "\(KedvioFormat.compact(total)) tokens saved on \(activeDays) active day\(activeDays == 1 ? "" : "s") · last \(Self.weeks) weeks"
                        : "\(total.usFormatted()) events on \(activeDays) active day\(activeDays == 1 ? "" : "s") · last \(Self.weeks) weeks"
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).monospacedDigit()
                Spacer(minLength: 8)
                HeatScale.legend
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "Activity calendar: \(total.usFormatted()) \(measure == .tokens ? "estimated tokens saved" : "events") on \(activeDays) days in the last \(Self.weeks) weeks"
        )
    }

    // MARK: By hour

    private var hours: some SwiftUI.View {
        var grid = Array(repeating: Array(repeating: (tokens: 0, events: 0), count: 24), count: 7)
        for event in events {
            let day = weekdayIndex(event.timestamp)
            let hour = Calendar.current.component(.hour, from: event.timestamp)
            grid[day][hour].events += 1
            grid[day][hour].tokens += event.savedTokens ?? 0
        }
        for command in commands where !command.rtkExcluded {
            grid[weekdayIndex(command.timestamp)][Calendar.current.component(.hour, from: command.timestamp)].tokens +=
                command.rtkSavedTokens ?? 0
        }
        let level = HeatScale.levels(grid.flatMap { $0 }.map(value))
        let busiest = grid.enumerated().flatMap { day, hours in hours.enumerated().map { (day, $0.offset, value($0.element)) } }
            .max { $0.2 < $1.2 }
        let summary =
            if let busiest, busiest.2 > 0 {
                "Busiest at \(weekdayLabels[busiest.0]) \(String(format: "%02d:00", busiest.1)) · this range · \(TimeZone.current.identifier)"
            } else {
                "No activity in this range"
            }
        func title(_ day: Int, _ hour: Int) -> String {
            "\(weekdayLabels[day]) \(String(format: "%02d:00–%02d:00", hour, (hour + 1) % 24))"
        }
        let filled = (0..<7).flatMap { day in
            (0..<24).filter { value(grid[day][$0]) > 0 }.map {
                HeatCell(id: 10_000 + day * 24 + $0, title: title(day, $0), detail: self.figures(grid[day][$0]))
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<7, id: \.self) { day in
                    GridRow {
                        Text(weekdayLabels[day]).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                            .frame(width: 28, alignment: .leading)
                            .accessibilityHidden(true)
                        ForEach(0..<24, id: \.self) { hour in
                            let figures = grid[day][hour]
                            cell(
                                10_000 + day * 24 + hour, level: level(value(figures)), rowHeight: 18,
                                title: title(day, hour),
                                detail: self.figures(figures))
                        }
                    }
                }
                GridRow {
                    Color.clear.frame(width: 28, height: 1)
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hour % 3 == 0 ? String(format: "%02d", hour) : "").font(KedvioFont.footnote).monospacedDigit()
                            .foregroundStyle(KedvioTheme.inkTertiary).fixedSize()
                            .accessibilityHidden(true)
                    }
                }
            }
            .modifier(HeatKeys(point: point, cells: filled, active: view == .hours))
            Spacer(minLength: 0)
            HStack {
                Text(summary).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                Spacer(minLength: 8)
                HeatScale.legend
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity by hour")
    }

    /// The Monday the calendar's first column starts on.
    nonisolated static func firstDay(until end: Date) -> Date {
        let today = Calendar.current.startOfDay(for: end)
        return Calendar.current.date(byAdding: .day, value: -weekdayIndex(today) - 7 * (weeks - 1), to: today) ?? today
    }

    /// Each day's folds. MCP calls are costs, not savings, so they aren't counted, as on Overview.
    nonisolated static func daily(_ events: [RecordedEvent]) -> [Date: (tokens: Int, events: Int)] {
        Dictionary(grouping: events.filter { !$0.isToolCall }) { Calendar.current.startOfDay(for: $0.timestamp) }
            .mapValues { (ActivityDay(date: .now, records: $0).estimatedTokens ?? 0, $0.count) }
    }

    /// Nil when there is a history and it can't be read, which isn't the same as no activity.
    private static func load(until end: Date) async -> [Date: (tokens: Int, events: Int)]? {
        await Task.detached(priority: .utility) {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            if let read = try? ActivitySources.readEvents(since: firstDay(until: end), until: end, decoder: decoder) {
                return daily(read.events)
            }
            return FileManager.default.fileExists(atPath: KedvioPaths.ledger.path) ? nil : [:]
        }.value
    }
}

@MainActor
final class CalendarStore: ObservableObject {
    @Published var daily: [Date: (tokens: Int, events: Int)]?
    @Published var unreadable = false
}
