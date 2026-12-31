import AppKit
import SwiftUI

/// The menu bar glance: what Kedvio saved over the last seven days, what each client saved, and
/// whether the CLI is reachable. Every group keeps its height through a refresh.
struct WorkspaceMenu: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var state: WorkspaceState
    @ObservedObject var activity: ActivityState
    @StateObject private var model = MenuModel()

    private var hero: MenuHero? {
        activity.report.map { MenuSummary.hero(report: $0, rtk: model.rtkSaved(for: $0)) }
    }

    private var connection: MenuConnection {
        MenuSummary.connection(
            missingCLI: activity.missingCLI || state.missingCLI,
            failed: activity.failed || state.issue != nil,
            checking: activity.loading || state.loading,
            hasReport: activity.report != nil,
            anyActive: state.lastChecked == nil ? nil : state.catalogue.contains(where: \.isActive))
    }

    /// The CLI's own words for the last failed refresh: the savings report first, then the catalogue.
    private var failure: String? {
        if activity.failed { return activity.failure ?? state.issue }
        return state.issue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(spacing: KedvioTheme.Space.m) {
                SavingsHero(hero: hero, failure: failure, loading: activity.loading, reveal: model.reveal)
                clients
                UpdateButton(state: state, before: { dismiss() }) {
                    state.openSettings(.updates)
                    showWorkspace(.settings)
                }
                Button(action: openPrimary) {
                    HStack(spacing: KedvioTheme.Space.s) {
                        Text(connection == .cliMissing ? "Finish setup" : "Open Kedvio")
                        Image(systemName: "return").font(KedvioFont.glyphSmall).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.kedvioPrimaryFull)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(connection == .cliMissing ? "Finish setting up" : "Open Kedvio")
            }
            .padding(.horizontal, KedvioTheme.Space.l)
            footer
        }
        .frame(width: MenuMetric.width)
        .modifier(GlassShell())
        .background(TransparentWindow())
        // Escape closes the panel, as it does a menu.
        .background {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).hidden()
        }
        .tint(KedvioTheme.accent)
        .background(
            ChartWindowObserver {
                Task {
                    await activity.refresh(ifNeeded: true)
                    await state.refresh(ifNeeded: true)
                }
            }
        )
        .task { await state.refresh(ifNeeded: true) }
        .task(id: activity.report?.checkedAt) {
            guard let report = activity.report else { return }
            await model.loadSources(for: report)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            KedvioMark().frame(width: 20, height: 20).accessibilityHidden(true)
            Text("Kedvio").font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                .accessibilityAddTraits(.isHeader)
            ConnectionPill(connection: connection, action: connectionAction)
            Spacer(minLength: 0)
            Button {
                Task {
                    await activity.refresh()
                    await state.refresh()
                }
            } label: {
                Image(systemName: "arrow.clockwise").font(KedvioFont.glyph)
                    .frame(width: KedvioTheme.Metric.controlSmall, height: KedvioTheme.Metric.controlSmall)
            }
            .buttonStyle(MenuFooterButtonStyle(iconOnly: true))
            .disabled(activity.loading)
            .accessibilityLabel("Refresh")
            .help(checkedText)
        }
        .padding(.leading, KedvioTheme.Space.xl)
        .padding(.trailing, KedvioTheme.Space.m)
        .frame(height: KedvioTheme.Metric.titleBar)
    }

    /// The pill opens what fixes the state it names: setup without a CLI, Diagnostics after a failure.
    private var connectionAction: (() -> Void)? {
        switch connection {
        case .cliMissing:
            {
                FirstRunGate.open()
                showWorkspace(.activity)
            }
        case .unavailable: { showWorkspace(.diagnostics) }
        case .paused: { showWorkspace(.tools) }
        case .checking, .connected: nil
        }
    }

    // MARK: Clients

    private var clients: some View {
        let rows = MenuSummary.clientRows(
            report: activity.report, commands: model.commands(for: activity.report),
            catalogue: state.catalogue, issue: state.issue != nil,
            checked: state.lastChecked != nil)
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.client) { index, row in
                MenuClientRow(row: row, first: index == 0) { openClient(row) }
            }
        }
        .padding(KedvioTheme.Space.xs)
        .modifier(GlassCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clients")
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: KedvioTheme.Space.xxs) {
            Text(checkedText)
                .font(KedvioFont.footnote).monospacedDigit()
                .foregroundStyle(KedvioTheme.inkTertiary)
                .lineLimit(1)
                .help(model.sources?.issue ?? "")
            Spacer(minLength: KedvioTheme.Space.m)
            Button {
                state.settingsSection = .general
                showWorkspace(.settings)
            } label: {
                HStack(spacing: KedvioTheme.Space.xs) {
                    Text("Settings")
                    Keycap("⌘,")
                }
            }
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityLabel("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: KedvioTheme.Space.xs) {
                    Text("Quit")
                    Keycap("⌘Q")
                }
            }
            .keyboardShortcut("q", modifiers: .command)
            .accessibilityLabel("Quit Kedvio")
        }
        .buttonStyle(MenuFooterButtonStyle())
        .font(KedvioFont.caption)
        .padding(.leading, KedvioTheme.Space.xl)
        .padding(.trailing, KedvioTheme.Space.m)
        .frame(height: KedvioTheme.Metric.row)
    }

    private var checkedText: String {
        if activity.loading { return "Checking…" }
        if activity.failed { return "Refresh failed" }
        guard let report = activity.report else { return "Checking…" }
        return MenuSummary.checked(KedvioFormat.checked(report.checkedAt), rtkIssue: model.sources?.issue)
    }

    // MARK: Navigation

    private func openPrimary() {
        // Without the CLI nothing in the window can load: go straight to setup.
        if connection == .cliMissing { FirstRunGate.open() }
        showWorkspace(.activity)
    }

    private func openClient(_ row: MenuClient) {
        if state.sheet == nil {
            state.compactClient = row.client
            if let review = row.review { state.selection = Entry(tool: review, client: row.client) }
        }
        showWorkspace(.tools)
    }

    private func showWorkspace(_ section: WorkspaceSection) {
        state.section = section
        // The panel stays up over the window otherwise.
        dismiss()
        openWindow(id: "workspace")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Panel geometry with no shared token yet (requested as `Metric.menuWidth`).
private enum MenuMetric {
    static let width: CGFloat = 360
    /// Client icons in the panel's rows (the tray rows' 18 pt icon).
    static let icon: CGFloat = 18
}

// MARK: - Model

/// RTK's savings for the menu's report, so the hero adds the same figures the Overview does.
@MainActor
final class MenuModel: ObservableObject {
    @Published private(set) var sources: ActivitySources?
    @Published private(set) var sourceDate: Date?
    let reveal = ChartReveal()

    func rtkSaved(for report: ActivityReport) -> [Date: Int] {
        sources?.rtkSavedByDay ?? [:]
    }

    func commands(for report: ActivityReport?) -> [RecordedEvent] {
        guard let report, let sources else { return [] }
        return sources.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt) ?? []
    }

    func loadSources(for report: ActivityReport) async {
        let result = await ActivitySources.loadTotals()
        guard !Task.isCancelled else { return }
        sources = result
        sourceDate = report.checkedAt
    }
}

/// The hero's figures, worked out once and formatted with the app's one compact formatter.
struct MenuHero: Equatable {
    /// Tokens saved over the range, folds plus RTK (the Overview's "Tokens saved").
    let total: Int?
    let today: Int?
    /// Saved per day, oldest first; nil days count as zero in the chart.
    let days: [Int]
    let dates: [Date]
    let activeDays: Int

    var value: String { total.map(KedvioFormat.compact) ?? "—" }
    var todayText: String { today.map(KedvioFormat.compact) ?? "—" }

    /// The highest day, latest first on a tie; nil when nothing was saved.
    var peak: (index: Int, value: Int)? {
        guard let best = days.enumerated().max(by: { ($0.element, $0.offset) < ($1.element, $1.offset) }), best.element > 0 else {
            return nil
        }
        return (best.offset, best.element)
    }

    var peakText: String? {
        guard let peak else { return nil }
        let day = dates.indices.contains(peak.index) ? dates[peak.index].formatted(.dateTime.weekday(.abbreviated)) : ""
        return "Peak \(KedvioFormat.compact(peak.value))" + (day.isEmpty ? "" : " · \(day)")
    }

    var summary: String {
        if activeDays == 0 { return "Nothing saved in the last \(days.count) days" }
        return "Today \(todayText) · \(activeDays) of \(days.count) days active"
    }

    var chartValue: String {
        let peakPart = peakText.map { ", \($0.lowercased())" } ?? ""
        return "\(value) tokens over \(days.count) days\(peakPart)"
    }
}

/// One client line: who, what it saved in the range and its tool state.
struct MenuClient: Equatable {
    let client: Client
    let saved: Int?
    let status: StatusDot.State
    let detail: String
    /// The first tool to review, opened with the row.
    var review: Tool? = nil

    var savedText: String { saved.map { "~" + KedvioFormat.compact($0) } ?? "—" }
    var accessibilityText: String {
        "\(client.rawValue), \(saved.map { "\(KedvioFormat.compact($0)) tokens saved" } ?? "nothing saved"), \(detail)"
    }

    static func == (a: Self, b: Self) -> Bool {
        a.client == b.client && a.saved == b.saved && a.status == b.status && a.detail == b.detail && a.review?.id == b.review?.id
    }
}

/// The connection word in the header. Always a word and a shape, never colour alone.
enum MenuConnection: CaseIterable, Equatable {
    case checking, connected, paused, cliMissing, unavailable

    var word: String {
        switch self {
        case .checking: "Checking"
        case .connected: "Connected"
        case .paused: "Paused"
        case .cliMissing: "CLI missing"
        case .unavailable: "Unavailable"
        }
    }

    var dot: StatusDot.State {
        switch self {
        case .connected: .live
        case .checking, .paused: .off
        case .unavailable: .warning
        case .cliMissing: .failed
        }
    }

    var help: String {
        switch self {
        case .checking: "Reading the savings report."
        case .connected: "The Kedvio CLI answered and at least one tool is on."
        case .paused: "No tool is on in any client, so nothing is being saved. Open Tools to turn one on."
        case .cliMissing: "The Kedvio CLI isn't installed. Finish setting up to install it."
        case .unavailable: "The last refresh failed. Open Diagnostics for details."
        }
    }
}

/// Pure functions behind the panel, so the figures are tested without a view.
enum MenuSummary {
    /// The footer line. With part of RTK's history unread, the total above it may be too low, so it says so.
    static func checked(_ time: String, rtkIssue: String?) -> String {
        rtkIssue == nil ? "Checked \(time)" : "Checked \(time), some figures missing"
    }

    static func hero(report: ActivityReport, rtk: [Date: Int]) -> MenuHero {
        let days = report.days.map { report.saved(on: $0, rtk: rtk) }
        return MenuHero(
            total: report.tokensSaved(rtk: rtk),
            today: report.days.last.flatMap { report.saved(on: $0, rtk: rtk) },
            days: days.map { $0 ?? 0 },
            dates: report.days.map(\.date),
            activeDays: days.filter { ($0 ?? 0) > 0 }.count)
    }

    static func connection(missingCLI: Bool, failed: Bool, checking: Bool, hasReport: Bool, anyActive: Bool?) -> MenuConnection {
        if missingCLI { return .cliMissing }
        if failed { return .unavailable }
        guard hasReport else { return .checking }
        // The report answered; until the catalogue has loaded there's no reason to say Paused.
        return anyActive == false ? .paused : .connected
    }

    /// Tokens each client saved: its folds (the Clients page's estimate) plus RTK commands matched to it.
    static func savedByClient(records: [RecordedEvent], commands: [RecordedEvent]) -> [Client: Int] {
        var result: [Client: Int] = [:]
        for client in Client.allCases {
            let own = records.filter { $0.client == client.coreID }
            let folds = own.isEmpty ? nil : ActivityDay(date: .now, records: own).estimatedTokens
            let rtk = commands.filter { $0.client == client.coreID }.compactMap(\.savedTokens)
            guard folds != nil || !rtk.isEmpty else { continue }
            result[client] = (folds ?? 0) + rtk.reduce(0, +)
        }
        return result
    }

    /// Every client, most saved first; clients with nothing saved keep the app's client order.
    static func clientRows(report: ActivityReport?, commands: [RecordedEvent], catalogue: [Tool], issue: Bool, checked: Bool)
        -> [MenuClient]
    {
        let saved = savedByClient(records: report?.recordedEvents ?? [], commands: commands)
        let rows = Client.allCases.map { client -> MenuClient in
            let (status, detail, review) = toolState(client, catalogue: catalogue, issue: issue, checked: checked)
            return MenuClient(client: client, saved: saved[client], status: status, detail: detail, review: review)
        }
        return sorted(rows)
    }

    static func sorted(_ rows: [MenuClient]) -> [MenuClient] {
        let order = Client.allCases
        return rows.sorted { a, b in
            let lhs = a.saved ?? -1
            let rhs = b.saved ?? -1
            if lhs != rhs { return lhs > rhs }
            return (order.firstIndex(of: a.client) ?? 0) < (order.firstIndex(of: b.client) ?? 0)
        }
    }

    static func toolState(_ client: Client, catalogue: [Tool], issue: Bool, checked: Bool) -> (StatusDot.State, String, Tool?) {
        if issue { return (.warning, "Status unavailable", nil) }
        // Never claim "0 tools" before the catalogue has loaded.
        guard checked else { return (.off, "Checking…", nil) }
        let unreadable = catalogue.filter { $0.states[client] == .unknown }
        let drifted = catalogue.filter { $0.states[client] == .drifted }
        if let first = unreadable.first ?? drifted.first {
            let count = unreadable.count + drifted.count
            let more = count > 1 ? " +\(count - 1)" : ""
            let word = unreadable.isEmpty ? "modified" : "unreadable"
            return (unreadable.isEmpty ? .warning : .failed, "\(first.name)\(more) \(word)", first)
        }
        let active = catalogue.filter { $0.isActive(in: client) }.count
        return (active > 0 ? .live : .off, active == 0 ? "No tools on" : active == 1 ? "1 tool on" : "\(active) tools on", nil)
    }
}

// MARK: - Views

/// Seven days of savings: the total, today, one caption line (or the CLI's error) and the daily bars.
private struct SavingsHero: View {
    let hero: MenuHero?
    let failure: String?
    let loading: Bool
    @ObservedObject var reveal: ChartReveal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var played = PlayedIdentity()

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Saved · \(hero?.days.count ?? 7) days")
                    .font(KedvioFont.cardTitle).foregroundStyle(KedvioTheme.ink)
                Spacer(minLength: KedvioTheme.Space.m)
                Text("Estimated").font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
            }
            value
            line
            chart.padding(.top, KedvioTheme.Space.s)
        }
        .padding(KedvioTheme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassCard())
        .onChange(of: hero?.dates.last, initial: true) { _, identity in
            // Once per data identity; a refresh of the same day doesn't replay it.
            guard let identity, played.date != identity else { return }
            played.date = identity
            if !reduceMotion { reveal.play() }
        }
    }

    @ViewBuilder private var value: some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.xs) {
            if let hero {
                Text(hero.value)
                    .font(KedvioFont.hero).monospacedDigit().tracking(KedvioFont.Tracking.hero)
                    .foregroundStyle(KedvioTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.72)
            } else {
                // Same font and line as the figure, so nothing moves when it arrives.
                Text("00.0K").font(KedvioFont.hero).hidden()
                    .overlay { SkeletonBlock(height: SkeletonMetric.kpiValueHeight).modifier(ShimmerModifier()) }
            }
            Text("tokens").font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.inkTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens saved in the last \(hero?.days.count ?? 7) days")
        .accessibilityValue(hero.map { "\($0.value) tokens, today \($0.todayText)" } ?? "Loading")
    }

    /// One caption line: the summary, or the CLI's message after a failed refresh. Always one line tall.
    @ViewBuilder private var line: some View {
        if let failure, !failure.isEmpty {
            HStack(spacing: KedvioTheme.Space.xs) {
                Image(systemName: "xmark.octagon").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.danger)
                    .accessibilityHidden(true)
                Text(failure).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    .lineLimit(1).truncationMode(.tail)
                    .textSelection(.enabled)
            }
            .help(failure)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Refresh failed: \(failure)")
        } else {
            Text(hero?.summary ?? (loading ? "Reading the savings report…" : " "))
                .font(KedvioFont.caption).monospacedDigit()
                .foregroundStyle(KedvioTheme.inkSecondary)
                .lineLimit(1)
        }
    }

    private var chart: some View {
        VStack(alignment: .trailing, spacing: KedvioTheme.Space.xs) {
            Text(hero?.peakText ?? " ")
                .font(KedvioFont.footnote).monospacedDigit()
                .foregroundStyle(KedvioTheme.inkTertiary)
                .lineLimit(1)
            // The bars stand on the baseline.
            VStack(spacing: 0) {
                Group {
                    if let hero {
                        MenuBars(values: hero.days, progress: reveal.progress)
                    } else {
                        SkeletonBlock(height: KedvioTheme.Metric.chartMenu).modifier(ShimmerModifier())
                    }
                }
                .frame(height: KedvioTheme.Metric.chartMenu)
                Rectangle().fill(KedvioTheme.chartBase).frame(height: KedvioTheme.Stroke.edge)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens saved per day")
        .accessibilityValue(hero?.chartValue ?? "Loading")
    }
}

/// Reveal bookkeeping without the SwiftUI macro plugin, which Command Line Tools builds lack.
private final class PlayedIdentity: ObservableObject {
    var date: Date?
}

/// Daily bars in one hue: muted columns, today at full signal; rounded at the data end only.
private struct MenuBars: View {
    let values: [Int]
    let progress: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let peak = CGFloat(max(values.max() ?? 0, 1))
            let slot = proxy.size.width / CGFloat(max(values.count, 1))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    // Width ratio 0.7; non-zero days at least 2 tall, empty days a 1 pt tick.
                    let height = value > 0 ? max(2, proxy.size.height * CGFloat(value) / peak * progress) : 1
                    UnevenRoundedRectangle(
                        topLeadingRadius: KedvioTheme.Radius.mark, bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0, topTrailingRadius: KedvioTheme.Radius.mark,
                        style: .continuous
                    )
                    .fill(index == values.count - 1 && value > 0 ? KedvioTheme.signal : KedvioTheme.signalMuted)
                    .frame(width: slot * 0.7, height: height)
                    .frame(width: slot, height: proxy.size.height, alignment: .bottom)
                }
            }
        }
    }
}

/// One client: icon, name, its tool state, what it saved and a status shape.
private struct MenuClientRow: View {
    let row: MenuClient
    let first: Bool
    let action: () -> Void
    @StateObject private var pointer = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: KedvioTheme.Space.m) {
                ClientIcon(name: row.client.rawValue, size: MenuMetric.icon)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.client.rawValue).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink).lineLimit(1)
                    Text(row.detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).help(row.detail)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.savedText)
                    .font(KedvioFont.micro)
                    .foregroundStyle(row.saved == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
                    .lineLimit(1)
                    .fixedSize()
                StatusDot(row.status)
            }
            .padding(.horizontal, KedvioTheme.Space.m)
            .frame(height: KedvioTheme.Metric.rowTall)
            .background {
                if pointer.inside {
                    RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous).fill(KedvioTheme.glassFillHover)
                }
            }
            .overlay(alignment: .top) {
                if !first {
                    // Edge to edge, through the card's padding.
                    Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
                        .padding(.horizontal, -KedvioTheme.Space.xs)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(KedvioMotion.hover) { pointer.inside = inside } }
        .onDisappear { pointer.inside = false }
        .accessibilityLabel(row.accessibilityText)
        .accessibilityHint("Opens Tools for this client")
    }
}

/// The header's state: a shape and a word. Clickable when there's something to fix.
private struct ConnectionPill: View {
    let connection: MenuConnection
    let action: (() -> Void)?

    var body: some View {
        let label = HStack(spacing: KedvioTheme.Space.xs) {
            StatusDot(connection.dot)
            Text(connection.word).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).lineLimit(1)
        }
        Group {
            if let action {
                Button(action: action) { label }.buttonStyle(MenuFooterButtonStyle())
            } else {
                label.padding(.horizontal, KedvioTheme.Space.s)
            }
        }
        .fixedSize()
        .help(connection.help)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(connection.word)")
        .accessibilityHint(connection.help)
    }
}
