import SwiftUI

/// One mechanism line of `kedvio optimize status`:
/// `claude / output_hook: Drifted · enablement: enabled · Owned hook requires …`.
struct OptimizerMechanism: Hashable {
    enum State: Hashable {
        case configured, modified, notConfigured
        case other(String)

        /// The CLI writes `Configured`, `NotConfigured`, `Drifted`; older builds wrote snake case.
        init(_ raw: String) {
            switch raw.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "") {
            case "configured": self = .configured
            case "notconfigured": self = .notConfigured
            case "drifted", "modified": self = .modified
            default: self = .other(raw)
            }
        }
    }

    let client: String
    let mechanism: String
    let state: State
    /// `enabled` when the CLI can change this mechanism here, `unavailable` when it can't.
    let enablement: String
    /// The CLI's own note on the mechanism.
    let detail: String

    /// "disabled" only means the opt-in marker is absent; `optimize enable` writes it, so the app can still turn it on.
    var changeable: Bool { enablement.lowercased() != "unavailable" }
}

/// A line of `optimize status` the app doesn't know; the error card shows it.
struct OptimizerParseError: LocalizedError, Equatable {
    let line: String?
    var errorDescription: String? {
        guard let line else { return "`kedvio optimize status` printed nothing. Update Kedvio or the CLI." }
        return "Kedvio couldn't read this line of `kedvio optimize status`: \"\(line)\". Update Kedvio or the CLI."
    }
}

/// `kedvio optimize status`, which has no JSON form: the version line, the opt-in marker, one line
/// per mechanism and closing notes.
struct OptimizerReport: Equatable {
    var version: String?
    var markerPresent = false
    var mechanisms: [OptimizerMechanism] = []
    /// Closing sentences, such as "Configuration is not proof of activity."
    var notes: [String] = []

    /// Output folding mechanisms only; `scoped_mcp` is the Kedvio server, shown on MCP servers.
    var outputMechanisms: [OptimizerMechanism] { mechanisms.filter { $0.mechanism != "scoped_mcp" } }

    /// Reads every line or throws with the first one it doesn't recognise, so a changed CLI shows
    /// its words instead of an empty page.
    static func parse(_ text: String) throws -> OptimizerReport {
        var report = OptimizerReport()
        var sawLine = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            sawLine = true
            if let mechanism = mechanism(line) {
                report.mechanisms.append(mechanism)
            } else if line.hasPrefix("Kedvio ") {
                let head = line.dropFirst("Kedvio ".count)
                report.version = head.components(separatedBy: " · ").first.map { $0.trimmingCharacters(in: .whitespaces) }
            } else if line.hasPrefix("State:") {
                continue
            } else if let range = line.range(of: "opt-in marker:", options: .caseInsensitive) {
                let value = line[range.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
                report.markerPresent = value.hasPrefix("present")
            } else if !line.contains(":"), line.hasSuffix(".") {
                report.notes.append(line)
            } else {
                throw OptimizerParseError(line: line)
            }
        }
        guard sawLine else { throw OptimizerParseError(line: nil) }
        return report
    }

    private static func mechanism(_ line: String) -> OptimizerMechanism? {
        let parts = line.components(separatedBy: " · ")
        guard parts.count >= 2, parts[1].hasPrefix("enablement:"),
            let colon = parts[0].firstIndex(of: ":")
        else { return nil }
        let pair = parts[0][..<colon].components(separatedBy: " / ")
        guard pair.count == 2 else { return nil }
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespaces) }
        return OptimizerMechanism(
            client: trim(pair[0]), mechanism: trim(pair[1]),
            state: .init(trim(String(parts[0][parts[0].index(after: colon)...]))),
            enablement: trim(String(parts[1].dropFirst("enablement:".count))),
            detail: parts.dropFirst(2).joined(separator: " · "))
    }
}

/// One client's row: its mechanisms, what they add up to, and the changes it can take.
struct OptimizerClientRow: Identifiable, Equatable {
    enum Status: Equatable { case configured, modified, partial, notConfigured, unavailable }

    let id: String
    let client: Client?
    let mechanisms: [OptimizerMechanism]

    var name: String { client?.rawValue ?? id }

    var status: Status {
        if !mechanisms.contains(where: \.changeable) { return .unavailable }
        if mechanisms.contains(where: { $0.state == .modified }) { return .modified }
        let configured = mechanisms.filter { $0.state == .configured }.count
        if configured == mechanisms.count { return .configured }
        return configured > 0 ? .partial : .notConfigured
    }

    /// The reviewed changes this row offers: off when configured, on when not, both when modified.
    var changes: [OptimizerChange] {
        guard let client else { return [] }
        switch status {
        case .configured: return [OptimizerChange(client: client, enabled: false)]
        case .notConfigured, .partial: return [OptimizerChange(client: client, enabled: true)]
        case .modified: return [OptimizerChange(client: client, enabled: true), OptimizerChange(client: client, enabled: false)]
        case .unavailable: return []
        }
    }

    /// One row per client in the app's client order.
    static func rows(_ report: OptimizerReport) -> [OptimizerClientRow] {
        let mechanisms = report.outputMechanisms
        var order: [String] = []
        for item in mechanisms where !order.contains(item.client) { order.append(item.client) }
        return order.enumerated()
            .sorted { (Client.rank($0.element), $0.offset) < (Client.rank($1.element), $1.offset) }
            .map(\.element)
            .map { id in
                OptimizerClientRow(
                    id: id, client: Client.allCases.first { $0.coreID == id },
                    mechanisms: mechanisms.filter { $0.client == id })
            }
    }
}

@MainActor
final class OptimizerState: ObservableObject {
    @Published private(set) var report: OptimizerReport?
    @Published private(set) var failure: String?
    @Published private(set) var checked: Date?
    @Published private(set) var refreshing = false
    @Published var change: OptimizerChange?
    /// Reads the status text; the CLI unless a test supplies its own.
    private let read: @Sendable () async throws -> String

    init(read: @escaping @Sendable () async throws -> String = OptimizerState.readCLI) { self.read = read }

    nonisolated static func readCLI() async throws -> String {
        try await KedvioCLI.text(["optimize", "status"], timeout: .read)
    }

    var status: PageStatus {
        MCPCatalogue.status(hasData: report != nil, refreshing: refreshing, failure: failure, checked: checked)
    }

    /// Keeps the last report on screen while it reads again; only the first read shows skeletons.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            report = try OptimizerReport.parse(try await read())
            failure = nil
            checked = Date()
        } catch is CancellationError {
            return
        } catch {
            failure = CLIMessage.text(for: error)
        }
    }
}

/// What folding did in a range: every client's folds, or one client's.
struct OptimizerFolds: Equatable {
    var runs = 0, before = 0, after = 0, saved = 0, failedOpen = 0

    /// Bytes the agent read as a share of the full output, 0…1.
    var share: Double { before > 0 ? Double(after) / Double(before) : 0 }

    /// Compression's fold lines, so the two pages can't disagree.
    nonisolated static func of(_ records: [RecordedEvent], range: [Date], client: String? = nil) -> OptimizerFolds {
        let mine = client.map { id in records.filter { $0.client == id } } ?? records
        return CompressionBreakdown.lines(records: mine, rtk: nil, commands: [], range: range)
            .filter { $0.kind == .fold }
            .reduce(into: OptimizerFolds()) {
                $0.runs += $1.runs
                $0.before += $1.before
                $0.after += $1.after
                $0.saved += $1.saved ?? 0
                $0.failedOpen += $1.failedOpen
            }
    }
}

extension OptimizerClientRow {
    /// The path a command's output takes, with Kedvio's piece in the middle.
    var flow: [String] {
        let kind = mechanisms.first?.mechanism
        return [kind == "output_hook" ? "Bash" : "Command", Self.piece(kind), name]
    }

    static func piece(_ mechanism: String?) -> String {
        switch mechanism {
        case "output_hook": "Hook"
        case "managed_guidance": "Instructions"
        case "output_plugin": "Plugin"
        default: mechanism ?? "—"
        }
    }

    /// How this client folds, in words; "would" until it's set up.
    var summary: String {
        let on = status == .configured || status == .modified
        switch mechanisms.first?.mechanism {
        case "output_hook": return on ? "A hook folds Bash output after each command" : "A hook would fold Bash output after each command"
        case "managed_guidance":
            return on ? "Managed instructions ask the agent to fold" : "Managed instructions would ask the agent to fold"
        case "output_plugin": return on ? "A plugin folds long command output" : "A plugin would fold long command output"
        default: return mechanisms.map(\.mechanism).joined(separator: ", ")
        }
    }

    var word: String {
        switch status {
        case .configured: "On"
        case .modified: "Changed"
        case .partial: "Partly set up"
        case .notConfigured: "Not set up"
        case .unavailable: "Unavailable"
        }
    }
}

/// Optimizer: the experiment's banner, showing output before and after folding, then a card per
/// client with the path its output takes. Changes go through reviewed plans.
struct OptimizerView: View {
    /// The sidebar's name for this page, shown as its title.
    static let title = "Optimizer"
    @ObservedObject var state: OptimizerState
    @ObservedObject var week: ActivityState
    @ObservedObject var month: ActivityState
    @ObservedObject var dashboard: DashboardState
    @ObservedObject var workspace: WorkspaceState

    private var current: ActivityState { dashboard.range == 7 ? week : month }
    private var range: [Date] { current.report?.days.map(\.date) ?? [] }
    private func folds(_ client: String? = nil) -> OptimizerFolds? {
        current.report.map { OptimizerFolds.of($0.recordedEvents ?? [], range: range, client: client) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                    RangeRow(blurb: "Long output, folded before the agent reads it,", report: current.report, range: $dashboard.range) {
                    } refresh: {
                        RefreshButton(busy: state.refreshing || current.loading) { Task { await refresh() } }
                    }
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pageColumn(bottomGutter: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Tab reaches the cards below the fold before the footer.
            .focusSection()
            PageFooter {
                Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
                CommandChip(command: "optimize status")
                CommandChip(command: "expand <id>")
                Spacer()
                FooterNote(state.report?.notes.first.map { String($0.prefix { $0 != "." }) } ?? "Every change is a reviewed plan")
            }
        }
        .background(KedvioTheme.canvas)
        .background {
            Button("Refresh") { Task { await refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .task { if state.report == nil { await state.refresh() } }
        .task(id: dashboard.range) { await current.refresh(ifNeeded: true) }
        .sheet(item: $state.change) { change in
            ChangeReview(change: .optimizer(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) {
                await state.refresh()
            }
            .kedvioSheet()
        }
    }

    private func refresh() async {
        async let status: Void = state.refresh()
        async let activity: Void = current.refresh()
        _ = await (status, activity)
    }

    @ViewBuilder private var content: some View {
        if let report = state.report {
            let rows = OptimizerClientRow.rows(report)
            banner(report, rows: rows)
            if rows.isEmpty {
                EmptyCard(
                    "No optimizer mechanisms reported",
                    detail: "The CLI listed no output folding mechanism for any client."
                ) {
                    Button("Refresh") { Task { await state.refresh() } }.buttonStyle(.kedvioSecondary)
                }
            } else {
                // Clients with Kedvio's piece get a card, like Clients; the rest an outlined strip.
                let set = rows.filter(\.isSetUp)
                let rest = rows.filter { !$0.isSetUp }
                if !set.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: KedvioTheme.Metric.gap) { cards(set, min: 280) }
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: KedvioTheme.Metric.gap) { cards(set, min: 0) }
                    }
                }
                ForEach(rest) { row in
                    ClientStrip(
                        name: row.name, pill: StatusPill(row.status == .unavailable ? .warn : .neutral, row.word),
                        text: row.summary + "."
                    ) {
                        OptimizerPath(row: row, on: false)
                        OptimizerActions(row: row) { state.change = $0 }
                    }
                }
            }
        } else if let failure = state.failure {
            ErrorCard("Couldn't read the optimizer status", message: failure) { Task { await state.refresh() } }
        } else {
            SkeletonRows(count: 3, tall: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading " + Self.title)
        }
    }

    private func cards(_ rows: [OptimizerClientRow], min: CGFloat) -> some View {
        ForEach(rows) { row in
            OptimizerClientCard(
                row: row, folds: row.client.flatMap { folds($0.coreID) },
                review: { state.change = $0 }, events: { showEvents(row) }
            )
            .frame(minWidth: min, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Banner

    /// The experiment, set like a client card: header, what it does, then what folding did.
    private func banner(_ report: OptimizerReport, rows: [OptimizerClientRow]) -> some View {
        let folds = report.markerPresent ? folds() : nil
        let on = rows.filter(\.isSetUp).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KedvioTheme.Space.m) {
                Image(systemName: "bolt.fill").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.signal)
                    .frame(width: 20, height: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Output optimizer").font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                    Text("Experimental · " + (report.markerPresent ? "\(on) of \(rows.count) clients folding" : "opt-in"))
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                }
                Spacer(minLength: 8)
                StatusPill(report.markerPresent ? .ok : .neutral, report.markerPresent ? "Opted in" : "Not opted in")
                    .help("The opt-in marker records that you chose to try the experimental optimizer")
                if let folds, folds.runs > 0 {
                    SectionLink("Compression") {
                        dashboard.navigate(to: .compression)
                        workspace.section = .activity
                    }
                }
            }
            Text(
                "Folds long command output into breadcrumbs the agent can expand. Each client's piece is owned by Kedvio, checked after it's written and removable on its own."
            )
            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            if let folds, folds.runs > 0 {
                CardRule()
                HStack(alignment: .top, spacing: KedvioTheme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("~" + KedvioFormat.compact(folds.saved)).font(KedvioFont.metric).foregroundStyle(KedvioTheme.signal)
                        Text("Tokens kept out").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                        Text(
                            "\(folds.runs.usFormatted()) \(folds.runs == 1 ? "fold" : "folds") · "
                                + (folds.failedOpen == 0 ? "none fell back" : "\(folds.failedOpen.usFormatted()) fell back")
                        )
                        .font(KedvioFont.footnote)
                        .foregroundStyle(folds.failedOpen == 0 ? KedvioTheme.inkTertiary : KedvioTheme.warning)
                        .padding(.top, 2)
                    }
                    .fixedSize()
                    VStack(spacing: 12) {
                        bar("Full output", share: 1, bytes: folds.before, tint: KedvioTheme.inkFaint)
                        bar("Agent read", share: folds.share, bytes: folds.after, tint: KedvioTheme.signal)
                    }
                    .frame(maxWidth: .infinity)
                }
                .monospacedDigit()
            }
        }
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
    }

    /// Set like `Meter`: label and value over a 4 pt bar.
    private func bar(_ label: String, share: Double, bytes: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 4)
                Text(KedvioFormat.bytes(bytes)).fontWeight(.semibold).foregroundStyle(KedvioTheme.ink)
            }
            .font(KedvioFont.caption).lineLimit(1)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    MeterTrack()
                    Capsule().fill(tint).frame(width: max(4, proxy.size.width * share))
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
    }

    private func showEvents(_ row: OptimizerClientRow) {
        let filter = EventHistoryFilter(day: nil)
        filter.client = row.name
        filter.kind = .folds
        // Not `showEvents`: its way back names the Activity page last open, not this one.
        dashboard.navigate(to: .events)
        dashboard.filter = filter
        workspace.section = .activity
    }
}

extension OptimizerClientRow {
    /// Kedvio's piece is written for this client, whole or in part.
    var isSetUp: Bool { status == .configured || status == .modified || status == .partial }
}

/// A client with Kedvio's piece, set like a Clients card: header, figure and meter, then the
/// path its output takes and the change it offers.
private struct OptimizerClientCard: View {
    let row: OptimizerClientRow
    let folds: OptimizerFolds?
    let review: (OptimizerChange) -> Void
    let events: () -> Void

    private var runs: Int { folds?.runs ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ClientHeader(name: row.name, detail: detail) {
                StatusPill(row.status == .configured ? .ok : .warn, row.word)
                    .help(row.mechanisms.map(\.detail).filter { !$0.isEmpty }.joined(separator: " "))
                if runs > 0 { SectionLink("Events", action: events).help("Show \(row.name)'s folds") }
            }
            CardRule()
            HStack(alignment: .top, spacing: KedvioTheme.Space.xl) {
                VStack(alignment: .leading, spacing: 3) {
                    let saved = folds?.saved ?? 0
                    Text(runs > 0 ? "~" + KedvioFormat.compact(saved) : "—").font(KedvioFont.metric)
                        .foregroundStyle(saved > 0 ? KedvioTheme.signal : KedvioTheme.inkTertiary)
                    Text("Tokens saved").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                }
                .fixedSize()
                Spacer(minLength: 0)
                Meter(label: "Output reduced", value: runs > 0 ? folds.map { 1 - $0.share } : nil).frame(maxWidth: 220)
            }
            CardRule()
            HStack(alignment: .bottom, spacing: KedvioTheme.Space.m) {
                VStack(alignment: .leading, spacing: 6) {
                    OptimizerPath(row: row, on: true)
                    Text(row.summary + ".").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                // Fills the card, so the buttons line up when only one summary wraps.
                .frame(maxHeight: .infinity, alignment: .top)
                Spacer(minLength: 0)
                OptimizerActions(row: row, review: review)
            }
        }
        .monospacedDigit()
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(row.word)")
    }

    private var detail: String {
        guard let folds else { return "No activity read yet" }
        return folds.runs > 0 ? "\(folds.runs.usFormatted()) \(folds.runs == 1 ? "fold" : "folds")" : "Nothing folded in this range"
    }
}

/// The path a client's output takes, with Kedvio's piece filled: Command → Hook → Claude Code.
private struct OptimizerPath: View {
    let row: OptimizerClientRow
    let on: Bool

    var body: some View {
        HStack(spacing: KedvioTheme.Space.xs) {
            ForEach(Array(row.flow.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Image(systemName: "arrow.right").font(KedvioFont.disclosure).foregroundStyle(KedvioTheme.inkTertiary)
                }
                let mine = index == 1
                Text(step).font(mine ? KedvioFont.micro : KedvioFont.footnote).lineLimit(1)
                    .foregroundStyle(mine ? KedvioTheme.ink : KedvioTheme.inkSecondary)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(
                        mine ? KedvioTheme.control : .clear,
                        in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                            .strokeBorder(ControlEdge(quiet: mine ? KedvioTheme.hairlineStrong : KedvioTheme.hairline)))
            }
        }
        .opacity(on ? 1 : 0.7)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.flow.joined(separator: ", then "))
    }
}

/// Turn on or off, through the review; any further change in a menu.
private struct OptimizerActions: View {
    let row: OptimizerClientRow
    let review: (OptimizerChange) -> Void

    var body: some View {
        let changes = row.changes
        HStack(spacing: KedvioTheme.Space.xs) {
            if let first = changes.first {
                Button(first.enabled ? "Turn on" : "Turn off") { review(first) }
                    .buttonStyle(.kedvioSecondarySmall)
                    .help(
                        row.status == .modified
                            ? "Rewrite what Kedvio set up; review the plan first" : "Review the plan before anything is written"
                    )
                    .accessibilityLabel("\(first.enabled ? "Turn on" : "Turn off") the optimizer for \(row.name)")
            }
            if changes.count > 1 {
                Menu {
                    ForEach(changes.dropFirst()) { change in
                        Button(change.enabled ? "Turn on…" : "Turn off…") { review(change) }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkSecondary)
                        .frame(width: 24, height: KedvioTheme.Metric.controlSmall).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("More for \(row.name)").accessibilityLabel("More for \(row.name)")
            }
        }
    }
}
