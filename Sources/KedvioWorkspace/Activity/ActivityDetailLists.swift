import SwiftUI

/// All-time savings: the combined estimate up top, then each source with its
/// share of the total, what it does and how much activity it counted.
struct ActivityTotalList: View {
    let sources: ActivitySources?

    var body: some View {
        KedvioCard("All-time savings", flush: true) {
            if let since = firstDay {
                Text("Since " + since.formatted(.dateTime.day().month(.abbreviated).year()))
                    .help("RTK's oldest day on record; Kedvio's ledger may reach further back.")
            }
        } content: {
            if let totals = sources?.totals {
                let ledger = ["available", "empty"].contains(totals.ledgerStatus) ? totals.estimatedTokensSaved : nil
                let rtk = totals.rtkSummary.status == "available" ? totals.rtkSummary.estimatedTokensSaved : nil
                let total = combined(ledger, rtk)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(total.map(KedvioFormat.compact) ?? "—")
                            .font(KedvioFont.metric).foregroundStyle(total == nil ? KedvioTheme.inkTertiary : KedvioTheme.signal)
                        Text("tokens trimmed from tool output").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                            .help("Kedvio's and RTK's own estimates of what they removed. They don't measure your bill.")
                        Spacer(minLength: 8)
                    }
                    .monospacedDigit()
                    .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.bottom, 12)
                    divider
                    source(
                        "Output folding", detail: "Kedvio ledger · \(totals.eventCount.usFormatted()) events", value: ledger, total: total,
                        color: KedvioTheme.series[0])
                    divider
                    source(
                        "RTK commands",
                        detail: "RTK's ledger · "
                            + (totals.rtkSummary.totalCommands.map { "\($0.usFormatted()) commands" } ?? "commands unavailable"),
                        value: rtk, total: total, color: KedvioTheme.series[1])
                }
            } else {
                Text(sources == nil ? "Reading totals…" : "Source totals unavailable")
                    .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                    .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.vertical, 8)
            }
        }
    }

    /// RTK's oldest dated day, the furthest back either source is known to reach.
    private var firstDay: Date? {
        sources?.totals?.rtkSummary.savedByDay.keys.min()
    }

    private func source(_ name: String, detail: String, value: Int?, total: Int?, color: Color) -> some View {
        let share = value.flatMap { v in total.map { $0 > 0 ? Double(v) / Double($0) : 0 } }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
                Text(name).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                Spacer(minLength: 8)
                Text(value.map(KedvioFormat.compact) ?? "Unavailable")
                    .font(KedvioFont.bodyEmphasis).foregroundStyle(value == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
                    .help(value.map { "\($0.usFormatted()) estimated tokens" } ?? "")
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    MeterTrack()
                    Capsule().fill(color).frame(width: max(3, proxy.size.width * (share ?? 0)))
                }
            }
            .frame(height: 4)
            HStack {
                Text(detail)
                Spacer(minLength: 8)
                if let share { Text(share.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us)) + " of total") }
            }
            .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        }
        .monospacedDigit()
        .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    /// Both sources added; either one alone when the other is missing.
    private func combined(_ ledger: Int?, _ rtk: Int?) -> Int? {
        guard let ledger else { return rtk }
        guard let rtk else { return ledger }
        let sum = ledger.addingReportingOverflow(rtk)
        return sum.overflow ? nil : sum.partialValue
    }

    private var divider: some View {
        Rectangle().fill(KedvioTheme.hairline).frame(height: 1)
    }
}
