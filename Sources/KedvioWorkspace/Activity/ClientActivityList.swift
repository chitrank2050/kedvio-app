import SwiftUI

/// Clients page: one card per client, most savings first, each with its own daily trend and top
/// tools; idle clients after them.
struct ClientActivityList: View {
    let records: [RecordedEvent]
    /// RTK's command rows in this range. Those matched to a client add their savings to its card;
    /// the rest count toward the total only.
    var commands: [RecordedEvent] = []
    let days: [ActivityDay]
    let catalogue: [Tool]
    var agentsOn: [Client] = []
    let openEvents: (String) -> Void

    var body: some View {
        let rows = ClientBreakdown.rows(records, commands: commands)
            .sorted { ($0.saved ?? 0) == ($1.saved ?? 0) ? $0.events > $1.events : ($0.saved ?? 0) > ($1.saved ?? 0) }
        let total = rows.compactMap(\.saved).reduce(0, +)
        let idle = ClientBreakdown.idle(rows)
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            // The page's summary, in a card like Overview's figures: who saved, and each one's share.
            let saving = rows.filter { ($0.saved ?? 0) > 0 }
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    Self.status(
                        saving: saving.count, of: rows.count + idle.count,
                        quiet: idle.filter { agentsOn.contains($0) || !tools(for: $0.rawValue).isEmpty }.map(\.rawValue))
                )
                .font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                // One client holds 100%, so the bar would say nothing its card doesn't.
                if saving.count > 1 { ShareStrip(rows: saving, total: total) }
            }
            .padding(KedvioTheme.Metric.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SurfaceCard())
            if !rows.isEmpty {
                // One row, every card as tall as the tallest; stacked when the page is too narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: KedvioTheme.Metric.gap) { cards(rows, total: total) }
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: KedvioTheme.Metric.gap) { cards(rows, total: total) }
                }
            }
            ForEach(idle, id: \.self) { client in
                IdleClientCard(client: client, on: agentsOn.contains(client), tools: tools(for: client.rawValue))
            }
        }
    }

    /// "2 of 3 clients saved tokens in this range · OpenCode is set up but quiet".
    static func status(saving: Int, of total: Int, quiet: [String]) -> String {
        var line = "\(saving) of \(total) \(total == 1 ? "client" : "clients") saved tokens in this range"
        if !quiet.isEmpty {
            line += " · " + ListFormatter.localizedString(byJoining: quiet) + (quiet.count == 1 ? " is" : " are") + " set up but quiet"
        }
        return line
    }

    private func cards(_ rows: [ClientBreakdown.Row], total: Int) -> some View {
        ForEach(rows, id: \.name) { row in
            ClientCard(
                row: row, total: total, days: days.map(\.date),
                records: records.filter { $0.clientName == row.name },
                commands: commands.filter { $0.client != nil && $0.clientName == row.name },
                tools: tools(for: row.name), toolRows: toolRows(rows), wide: rows.count == 1,
                open: { openEvents(row.name) }
            )
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// The most top-tool rows any card shows, 1–3, so cards in one row end level.
    private func toolRows(_ rows: [ClientBreakdown.Row]) -> Int {
        let counts = rows.map { row in
            Set((records + commands).filter { $0.clientName == row.name && ($0.savedTokens ?? 0) > 0 }.map(\.displayName)).count
        }
        return min(max(counts.max() ?? 1, 1), 3)
    }

    /// Names of the tools set up in this client.
    private func tools(for name: String) -> [String] {
        guard let client = Client(rawValue: name) else { return [] }
        return catalogue.filter { $0.isActive(in: client) }.map(\.name)
    }
}

/// One client: what it saved, a smooth daily trend, one sentence on how, what's set up and the
/// tools that saved most. The layout follows the reference's per-agent cards.
private struct ClientCard: View {
    let row: ClientBreakdown.Row
    let total: Int
    let days: [Date]
    let records: [RecordedEvent]
    let commands: [RecordedEvent]
    let tools: [String]
    /// Tool rows to reserve: the most any card in the row shows (1–3).
    var toolRows = 3
    /// Lay the card out in one band: used when it's the only client with data.
    var wide = false
    let open: () -> Void
    @StateObject private var hover = HoverState()

    private var daily: [Int] {
        let calendar = Calendar.current
        return days.map { day in
            let folds = records.filter { calendar.isDate($0.timestamp, inSameDayAs: day) }.compactMap(\.savedTokens).reduce(0, +)
            let rtk = commands.filter { calendar.isDate($0.timestamp, inSameDayAs: day) }.compactMap(\.savedTokens).reduce(0, +)
            return folds + rtk
        }
    }

    private var topTools: [(name: String, saved: Int)] {
        let grouped: [String: [RecordedEvent]] = Dictionary(grouping: records + commands, by: \.displayName)
        let totals: [(name: String, saved: Int)] = grouped.map { name, rows in
            (name: name, saved: rows.compactMap(\.savedTokens).reduce(0, +))
        }
        return totals.filter { $0.saved > 0 }.sorted { $0.saved > $1.saved }
    }

    /// How much smaller measured output got, 0…1; nil when nothing was measured.
    private var reduction: Double? {
        let measured = records.filter { !$0.isHook && $0.inputBytes > 0 }
        let input = measured.map(\.inputBytes).reduce(0, +)
        let output = measured.map(\.outputBytes).reduce(0, +)
        return input > 0 ? max(0, 1 - Double(output) / Double(input)) : nil
    }

    /// Same sum as the card's total and the Optimizer, so the parts never exceed the whole.
    private var foldSaved: Int { ActivityDay(date: .now, records: records).estimatedTokens ?? 0 }
    private var rtkSaved: Int { commands.compactMap(\.savedTokens).reduce(0, +) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CardRule()
            if wide {
                // The only client with data: summary, trend and tools side by side, so one card
                // doesn't stretch a narrow layout across the page.
                HStack(alignment: .top, spacing: KedvioTheme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: 12) {
                        summary
                        meters
                    }
                    .frame(width: 260, alignment: .leading)
                    ClientTrend(values: daily, days: days).frame(maxWidth: .infinity)
                    topToolsList.frame(width: 280, alignment: .leading)
                }
            } else {
                HStack(alignment: .top, spacing: KedvioTheme.Space.xl) {
                    summary
                    Spacer(minLength: 0)
                    meters.frame(maxWidth: 220)
                }
                ClientTrend(values: daily, days: days).padding(.top, 12)
                CardRule()
                topToolsList
            }
        }
        .monospacedDigit()
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(SurfaceCard())
        // The whole card opens this client's events; hover lifts its edge and washes it.
        .overlay {
            let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
            if hover.inside {
                shape.fill(KedvioTheme.hover.opacity(0.5)).allowsHitTesting(false)
                shape.strokeBorder(ControlEdge()).allowsHitTesting(false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hover.inside = inside } }
        .help("Show events from " + row.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    }

    private var header: some View {
        ClientHeader(
            name: row.name,
            detail: "\(row.events.usFormatted()) \(row.events == 1 ? "event" : "events")"
                + (row.latest.map { " · " + ClientBreakdown.lastActive($0) } ?? "")
        ) {
            if (row.saved ?? 0) > 0 { StatusPill(.ok, "Saving") }
            SectionLink("Events", action: open).help("Show events from " + row.name)
        }
        .help(tools.isEmpty ? "" : "Set up: " + tools.joined(separator: ", "))
    }

    /// The figure, label and source line, set like the Overview tiles.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.saved.map { "~" + KedvioFormat.compact($0) } ?? "—")
                .font(KedvioFont.metric).foregroundStyle(row.saved == nil ? KedvioTheme.inkTertiary : KedvioTheme.signal)
            Text("Tokens saved").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            HStack(spacing: 12) {
                SourceKey(label: "Folding", value: foldSaved)
                SourceKey(label: "RTK", value: rtkSaved)
            }
            .padding(.top, 2)
        }
        .fixedSize()
    }

    private var meters: some View {
        Meter(label: "Output reduced", value: reduction)
    }

    private var topToolsList: some View {
        let ranked = topTools
        let top = Array(ranked.prefix(3))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Top tools").foregroundStyle(KedvioTheme.inkTertiary)
                Spacer()
                if ranked.count > top.count {
                    Button("+\(ranked.count - top.count) more", action: open)
                        .buttonStyle(.plain).foregroundStyle(KedvioTheme.accent)
                        .help("Show all of \(row.name)'s events")
                }
            }
            .font(KedvioFont.caption)
            VStack(spacing: 6) {
                ForEach(top, id: \.name) { tool in
                    HStack(spacing: 8) {
                        Text(tool.name).font(KedvioFont.caption).foregroundStyle(KedvioTheme.ink)
                            .lineLimit(1).truncationMode(.middle).frame(width: 84, alignment: .leading)
                        ShareBar(value: Double(tool.saved) / Double(max(top[0].saved, 1)))
                        Text("~" + KedvioFormat.compact(tool.saved)).font(KedvioFont.caption)
                            .foregroundStyle(KedvioTheme.inkSecondary).frame(width: 44, alignment: .trailing)
                    }
                    .frame(height: 16)
                }
                if top.isEmpty {
                    Text("No tool saved anything in this range.").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                        .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                }
            }
            // As many rows as the fullest card in the row, so the cards end level without a hole.
            .frame(height: 16 * CGFloat(toolRows) + 6 * CGFloat(toolRows - 1), alignment: .top)
        }
    }
}

/// A client card's first line: mark, name, a quiet line under it, and what trails. Shared by
/// Clients and Context window.
struct ClientHeader<Trailing: View>: View {
    let name: String
    let detail: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            ClientIcon(name: name, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

/// The line between parts of a client card.
struct CardRule: View {
    var body: some View {
        // Runs edge to edge: bleeds through the card's padding like a table rule.
        Rectangle().fill(KedvioTheme.hairline).frame(height: 1).padding(.vertical, 10)
            .padding(.horizontal, -KedvioTheme.Metric.cardPadding)
    }
}

/// A client with no figures to show, or a tool that is off: its name and state over why, and what
/// trails, in one outlined line. Shared by Clients, Context window and Tools.
struct ClientStrip<Trailing: View>: View {
    let name: String
    /// A tool's symbol; nil shows the client's own icon.
    var symbol: String? = nil
    let pill: StatusPill
    let text: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: KedvioTheme.Space.l) {
            if let symbol {
                Image(systemName: symbol).font(KedvioFont.glyphLarge).foregroundStyle(KedvioTheme.inkSecondary)
                    .frame(width: 24, height: 24).accessibilityHidden(true)
            } else {
                ClientIcon(name: name, size: 24)
            }
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                HStack(spacing: KedvioTheme.Space.m) {
                    Text(name).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink).fixedSize()
                    pill
                }
                Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(text)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.vertical, KedvioTheme.Space.l)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous).strokeBorder(ControlEdge()))
    }
}

/// A client with nothing in the range: its name, whether Kedvio is set up there, and which tools.
private struct IdleClientCard: View {
    let client: Client
    /// Output folding is on here.
    let on: Bool
    let tools: [String]

    var body: some View {
        let unset = !on && tools.isEmpty
        ClientStrip(
            name: client.rawValue,
            pill: StatusPill(unset ? .warn : .neutral, unset ? "Not set up" : "Quiet"),
            text: unset ? "Not set up. Add Kedvio's tools on the Tools page." : "Set up, nothing recorded in this range."
        ) {
            if !tools.isEmpty { SetUpPills(tools: tools, wraps: false) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The tools set up in a client, as small pills with a green dot.
private struct SetUpPills: View {
    let tools: [String]
    var wraps = true

    var body: some View {
        if wraps {
            WrappingRow(spacing: 6) { pills }.fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 6) { pills }
        }
    }

    private var pills: some View {
        ForEach(tools, id: \.self) { tool in
            HStack(spacing: 5) {
                Circle().fill(KedvioTheme.signal).frame(width: 5, height: 5)
                Text(Self.short(tool)).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkSecondary)
            }
            .padding(.horizontal, 7).frame(height: 20)
            .background(KedvioTheme.signal.opacity(0.1), in: Capsule())
            .lineLimit(1)
            .help(tool)
        }
    }

    /// "RTK (Rust Token Killer)" → "RTK": the full name shows on hover.
    static func short(_ name: String) -> String {
        name.split(separator: " (").first.map(String.init) ?? name
    }
}

/// Each client's share of all savings as one 100% bar, coloured as on Overview's chart, with a
/// key under it. Shares are parts of one whole, so they sit together rather than on each card.
private struct ShareStrip: View {
    let rows: [ClientBreakdown.Row]
    let total: Int

    /// Overview's colours: clients in their fixed order, the series palette by position.
    private func color(_ name: String) -> Color {
        let present = Client.allCases.map(\.rawValue).filter { name in rows.contains { $0.name == name } }
        let index = present.firstIndex(of: name) ?? 0
        return KedvioTheme.series[index % KedvioTheme.series.count]
    }

    var body: some View {
        let shares = ClientBreakdown.shares(rows.map { $0.saved ?? 0 })
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let gaps = CGFloat(rows.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(rows, id: \.name) { row in
                        Rectangle().fill(color(row.name))
                            .frame(width: max(2, (proxy.size.width - gaps) * CGFloat(row.saved ?? 0) / CGFloat(max(total, 1))))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            HStack(spacing: 16) {
                ForEach(Array(rows.enumerated()), id: \.element.name) { index, row in
                    HStack(spacing: 5) {
                        Circle().fill(color(row.name)).frame(width: 7, height: 7)
                        Text(row.name).foregroundStyle(KedvioTheme.inkSecondary)
                        Text("\(shares[index])%").fontWeight(.semibold).foregroundStyle(KedvioTheme.ink)
                        Text("~" + KedvioFormat.compact(row.saved ?? 0)).foregroundStyle(KedvioTheme.inkTertiary)
                    }
                }
            }
            .font(KedvioFont.caption)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Share of savings: " + rows.enumerated().map { "\($0.element.name) \(shares[$0.offset]) percent" }.joined(separator: ", "))
    }
}

/// A label with its value on the right over a thin bar, as in the reference's allowance meters.
struct Meter: View {
    let label: String
    let value: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 4)
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .fontWeight(.semibold).foregroundStyle(value == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
            }
            .font(KedvioFont.caption).lineLimit(1)
            if let value { ShareBar(value: value) } else { MeterTrack().frame(height: 4) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// "● Folding ~2.8K": where a client's savings came from.
private struct SourceKey: View {
    let label: String
    let value: Int

    var body: some View {
        HStack(spacing: 5) {
            // ponytail: no colour dot — no chart on the card for it to key.
            Text(label).foregroundStyle(KedvioTheme.inkTertiary)
            Text(value > 0 ? "~" + KedvioFormat.compact(value) : "—")
                .fontWeight(.semibold).foregroundStyle(value > 0 ? KedvioTheme.ink : KedvioTheme.inkTertiary)
        }
        .font(KedvioFont.caption)
        .accessibilityElement(children: .combine)
    }
}

/// A client's daily savings: straight segments between days over a faint fill, a dashed
/// baseline, the peak dotted and named in the title row, and today marked at the right edge.
private struct ClientTrend: View {
    let values: [Int]
    let days: [Date]
    private let height: CGFloat = 40

    var body: some View {
        let top = values.max() ?? 0
        let peak = max(top, 1)
        let peakIndex = values.firstIndex(of: top) ?? 0
        let showsToday = days.last.map { Calendar.current.isDateInToday($0) } ?? false
        let sparse = values.filter { $0 > 0 }.count < 3
        VStack(spacing: 6) {
            HStack {
                Text("Saved per day · active \(values.filter { $0 > 0 }.count) of \(values.count) days")
                Spacer()
                if top > 0, days.indices.contains(peakIndex) {
                    Text("Peak ~\(KedvioFormat.compact(top)) on \(days[peakIndex].formatted(.dateTime.day().month(.abbreviated)))")
                }
            }
            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
            GeometryReader { proxy in
                let step = values.count > 1 ? proxy.size.width / CGFloat(values.count - 1) : 0
                let points = values.indices.map {
                    CGPoint(x: CGFloat($0) * step, y: 2 + (height - 3) * (1 - CGFloat(values[$0]) / CGFloat(peak)))
                }
                let line = Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                ZStack(alignment: .topLeading) {
                    Path { base in
                        base.move(to: CGPoint(x: 0, y: height))
                        base.addLine(to: CGPoint(x: proxy.size.width, y: height))
                    }
                    .stroke(KedvioTheme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    if showsToday {
                        Path { rule in
                            rule.move(to: CGPoint(x: proxy.size.width - 0.5, y: 0))
                            rule.addLine(to: CGPoint(x: proxy.size.width - 0.5, y: height))
                        }
                        .stroke(KedvioTheme.inkFaint, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                    if !sparse, let first = points.first, let last = points.last {
                        Path { area in
                            area.addPath(line)
                            area.addLine(to: CGPoint(x: last.x, y: height))
                            area.addLine(to: CGPoint(x: first.x, y: height))
                            area.closeSubpath()
                        }
                        .fill(KedvioTheme.signal.opacity(0.14))
                    }
                    if sparse {
                        // One or two active days: a line from zero to a spike reads as a trend
                        // that isn't there, so show each active day as a stem and a dot.
                        ForEach(values.indices.filter { values[$0] > 0 }, id: \.self) { index in
                            Path { stem in
                                stem.move(to: CGPoint(x: points[index].x, y: height))
                                stem.addLine(to: points[index])
                            }
                            .stroke(KedvioTheme.signal.opacity(0.5), lineWidth: 1.5)
                            Circle().fill(KedvioTheme.signal).frame(width: 7, height: 7).position(points[index])
                        }
                    } else {
                        line.stroke(KedvioTheme.signal, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                    if top > 0, points.indices.contains(peakIndex) {
                        Circle().fill(KedvioTheme.signal).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(KedvioTheme.surface, lineWidth: 2))
                            .position(points[peakIndex])
                    }
                }
            }
            .frame(height: height)
            HStack {
                Text(days.first.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
                Spacer()
                Text(showsToday ? "Today" : days.last.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
            }
            .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        }
        .accessibilityHidden(true)
    }
}

/// Figures behind the Clients page. Event metadata only: times, clients and tool names.
enum ClientBreakdown {
    /// Table columns, in order.
    enum Column: CaseIterable { case client, share, saved, events, lastActive }

    /// Wide: every column. Regular: Last active dropped. Compact: two-line rows (name with its
    /// share sentence, savings trailing).
    static func columns(for layout: KedvioTheme.Layout.Width) -> [Column] {
        switch layout {
        case .wide: Column.allCases
        case .regular: [.client, .share, .saved, .events]
        case .compact: [.client, .saved]
        }
    }

    /// One active client in the range.
    struct Row: Equatable {
        let name: String
        let events: Int
        /// Folds plus RTK command savings matched to this client; nil when nothing was measured.
        let saved: Int?
        /// Every event went through RTK, whose ledger can't be split by client.
        let viaRTK: Bool
        /// Share of all events, 0…1, and the same as a whole percent that sums to 100 across rows.
        let fraction: Double
        let share: Int
        let latest: Date?

        var spoken: String {
            "\(name), \(share) percent of events, \(events) events"
                + (saved.map { ", about \(KedvioFormat.compact($0)) tokens saved" } ?? "")
        }
    }

    /// Active clients, most events first then by name, with savings and shares.
    static func rows(_ records: [RecordedEvent], commands: [RecordedEvent] = []) -> [Row] {
        let groups = Dictionary(grouping: records, by: \.clientName)
        let names = groups.keys.sorted {
            let lhs = groups[$0, default: []].count
            let rhs = groups[$1, default: []].count
            return lhs == rhs ? $0 < $1 : lhs > rhs
        }
        let commandSaved = commands.filter { $0.client != nil }
            .reduce(into: [String: Int]()) { $0[$1.clientName, default: 0] += $1.savedTokens ?? 0 }
        let counts = names.map { groups[$0, default: []].count }
        let shares = shares(counts)
        let total = max(records.count, 1)
        return names.enumerated().map { index, name in
            let events = groups[name, default: []]
            let folds = ActivityDay(date: .now, records: events).estimatedTokens
            let saved = folds == nil && commandSaved[name] == nil ? nil : (folds ?? 0) + (commandSaved[name] ?? 0)
            return Row(
                name: name, events: events.count, saved: saved,
                viaRTK: events.allSatisfy { $0.source == "rtk" },
                fraction: Double(events.count) / Double(total), share: shares[index],
                latest: events.map(\.timestamp).max())
        }
    }

    /// Known clients with no events in the range.
    static func idle(_ rows: [Row]) -> [Client] {
        Client.allCases.filter { client in !rows.contains { $0.name == client.rawValue } }
    }

    /// Whole percentages of `counts` that add up to exactly 100 (largest remainder), so a table's
    /// share column never reads 99% or 101% in all.
    static func shares(_ counts: [Int]) -> [Int] {
        let total = counts.reduce(0, +)
        guard total > 0 else { return counts.map { _ in 0 } }
        let exact = counts.map { Double($0) * 100 / Double(total) }
        var floors = exact.map { Int($0.rounded(.down)) }
        let short = 100 - floors.reduce(0, +)
        let order = exact.indices.sorted {
            let a = exact[$0] - Double(floors[$0])
            let b = exact[$1] - Double(floors[$1])
            return a == b ? $0 < $1 : a > b
        }
        for index in order.prefix(short) { floors[index] += 1 }
        return floors
    }

    /// "now", "12m ago", "3h ago", "2d ago": short enough for a 72 pt column.
    static func lastActive(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3_600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3_600))h ago"
        default: return "\(Int(seconds / 86_400))d ago"
        }
    }

    /// The strip: clients active, the top client's share, tokens saved, events.
    static func figures(rows: [Row], records: [RecordedEvent], commands: [RecordedEvent]) -> [KPICell] {
        let idle = idle(rows).map(\.rawValue)
        let folds = ActivityDay(date: .now, records: records).estimatedTokens
        let commandTotal = commands.compactMap(\.savedTokens).reduce(0, +)
        let saved = folds == nil && commands.isEmpty ? nil : (folds ?? 0) + commandTotal
        let unmatched = commands.filter { $0.client == nil }.compactMap(\.savedTokens).reduce(0, +)
        let activeDays = Set(records.map { Calendar.current.startOfDay(for: $0.timestamp) }).count
        let top = rows.first
        return [
            KPICell(
                "Clients active", value: rows.count.usFormatted(), unit: "of \(Client.allCases.count)",
                note: idle.isEmpty ? "Every supported client" : idle.joined(separator: ", ") + " idle"),
            KPICell(
                "Top client", value: top.map { "\($0.share)" }, unit: top == nil ? nil : "%",
                note: top.map { "\($0.name) · \($0.events.usFormatted()) events" }),
            KPICell(
                "Tokens saved", value: saved.map(KedvioFormat.compact),
                note: saved == nil
                    ? "Nothing measured"
                    : unmatched > 0
                        ? "~\(KedvioFormat.compact(unmatched)) with no known client" : "Folds and RTK commands",
                valueTint: saved == nil ? nil : KedvioTheme.signal),
            KPICell(
                "Events", value: KedvioFormat.compact(records.count),
                note: "on \(activeDays) \(activeDays == 1 ? "day" : "days")"),
        ]
    }

    /// Events in each local hour, split by client. Labels are "00" … "23"; empty pairs are left out.
    static func hourly(_ records: [RecordedEvent], calendar: Calendar = .current) -> [BarSegment] {
        var counts: [String: Int] = [:]
        for record in records {
            let hour = String(format: "%02d", calendar.component(.hour, from: record.timestamp))
            counts[hour + "\u{1F}" + record.clientName, default: 0] += 1
        }
        return counts.map { key, value in
            let parts = key.split(separator: "\u{1F}", maxSplits: 1).map(String.init)
            return BarSegment(label: parts[0], series: parts.count > 1 ? parts[1] : "", value: value)
        }
        .sorted { $0.id < $1.id }
    }

    /// Events on each local day, by client.
    static func daily(_ records: [RecordedEvent], calendar: Calendar = .current) -> [DayPoint] {
        Dictionary(grouping: records) { "\(calendar.startOfDay(for: $0.timestamp).timeIntervalSinceReferenceDate)\u{1F}\($0.clientName)" }
            .compactMap { _, rows in
                rows.first.map { DayPoint(day: calendar.startOfDay(for: $0.timestamp), series: $0.clientName, value: rows.count) }
            }
    }

    /// The most used tools across clients, most events first then by name, split by client. Tools
    /// past `limit` fold into one "Other" row named with how many it holds.
    static func tools(_ records: [RecordedEvent], limit: Int) -> (order: [String], segments: [BarSegment]) {
        var totals: [String: Int] = [:]
        var split: [String: [String: Int]] = [:]
        for record in records {
            totals[record.toolName, default: 0] += 1
            split[record.toolName, default: [:]][record.clientName, default: 0] += 1
        }
        let ranked: [String] = totals.keys.sorted { lhs, rhs in
            let left = totals[lhs] ?? 0
            let right = totals[rhs] ?? 0
            return left == right ? lhs < rhs : left > right
        }
        let fold = ranked.count > limit
        let kept: [String] = Array(ranked.prefix(fold ? limit - 1 : limit))
        let rest: [String] = Array(ranked.dropFirst(kept.count))
        var segments: [BarSegment] = []
        for tool in kept {
            for (client, count) in split[tool] ?? [:] {
                segments.append(BarSegment(label: tool, series: client, value: count))
            }
        }
        var order = kept
        if fold {
            let other = "Other (\(rest.count) tools)"
            var byClient: [String: Int] = [:]
            for tool in rest {
                for (client, count) in split[tool] ?? [:] { byClient[client, default: 0] += count }
            }
            for (client, count) in byClient { segments.append(BarSegment(label: other, series: client, value: count)) }
            order.append(other)
        }
        return (order, segments.sorted { $0.id < $1.id })
    }
}
/// Which columns a breakdown table shows at the page's width: every column from `Layout.table`,
/// the secondary ones dropped below it, two-line rows when compact. Shared by Clients and Compression.
enum BreakdownTable {
    static func layout(_ pageWidth: CGFloat) -> KedvioTheme.Layout.Width {
        pageWidth >= KedvioTheme.Layout.table ? .wide : pageWidth >= KedvioTheme.Layout.regular ? .regular : .compact
    }

    /// Column widths, multiples of 4 (spec §9).
    enum Column {
        static let count: CGFloat = 64
        static let tokens: CGFloat = 72
        static let percent: CGFloat = 56
        static let time: CGFloat = 84
        static let name: CGFloat = 180
        static let bar: CGFloat = 96
        static let disclosure: CGFloat = 12
    }

    /// Whole-number percent of a 0…1 fraction, never below zero.
    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "—" }
        return max(fraction, 0).formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))
    }
}
