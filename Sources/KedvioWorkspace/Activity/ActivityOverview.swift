import SwiftUI

/// Activity-specific roles, resolved through the shared Instrument tokens.
enum ActivityColors {
    static func workspace(_ scheme: ColorScheme) -> Color { KedvioTheme.canvas }
}

struct ActivityCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.inStatStrip) private var inStrip

    var inset: CGFloat = KedvioTheme.Metric.cardPadding

    func body(content: Content) -> some View {
        if inStrip {
            content
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Rectangle().fill(KedvioTheme.surface))
        } else {
            content
                .padding(inset)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .modifier(SurfaceCard())
        }
    }
}

/// Refresh failed, but older figures are still on screen: one warning banner with a retry.
struct RefreshFailedBanner: View {
    let message: String
    var action = "Try again"
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(KedvioTheme.warning)
                .accessibilityHidden(true)
            Text(message)
                .font(KedvioFont.body).foregroundStyle(KedvioTheme.ink)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action, action: retry).buttonStyle(.kedvioSecondarySmall)
        }
        .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KedvioTheme.warningSoft, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Warning")
    }
}

/// Top of the Overview: the period's figures as one strip of cells.
struct ActivityOverview: View {
    let report: ActivityReport
    /// RTK's estimate by day, added to the folds so this matches the chart and Compression.
    var rtkSaved: [Date: Int] = [:]
    let catalogue: [Tool]

    private var activeDays: Int { report.days.filter { $0.events > 0 }.count }

    var body: some View {
        TileGrid(minimum: 168) {
            tokensTile
            eventsTile
            reductionTile
            toolsTile
        }
    }

    private var tokensTile: some View {
        var parts: [String] = []
        let total = report.tokensSaved(rtk: rtkSaved)
        let active = report.days.filter { (report.saved(on: $0, rtk: rtkSaved) ?? 0) > 0 }.count
        if let total, active > 0 {
            parts.append("~\(KedvioFormat.compact(total / active))/day")
        }
        if let best = report.days.max(by: { (report.saved(on: $0, rtk: rtkSaved) ?? 0) < (report.saved(on: $1, rtk: rtkSaved) ?? 0) }),
            let tokens = report.saved(on: best, rtk: rtkSaved), tokens > 0
        {
            parts.append("best \(best.date.formatted(.dateTime.weekday(.abbreviated))) \(KedvioFormat.compact(tokens))")
        }
        let folds = report.estimatedTokens ?? 0
        return ContextTile(
            label: "Tokens saved", value: total.map(KedvioFormat.compact),
            context: parts.isEmpty ? "Estimate unavailable" : parts.joined(separator: " · "),
            help: total.map {
                "\($0.usFormatted()) estimated tokens saved in the last \(report.days.count) days: \(folds.usFormatted()) by folding, \(($0 - folds).usFormatted()) by RTK. Counted from trimmed output, not from your bill."
            })
    }

    private var reductionTile: some View {
        let reduction = report.outputReduction
        let input = report.days.compactMap(\.inputBytes).reduce(0, +)
        let output = report.days.compactMap(\.outputBytes).reduce(0, +)
        return ContextTile(
            label: (reduction ?? 0) < 0 ? "Fold increase" : "Fold reduction",
            value: reduction.map { abs($0).formatted(.percent.precision(.fractionLength(1)).locale(KedvioFormat.us)) },
            context: input > 0 ? "\(KedvioFormat.bytes(input)) in → \(KedvioFormat.bytes(output)) out" : "No byte measurements",
            meter: reduction.map { max(0, $0) })
    }

    private var eventsTile: some View {
        let split: String
        if let events = report.recordedEvents, !events.isEmpty {
            split = Dictionary(grouping: events, by: \.clientName)
                .map { (name: $0.key, count: $0.value.count) }
                .sorted { $0.count > $1.count }
                .prefix(2)
                .map { "\($0.name) \($0.count.usFormatted())" }
                .joined(separator: " · ")
        } else {
            split = "Client split unavailable"
        }
        // Kedvio's own records. Events lists RTK's commands in place of the rewrites that routed
        // them, so its first tab counts differently; the help says so.
        return ContextTile(
            label: "Recorded events", value: report.eventCount.usFormatted(), context: split,
            help:
                "Kedvio's records: folded outputs plus commands its hook routed to RTK. Events shows RTK's own command rows in place of those rewrites, under Folds and commands, and the rewrites on their own tab."
        )
    }

    private var toolsTile: some View {
        let active = catalogue.filter(\.isActive).count
        let review = catalogue.filter { $0.states.values.contains { $0 == .drifted || $0 == .unknown } }.count
        return tile(
            "Active tools", catalogue.isEmpty ? nil : active.usFormatted(),
            context: catalogue.isEmpty
                ? "Reading configuration…"
                : review > 0 ? "\(review) need\(review == 1 ? "s" : "") review" : active == 0 ? "None turned on" : "All configured",
            contextTint: review > 0 ? KedvioTheme.warning : active == 0 ? nil : KedvioTheme.signal)
    }

    private func tile(_ label: String, _ value: String?, context: String, contextTint: Color? = nil) -> some View {
        ContextTile(label: label, value: value, context: context, contextTint: contextTint)
    }
}

/// Tools that drifted from the ledger or could not be read, shown above the Overview.
struct AttentionBanner: View {
    let entry: Entry
    let total: Int
    let review: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.state.symbol).foregroundStyle(KedvioTheme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.state == .unknown ? "\(entry.title) could not be read" : "\(entry.title) was modified outside Kedvio")
                    .font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                Text(total > 1 ? "\(total - 1) more need review" : "Review the change before it drifts further")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            }
            Spacer()
            Button("Review change", action: review).buttonStyle(.kedvioSecondarySmall)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(KedvioTheme.warningSoft, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
    }
}

/// The latest folds and RTK commands, newest first: the rows that carry savings. Rewrites only
/// route a command to RTK, whose own row follows, so they are left to the Events page. Each row
/// opens Events filtered to its tool.
struct RecentEventsCard: View {
    let events: [RecordedEvent]?
    let viewAll: () -> Void
    let openTool: (String) -> Void

    var body: some View {
        KedvioCard("Recent events", flush: true) {
            SectionLink("View all", action: viewAll)
                .accessibilityLabel("View all events")
        } content: {
            if let events, !events.isEmpty {
                // RTK commands that passed through unchanged saved nothing; leave them to Events.
                let recent = Array(
                    events.filter { !$0.isHook && !($0.isRTKCommand && ($0.savedTokens ?? 0) == 0) }
                        .sorted { $0.timestamp > $1.timestamp }.prefix(5))
                VStack(spacing: 0) {
                    ForEach(recent) { event in
                        Rectangle().fill(KedvioTheme.hairline).frame(height: 1)
                        TableRow {
                            openTool(event.toolName)
                        } content: {
                            row(event)
                        }
                        .help("Show \(event.toolName) events")
                        .accessibilityLabel(
                            "\(event.displayName), \(event.clientName), \(event.timestamp.formatted(.relative(presentation: .named)))"
                        )
                        .accessibilityHint("Shows events for this tool")
                    }
                }
            } else {
                Text("No event details this period")
                    .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                    .padding(.horizontal, KedvioTheme.Metric.cardPadding).padding(.vertical, 8)
            }
        }
    }

    private func row(_ event: RecordedEvent) -> some View {
        ListRow(
            title: event.displayName,
            subtitle:
                "\(event.isRTKCommand ? (event.client == nil ? "RTK" : event.clientName + " · RTK") : event.clientName) · \(event.timestamp.formatted(.relative(presentation: .named)))",
            minHeight: KedvioTheme.Metric.rowTall
        ) {
            if event.isRTKCommand && event.client == nil {
                // RTK's own history doesn't say which client ran the command.
                Image(systemName: "terminal").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkSecondary)
                    .frame(width: 22, height: 22)
                    .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                ClientIcon(name: event.clientName)
            }
        } trailing: {
            // What the row did, as the Events table says it: tokens and reduction for a fold,
            // the command's category for an RTK rewrite.
            if event.isHook {
                if let category = event.categoryLabel {
                    TagChip(category)
                } else {
                    Text("Rewritten").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let saved = event.savedTokens {
                        Text("~" + KedvioFormat.compact(saved)).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                    }
                    if let reduction = event.reduction {
                        Text(reduction.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us)))
                            .font(KedvioFont.caption)
                            .foregroundStyle(
                                reduction < 0 ? KedvioTheme.warning : reduction >= 0.5 ? KedvioTheme.signal : KedvioTheme.inkSecondary)
                    }
                }
                .monospacedDigit()
            }
        }
    }
}
