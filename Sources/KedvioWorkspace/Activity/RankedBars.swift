import Charts
import SwiftUI

/// One piece of a bar: `value` of `label` that belongs to `series` (a client, say).
struct BarSegment: Identifiable, Equatable {
    let label: String
    let series: String
    let value: Int
    var id: String { label + "\u{1F}" + series }
}

/// Series colours follow the entity, never its rank: known clients keep their place in the app's
/// client order, anything else takes the last series hue.
enum SeriesColour {
    static func order(_ names: some Sequence<String>) -> [String] {
        Array(Set(names)).sorted { lhs, rhs in
            let left = Client.allCases.firstIndex { $0.rawValue == lhs } ?? Int.max
            let right = Client.allCases.firstIndex { $0.rawValue == rhs } ?? Int.max
            return left == right ? lhs < rhs : left < right
        }
    }

    static func colour(_ name: String) -> Color {
        let index = Client.allCases.firstIndex { $0.rawValue == name } ?? KedvioTheme.series.count - 1
        return KedvioTheme.series[min(index, KedvioTheme.series.count - 1)]
    }
}

/// Ranked horizontal bars on one shared axis, each split by series. The card is always the same
/// height whatever the data: a headline line, `slots` row places (filled from the top) and a legend
/// line. Callers fold anything past `slots` into an "Other" row, so it never grows.
/// Said in the first row a ranked card's data leaves empty. The card keeps its six-row height so
/// it never jumps when the range changes; this line makes a short list read as complete rather
/// than as a gap or a list still loading.
struct RankedSlotsNote: View {
    let filled: Int

    var body: some View {
        if filled < RankedBars.slots {
            Text(filled == 0 ? "Nothing recorded in this range" : "Nothing else in this range")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: RankedBars.rowHeight)
        }
    }
}

struct RankedBars: View {
    let segments: [BarSegment]
    /// Labels in rank order, top first.
    let order: [String]
    /// What one unit is, for the hover line ("event").
    let unit: String
    /// Colours for series that aren't clients; clients keep theirs.
    var palette: [String: Color] = [:]
    @StateObject private var hover = LabelHover()

    static let rowHeight: CGFloat = 30
    /// Rows a ranked card has room for; callers keep `slots - 1` and fold the rest into "Other".
    static let slots = 6

    private var totals: [String: Int] {
        segments.reduce(into: [:]) { $0[$1.label, default: 0] += $1.value }
    }

    private var series: [String] { SeriesColour.order(segments.map(\.series)) }

    private func colour(_ name: String) -> Color { palette[name] ?? SeriesColour.colour(name) }

    var body: some View {
        let totals = totals
        VStack(alignment: .leading, spacing: 10) {
            detail(totals)
            // Plain rows rather than a chart: the names get a fixed column and every bar shares
            // one scale, the leader's total.
            let peak = max(totals.values.max() ?? 1, 1)
            VStack(spacing: 0) {
                ForEach(order.prefix(Self.slots), id: \.self) { label in
                    row(label, total: totals[label] ?? 0, peak: peak)
                }
                RankedSlotsNote(filled: min(order.count, Self.slots))
            }
            .frame(height: Self.rowHeight * CGFloat(Self.slots), alignment: .top)
            // The legend's line is kept even with one series, so the card's height never changes.
            SeriesLegend(series: series, colour: colour).opacity(series.count > 1 ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(order.map { "\($0), \(totals[$0] ?? 0) \(unit)s" }.joined(separator: "; "))
    }

    private func row(_ label: String, total: Int, peak: Int) -> some View {
        let parts = series.compactMap { name in segments.first { $0.label == label && $0.series == name } }
        let dimmed = hover.label != nil && hover.label != label
        return HStack(spacing: 10) {
            Text(label).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 112, alignment: .leading)
            GeometryReader { proxy in
                let width = proxy.size.width * CGFloat(total) / CGFloat(peak)
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        RoundedRectangle(cornerRadius: KedvioTheme.Radius.mark, style: .continuous).fill(colour(part.series))
                            .frame(width: max(2, width * CGFloat(part.value) / CGFloat(max(total, 1)) - 2))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 12)
            Text("~" + KedvioFormat.compact(total)).font(KedvioFont.caption).monospacedDigit()
                .foregroundStyle(KedvioTheme.ink).frame(width: 44, alignment: .trailing)
        }
        .frame(height: Self.rowHeight)
        .opacity(dimmed ? 0.4 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hover.label = label } else if hover.label == label { hover.label = nil }
        }
    }

    /// The hovered row's split, or the leader when nothing is hovered. Always one line, so the
    /// chart below never moves.
    private func detail(_ totals: [String: Int]) -> some View {
        let label = hover.label ?? order.first ?? ""
        let parts = segments.filter { $0.label == label }.sorted { $0.value > $1.value }
            .map { "\($0.series) \($0.value.usFormatted())" }
        let total = totals[label] ?? 0
        let lead = hover.label == nil ? "Top: " : ""
        return Text(
            order.isEmpty
                ? " "
                : "\(lead)\(label) · ~\(KedvioFormat.compact(total)) \(unit)\(total == 1 ? "" : "s") saved"
                    + (parts.count > 1 ? " · " + parts.joined(separator: ", ") : "")
        )
        .font(KedvioFont.micro).foregroundStyle(KedvioTheme.inkSecondary).monospacedDigit()
        .lineLimit(1)
    }
}

private final class LabelHover: ObservableObject {
    @Published var label: String?
}

/// Swatch and name for each series, in the fixed client order.
struct SeriesLegend: View {
    let series: [String]
    let colour: (String) -> Color

    var body: some View {
        HStack(spacing: 14) {
            ForEach(series, id: \.self) { name in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: KedvioTheme.Radius.mark, style: .continuous).fill(colour(name)).frame(
                        width: 8, height: 8)
                    Text(name)
                }
            }
        }
        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
        .frame(height: 16, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One value of one series on one day.
struct DayPoint: Identifiable, Equatable {
    let day: Date
    let series: String
    let value: Int
    var id: String { "\(day.timeIntervalSinceReferenceDate)\u{1F}\(series)" }
}
