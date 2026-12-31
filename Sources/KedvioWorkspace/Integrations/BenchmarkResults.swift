import SwiftUI

/// The benchmark as figures: headline cells, a p50–p95 range for each timing on one shared
/// scale, the folding fixtures, the ledger, and the CLI's own text behind a disclosure.
struct BenchmarkResults: View {
    let report: BenchmarkReport
    let output: String
    @StateObject private var raw = RawToggle()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            KPIStrip(Self.figures(report))
            if !report.timings.isEmpty {
                KedvioCard("Timings", flush: true, headerBottomPadding: KedvioTheme.Space.m) {
                    Text("Median to 95th percentile")
                } content: {
                    RangeTable(rows: report.timings, label: "Timing")
                }
            }
            AdaptivePair {
                KedvioCard("Folding", flush: true, headerBottomPadding: KedvioTheme.Space.m) {
                    Text("Synthetic shell output")
                } content: {
                    FixtureTable(fixtures: report.fixtures)
                }
            } trailing: {
                KedvioCard("Metrics ledger", flush: true, headerBottomPadding: KedvioTheme.Space.m) {
                    Text("Median to 95th percentile")
                } content: {
                    RangeTable(rows: report.ledger, label: "Operation")
                }
            }
            KedvioCard(nil, flush: true) {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(KedvioMotion.animation(.disclosure, reduceMotion: reduceMotion)) { raw.on.toggle() }
                    } label: {
                        HStack(spacing: KedvioTheme.Space.m) {
                            Image(systemName: "chevron.right").font(KedvioFont.glyphSmall)
                                .foregroundStyle(KedvioTheme.inkTertiary)
                                .rotationEffect(.degrees(raw.on ? 90 : 0))
                                .accessibilityHidden(true)
                            Text("CLI output").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, KedvioTheme.Space.xl)
                        .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("CLI output")
                    .accessibilityValue(raw.on ? "Expanded" : "Collapsed")
                    if raw.on {
                        Text(output.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(KedvioFont.codeSmall).foregroundStyle(KedvioTheme.inkSecondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(KedvioTheme.Space.l)
                            .background(
                                KedvioTheme.surfaceSunken,
                                in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                            )
                            .padding([.horizontal, .bottom], KedvioTheme.Space.xl)
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    nonisolated static func figures(_ report: BenchmarkReport) -> [KPICell] {
        let status = report.timings.first { $0.name.hasPrefix("Status") }
        let hook = report.timings.first { $0.name.hasPrefix("Hook") }
        let input = report.fixtures.reduce(0) { $0 + $1.input }
        let output = report.fixtures.reduce(0) { $0 + $1.output }
        let read = report.ledger.last { $0.name.hasSuffix("read") }
        return [
            KPICell(
                "Status command", value: status.map { figure($0.p50) }, unit: status == nil ? nil : "ms",
                note: status.map { "p95 \(ms($0.p95))" } ?? "Not measured"),
            KPICell(
                "Hook start-up", value: hook.map { figure($0.p50) }, unit: hook == nil ? nil : "ms",
                note: hook.map { "Added per command · p95 \(ms($0.p95))" } ?? "Not measured"),
            KPICell(
                "Folding", value: input > 0 ? percent(1 - Double(output) / Double(input)) : nil,
                note: input > 0
                    ? "\(KedvioFormat.bytes(input)) → \(KedvioFormat.bytes(output)), \(report.fixtures.count) samples" : "Not measured"),
            KPICell(
                "Ledger read", value: read.map { figure($0.p50) }, unit: read == nil ? nil : "ms",
                note: read.map { $0.name.replacingOccurrences(of: " · read", with: "") } ?? "Not measured"),
        ]
    }

    /// The number alone, for a value whose unit is shown beside it.
    nonisolated static func figure(_ value: Double) -> String {
        value < 0.1 ? "<0.1" : value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    nonisolated static func ms(_ value: Double) -> String { figure(value) + " ms" }

    nonisolated static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))
    }
}

private final class RawToggle: ObservableObject {
    @Published var on = false
}

/// Separator above every row but the first, inset like the rows.
private struct TableSeparator: View {
    @Environment(\.rowInset) private var inset
    var body: some View {
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
    }
}

/// One row per timing: name, a p50–p95 range on a scale shared by the rows, and both figures.
/// Compact widths put the range under the name.
private struct RangeTable: View {
    let rows: [BenchmarkReport.Timing]
    let label: String
    @Environment(\.rowInset) private var inset
    @Environment(\.pageLayout) private var layout

    var body: some View {
        let peak = max(rows.map(\.p95).max() ?? 1, 0.001)
        VStack(spacing: 0) {
            HStack(spacing: KedvioTheme.Space.l) {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
                Text("p50 · p95").frame(width: RangeColumn.figures, alignment: .trailing)
            }
            .tableHeader()
            ForEach(Array(rows.enumerated()), id: \.element.name) { index, row in
                if index > 0 { TableSeparator() }
                Group {
                    if layout == .compact {
                        VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
                            HStack(spacing: KedvioTheme.Space.l) {
                                name(row)
                                figures(row)
                            }
                            RangeBar(p50: row.p50, p95: row.p95, peak: peak)
                        }
                        .padding(.vertical, KedvioTheme.Space.m)
                    } else {
                        HStack(spacing: KedvioTheme.Space.l) {
                            name(row).frame(width: RangeColumn.name, alignment: .leading)
                            RangeBar(p50: row.p50, p95: row.p95, peak: peak)
                            figures(row)
                        }
                    }
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue("median \(BenchmarkResults.ms(row.p50)), 95th percentile \(BenchmarkResults.ms(row.p95))")
            }
        }
    }

    private func name(_ row: BenchmarkReport.Timing) -> some View {
        Text(row.name).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func figures(_ row: BenchmarkReport.Timing) -> some View {
        Text("\(BenchmarkResults.ms(row.p50)) · \(BenchmarkResults.ms(row.p95))")
            .font(KedvioFont.caption).monospacedDigit().foregroundStyle(KedvioTheme.inkSecondary)
            .lineLimit(1)
            .frame(width: RangeColumn.figures, alignment: .trailing)
    }
}

private enum RangeColumn {
    static let name: CGFloat = 176
    static let figures: CGFloat = 128
}

/// The p50–p95 span on a 1 pt baseline, the median marked: geometry from the data.
private struct RangeBar: View {
    let p50: Double
    let p95: Double
    let peak: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let mark = KedvioTheme.Space.m
            let start = width * p50 / peak
            let end = max(width * p95 / peak, start + KedvioTheme.Space.xxs)
            ZStack(alignment: .leading) {
                Rectangle().fill(KedvioTheme.chartBase).frame(height: KedvioTheme.Stroke.edge)
                Capsule().fill(KedvioTheme.dataMid).frame(width: end - start + mark / 2, height: KedvioTheme.Space.xs)
                    .offset(x: start - mark / 4)
                Circle().fill(KedvioTheme.accent).frame(width: mark, height: mark).offset(x: start - mark / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: KedvioTheme.Space.l)
        .frame(minWidth: KedvioTheme.Space.huge)
        .accessibilityHidden(true)
    }
}

/// Each synthetic sample: the reduction as a share bar, bytes in → bytes out under the name.
private struct FixtureTable: View {
    let fixtures: [BenchmarkReport.Fixture]
    @Environment(\.rowInset) private var inset

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: KedvioTheme.Space.l) {
                Text("Sample").frame(maxWidth: .infinity, alignment: .leading)
                Text("Reduced").frame(width: FixtureColumn.percent, alignment: .trailing)
            }
            .tableHeader()
            ForEach(Array(fixtures.enumerated()), id: \.element.name) { index, fixture in
                if index > 0 { TableSeparator() }
                HStack(spacing: KedvioTheme.Space.l) {
                    VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                        Text(fixture.name).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink).lineLimit(1)
                        Text("\(KedvioFormat.bytes(fixture.input)) → \(KedvioFormat.bytes(fixture.output))")
                            .font(KedvioFont.caption).monospacedDigit().foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                    }
                    .frame(width: FixtureColumn.name, alignment: .leading)
                    ShareBar(value: fixture.reduction)
                    Text(BenchmarkResults.percent(fixture.reduction))
                        .font(KedvioFont.bodyMedium).monospacedDigit().foregroundStyle(KedvioTheme.ink)
                        .frame(width: FixtureColumn.percent, alignment: .trailing)
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.rowTall, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(fixture.name)
                .accessibilityValue(
                    "\(BenchmarkResults.percent(fixture.reduction)) smaller, \(KedvioFormat.bytes(fixture.input)) to \(KedvioFormat.bytes(fixture.output))"
                )
            }
        }
    }
}

private enum FixtureColumn {
    static let name: CGFloat = 112
    static let percent: CGFloat = 56
}
