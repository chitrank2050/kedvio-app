import SwiftUI

struct DiagnosticsReport: Decodable {
    struct Client: Decodable {
        let name: String
        let detected: Bool
        let version: String?
    }

    struct Component: Decodable {
        let id: String?
        let name: String
        let installed: Bool
        let healthy: Bool
        let version: String?
        /// Clients where its MCP server is switched off on purpose (Kedvio CLI 0.4.10 and later).
        let disabledClients: [String]?

        enum CodingKeys: String, CodingKey {
            case id, name, installed, healthy, version
            case disabledClients = "disabled_clients"
        }

        var isOff: Bool { !(disabledClients ?? []).isEmpty }
    }

    struct Issue: Decodable, Equatable {
        let toolID: String
        let description: String
        /// `Missing`, `ConfigDrift` …, or `Unverified` for an advisory that needs no repair.
        var kind: String? = nil
        /// Whether `kedvio repair` can fix it; the rest need a manual fix.
        var repairable: Bool? = nil
        /// The part of the tool the issue is about, such as `limits` for the store's limits file.
        var component: String? = nil

        /// An advisory about recording (a changed transcript format, a quiet hook), from Kedvio
        /// CLI 0.4.6 and later. Repair can't fix it, so it isn't counted as an issue.
        var isAdvisory: Bool { kind == "Unverified" }

        /// The CLI's flag when it sends one, else the "[repairable]" tag in older descriptions.
        var canRepair: Bool { repairable ?? description.contains("[repairable]") }

        enum CodingKeys: String, CodingKey {
            case toolID = "tool_id"
            case description, kind, repairable, component
        }
    }

    let clients: [Client]
    let runtimes: [Component]
    let tools: [Component]
    let issues: [Issue]
    var problems: [Issue] { issues.filter { !$0.isAdvisory } }
    var advisories: [Issue] { issues.filter(\.isAdvisory) }

    static func load() async throws -> Self {
        try await Task.detached(priority: .utility) {
            let output = try CoreCatalogue.run(["doctor", "--json"], timeout: .read)
            return try JSONDecoder().decode(Self.self, from: output)
        }.value
    }
}

// MARK: - Checks

/// One line of a Doctor card: a client, runtime, tool or recording note and how it stands.
struct DoctorCheck: Identifiable, Equatable {
    /// Ordered worst first, so a card leads with what needs attention.
    enum Status: Int, Comparable {
        case failed, warning, off, passed
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var word: String {
            switch self {
            case .failed: "Failed"
            case .warning: "Warning"
            case .off: "Off"
            case .passed: "Passed"
            }
        }
    }

    let id: String
    let name: String
    var detail: String?
    var version: String?
    let status: Status
    /// The catalogue tool behind a failed check, for its scoped repair.
    var toolID: String?
    var issues: [DiagnosticsReport.Issue] = []
}

enum DoctorCategory: String, CaseIterable, Identifiable {
    case clients = "Clients"
    case runtimes = "Runtimes"
    case tools = "Tools"
    case recording = "Recording"
    var id: Self { self }
}

struct DoctorSection: Identifiable, Equatable {
    let category: DoctorCategory
    let checks: [DoctorCheck]
    var id: DoctorCategory { category }
    var attention: [DoctorCheck] { checks.filter { $0.status != .passed } }
    var healthy: [DoctorCheck] { checks.filter { $0.status == .passed } }
}

/// `kedvio doctor`'s report as cards of checks, and the figures above them.
enum DoctorSummary {
    /// The ID `kedvio doctor` gives the store of original outputs, which is not a catalogue tool.
    static let storeID = "artifacts"

    static func sections(_ report: DiagnosticsReport) -> [DoctorSection] {
        let clients = report.clients.enumerated().map { index, client in
            DoctorCheck(
                id: "client:\(index)", name: client.name.replacingOccurrences(of: " CLI", with: ""),
                detail: client.detected ? nil : "Not found on this Mac",
                version: client.detected ? version(client.version) : nil,
                status: client.detected ? .passed : .off)
        }
        let runtimes = report.runtimes.map { runtime in
            DoctorCheck(
                id: "runtime:\(runtime.name)", name: runtime.name.prefix(1).uppercased() + runtime.name.dropFirst(),
                detail: !runtime.installed
                    ? "Not installed. Only tools that run on it need it"
                    : runtime.healthy ? nil : "Installed, but its check failed",
                version: runtime.installed ? version(runtime.version) : nil,
                status: !runtime.installed ? .off : runtime.healthy ? .passed : .warning)
        }
        var tools: [DoctorCheck] = []
        var claimed = Set<String>()
        for tool in report.tools where tool.installed {
            let id = tool.id ?? tool.name
            let issues = report.problems.filter { $0.toolID == id }
            claimed.insert(id)
            if !issues.isEmpty || !tool.healthy {
                tools.append(
                    DoctorCheck(
                        id: "tool:\(id)", name: tool.name,
                        detail: issues.isEmpty ? "Its health check failed" : issueText(issues, tool: tool.name),
                        version: version(tool.version), status: .failed, toolID: id, issues: issues))
            } else if tool.isOff {
                tools.append(
                    DoctorCheck(
                        id: "tool:\(id)", name: tool.name,
                        detail: "Off in " + (tool.disabledClients ?? []).map(clientName).joined(separator: ", "),
                        version: version(tool.version), status: .off, toolID: id))
            } else {
                tools.append(
                    DoctorCheck(
                        id: "tool:\(id)", name: tool.name, version: version(tool.version),
                        status: .passed, toolID: id))
            }
        }
        // Problems for a tool the report doesn't list as installed still need a row.
        let orphans = Dictionary(grouping: report.problems.filter { !claimed.contains($0.toolID) }, by: \.toolID)
        for (id, issues) in orphans.sorted(by: { $0.key < $1.key }) where id != storeID {
            let name = report.tools.first { $0.id == id }?.name ?? id
            tools.append(
                DoctorCheck(
                    id: "tool:\(id)", name: name, detail: issueText(issues, tool: name),
                    status: .failed, toolID: id, issues: issues))
        }
        var recording = report.advisories.enumerated().map { index, advisory in
            DoctorCheck(id: "note:\(index)", name: advisoryTitle(advisory), detail: advisory.description, status: .warning)
        }
        // Old or large stored outputs are housekeeping: worth a look, but no tool is broken.
        if let issues = orphans[storeID] {
            // The CLI's text for damaged limits is a path and a command; the button here does the same.
            let detail = issues.map {
                $0.component == "limits"
                    ? "The saved limits can't be read, so nothing is deleted automatically"
                    : issueText([$0], tool: "Artifact store")
            }.joined(separator: "\n")
            recording.append(
                DoctorCheck(
                    id: "store", name: "Stored artifacts", detail: detail,
                    status: .warning, toolID: storeID, issues: issues))
        }
        var sections = [
            DoctorSection(category: .clients, checks: ordered(clients)),
            DoctorSection(category: .runtimes, checks: ordered(runtimes)),
            DoctorSection(category: .tools, checks: ordered(tools)),
        ]
        if !recording.isEmpty { sections.append(DoctorSection(category: .recording, checks: recording)) }
        return sections
    }

    /// One line for the whole report: what needs a repair, then warnings, else what was found.
    static func headline(_ sections: [DoctorSection]) -> (kind: StatusPill.Kind, word: String, title: String, detail: String) {
        let failing = sections.flatMap(\.checks).filter { $0.status == .failed }
        let warnings = count(.warning, in: sections)
        func checks(_ category: DoctorCategory) -> [DoctorCheck] { sections.first { $0.category == category }?.checks ?? [] }
        if !failing.isEmpty {
            return (
                .danger, "Needs repair", "\(failing.count) \(failing.count == 1 ? "tool needs" : "tools need") a repair",
                failing.map(\.name).joined(separator: ", ")
            )
        }
        let clients = checks(.clients)
        let runtimes = checks(.runtimes)
        let tools = checks(.tools)
        let toolsOff = tools.filter { $0.status == .off }.count
        let found =
            "\(clients.filter { $0.status == .passed }.count) of \(clients.count) clients · "
            + "\(runtimes.filter { $0.status == .passed }.count) of \(runtimes.count) runtimes · "
            + "\(tools.count - toolsOff) tools on" + (toolsOff > 0 ? ", \(toolsOff) off" : "")
        if warnings > 0 {
            return (.warn, "Warnings", "\(warnings) \(warnings == 1 ? "thing" : "things") worth a look", found)
        }
        return (.ok, "Healthy", "Everything checks out", found)
    }

    static func count(_ status: DoctorCheck.Status, in sections: [DoctorSection]) -> Int {
        sections.reduce(0) { $0 + $1.checks.filter { $0.status == status }.count }
    }

    /// Worst first; the report's own order within a status.
    private static func ordered(_ checks: [DoctorCheck]) -> [DoctorCheck] {
        checks.enumerated().sorted { ($0.element.status, $0.offset) < ($1.element.status, $1.offset) }.map(\.element)
    }

    static func version(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return raw.replacingOccurrences(of: "Python ", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "v "))
    }

    static func clientName(_ id: String) -> String {
        Client.allCases.first { $0.coreID == id }?.rawValue ?? id
    }

    static func advisoryTitle(_ advisory: DiagnosticsReport.Issue) -> String {
        switch advisory.toolID {
        case "transcripts": "Transcript reading"
        case "rtk": "RTK hook has gone quiet"
        case "tool_calls": "Codex tool-call hook"
        default: advisory.toolID
        }
    }

    /// "Codex MCP entry missing from config (codex_mcp) [repairable]" → "Codex MCP entry missing from config".
    static func issueText(_ issues: [DiagnosticsReport.Issue], tool: String) -> String {
        issues.map { issue in
            var body = issue.description.replacingOccurrences(of: "[repairable]", with: "").trimmingCharacters(in: .whitespaces)
            if body.lowercased().hasPrefix(tool.lowercased() + " ") {
                let rest = body.dropFirst(tool.count + 1)
                body = rest.prefix(1).uppercased() + rest.dropFirst()
            }
            if let open = body.lastIndex(of: "("), body.hasSuffix(")") {
                body = String(body[..<open]).trimmingCharacters(in: .whitespaces)
            }
            return body
        }
        .joined(separator: "\n")
    }
}

/// What a failed tool check offers. Repairs are always one tool in one client, through the
/// reviewed change sheet; the app never runs an unscoped `kedvio repair`.
enum DoctorFix {
    /// A `repair-tool` plan for one tool, reviewed before anything is written.
    case repair(ToolChangeRequest)
    /// Tools can repair it (it picks the client's CLI, say), or explains why not.
    case openTools(String?)
    /// The Artifacts page reviews a clean-up of stored outputs.
    case openArtifacts
    /// Settings sets the stored outputs' limits again.
    case openSavedOutputs
    /// Repair can't fix it; the detail says what to change by hand.
    case byHand

    var review: ReviewRequest? {
        if case .repair(let request) = self { return .tool(request) }
        return nil
    }

    static func make(for check: DoctorCheck, catalogue: [Tool]) -> DoctorFix {
        guard let toolID = check.toolID else { return .byHand }
        if toolID == DoctorSummary.storeID, check.issues.contains(where: { $0.component == "limits" }) { return .openSavedOutputs }
        if !check.issues.isEmpty, !check.issues.contains(where: \.canRepair) { return .byHand }
        if toolID == DoctorSummary.storeID { return .openArtifacts }
        guard let tool = catalogue.first(where: { $0.id == toolID }) else { return .openTools(nil) }
        guard tool.supportedActions.contains(.repair) else { return .openTools(tool.unavailableReasons[.repair]) }
        // Tools asks for the client's own CLI before such a review; that choice lives there.
        guard !tool.requiresClientExecutable else { return .openTools("Tools asks for the client's CLI before this repair.") }
        let candidates = Client.allCases.filter { !ToolChange.repair.clients(for: Entry(tool: tool, client: $0)).isEmpty }
        let text = check.issues.map(\.description).joined(separator: " ").lowercased()
        let named = candidates.first { text.contains($0.rawValue.lowercased()) || text.contains($0.coreID) }
        guard let client = named ?? candidates.first else { return .openTools(nil) }
        return .repair(ToolChangeRequest(entry: Entry(tool: tool, client: client), action: .repair))
    }
}

/// Repair commands. The reviewed `repair-tool` plan does the change; these are the CLI forms,
/// always naming one tool.
enum DiagnosticsRepair {
    static func arguments(tool: String) -> [String] {
        ["repair", "--tool", tool, "--yes"]
    }

    /// A read-only look at what repairing one tool would change.
    static func preview(tool: String, name: String) -> CommandAction {
        CommandAction(
            title: "Preview repairing \(name)",
            detail: "Lists what kedvio repair would change for \(name). Nothing is written.",
            arguments: ["repair", "--tool", tool, "--dry-run"], readOnly: true)
    }
}

// MARK: - State

enum DiagnosticsTab: Hashable { case doctor, integrations, benchmark }

/// What ⌘R and the title-bar action do on each tab.
enum DiagnosticsWork: Equatable { case runDoctor, readIntegrations, runBenchmark }

/// A finished benchmark: the figures, the CLI's text and when it finished.
struct BenchmarkRun {
    let report: BenchmarkReport
    let output: String
    let finished: Date
}

@MainActor
final class DiagnosticsState: ObservableObject {
    enum RunStatus: Equatable { case idle, running, loaded, failed }

    /// Selected tab: doctor checks, client integrations, or offline benchmarks.
    @Published var tab = DiagnosticsTab.doctor

    @Published private(set) var report: DiagnosticsReport?
    @Published private(set) var checkedAt: Date?
    @Published private(set) var doctorStatus = RunStatus.idle
    @Published private(set) var doctorFailure: String?
    /// The tool catalogue, read when the report has a failing tool so its repair can be scoped.
    @Published private(set) var catalogue: [Tool] = []
    @Published private(set) var catalogueFailure: String?

    @Published private(set) var integrations: ClientIntegrations?
    @Published private(set) var integrationsAt: Date?
    @Published private(set) var integrationsStatus = RunStatus.idle
    @Published private(set) var integrationsFailure: String?

    @Published private(set) var benchmark: BenchmarkRun?
    /// Set while a benchmark runs; the page counts seconds from it.
    @Published private(set) var benchmarkStarted: Date?
    @Published private(set) var benchmarkFailure: String?
    private var benchmarkTask: Task<Void, Never>?

    /// A read-only repair preview.
    @Published var command: CommandAction?
    /// A reviewed repair of one tool.
    @Published var review: ToolChangeRequest?
    /// Cards whose healthy checks are shown; collapsed by default.
    @Published var expanded: Set<DoctorCategory> = []

    nonisolated static func work(for tab: DiagnosticsTab) -> DiagnosticsWork {
        switch tab {
        case .doctor: .runDoctor
        case .integrations: .readIntegrations
        case .benchmark: .runBenchmark
        }
    }

    /// The header status: nothing while the first read runs (the skeleton says it), then the
    /// time of the last good read, refreshing while one runs, and the CLI's words if it failed.
    nonisolated static func pageStatus(running: Bool, hasData: Bool, failure: String?, checked: Date?) -> PageStatus {
        guard hasData else { return .none }
        if running { return .refreshing }
        if let failure { return .failed(failure) }
        return checked.map(PageStatus.checked) ?? .none
    }

    var benchmarkRunning: Bool { benchmarkStarted != nil }

    /// On each visit, reads the visible tab again: a third of a second, and what it found may be
    /// fixed by now. Benchmarks only run when asked.
    func appear() async {
        if tab != .benchmark { await refreshVisible() }
    }

    func refreshVisible() async {
        switch Self.work(for: tab) {
        case .runDoctor: await runDoctor()
        case .readIntegrations: await readIntegrations()
        case .runBenchmark: runBenchmark()
        }
    }

    func runDoctor() async {
        guard doctorStatus != .running else { return }
        doctorStatus = .running
        do {
            let loaded = try await DiagnosticsReport.load()
            report = loaded
            checkedAt = .now
            doctorFailure = nil
            doctorStatus = .loaded
            if !loaded.problems.isEmpty { await readCatalogue() }
        } catch {
            let message = CLIMessage.text(for: error)
            if message.isEmpty {
                doctorStatus = report == nil ? .idle : .loaded
            } else {
                doctorFailure = message
                doctorStatus = .failed
            }
        }
    }

    private func readCatalogue() async {
        do {
            catalogue = try await CoreCatalogue.load()
            catalogueFailure = nil
        } catch {
            // Repairs fall back to the Tools page, which says why it can't read the catalogue.
            catalogue = []
            catalogueFailure = CLIMessage.text(for: error)
        }
    }

    func readIntegrations() async {
        guard integrationsStatus != .running else { return }
        integrationsStatus = .running
        do {
            integrations = try await ClientIntegrations.load()
            integrationsAt = .now
            integrationsFailure = nil
            integrationsStatus = .loaded
        } catch {
            let message = CLIMessage.text(for: error)
            if message.isEmpty {
                integrationsStatus = integrations == nil ? .idle : .loaded
            } else {
                integrationsFailure = message
                integrationsStatus = .failed
            }
        }
    }

    func runBenchmark() {
        guard benchmarkTask == nil else { return }
        benchmarkStarted = .now
        benchmarkFailure = nil
        benchmarkTask = Task { [weak self] in
            do {
                let output = try await KedvioCLI.text(["benchmark"], timeout: .heavy)
                let report = try BenchmarkReport.parse(output)
                if !Task.isCancelled { self?.benchmark = BenchmarkRun(report: report, output: output, finished: .now) }
            } catch {
                // A cancelled run leaves the last result as it was.
                if !Task.isCancelled {
                    let message = CLIMessage.text(for: error)
                    if !message.isEmpty { self?.benchmarkFailure = message }
                }
            }
            self?.benchmarkStarted = nil
            self?.benchmarkTask = nil
        }
    }

    /// Stops the run and its `kedvio benchmark` process.
    func cancelBenchmark() {
        benchmarkTask?.cancel()
    }

    func toggle(_ category: DoctorCategory) {
        if expanded.contains(category) { expanded.remove(category) } else { expanded.insert(category) }
    }
}

// MARK: - Page

/// Diagnostics: `kedvio doctor`, client integrations and offline benchmarks.
struct DiagnosticsView: View {
    /// The sidebar's name for this page, shown as its title.
    static let title = "Diagnostics"
    @ObservedObject var state: DiagnosticsState
    /// Opens the Tools page, where one tool at a time can be repaired.
    var openTools: () -> Void = {}
    /// Opens Settings at the limits for saved outputs.
    var openSavedOutputs: () -> Void = {}
    /// Opens another workspace page: Integrations points to the pages that change what it shows.
    var open: (WorkspaceSection) -> Void = { _ in }

    private var subtitle: String {
        switch state.tab {
        case .doctor: "Clients, runtimes and catalogue tools found on this Mac, and anything that needs a repair."
        case .integrations: "How each client is wired to Kedvio's optimizer and its scoped MCP server."
        case .benchmark: "Command, hook, folding and ledger timings, measured offline on this Mac with synthetic data."
        }
    }

    private var status: PageStatus {
        switch state.tab {
        case .doctor:
            DiagnosticsState.pageStatus(
                running: state.doctorStatus == .running, hasData: state.report != nil,
                failure: state.doctorFailure, checked: state.checkedAt)
        case .integrations:
            DiagnosticsState.pageStatus(
                running: state.integrationsStatus == .running, hasData: state.integrations != nil,
                failure: state.integrationsFailure, checked: state.integrationsAt)
        case .benchmark:
            DiagnosticsState.pageStatus(
                running: false, hasData: state.benchmark != nil && !state.benchmarkRunning,
                failure: state.benchmarkFailure, checked: state.benchmark?.finished)
        }
    }

    private var failureStatus: PageStatus {
        if case .failed = status { return status }
        return .none
    }

    var body: some View {
        KedvioPage(
            title: Self.title, subtitle: subtitle, status: failureStatus,
            inlineAction: AnyView(
                HStack(spacing: 10) {
                    pageAction
                    tabs
                }),
            refresh: { await state.appear() }
        ) {
            EmptyView()
        } content: {
            Group {
                switch state.tab {
                case .doctor: doctor
                case .integrations: integrations
                case .benchmark: benchmark
                }
            }
            // Swap tabs at once: a cross-fade would show both tabs' content on top of each other.
            .transaction(value: state.tab) { $0.animation = nil }
        } footer: {
            footer
        }
        // Not `.task`: leaving the page would cancel a read the next visit wants.
        .onChange(of: state.tab, initial: true) { Task { await state.appear() } }
        .sheet(item: $state.command) { action in
            CommandSheet(action: action).kedvioSheet()
        }
        .sheet(item: $state.review) { request in
            ChangeReview(change: .tool(request), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) {
                await state.runDoctor()
            }
            .kedvioSheet()
        }
    }

    private var tabs: some View {
        SegmentedChoice(
            options: [("Doctor", DiagnosticsTab.doctor), ("Integrations", .integrations), ("Benchmark", .benchmark)],
            selection: $state.tab, compactFallback: true
        )
        .accessibilityLabel("Diagnostics view")
    }

    @ViewBuilder private var pageAction: some View {
        switch state.tab {
        case .doctor:
            ContextToolRunButton(
                title: "Run checks", busy: state.doctorStatus == .running,
                symbol: "stethoscope", busyTitle: "Checking…", prominent: state.report == nil
            ) {
                Task { await state.runDoctor() }
            }
        case .integrations:
            RefreshButton(busy: state.integrationsStatus == .running) { Task { await state.readIntegrations() } }
        case .benchmark:
            if state.benchmark != nil {
                ContextToolRunButton(title: "Run benchmark", busy: state.benchmarkRunning, symbol: "timer", prominent: false) {
                    state.runBenchmark()
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        switch state.tab {
        case .doctor:
            CommandChip(command: "doctor")
            if let tool = state.report.map({ DoctorSummary.sections($0) })?
                .flatMap(\.checks).first(where: { $0.status == .failed })?.toolID
            {
                CommandChip(command: KedvioCLI.display(["repair", "--tool", tool, "--dry-run"]))
            }
            Spacer()
            FooterNote("Checks are read-only")
        case .integrations:
            CommandChip(command: "inspect --json")
            Spacer()
            FooterNote(state.integrations.map { "Kedvio CLI \($0.coreVersion)" } ?? "Reads configuration without probing clients")
        case .benchmark:
            CommandChip(command: "benchmark")
            Spacer()
            FooterNote("Runs offline on this Mac")
        }
    }

    // MARK: Doctor

    @ViewBuilder private var doctor: some View {
        if let report = state.report {
            let sections = DoctorSummary.sections(report)
            doctorFigures(sections)
            ForEach(sections) { section in
                DoctorSectionCard(
                    section: section, expanded: state.expanded.contains(section.category),
                    toggle: { state.toggle(section.category) },
                    fix: { DoctorFix.make(for: $0, catalogue: state.catalogue) },
                    catalogueFailure: state.catalogueFailure,
                    review: { state.review = $0 },
                    preview: { state.command = $0 },
                    openTools: openTools, openArtifacts: { open(.artifacts) },
                    openSavedOutputs: openSavedOutputs)
            }
        } else if let failure = state.doctorFailure {
            ErrorCard("Couldn't run the checks", message: failure) { Task { await state.runDoctor() } }
        } else {
            VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                SkeletonRows(count: 1, tall: true)
                SkeletonRows(count: 3, tall: true)
                SkeletonRows(count: 2, tall: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading " + Self.title)
        }
    }

    private func doctorFigures(_ sections: [DoctorSection]) -> some View {
        let line = DoctorSummary.headline(sections)
        // Diagnostics' centrepiece: the health header, set like the Optimizer banner.
        return KedvioCard(nil) {
            HStack(spacing: 12) {
                Image(systemName: "stethoscope").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkSecondary)
                    .frame(width: 28, height: 28)
                    .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                    Text(line.detail + (state.checkedAt.map { " · checked " + KedvioFormat.checked($0) } ?? ""))
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                StatusPill(line.kind, line.word)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Integrations

    @ViewBuilder private var integrations: some View {
        if let report = state.integrations {
            // Read-only here: Optimizer and MCP servers own the switches.
            ClientIntegrationsView(report: report, open: open)
        } else if let failure = state.integrationsFailure {
            ErrorCard("Couldn't read client integrations", message: failure) { Task { await state.readIntegrations() } }
        } else {
            VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                SkeletonRows(count: 4)
                SkeletonRows(count: 5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading client integrations")
        }
    }

    // MARK: Benchmark

    @ViewBuilder private var benchmark: some View {
        if let started = state.benchmarkStarted {
            BenchmarkRunning(started: started, cancel: state.cancelBenchmark)
        } else if let run = state.benchmark {
            BenchmarkResults(report: run.report, output: run.output)
        } else if let failure = state.benchmarkFailure {
            ErrorCard("Couldn't run the benchmark", message: failure) { state.runBenchmark() }
        } else {
            ContextPlaceholder(
                title: "No benchmark yet",
                detail:
                    "Times Kedvio's commands, hooks, folding and ledger on synthetic data. It takes about ten seconds and nothing leaves this Mac.",
                action: "Run benchmark", perform: state.runBenchmark)
        }
    }
}

// MARK: - Doctor card

/// One category of checks in a flush card: what needs attention first, then the healthy checks
/// behind a disclosure (collapsed by default) when there is anything above them.
private struct DoctorSectionCard: View {
    let section: DoctorSection
    let expanded: Bool
    let toggle: () -> Void
    let fix: (DoctorCheck) -> DoctorFix
    let catalogueFailure: String?
    let review: (ToolChangeRequest) -> Void
    let preview: (CommandAction) -> Void
    let openTools: () -> Void
    let openArtifacts: () -> Void
    let openSavedOutputs: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accessory: String {
        let total = section.checks.count
        let healthy = section.healthy.count
        switch section.category {
        case .clients: return "\(healthy) of \(total) found"
        case .runtimes: return "\(healthy) of \(total) installed"
        case .tools:
            let off = section.checks.filter { $0.status == .off }.count
            if total == 0 { return "None installed" }
            return off > 0 && section.attention.count == off ? "\(healthy) on · \(off) off" : "\(healthy) of \(total) healthy"
        case .recording: return total == 1 ? "1 note" : "\(total) notes"
        }
    }

    var body: some View {
        KedvioCard(section.category.rawValue, flush: true, headerBottomPadding: KedvioTheme.Space.m) {
            Text(accessory).monospacedDigit()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                Hairline()
                if section.category == .tools && section.checks.isEmpty {
                    emptyTools
                }
                let attention = section.attention
                let healthy = section.healthy
                let collapsible = !attention.isEmpty && !healthy.isEmpty
                ForEach(Array(attention.enumerated()), id: \.element.id) { index, check in
                    row(check, first: index == 0)
                }
                if collapsible {
                    HealthyDisclosure(count: healthy.count, expanded: expanded) {
                        withAnimation(KedvioMotion.animation(.disclosure, reduceMotion: reduceMotion)) { toggle() }
                    }
                }
                if !collapsible || expanded {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(healthy.enumerated()), id: \.element.id) { index, check in
                            row(check, first: index == 0 && attention.isEmpty)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var emptyTools: some View {
        VStack(spacing: KedvioTheme.Space.m) {
            Text("No catalogue tools installed")
                .font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
            Text("Add catalogue tools from the Tools page.")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .multilineTextAlignment(.center)
            Button("Open Tools", action: openTools).buttonStyle(.kedvioPrimary)
        }
        .padding(KedvioTheme.Space.xxl)
        .frame(maxWidth: .infinity, minHeight: EmptyCardMetric.plainMinHeight)
        .background { GhostMarks(kind: .rows).padding(KedvioTheme.Metric.cardPadding) }
    }

    private func row(_ check: DoctorCheck, first: Bool) -> some View {
        DoctorCheckRow(
            check: check, first: first,
            fix: check.status == .failed || !check.issues.isEmpty ? fix(check) : nil,
            catalogueFailure: catalogueFailure,
            review: review, preview: preview, openTools: openTools, openArtifacts: openArtifacts,
            openSavedOutputs: openSavedOutputs)
    }
}

/// A compact row with a full-width divider and an inset for the row content.
private struct DoctorRowFrame<Content: View>: View {
    let first: Bool
    var tall = false
    @ViewBuilder var content: Content
    @Environment(\.rowInset) private var inset

    var body: some View {
        VStack(spacing: 0) {
            if !first {
                Hairline()
            }
            HStack(alignment: .center, spacing: KedvioTheme.Space.l) { content }
                .padding(.horizontal, inset)
                .padding(.vertical, KedvioTheme.Space.m)
                .frame(maxWidth: .infinity, minHeight: tall ? KedvioTheme.Metric.rowTall : KedvioTheme.Metric.row, alignment: .leading)
        }
    }
}

private struct DoctorCheckRow: View {
    let check: DoctorCheck
    let first: Bool
    let fix: DoctorFix?
    let catalogueFailure: String?
    let review: (ToolChangeRequest) -> Void
    let preview: (CommandAction) -> Void
    let openTools: () -> Void
    let openArtifacts: () -> Void
    let openSavedOutputs: () -> Void

    private var dot: StatusDot.State {
        switch check.status {
        case .failed: .failed
        case .warning: .warning
        case .off: .off
        case .passed: .live
        }
    }

    var body: some View {
        DoctorRowFrame(first: first, tall: check.detail != nil) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: KedvioTheme.Space.l) {
                    label
                    trailing
                }
                VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                    label
                    HStack(spacing: KedvioTheme.Space.m) { trailing }
                        .padding(.leading, KedvioTheme.Space.xxl + KedvioTheme.Space.xs)
                }
            }
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: KedvioTheme.Space.m) {
            // The dot's 13 pt frame sits level with the name's first line.
            StatusDot(dot).padding(.top, KedvioTheme.Space.xxs)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                Text(check.name).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink).lineLimit(1)
                if let detail = check.detail {
                    Text(detail)
                        .font(KedvioFont.caption)
                        .foregroundStyle(check.status == .failed ? KedvioTheme.inkSecondary : KedvioTheme.inkTertiary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(check.name), \(check.status.word)")
        .accessibilityValue(check.detail ?? check.version ?? "")
    }

    @ViewBuilder private var trailing: some View {
        if let fix {
            switch fix {
            case .repair(let request):
                Button("Preview") {
                    preview(DiagnosticsRepair.preview(tool: request.entry.tool.id, name: request.entry.tool.name))
                }
                .buttonStyle(.kedvioGhostSmall)
                .help("Show what repair would change for \(request.entry.tool.name). Nothing is written")
                Button("Repair \(request.entry.tool.name)") { review(request) }
                    .buttonStyle(.kedvioSecondarySmall)
                    .help("Review the repair of \(request.entry.tool.name) in \(request.entry.client.rawValue) before anything is written")
            case .openTools(let reason):
                Button("Open Tools", action: openTools)
                    .buttonStyle(.kedvioSecondarySmall)
                    .help(reason ?? catalogueFailure ?? "Repair this tool from the Tools page")
            case .openArtifacts:
                Button("Open Artifacts", action: openArtifacts)
                    .buttonStyle(.kedvioSecondarySmall)
                    .help("Review a clean-up of stored outputs on the Artifacts page")
            case .openSavedOutputs:
                Button("Open Settings", action: openSavedOutputs)
                    .buttonStyle(.kedvioSecondarySmall)
                    .help("Choose the limits for saved outputs again")
            case .byHand:
                Text("Fix by hand").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .help("kedvio repair can't fix this. The description says what to change")
            }
        } else if let version = check.version {
            Text(version).font(KedvioFont.micro).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
        }
    }
}

/// "3 healthy checks" at the foot of a card with problems: a quiet row that reveals them.
private struct HealthyDisclosure: View {
    let count: Int
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.rowInset) private var inset
    @StateObject private var hover = HoverState()

    var body: some View {
        VStack(spacing: 0) {
            // Edge to edge, like every other rule in a card.
            Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
            Button(action: toggle) {
                HStack(spacing: KedvioTheme.Space.m) {
                    Image(systemName: "chevron.right")
                        .font(KedvioFont.glyphSmall)
                        .foregroundStyle(KedvioTheme.inkTertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Text("\(count) healthy \(count == 1 ? "check" : "checks")")
                        .font(KedvioFont.caption).monospacedDigit()
                        .foregroundStyle(hover.inside ? KedvioTheme.ink : KedvioTheme.inkSecondary)
                    Spacer(minLength: KedvioTheme.Space.m)
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
                .background(Rectangle().fill(hover.inside ? KedvioTheme.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover.inside = $0 }
            .accessibilityLabel("\(count) healthy checks")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Hides the healthy checks" : "Shows the healthy checks")
        }
    }
}

// MARK: - Benchmark running

/// A user-started run: "Running kedvio benchmark · 4 s" with Cancel, over the result area's skeleton.
private struct BenchmarkRunning: View {
    let started: Date
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            HStack(spacing: KedvioTheme.Space.m) {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(started)))
                    (Text("Running ") + Text("kedvio benchmark").font(KedvioFont.mono) + Text(" · \(seconds) s"))
                        .font(KedvioFont.caption).monospacedDigit()
                        .foregroundStyle(KedvioTheme.inkSecondary)
                        .accessibilityLabel("Running kedvio benchmark, \(seconds) seconds")
                }
                Spacer(minLength: KedvioTheme.Space.m)
                Button("Cancel", action: cancel)
                    .buttonStyle(.kedvioSecondarySmall)
                    .help("Stop the benchmark")
            }
            .frame(minHeight: KedvioTheme.Metric.control)
            VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
                SkeletonKPIStrip(count: 4)
                SkeletonRows(count: 5)
                AdaptivePair {
                    SkeletonRows(count: 5, tall: true)
                } trailing: {
                    SkeletonRows(count: 3)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading benchmark results")
        }
    }
}
