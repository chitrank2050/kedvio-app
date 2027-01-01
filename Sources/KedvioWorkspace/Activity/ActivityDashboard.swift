import AppKit
import SwiftUI

@MainActor
final class DashboardState: ObservableObject {
    @Published var range = 7
    @Published var page = ActivityPage.overview
    @Published var filter = EventHistoryFilter(day: nil)
    @Published private(set) var eventOrigin: ActivityPage?

    func navigate(to destination: ActivityPage) {
        // Opening Events from the sidebar or the breadcrumb shows every event: a filter left by
        // an earlier drill-down (a tool, a client, a day) would otherwise hide most of the list.
        if destination == .events, page != .events { filter = EventHistoryFilter(day: nil) }
        eventOrigin = nil
        page = destination
    }

    func showEvents(matching selection: EventHistoryFilter) {
        eventOrigin = page
        filter = selection
        page = .events
    }

    @Published var sources: ActivitySources?
    let contextWindow = ContextWindowState()
    let search = SearchState()
    @Published var sourceDate: Date?
    private var reading: (report: Date, task: Task<ActivitySources, Never>)?

    /// Reads the all-time totals and RTK's commands to go with `report`, unless it was replaced meanwhile.
    /// The sidebar and the open page ask at the same moment, so a read for the same report is shared.
    func loadSources(for report: ActivityReport, isCurrent: () -> Bool) async {
        let read: Task<ActivitySources, Never>
        if let reading, reading.report == report.checkedAt {
            read = reading.task
        } else {
            read = Task { await ActivitySources.loadTotals() }
            reading = (report.checkedAt, read)
        }
        let result = await read.value
        if reading?.task == read { reading = nil }
        guard !Task.isCancelled, isCurrent() else { return }
        sources = result
        sourceDate = report.checkedAt
    }
}

struct ActivityDashboard: View {
    @ObservedObject var state: ActivityState
    @ObservedObject var month: ActivityState
    @ObservedObject var detail: DashboardState
    @ObservedObject var workspace: WorkspaceState
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var setup: SetupState
    @AppStorage("getStarted.hidden") private var getStartedHidden = false

    private var showsGetStarted: Bool {
        GetStartedCard.shows(
            onOverview: detail.page == .overview, checked: setup.checked,
            cliInstalled: setup.cli != nil, hidden: getStartedHidden,
            events: current.report?.eventCount,
            saved: current.report?.tokensSaved(rtk: currentSources?.rtkSavedByDay ?? [:]) ?? 0)
    }

    private var current: ActivityState { detail.range == 7 ? state : month }
    /// The last RTK history read. It stays up while a refresh loads the next one, so totals don't dip;
    /// `rtkCommands` already keeps it to the report's days.
    private var currentSources: ActivitySources? { detail.sources }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= KedvioTheme.Layout.regular
            VStack(spacing: 0) {
                if detail.page == .events {
                    // Events scrolls inside its table, so its line stays above it, in the column.
                    context.pageColumn().padding(.bottom, KedvioTheme.Metric.gap)
                }
                if detail.page == .events, let report = current.report {
                    if current.failed {
                        refreshBanner(report)
                            .pageColumn()
                            .padding(.bottom, KedvioTheme.Metric.gap)
                    }
                    if report.skippedLines > 0 {
                        damageBanner(report).pageColumn().padding(.bottom, KedvioTheme.Metric.gap)
                    }
                    if let issue = currentSources?.issue {
                        sourcesBanner(issue, report: report)
                            .pageColumn()
                            .padding(.bottom, KedvioTheme.Metric.gap)
                    }
                    eventHistory(report, width: geometry.size.width, wide: wide)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                            if detail.page != .events { context }
                            if showsGetStarted {
                                GetStartedCard(setup: setup, workspace: workspace)
                            }
                            if detail.page == .context {
                                if let report = current.report {
                                    if current.failed { refreshBanner(report) }
                                    damageBanner(report)
                                } else if current.failed {
                                    RefreshFailedBanner(message: "Tool figures are missing. \(current.failure ?? "")") {
                                        Task { await current.refresh() }
                                    }
                                }
                                ContextWindowView(
                                    report: current.report, dayCount: current.dayCount,
                                    attemptedAt: current.attemptedAt, reportFailed: current.failed,
                                    rtkCommands: current.report.flatMap { report in
                                        currentSources?.rtkCommands(
                                            in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt)
                                    },
                                    rtk: currentSources?.totals?.rtkSummary,
                                    state: detail.contextWindow,
                                    openCompression: { detail.page = .compression })
                            } else if let report = current.report {
                                if current.failed { refreshBanner(report) }
                                damageBanner(report)
                                if let issue = currentSources?.issue {
                                    sourcesBanner(issue, report: report)
                                }
                                if isEmpty(report) && showsGetStarted {
                                    // Get started already says what to do next; an empty card and
                                    // blank all-time totals would only repeat it.
                                    EmptyView()
                                } else if isEmpty(report) {
                                    emptyPeriod(report)
                                } else if detail.page == .clients || detail.page == .compression {
                                    ActivityBreakdown(
                                        report: report, page: detail.page, catalogue: workspace.catalogue, agentsOn: setup.agentsOn ?? [],
                                        rtk: currentSources?.totals?.rtkSummary,
                                        rtkCommands: currentSources?.rtkCommands(
                                            in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt),
                                        openAllEvents: { detail.showEvents(matching: EventHistoryFilter(day: nil)) }
                                    ) { name in
                                        let filter = EventHistoryFilter(day: nil)
                                        if detail.page == .clients {
                                            filter.client = name
                                        } else {
                                            filter.tool = name
                                            filter.kind = .folds
                                        }
                                        detail.showEvents(matching: filter)
                                    }
                                } else {
                                    ActivityPeriod(
                                        report: report, selected: detail.range == 7 ? $state.selected : $month.selected,
                                        sources: currentSources,
                                        viewport: geometry.size, workspace: workspace, showEvents: detail.showEvents)
                                }
                                if isEmpty(report) && detail.page == .overview && !showsGetStarted {
                                    ActivityTotalList(sources: currentSources)
                                }
                            } else if current.missingCLI {
                                // Get started above carries the install; nothing else to read yet.
                                EmptyView()
                            } else if current.loading || !current.failed {
                                ProgressView("Reading local activity…").frame(maxWidth: .infinity, minHeight: 180)
                            } else {
                                ErrorCard(
                                    "Couldn't read your activity",
                                    message: current.failure ?? "Kedvio couldn't read the local savings report.",
                                    file: current.damagedHistory ? KedvioPaths.ledger : nil
                                ) {
                                    Task { await current.refresh() }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pageColumn(bottomGutter: true)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // Tab reaches the cards below the fold before the footer.
                    .focusSection()
                    .id(detail.range)
                }
                PageFooter { footer }
            }
        }
        .onChange(of: detail.range) { _, _ in detail.filter = EventHistoryFilter(day: nil) }
        .background {
            Button("Refresh") { Task { await current.refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .background(ActivityColors.workspace(scheme))
        .task(id: detail.range) { await current.refresh(ifNeeded: true) }
        .task { await setup.refresh() }
        // Moving between Activity pages or coming back to the app re-checks the report, so a
        // window left open overnight never keeps showing yesterday's range.
        .onChange(of: detail.page) { _, _ in Task { await current.refresh(ifNeeded: true) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await setup.refresh()
                await current.refresh(ifNeeded: true)
            }
        }
        // A window left in front past midnight, or over a sleep, starts the new day by itself.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            Task {
                // A refresh already running at midnight would come back with yesterday.
                while current.loading { try? await Task.sleep(for: .seconds(1)) }
                await current.refresh(ifNeeded: true)
            }
        }
        .task(id: current.report?.checkedAt) {
            guard let report = current.report else { return }
            await loadSources(for: report)
        }
    }

    private func loadSources(for report: ActivityReport) async {
        await detail.loadSources(for: report) { current.report?.checkedAt == report.checkedAt }
    }

    /// Equivalent commands for the current Insights page, pinned to the window's bottom bar.
    @ViewBuilder private var footer: some View {
        Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
        switch detail.page {
        case .overview:
            CommandChip(command: "savings")
            CommandChip(command: "dashboard")
        case .events:
            CommandChip(command: "metrics status")
        case .clients:
            CommandChip(command: "clients")
            CommandChip(command: "savings --client <client>")
        case .compression:
            CommandChip(command: "savings --include-rtk")
            CommandChip(command: "expand <id>")
        case .context:
            ContextCommands(state: detail.contextWindow)
        }
        Spacer()
        FooterNote(
            detail.page == .compression
                ? "Originals stay on this Mac"
                : detail.page == .context ? "Token counts only · stored on this Mac" : "Aggregate only · stored on this Mac")
    }

    /// The page's first row, with a way back when Events was opened from another page.
    private var context: some View {
        RangeRow(blurb: detail.page.blurb, report: current.report, range: $detail.range) {
            if detail.page == .events, let origin = detail.eventOrigin {
                Button {
                    detail.navigate(to: origin)
                } label: {
                    Label(origin.rawValue, systemImage: "chevron.left")
                }
                .buttonStyle(.link)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Return to " + origin.rawValue)
                Text("·").foregroundStyle(KedvioTheme.inkFaint)
            }
        } refresh: {
            let help =
                current.report.map {
                    "Checked " + $0.checkedAt.formatted(date: .abbreviated, time: .shortened)
                } ?? "Refresh activity (⌘R)"
            if detail.page == .context {
                ContextRefreshButton(state: detail.contextWindow, busy: current.loading, help: help) { Task { await current.refresh() } }
            } else {
                RefreshButton(busy: current.loading, help: help) { Task { await current.refresh() } }
            }
        }
    }

    private func eventHistory(_ report: ActivityReport, width: CGFloat, wide: Bool) -> EventHistoryView {
        let hasRTKHistory = currentSources.map { $0.rtkCommands != nil } ?? true
        return EventHistoryView(
            filter: detail.filter, events: history(for: report),
            days: report.days, total: report.eventCount, wide: wide,
            width: width, recordingOn: setup.recording == true, hasRTKHistory: hasRTKHistory,
            rtkUnread: currentSources?.issue != nil
        ) {
            workspace.settingsSection = .measurement
            workspace.section = .settings
        }
    }

    private func history(for report: ActivityReport) -> [RecordedEvent]? {
        guard let events = report.recordedEvents else { return nil }
        let commands = currentSources?.rtkCommands(in: report.days, rewrites: events, until: report.checkedAt) ?? []
        return (events + commands + (report.toolCalls ?? [])).sorted {
            ($0.timestamp, $0.id) > ($1.timestamp, $1.id)
        }
    }

    /// Says what was left out, and that the rest is counted.
    @ViewBuilder private func damageBanner(_ report: ActivityReport) -> some View {
        if report.skippedLines > 0 {
            let lines = report.skippedLines == 1 ? "1 damaged history line" : "\(report.skippedLines.usFormatted()) damaged history lines"
            RefreshFailedBanner(message: "\(lines) skipped. Everything else is counted.", action: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([KedvioPaths.ledger])
            }
        }
    }

    private func sourcesBanner(_ issue: String, report: ActivityReport) -> some View {
        RefreshFailedBanner(message: "Some figures are incomplete. \(issue)") {
            Task { await loadSources(for: report) }
        }
    }

    private func refreshBanner(_ report: ActivityReport) -> some View {
        RefreshFailedBanner(
            message:
                "Refresh failed. Showing the report from \(report.checkedAt.formatted(date: .abbreviated, time: .shortened)). \(current.failure ?? "")"
        ) {
            Task { await current.refresh() }
        }
    }

    /// Nothing folded and no RTK command either; RTK keeps its own history, so it can be the only one.
    private func isEmpty(_ report: ActivityReport) -> Bool {
        report.eventCount == 0
            && currentSources?.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt)?.isEmpty
                != false
    }

    private func emptyPeriod(_ report: ActivityReport) -> some View {
        ContentUnavailableView {
            Label(
                report.ledgerMissing ? "No recorded activity yet" : "No activity in the last \(detail.range) days",
                systemImage: "chart.bar.xaxis")
        } description: {
            if report.ledgerMissing {
                Text(
                    setup.recording == true
                        ? "Savings appear after a new session runs a command."
                        : "Turn on recording in Settings to measure savings from tool calls.")
            }
        } actions: {
            if detail.range == 7 && !report.ledgerMissing {
                Button("Show 30 days") { detail.range = 30 }
            }
            if setup.recording != true {
                Button("Recording settings") {
                    workspace.settingsSection = .measurement
                    workspace.section = .settings
                }
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(ActivityCard())
    }
}

struct ActivityPeriod: View {
    let report: ActivityReport
    @Binding var selected: Date?
    let sources: ActivitySources?
    let viewport: CGSize
    @ObservedObject var workspace: WorkspaceState
    let showEvents: (EventHistoryFilter) -> Void

    private var reviewEntries: [Entry] {
        let entries: [Entry] = workspace.catalogue.flatMap { tool in
            Client.allCases.map { Entry(tool: tool, client: $0) }
        }
        return entries.filter { $0.state == .drifted || $0.state == .unknown }
    }

    private func showTool(_ tool: String) {
        let filter = EventHistoryFilter(day: nil)
        filter.tool = tool
        showEvents(filter)
    }

    var body: some View {
        if let pinned = report.days.first(where: { $0.date == selected })
            ?? report.days.last(where: { $0.events > 0 }) ?? report.days.last
        {
            if let first = reviewEntries.first {
                AttentionBanner(entry: first, total: reviewEntries.count) {
                    if workspace.sheet == nil {
                        workspace.compactClient = first.client
                        workspace.selection = first
                    }
                    workspace.section = .tools
                }
            }
            ActivityOverview(report: report, rtkSaved: sources?.rtkSavedByDay ?? [:], catalogue: workspace.catalogue)
            UsageChartCard(
                report: report, pinned: pinned, selected: $selected,
                height: min(200, max(110, viewport.height * 0.22)),
                rtkSaved: sources?.rtkSavedByDay ?? [:],
                commands: sources?.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt) ?? []
            ) {
                showEvents(EventHistoryFilter(day: pinned.date))
            }
            ActivityHeatmap(
                events: report.recordedEvents ?? [],
                commands: sources?.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt) ?? [],
                checkedAt: report.checkedAt,
                rtkSaved: sources?.rtkSavedByDay ?? [:])
            AdaptivePair {
                RecentEventsCard(
                    events: report.recordedEvents.map {
                        $0 + (sources?.rtkCommands(in: report.days, rewrites: report.recordedEvents ?? [], until: report.checkedAt) ?? [])
                    }, viewAll: { showEvents(EventHistoryFilter(day: nil)) }, openTool: showTool)
            } trailing: {
                ActivityTotalList(sources: sources)
            }
        }
    }
}

extension ActivityPage {
    fileprivate var title: String {
        switch self {
        case .overview: "Output savings"
        case .events: "Event history"
        case .clients: "Client activity"
        case .compression: "Output compression"
        case .context: "Context window"
        }
    }

    /// Opens the context line; the period follows it.
    fileprivate var blurb: String {
        switch self {
        case .overview: "Tokens your tools kept out of the model,"
        case .events: "Every recorded event,"
        case .clients: "Savings for each coding client,"
        case .compression: "How much each tool's output shrank,"
        case .context: "The leanest settings for how you work,"
        }
    }
}
