import SwiftUI

/// The hovered point of a chart, shared by its plot and its readout.
final class ChartHover: ObservableObject {
    @Published var index: Int?
}

/// How full one client's context was: each day's usual range of sizes, against the window its card
/// recommends.
struct ContextSessions: View {
    @ObservedObject var state: ContextWindowState
    /// Has at least one session; the page leaves the card out otherwise.
    let client: TranscriptClient
    @Environment(\.pageLayout) private var layout

    /// One day's context sizes. `low` to `high` leaves out the smallest and largest tenth, so a
    /// single odd response doesn't stretch the day.
    struct Day: Equatable, Sendable {
        let low: Int
        let typical: Int
        let high: Int
        let responses: Int
    }

    struct Spread: Equatable, Sendable {
        /// One entry per date; nil on a day without responses.
        let days: [Day?]
        let total: Int
        let past: Int
    }

    /// `points` come in time order; `dates` are the starts of the days.
    nonisolated static func spread(_ points: [TranscriptTimeline.Point], dates: [Date], limit: Int?) -> Spread {
        var sizes = Array(repeating: [Int](), count: dates.count)
        var day = 0
        for point in points where point.at >= dates.first ?? .distantFuture {
            while day + 1 < dates.count, dates[day + 1] <= point.at { day += 1 }
            sizes[day].append(point.context)
        }
        let days = sizes.map { sizes -> Day? in
            guard !sizes.isEmpty else { return nil }
            let sorted = sizes.sorted()
            let at = { (share: Double) in sorted[Int((Double(sorted.count - 1) * share).rounded())] }
            return Day(low: at(0.1), typical: at(0.5), high: at(0.9), responses: sorted.count)
        }
        let all = sizes.joined()
        // A response right at the limit is still within it.
        return Spread(days: days, total: all.count, past: limit.map { limit in all.count { $0 > limit } } ?? 0)
    }

    /// The axis: a round step and its top, with room for the limit's line.
    nonisolated static func scale(_ spread: Spread, limit: Int?) -> (step: Int, top: Int) {
        let peak = max(spread.days.compactMap { $0?.high }.max() ?? 0, (limit ?? 0) * 5 / 4, 1)
        let step = [5_000, 10_000, 20_000, 50_000, 100_000, 200_000, 500_000].first { peak <= $0 * 9 / 2 } ?? 1_000_000
        return (step, (peak + step - 1) / step * step)
    }

    /// The client's conversations, oldest first. Subagents keep short transcripts of their own and would
    /// bury the conversations, so they count only when there is nothing else.
    nonisolated static func conversations(_ analysis: ContextAnalysis) -> [ContextAnalysis.Session] {
        let main = analysis.sessions.filter { !$0.isAgent }
        return (main.isEmpty ? analysis.sessions : main).reversed()
    }

    /// Every response of those conversations, in time order.
    nonisolated static func responses(_ analysis: ContextAnalysis) -> [TranscriptTimeline.Point] {
        conversations(analysis).flatMap(\.points).sorted { $0.at < $1.at }
    }

    /// The share past the limit; only all of them reads 100%, and only none 0%.
    nonisolated static func share(_ spread: Spread) -> Int {
        guard spread.past > 0 else { return 0 }
        return spread.past == spread.total ? 100 : min(99, max(1, Int((Double(spread.past) * 100 / Double(spread.total)).rounded())))
    }

    var body: some View {
        let reading = state.readings[client]
        let limit = state.advice[client]?.limit
        let dates = state.dates
        let analysis = reading?.insight.analysis
        let points = analysis.map(Self.responses) ?? []
        let spread = Self.spread(points, dates: dates, limit: limit)
        let responses = "response\(spread.total == 1 ? "" : "s")"
        let figure = limit == nil ? spread.total.usFormatted() : "\(Self.share(spread))%"
        // The client's card above counts subagents too, so say why this total is smaller.
        let detail =
            (limit.map { "of \(spread.total.usFormatted()) \(responses) past \(KedvioFormat.compact($0))" } ?? responses)
            + (points.count < analysis?.points.count ?? 0 ? ", subagents left out" : "")
        KedvioCard("How full your context was") {
            let choices = state.enabled.filter { state.readings[$0]?.insight.analysis.sessions.isEmpty == false }
            if choices.count > 1 {
                SegmentedChoice(options: choices.map { ($0.name, $0) }, selection: Binding(get: { client }, set: { state.client = $0 }))
                    .fixedSize()
                    .accessibilityLabel("Client")
            }
        } content: {
            VStack(alignment: .leading, spacing: KedvioTheme.Space.l) {
                let heading = HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
                    Text(figure).font(KedvioFont.metric).foregroundStyle(KedvioTheme.ink)
                    Text(detail).font(KedvioFont.caption).monospacedDigit().foregroundStyle(KedvioTheme.inkSecondary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                if layout == .compact {
                    heading
                    RangeLegend(hasLimit: limit != nil)
                } else {
                    HStack(spacing: KedvioTheme.Space.m) {
                        heading
                        Spacer(minLength: KedvioTheme.Space.m)
                        RangeLegend(hasLimit: limit != nil)
                    }
                }
                RangeChart(spread: spread, dates: dates, limit: limit)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Context size by day")
                let notes = Self.notes(reading: reading, client: client, since: dates.first)
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: KedvioTheme.Space.s) { ForEach(notes, id: \.self) { ContextNote($0) } }
                }
            }
        }
    }

    /// What the chart can't show: reading stopped at its time cap, history folded away.
    static func notes(reading: ContextWindowState.Reading?, client: TranscriptClient, since: Date?) -> [String] {
        var lines: [String] = []
        if let left = reading?.remaining {
            lines.append(
                "Still catching up: \(left.usFormatted()) transcript file\(left == 1 ? "" : "s") left. Kedvio reads the rest on the next refresh."
            )
        }
        return lines + TranscriptNotes.lines(status: reading?.status, client: client, since: since)
    }
}

/// What the Sessions view can't show for a client: reading paused at the identity cap, or
/// responses in the period folded into the totals.
enum TranscriptNotes {
    static func lines(status: TranscriptStatus?, client: TranscriptClient, since: Date?) -> [String] {
        var lines: [String] = []
        if status?.coverage?.capacity ?? 0 > 0 {
            lines.append(
                "\(client.name) has more history than Kedvio can read at once. It folds the oldest responses into the totals and reads the rest on the next refresh."
            )
        }
        if let folded = status?.foldedBefore, let since, folded > since {
            lines.append(
                "Responses before \(folded.formatted(date: .abbreviated, time: .shortened)) count in the totals, but Kedvio no longer keeps their context, so their sessions aren't shown."
            )
        }
        return lines
    }
}

/// A quiet line about what the page can't show, under the figures it qualifies.
private struct ContextNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
            Image(systemName: "info.circle").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkTertiary)
                .accessibilityHidden(true)
            Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Daily ranges

private struct RangeLegend: View {
    let hasLimit: Bool

    var body: some View {
        HStack(spacing: KedvioTheme.Space.l) {
            if hasLimit {
                key("Recommended") {
                    HorizontalLine().stroke(KedvioTheme.signal, style: RangeChart.dash).frame(width: 14, height: 1.5)
                }
                key("Past") { Capsule().fill(KedvioTheme.accent).frame(width: 6, height: 12) }
                key("Within") { Capsule().fill(KedvioTheme.inkTertiary).frame(width: 6, height: 12) }
            } else {
                key("Most responses") { Capsule().fill(KedvioTheme.accent).frame(width: 6, height: 12) }
            }
            key("Typical") { Circle().fill(KedvioTheme.ink).frame(width: 6, height: 6) }
        }
        .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        .fixedSize()
        .help("A bar covers most of a day's responses, without the smallest and largest tenth. The dot is the typical one.")
        .accessibilityHidden(true)
    }

    private func key(_ name: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: KedvioTheme.Space.xs + 1) {
            mark()
            Text(name)
        }
    }
}

/// A slim bar per day from its low to its high size, over the recommended window's line. The
/// frame never changes with the client or the range, so switching moves nothing.
private struct RangeChart: View {
    let spread: ContextSessions.Spread
    let dates: [Date]
    let limit: Int?
    @StateObject private var point = HoverPoint()

    static let dash = StrokeStyle(lineWidth: 1.5, dash: [4, 4])
    private static let height: CGFloat = 176
    private static let axisWidth: CGFloat = 40

    var body: some View {
        let (step, top) = ContextSessions.scale(spread, limit: limit)
        VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(dates.indices, id: \.self) { column($0, top: top) }
                }
                .background(alignment: .top) {
                    ForEach(Array(stride(from: 0, through: top, by: step)), id: \.self) { size in
                        Rectangle().fill(size == 0 ? KedvioTheme.hairlineStrong : KedvioTheme.hairline)
                            .frame(height: 1).offset(y: y(size, top) - 0.5)
                    }
                }
                .overlay(alignment: .top) {
                    if let limit {
                        HorizontalLine().stroke(KedvioTheme.signal, style: Self.dash)
                            .frame(height: 1.5).offset(y: y(limit, top) - 0.75).allowsHitTesting(false)
                    }
                }
                sizes(step: step, top: top)
            }
            .frame(height: Self.height)
            HStack(spacing: 0) {
                ForEach(dates.indices, id: \.self) { day in
                    // An overlay, so a label never widens its column.
                    Color.clear.frame(maxWidth: .infinity).overlay {
                        if let name = name(day) {
                            Text(name).font(KedvioFont.footnote).monospacedDigit().foregroundStyle(KedvioTheme.inkTertiary).fixedSize()
                        }
                    }
                }
                Color.clear.frame(width: Self.axisWidth)
            }
            .frame(height: 14)
            .accessibilityHidden(true)
        }
        .hoverPopover(point, reach: 160)
        .onChange(of: spread) { point.id = nil }
    }

    private func y(_ size: Int, _ top: Int) -> CGFloat { Self.height * (1 - CGFloat(size) / CGFloat(top)) }

    private func column(_ index: Int, top: Int) -> some View {
        let day = spread.days.indices.contains(index) ? spread.days[index] : nil
        let title = dates[index].formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let detail =
            day.map {
                let low = KedvioFormat.compact($0.low)
                let high = KedvioFormat.compact($0.high)
                return "\($0.responses.usFormatted()) response\($0.responses == 1 ? "" : "s") · "
                    + (low == high ? low : "mostly \(low)–\(high), typical \(KedvioFormat.compact($0.typical))")
            } ?? "No sessions"
        return ZStack(alignment: .top) {
            (point.id == index ? KedvioTheme.hover : .clear)
            if let day { bar(day, index: index, top: top) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside, day != nil { point.enter(index, title: title, detail: detail) } else { point.leave(index) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityHidden(day == nil)
    }

    private func bar(_ day: ContextSessions.Day, index: Int, top: Int) -> some View {
        let width: CGFloat = dates.count > 7 ? 9 : 16
        let dot: CGFloat = dates.count > 7 ? 5 : 8
        // A day of equal sizes is still a round mark, kept on the plot.
        let height = max(width, y(day.low, top) - y(day.high, top))
        let start = min(y(day.high, top), Self.height - height)
        // Where the limit cuts the bar: past it above, within it below.
        let cut = limit.map { min(1, max(0, (y($0, top) - start) / height)) } ?? 1
        return Capsule()
            .fill(
                LinearGradient(
                    stops: [.init(color: KedvioTheme.accent, location: cut), .init(color: KedvioTheme.inkTertiary, location: cut)],
                    startPoint: .top, endPoint: .bottom)
            )
            .overlay(alignment: .top) {
                Circle().fill(KedvioTheme.ink)
                    .frame(width: dot, height: dot)
                    .background { Circle().fill(KedvioTheme.surface).padding(-1.5) }
                    .offset(y: min(max(y(day.typical, top) - start, width / 2), height - width / 2) - dot / 2)
            }
            .frame(width: width, height: height)
            .anchorPreference(key: HoverAnchorKey.self, value: .bounds) { point.id == index ? $0 : nil }
            .offset(y: start)
    }

    /// Round sizes up the side, and the limit in its own colour in place of any it would touch.
    private func sizes(step: Int, top: Int) -> some View {
        let marks = stride(from: 0, through: top, by: step).filter { size in limit.map { abs(y(size, top) - y($0, top)) > 13 } ?? true }
        return ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.self) { label($0, top: top).foregroundStyle(KedvioTheme.inkTertiary) }
            if let limit { label(limit, top: top).fontWeight(.medium).foregroundStyle(KedvioTheme.signal) }
        }
        .font(KedvioFont.footnote).monospacedDigit().lineLimit(1)
        .frame(width: Self.axisWidth, height: Self.height)
        .accessibilityHidden(true)
    }

    private func label(_ size: Int, top: Int) -> some View {
        Text(size == 0 ? "0" : KedvioFormat.compact(size))
            .frame(width: Self.axisWidth - 8, alignment: .leading)
            .position(x: (Self.axisWidth - 8) / 2 + 8, y: y(size, top))
    }

    /// Every weekday under a week; about six dates under a longer range, ending on the last.
    private func name(_ day: Int) -> String? {
        guard dates.count > 7 else { return dates[day].formatted(.dateTime.weekday(.abbreviated)) }
        guard (dates.count - 1 - day) % max(1, dates.count / 6) == 0 else { return nil }
        return dates[day].formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
