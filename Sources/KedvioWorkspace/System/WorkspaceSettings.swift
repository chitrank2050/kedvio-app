import AppKit
import ServiceManagement
import SwiftUI

/// `kedvio manage query --kind measurement-settings --json`: output recording and each client's
/// transcript accounting.
struct MeasurementSettings: Decodable {
    struct Provider: Decodable {
        struct Report: Decodable {
            let enabled: Bool
        }

        let report: Report?
    }

    private struct Response: Decodable {
        let schema: Int
        let kind: String
        let data: MeasurementSettings
    }

    let outputRecording: Bool
    let claude: Provider
    let codex: Provider

    static let arguments = ["manage", "query", "--kind", "measurement-settings", "--json"]

    /// The settings in a `measurement-settings` response; a schema this app doesn't know is incompatible.
    static func decode(_ data: Data) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.schema == 1, response.kind == "measurement-settings" else {
            throw CoreCatalogue.Failure.incompatible
        }
        return response.data
    }

    static func load() async throws -> Self {
        try await Task.detached(priority: .utility) {
            try decode(try CoreCatalogue.run(arguments, timeout: .read))
        }.value
    }
}

/// `kedvio metrics status`: whether recording is on and how many events are stored. The CLI has
/// no `--json` for this command, so its two labelled lines are read.
struct MetricsStatus: Equatable {
    let recording: Bool?
    let storedEvents: Int

    static let arguments = ["metrics", "status"]

    /// "Metrics recording: enabled" / "Stored events: 4". Nil when the event count is missing.
    static func parse(_ text: String) -> MetricsStatus? {
        var recording: Bool?
        var events: Int?
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "metrics recording": recording = parts[1].lowercased() == "enabled"
            case "stored events": events = Int(parts[1].filter { $0.isNumber })
            default: continue
            }
        }
        return events.map { MetricsStatus(recording: recording, storedEvents: $0) }
    }

    /// The decoding message the rest of the app uses, for output this parser can't read.
    static let unreadable =
        "Kedvio couldn't read the CLI's `kedvio metrics status` output (field `Stored events`). Update Kedvio or the CLI."
}

/// What `kedvio update --check` said, as one line for the Updates card.
enum UpdateCheck: Equatable {
    case idle, checking
    case result(String)
    case failed(String)

    /// The last meaningful line of the output; a "could not …" line exits 0 on some CLIs but is a failure.
    @MainActor static func from(output: String) -> UpdateCheck {
        let lines = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasSuffix("...") && !$0.hasSuffix("…") }
        let summary = lines.last ?? "The CLI finished without saying anything."
        return reportsFailure(output) ? .failed(summary) : .result(summary)
    }

    /// True when any line reads as a failure ("could not …", "error: …", "failed to …").
    static func reportsFailure(_ output: String) -> Bool {
        output.split(whereSeparator: \.isNewline).contains { line in
            let text = line.trimmingCharacters(in: .whitespaces).lowercased()
            return text.hasPrefix("could not ") || text.hasPrefix("error:") || text.hasPrefix("failed to ")
        }
    }
}

/// One client's transcript accounting, as the Measurement card shows it.
enum TranscriptAccounting: Equatable {
    case on, off, unavailable

    init(_ provider: MeasurementSettings.Provider) {
        guard let report = provider.report else {
            self = .unavailable
            return
        }
        self = report.enabled ? .on : .off
    }

    var word: String {
        switch self {
        case .on: "On"
        case .off: "Off"
        case .unavailable: "Unavailable"
        }
    }

    /// Matches the consent on Context window: token counts only, changed after a review.
    var detail: String {
        switch self {
        case .on: "Reads token counts from your sessions, never prompts, replies or file contents."
        case .off: "Not read. Context window uses the token counts to suggest leaner settings."
        case .unavailable: "This Kedvio CLI doesn't report it. Update the CLI to manage it."
        }
    }
}

/// The Saved outputs choices: how long originals are kept and how much space they may use.
enum SavedOutputLimits {
    /// Common values inside the CLI's range, with the current one when it was set in Terminal.
    static func choices(_ common: [Int], range: [Int], current: Int?) -> [Int] {
        guard range.count == 2, range[0] <= range[1] else { return current.map { [$0] } ?? [] }
        return Set(common + range + (current.map { [$0] } ?? [])).filter { (range[0]...range[1]).contains($0) }.sorted()
    }

    static func days(_ figures: StorageSummary.Figures) -> [Int] {
        choices([1, 3, 7, 14, 30, 60, 90], range: figures.retentionDaysRange ?? [], current: figures.retentionDays)
    }

    static func megabytes(_ figures: StorageSummary.Figures) -> [Int] {
        choices([10, 25, 50, 100, 250, 500], range: figures.maxMbRange ?? [], current: figures.maxMb)
    }

    static func dayLabel(_ days: Int) -> String { "\(days) \(days == 1 ? "day" : "days")" }

    /// Sends only the limit being changed, so a newer value of the other one is never undone.
    static func change(days: Int) -> CommandAction {
        change("Keeps each saved output for \(dayLabel(days)). Older ones are deleted", ["--days", String(days)])
    }

    static func change(maxMb: Int) -> CommandAction {
        change("Keeps all saved outputs within \(maxMb) MB. Past that, the oldest are deleted", ["--max-mb", String(maxMb)])
    }

    /// Sets both again, which a damaged limits file needs.
    static func reset(days: Int, maxMb: Int) -> CommandAction {
        change(
            "Keeps each saved output for \(dayLabel(days)) and all of them within \(maxMb) MB. Anything past that is deleted, oldest first,",
            ["--days", String(days), "--max-mb", String(maxMb)])
    }

    private static func change(_ effect: String, _ limits: [String]) -> CommandAction {
        CommandAction(
            title: "Change saved output limits",
            detail: effect + " the next time an output is saved. A deleted output can't be expanded again.",
            arguments: ["artifacts", "limits"] + limits, confirmTitle: "Change limits")
    }
}

/// Pure decisions behind the Settings page, kept out of the view so they can be tested.
enum SettingsModel {
    /// The recording switch shows what the CLI reports. A requested change only opens the review;
    /// the switch moves once the change is applied and the settings are read again.
    static func recordingSwitch(stored: Bool, requested: RecordingChange?) -> Bool { stored }

    static let themeDescription = "Follows macOS unless you pick Light or Dark."
    static let subtitle = "Appearance, measurement, saved outputs, updates and the Kedvio CLI this app uses."

    /// The page's status line, from the last read and whether one is running.
    static func status(loading: Bool, checked: Date?, issue: String?, hasData: Bool) -> PageStatus {
        if loading, hasData { return .refreshing }
        if let issue, hasData { return .failed(issue) }
        if let checked { return .checked(checked) }
        return .none
    }
}

@MainActor
private final class SettingsState: ObservableObject {
    @Published private(set) var measurements: MeasurementSettings?
    @Published private(set) var loading = false
    /// Why measurement settings couldn't be read, in the CLI's words.
    @Published private(set) var measurementIssue: String?
    @Published private(set) var metrics: MetricsStatus?
    @Published private(set) var metricsIssue: String?
    @Published private(set) var storage: StorageSummary.Figures?
    @Published private(set) var storageIssue: String?
    @Published private(set) var version: String?
    @Published private(set) var versionIssue: String?
    /// The CLI's path, or why none was found.
    @Published private(set) var cliPath: Result<String, CLIPathIssue>?
    @Published private(set) var checked: Date?
    @Published private(set) var update = UpdateCheck.idle
    @Published var recordingChange: RecordingChange?
    @Published var transcriptChange: TranscriptChange?
    @Published var command: CommandAction?
    @Published var removal: RemoveAllChange?
    @Published var removalClients = Set(Client.allCases)
    @Published private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var loginIssue: String?

    struct CLIPathIssue: Error { let message: String }

    /// Registers or removes Kedvio as a login item; the switch then shows what macOS reports.
    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginIssue = nil
        } catch {
            loginIssue = "macOS refused: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        // Each read stands alone: a failure in one still shows the others.
        do {
            measurements = try await MeasurementSettings.load()
            measurementIssue = nil
        } catch {
            measurementIssue = CLIMessage.text(for: error)
        }
        do {
            cliPath = .success(try CoreCatalogue.resolveExecutable().path)
        } catch {
            cliPath = .failure(CLIPathIssue(message: CLIMessage.text(for: error)))
        }
        do {
            version = WorkspaceState.versionNumber(try await KedvioCLI.text(["--version"], timeout: .read))
            versionIssue = nil
        } catch {
            versionIssue = CLIMessage.text(for: error)
        }
        do {
            let text = try await KedvioCLI.text(MetricsStatus.arguments, timeout: .read)
            if let parsed = MetricsStatus.parse(text) {
                metrics = parsed
                metricsIssue = nil
            } else {
                metricsIssue = MetricsStatus.unreadable
            }
        } catch {
            metricsIssue = CLIMessage.text(for: error)
        }
        do {
            storage = try await KedvioCLI.decode(StorageSummary.self, Artifacts.storageCommand, timeout: .read).data
            storageIssue = nil
        } catch {
            storageIssue = CLIMessage.text(for: error)
        }
        checked = .now
    }

    /// Read-only: asks the CLI whether a newer release exists, and shows its answer in place.
    func checkForUpdate() async {
        guard update != .checking else { return }
        update = .checking
        do {
            update = UpdateCheck.from(
                output: String(decoding: try await KedvioCLI.run(["update", "--check"], timeout: .slowRead), as: UTF8.self))
        } catch {
            update = .failed(CLIMessage.text(for: error))
        }
    }
}

/// Sections of the single Settings page, in reading order.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case measurement = "Measurement"
    case savedOutputs = "Saved outputs"
    case updates = "Updates"
    case about = "About"
    case uninstall = "Uninstall"

    var id: Self { self }
}

/// One scrollable Settings page: a centred form column of titled sections, each one card of
/// rows. Opening Settings at a section scrolls to it.
struct WorkspaceSettings: View {
    /// The page's title, as the sidebar names it.
    static let title = "Settings"
    let initialSection: SettingsSection
    var visit = 0
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject private var updater = AppUpdater.shared
    @Binding var checkForUpdates: Bool
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage(AppearanceChoice.key) private var appearance = AppearanceChoice.system.rawValue
    @AppStorage("getStarted.hidden") private var getStartedHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var state = SettingsState()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: KedvioTheme.Metric.section) {
                    PageHeader(
                        title: Self.title, subtitle: SettingsModel.subtitle,
                        status: SettingsModel.status(
                            loading: state.loading, checked: state.checked,
                            issue: state.measurementIssue, hasData: state.measurements != nil)
                    )
                    .id(Self.title)
                    ForEach(SettingsSection.allCases) { section in
                        // Section titles sit above their grouped card, as in macOS Settings.
                        VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                            Text(section.rawValue)
                                .font(KedvioFont.cardTitle)
                                .foregroundStyle(KedvioTheme.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 2)
                                .accessibilityAddTraits(.isHeader)
                            content(section)
                        }
                        .id(section)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pageColumn(max: KedvioTheme.Metric.formMax, bottomGutter: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { scroll(proxy, to: initialSection, animated: false) }
            .onChange(of: initialSection) { _, section in scroll(proxy, to: section, animated: true) }
            // The sections above grow once they have loaded, so land on the asked-for one again.
            .task {
                await state.refresh()
                scroll(proxy, to: initialSection, animated: false)
            }
            .onChange(of: visit) { scroll(proxy, to: initialSection, animated: true) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(KedvioTheme.canvas)
        .background {
            Button("Refresh") { Task { await state.refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        // The sidebar's button can update the CLI while this page is open.
        .onChange(of: workspace.cliVersion) { Task { await state.refresh() } }
        .onChange(of: checkForUpdates, initial: true) { _, wanted in
            guard wanted else { return }
            checkForUpdates = false
            Task { await state.checkForUpdate() }
        }
        .sheet(item: $state.recordingChange) { change in
            ChangeReview(change: .recording(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue, refresh: state.refresh)
                .kedvioSheet()
        }
        .sheet(item: $state.transcriptChange) { change in
            ChangeReview(
                change: .transcripts(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue, refresh: state.refresh
            ).kedvioSheet()
        }
        .sheet(item: $state.command) { action in
            CommandSheet(action: action) { await state.refresh() }.kedvioSheet()
        }
        .sheet(item: $state.removal) { change in
            ChangeReview(change: .removeAll(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue, refresh: state.refresh)
                .kedvioSheet()
        }
    }

    /// The commit the installed app was built from; "+" when the tree had uncommitted changes.
    private static var build: String? {
        (Bundle.main.object(forInfoDictionaryKey: "KedvioCommit") as? String).flatMap { $0 == "unknown" ? nil : $0 }
    }

    private static var dataFolder: URL { KedvioPaths.root }

    private func scroll(_ proxy: ScrollViewProxy, to section: SettingsSection, animated: Bool) {
        guard animated || section != .general else { return }
        let motion = reduceMotion ? nil : KedvioMotion.page
        if section == .general {
            // General comes first, so asking for it shows the page's own header too.
            withAnimation(motion) { proxy.scrollTo(Self.title, anchor: .top) }
        } else if animated {
            withAnimation(motion) { proxy.scrollTo(section, anchor: .top) }
        } else {
            proxy.scrollTo(section, anchor: .top)
        }
    }

    @ViewBuilder private func content(_ section: SettingsSection) -> some View {
        switch section {
        case .general: general
        case .measurement: measurement
        case .savedOutputs: savedOutputs
        case .updates: updates
        case .about: about
        case .uninstall: uninstall
        }
    }

    // MARK: Sections

    private var general: some View {
        SettingsCard {
            SettingsRow("Theme", detail: SettingsModel.themeDescription, first: true) {
                SegmentedChoice(
                    options: AppearanceChoice.allCases.map { ($0.title, $0.rawValue) },
                    selection: Binding(
                        get: { AppearanceChoice.stored(appearance).rawValue },
                        set: { value in
                            appearance = value
                            AppearanceChoice.stored(value).apply()
                        })
                )
                .accessibilityLabel("Theme")
            }
            SettingsRow(
                "Open at login", detail: "Starts Kedvio in the menu bar when you log in.",
                issue: state.loginIssue
            ) {
                // A closure, because passing the method itself crashes the Swift 6.3 compiler in Xcode 26.
                SettingsSwitch("Open at login", isOn: Binding(get: { state.openAtLogin }, set: { state.setOpenAtLogin($0) }))
            }
            SettingsRow("Show in the menu bar", detail: "This week's savings and client status, one click away.") {
                SettingsSwitch("Show in the menu bar", isOn: $showMenuBar)
            }
            SettingsRow("Get started", detail: "What to do next, at the top of Overview until the first savings.") {
                SettingsSwitch("Show Get started", isOn: Binding(get: { !getStartedHidden }, set: { getStartedHidden = !$0 }))
            }
            SettingsRow("Setup", detail: "The welcome and setup steps again: CLI, local metrics and clients.") {
                Button("Run setup again") { FirstRunGate.open() }.buttonStyle(.kedvioSecondarySmall)
            }
        }
    }

    @ViewBuilder private var measurement: some View {
        if let measurements = state.measurements {
            SettingsCard {
                SettingsRow(
                    "Record savings",
                    detail: "Aggregate counts only. No prompts, documents or transcripts are stored.", first: true
                ) {
                    // The switch opens the reviewed plan; it shows the stored state until that is applied.
                    SettingsSwitch(
                        "Record savings",
                        isOn: Binding(
                            get: { SettingsModel.recordingSwitch(stored: measurements.outputRecording, requested: state.recordingChange) },
                            set: { state.recordingChange = RecordingChange(enabled: $0) })
                    )
                    .disabled(state.loading)
                    .help("Shows the change for review before anything is written")
                }
                SettingsRow(
                    "Stored events", detail: ContextPath.display(KedvioPaths.root.appendingPathComponent("metrics.jsonl").path), path: true,
                    issue: state.metricsIssue
                ) {
                    Text(state.metrics.map { KedvioFormat.grouped($0.storedEvents) } ?? "—")
                        .font(KedvioFont.bodyEmphasis).monospacedDigit().foregroundStyle(KedvioTheme.ink)
                }
                transcriptRow(.claude, TranscriptAccounting(measurements.claude))
                transcriptRow(.codex, TranscriptAccounting(measurements.codex))
            }
        } else if let issue = state.measurementIssue {
            ErrorCard("Couldn't read measurement settings", message: issue) { Task { await state.refresh() } }
        } else {
            SettingsCard {
                SettingsSkeletonRow(first: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading measurement settings")
        }
    }

    private func transcriptRow(_ client: TranscriptClient, _ accounting: TranscriptAccounting) -> some View {
        SettingsRow("\(client.name) transcripts", detail: accounting.detail) {
            if accounting != .unavailable {
                Button(accounting == .on ? "Turn off" : "Turn on") {
                    state.transcriptChange = TranscriptChange(client: client, enabled: accounting != .on)
                }
                .buttonStyle(.kedvioSecondarySmall)
                .accessibilityLabel("\(accounting == .on ? "Turn off" : "Turn on") reading \(client.name) transcripts")
                .help("Shows the change for review before anything is written")
            } else {
                StatusPill(accounting == .on ? .ok : .neutral, accounting.word)
                    .accessibilityLabel("\(client.name) transcripts \(accounting.word)")
            }
        }
    }

    @ViewBuilder private var savedOutputs: some View {
        if let storage = state.storage {
            let days = SavedOutputLimits.days(storage)
            let megabytes = SavedOutputLimits.megabytes(storage)
            SettingsCard {
                if days.isEmpty || megabytes.isEmpty {
                    SettingsRow("Limits", detail: "Update the Kedvio CLI to choose how long full tool outputs are kept.", first: true) {
                        EmptyView()
                    }
                } else {
                    SettingsRow(
                        "Keep for",
                        detail:
                            "Full tool outputs the optimizer shortened, so they can be expanded later. Older ones are deleted automatically.",
                        first: true,
                        issue: storage.limitsDamaged
                            ? "The saved limits can't be read, so nothing is deleted automatically. Choose a value to set them again." : nil
                    ) {
                        SegmentMenu(
                            options: days.map { (SavedOutputLimits.dayLabel($0), $0) },
                            selection: limit(storage.retentionDays) {
                                storage.limitsDamaged
                                    ? SavedOutputLimits.reset(days: $0, maxMb: storage.megabytes) : SavedOutputLimits.change(days: $0)
                            }
                        )
                        .accessibilityLabel("Keep saved outputs for")
                    }
                    SettingsRow(
                        "Use at most",
                        detail: "Past this, the oldest are deleted first. \(KedvioFormat.bytes(storage.artifactBytes)) used now.",
                        issue: state.storageIssue
                    ) {
                        SegmentMenu(
                            options: megabytes.map { ("\($0) MB", $0) },
                            selection: limit(storage.maxMb) {
                                storage.limitsDamaged
                                    ? SavedOutputLimits.reset(days: storage.days, maxMb: $0) : SavedOutputLimits.change(maxMb: $0)
                            }
                        )
                        .accessibilityLabel("Space for saved outputs")
                    }
                }
            }
        } else if let issue = state.storageIssue {
            ErrorCard("Couldn't read saved outputs", message: issue) { Task { await state.refresh() } }
        } else {
            SettingsCard { SettingsSkeletonRow(first: true) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading saved output limits")
        }
    }

    /// The menu shows the stored limit; choosing another asks before it is written. A damaged
    /// limits file shows "Choose", since no stored value matches.
    private func limit(_ stored: Int?, change: @escaping (Int) -> CommandAction) -> Binding<Int> {
        Binding(get: { stored ?? -1 }, set: { if $0 != stored { state.command = change($0) } })
    }

    private var updates: some View {
        SettingsCard {
            SettingsRow("Kedvio app", detail: appUpdateDetail, first: true) {
                if updater.available {
                    Button(updater.newVersion.map { UpdateOffer.app($0).title } ?? "Check for updates") { updater.check() }
                        .buttonStyle(.kedvioSecondarySmall)
                        .disabled(!updater.ready)
                }
            }
            if updater.available {
                SettingsRow("Check automatically", detail: "Asks GitHub for a new version when Kedvio opens and once a day.") {
                    SettingsSwitch("Check automatically", isOn: $updater.automatic)
                }
            }
            if let newer = workspace.newerCLI, let installed = workspace.cliVersion {
                SettingsRow(
                    "Kedvio CLI",
                    detail: "Yours is \(installed); this app includes \(newer). Updating keeps your history and a copy of \(installed).",
                    note: updateNote, issue: workspace.updateCLIIssue ?? updateIssue
                ) {
                    Button(workspace.updatingCLI ? "Updating…" : "Update to \(newer)") { Task { await workspace.updateCLI() } }
                        .buttonStyle(.kedvioSecondarySmall)
                        .disabled(workspace.updatingCLI)
                }
            } else {
                SettingsRow(
                    "Kedvio CLI", detail: "Checks GitHub for a newer CLI release. Checking changes nothing.",
                    note: updateNote, issue: updateIssue
                ) {
                    Button(state.update == .checking ? "Checking…" : "Check for updates") {
                        Task { await state.checkForUpdate() }
                    }
                    .buttonStyle(.kedvioSecondarySmall)
                    .disabled(state.update == .checking)
                    .help("Runs kedvio update --check")
                }
            }
            SettingsRow(
                "Catalogue tools",
                detail: "Moves every Kedvio-owned tool to its catalogue version. Configs are backed up and verified."
            ) {
                Button("Update all") {
                    state.command = CommandAction(
                        title: "Update catalogue tools",
                        detail: "Updates every Kedvio-owned tool that has a newer catalogue version. Configs are backed up and verified.",
                        arguments: ["update"], confirmTitle: "Update all")
                }
                .buttonStyle(.kedvioSecondarySmall)
                .help("Shows kedvio update and asks before it runs")
            }
        }
    }

    private var appUpdateDetail: String {
        guard updater.available else { return "Built on this Mac, so it doesn't update itself. Released versions do." }
        return updater.newVersion.map { "Version \($0) is ready to install." } ?? "Shows what's new before anything is installed."
    }

    private var updateNote: String? {
        if case .result(let line) = state.update { return line }
        return nil
    }

    private var updateIssue: String? {
        if case .failed(let message) = state.update { return message }
        return nil
    }

    private var about: some View {
        SettingsCard {
            SettingsRow("Kedvio", detail: Self.build.map { "This app, built from commit \($0)." } ?? "This app.", first: true) {
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    .font(KedvioFont.mono).monospacedDigit().foregroundStyle(KedvioTheme.inkSecondary)
                    .textSelection(.enabled)
            }
            cliRow
            SettingsRow("Local data", detail: ContextPath.display(KedvioPaths.root.path), path: true) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Self.dataFolder]) }
                    .buttonStyle(.kedvioSecondarySmall)
            }
            SettingsRow("Help", detail: "Read the docs, or tell us what went wrong.") {
                HStack(spacing: KedvioTheme.Space.s) {
                    Button("Read the docs") { NSWorkspace.shared.open(HelpLink.docs) }
                    Button("Report a problem") { NSWorkspace.shared.open(HelpLink.issues) }
                }
                .buttonStyle(.kedvioSecondarySmall)
            }
            if let licence = Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt") {
                SettingsRow("Licences", detail: "App updates use Sparkle. For the CLI's, run kedvio licenses.") {
                    Button("Show Sparkle's") { NSWorkspace.shared.open(licence) }.buttonStyle(.kedvioSecondarySmall)
                }
            }
        }
    }

    @ViewBuilder private var cliRow: some View {
        switch state.cliPath {
        case .failure(let issue):
            SettingsRow("Kedvio CLI", detail: "Not found.", issue: issue.message) { versionText }
        case .success(let path):
            SettingsRow("Kedvio CLI", detail: path, path: true, issue: state.versionIssue) { versionText }
        case nil:
            SettingsSkeletonRow(first: false)
        }
    }

    private var versionText: some View {
        Text(state.version ?? "—")
            .font(KedvioFont.mono).monospacedDigit().foregroundStyle(KedvioTheme.inkSecondary)
            .textSelection(.enabled)
    }

    private var uninstall: some View {
        SettingsCard {
            SettingsRow(
                "Remove Kedvio integrations",
                detail:
                    "Removes Kedvio-owned tools and config entries from the clients you pick, after a backup. The Kedvio CLI and your data stay.",
                first: true
            ) {
                Button("Remove") {
                    state.removal = RemoveAllChange(clients: Client.allCases.filter { state.removalClients.contains($0) })
                }
                .buttonStyle(.kedvioDanger)
                .disabled(state.removalClients.isEmpty)
                .help(
                    state.removalClients.isEmpty
                        ? "Pick at least one client" : "Shows every file the removal would change before anything is written")
            }
            SettingsFootnote(nil) {
                WrappingRow(spacing: KedvioTheme.Space.xl) {
                    ForEach(Client.allCases) { client in
                        Toggle(
                            client.rawValue,
                            isOn: Binding(
                                get: { state.removalClients.contains(client) },
                                set: { on in
                                    if on { state.removalClients.insert(client) } else { state.removalClients.remove(client) }
                                })
                        )
                        .toggleStyle(.checkbox)
                        .font(KedvioFont.caption)
                        .foregroundStyle(KedvioTheme.inkSecondary)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Clients to remove from")
            }
            SettingsRow(
                "Delete the app",
                detail:
                    "Remove the integrations first. To remove the CLI and your history too, run kedvio uninstall in Terminal. Then quit Kedvio and move it to the Trash."
            ) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    .buttonStyle(.kedvioSecondarySmall)
            }
        }
    }
}

// MARK: - Settings rows (page-private)

/// One section's card: a list of rows on the shared surface.
private struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
        .modifier(SurfaceCard())
    }
}

/// The divider above every row but the first, inset to the row's text.
private struct SettingsDivider: View {
    var body: some View {
        Hairline()
    }
}

/// A setting: its name over one sentence on the left, its control trailing. The sentence wraps
/// beside the control; a path reads in mono on one line, truncated in the middle. A note or an
/// issue (in the CLI's words) sits under the sentence.
private struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String
    var path = false
    var first = false
    var note: String?
    var issue: String?
    @ViewBuilder var control: Control

    init(
        _ title: String, detail: String, path: Bool = false, first: Bool = false, note: String? = nil,
        issue: String? = nil, @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.detail = detail
        self.path = path
        self.first = first
        self.note = note
        self.issue = issue
        self.control = control()
    }

    var body: some View {
        VStack(spacing: 0) {
            if !first { SettingsDivider() }
            HStack(alignment: .center, spacing: KedvioTheme.Space.xl) {
                VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                    Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(path ? KedvioFont.mono : KedvioFont.caption)
                        .foregroundStyle(KedvioTheme.inkTertiary)
                        .lineLimit(path ? 1 : nil).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: !path)
                        .textSelection(.enabled)
                        .help(path ? detail : "")
                    if let note {
                        Text(note).font(KedvioFont.caption).foregroundStyle(KedvioTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.top, KedvioTheme.Space.xs)
                    }
                    if let issue {
                        InlineError(issue).padding(.top, KedvioTheme.Space.xs)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control.fixedSize().layoutPriority(1)
            }
            .padding(.vertical, KedvioTheme.Space.m)
            .padding(.horizontal, KedvioTheme.Metric.cardPadding)
            .frame(minHeight: KedvioTheme.Metric.rowTall)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A quiet last line in a card: an optional caption and one trailing link or control group.
private struct SettingsFootnote<Accessory: View>: View {
    let text: String?
    @ViewBuilder var accessory: Accessory

    init(_ text: String?, @ViewBuilder accessory: () -> Accessory) {
        self.text = text
        self.accessory = accessory()
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsDivider()
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.l) {
                if let text {
                    Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: KedvioTheme.Space.m)
                }
                accessory
                if text == nil { Spacer(minLength: 0) }
            }
            .padding(.vertical, KedvioTheme.Space.l)
            .padding(.horizontal, KedvioTheme.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A row while the CLI answers, at the size of the row it stands for.
private struct SettingsSkeletonRow: View {
    let first: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !first { SettingsDivider() }
            // ponytail: one quiet line instead of grey blocks while the CLI answers.
            HStack(spacing: KedvioTheme.Space.m) {
                Text("Reading…").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 0)
                ProgressView().controlSize(.mini)
            }
            .padding(.vertical, KedvioTheme.Space.m)
            .padding(.horizontal, KedvioTheme.Metric.cardPadding)
            .frame(minHeight: KedvioTheme.Metric.rowTall)
        }
    }
}

/// The native small switch in the accent, labelled for VoiceOver.
private struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(KedvioTheme.accent)
            .accessibilityLabel(label)
    }
}
