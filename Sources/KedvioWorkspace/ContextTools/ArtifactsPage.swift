import SwiftUI

/// `kedvio manage query --kind storage --json`: where artifacts live and the default prune limits.
struct StorageSummary: Decodable, Equatable {
    struct Figures: Decodable, Equatable {
        let artifactBytes: Int
        let artifactCount: Int
        let defaultMaxMb: Int
        let defaultRetentionDays: Int
        /// Missing from older CLIs; nil is "unknown", not "off".
        let automaticCleanup: Bool?
        /// The person's own limits and what they can choose, from CLI 0.5.2. The limits alone are
        /// missing when their file is damaged; then nothing is deleted automatically.
        var retentionDays: Int? = nil
        var maxMb: Int? = nil
        var retentionDaysRange: [Int]? = nil
        var maxMbRange: [Int]? = nil

        var days: Int { retentionDays ?? defaultRetentionDays }
        var megabytes: Int { maxMb ?? defaultMaxMb }
        /// The CLI has limits, but the saved ones can't be read.
        var limitsDamaged: Bool { retentionDaysRange != nil && (retentionDays == nil || maxMb == nil) }
    }
    let data: Figures
    let root: String
}

/// One stored original, exactly as `kedvio artifacts list --json` prints it.
struct Artifact: Decodable, Identifiable, Equatable {
    let id: String
    let byteCount: Int
    let lineCount: Int
    let createdAt: Date
    /// The CLI's client id (`claude`, `codex`, `opencode`).
    let client: String

    private enum CodingKeys: String, CodingKey {
        case id, client
        case byteCount = "byte_count"
        case lineCount = "line_count"
        case createdAt = "created_at"
    }

    init(id: String, byteCount: Int, lineCount: Int, createdAt: Date, client: String) {
        self.id = id
        self.byteCount = byteCount
        self.lineCount = lineCount
        self.createdAt = createdAt
        self.client = client
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        byteCount = try container.decode(Int.self, forKey: .byteCount)
        lineCount = try container.decode(Int.self, forKey: .lineCount)
        client = try container.decode(String.self, forKey: .client)
        let stamp = try container.decode(String.self, forKey: .createdAt)
        guard let date = Artifacts.date(stamp) else {
            throw DecodingError.dataCorruptedError(
                forKey: .createdAt, in: container,
                debugDescription: "Not an ISO 8601 time: \(stamp)")
        }
        createdAt = date
    }

    /// The client's display name; ids the app doesn't know are shown as the CLI wrote them.
    var source: String { Client.allCases.first { $0.coreID == client }?.rawValue ?? client }
}

/// What the page shows once both CLI reads succeed.
struct ArtifactsSnapshot: Equatable {
    let summary: StorageSummary
    let items: [Artifact]
}

/// The order of the table: newest first by default; a header click picks the column or flips it.
struct ArtifactSort: Equatable {
    enum Column { case age, size }
    var column: Column = .age
    /// Age: newest first. Size: largest first.
    var descending = true
}

/// Pure logic behind the Artifacts page, kept static so it can be tested without a CLI.
enum Artifacts {
    static let listCommand = ["artifacts", "list", "--json"]
    /// Room for the most outputs the CLI lists (524,288, at about 220 bytes each).
    static let listLimit = 128 * 1_048_576
    static let storageCommand = ["manage", "query", "--kind", "storage", "--json"]
    /// Lines `expand` prints in the sheet.
    static let expandHead = 200
    static func expandCommand(_ id: String) -> [String] { ["expand", id, "--head", String(expandHead)] }

    /// Decodes `artifacts list --json`. Malformed output throws; it never reads as "nothing stored".
    static func decodeList(_ data: Data) throws -> [Artifact] {
        try JSONDecoder().decode([Artifact].self, from: data)
    }

    /// The CLI's own time stamps: RFC 3339 UTC, with or without fractional seconds.
    static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }

    /// The message for a failed read: a decoding failure names the command, everything else is the CLI's text.
    static func message(for error: Error, command: [String]) -> String {
        if let decoding = error as? DecodingError {
            return CLIMessage.decoding(decoding, command: "kedvio " + command.joined(separator: " "))
        }
        return CLIMessage.text(for: error)
    }

    static func sorted(_ items: [Artifact], by sort: ArtifactSort) -> [Artifact] {
        items.sorted { a, b in
            switch sort.column {
            case .age where a.createdAt != b.createdAt:
                return sort.descending ? a.createdAt > b.createdAt : a.createdAt < b.createdAt
            case .size where a.byteCount != b.byteCount:
                return sort.descending ? a.byteCount > b.byteCount : a.byteCount < b.byteCount
            default:
                return a.id < b.id
            }
        }
    }

    /// A header click: the same column flips its direction, another column starts descending.
    static func toggled(_ sort: ArtifactSort, _ column: ArtifactSort.Column) -> ArtifactSort {
        sort.column == column
            ? ArtifactSort(column: column, descending: !sort.descending)
            : ArtifactSort(column: column, descending: true)
    }

    /// An id shortened in the middle: `head` leading and `tail` trailing characters around an
    /// ellipsis. The tail is what tells two hashes apart, so at least 8 trailing characters stay.
    static func displayID(_ id: String, head: Int, tail: Int) -> String {
        let tail = max(tail, 8)
        guard id.count > head + tail + 1 else { return id }
        return String(id.prefix(max(head, 0))) + "…" + String(id.suffix(tail))
    }

    /// An age in the largest whole unit: "now", "12 min", "3 h", "2 d", as value and unit.
    static func ageParts(_ seconds: TimeInterval) -> (value: String, unit: String) {
        let seconds = max(seconds, 0)
        switch seconds {
        case ..<60: return ("<1", "min")
        case ..<3_600: return (String(Int(seconds / 60)), "min")
        case ..<86_400: return (String(Int(seconds / 3_600)), "h")
        default: return (String(Int(seconds / 86_400)), "d")
        }
    }

    static func age(_ date: Date, now: Date) -> String {
        let parts = ageParts(now.timeIntervalSince(date))
        return parts.value + " " + parts.unit
    }

    /// A formatted byte count split into figure and unit ("22.8", "KB") for a KPI value.
    static func byteParts(_ bytes: Int) -> (value: String, unit: String?) {
        let text = KedvioFormat.bytes(bytes)
        guard let space = text.lastIndex(of: " ") else { return (text, nil) }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    /// Bytes a prune with these limits would move away, estimated: everything older than `days`,
    /// then the oldest of the rest until the total fits `maxMb`.
    static func reclaimable(_ items: [Artifact], days: Int, maxMb: Int, now: Date) -> Int {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let expired = items.filter { $0.createdAt < cutoff }
        var freed = expired.reduce(0) { $0 + $1.byteCount }
        var kept = items.filter { $0.createdAt >= cutoff }.sorted { $0.createdAt < $1.createdAt }
        var total = kept.reduce(0) { $0 + $1.byteCount }
        let limit = maxMb * 1_048_576
        while total > limit, !kept.isEmpty {
            let oldest = kept.removeFirst()
            total -= oldest.byteCount
            freed += oldest.byteCount
        }
        return freed
    }

    /// The prune form's text fields as a reviewed change; nil while either is not a whole number in range.
    static func pruneRequest(days: String, maxMb: String) -> PruneChange? {
        guard let days = Int(days.trimmingCharacters(in: .whitespaces)), (1...3_650).contains(days),
            let maxMb = Int(maxMb.trimmingCharacters(in: .whitespaces)), (1...1_000_000).contains(maxMb)
        else { return nil }
        return PruneChange(days: days, maxMb: maxMb)
    }

    /// The header status: refreshing over everything, then a failure kept beside stale data, then the time checked.
    static func status(refreshing: Bool, hasData: Bool, staleFailure: String?, checked: Date?) -> PageStatus {
        guard hasData else { return .none }
        if refreshing { return .refreshing }
        if let staleFailure { return .failed(staleFailure) }
        return checked.map(PageStatus.checked) ?? .none
    }
}

/// The open sheet: one stored output, or the prune form and its review.
enum ArtifactsSheet: Identifiable {
    case expand(Artifact)
    case prune(StorageSummary.Figures)

    var id: String {
        switch self {
        case .expand(let artifact): "expand:" + artifact.id
        case .prune: "prune"
        }
    }
}

enum ExpandPhase: Equatable {
    case loading
    case loaded(String)
    case failed(String)
}

@MainActor
final class ArtifactsState: ObservableObject {
    @Published var load: LoadState<ArtifactsSnapshot> = .loading
    @Published var refreshing = false
    @Published var checked: Date?
    /// A failed refresh while earlier data stays on screen.
    @Published var staleFailure: String?
    @Published var sort = ArtifactSort()
    @Published var showAll = false
    @Published var sheet: ArtifactsSheet?
    @Published var expandPhase: ExpandPhase = .loading
    private let executable: URL?

    init(executable: URL? = nil) {
        self.executable = executable
    }

    var status: PageStatus {
        Artifacts.status(refreshing: refreshing, hasData: load.value != nil, staleFailure: staleFailure, checked: checked)
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        if load.value == nil { load = .loading }
        var command = Artifacts.storageCommand
        do {
            let summary = try await KedvioCLI.decode(StorageSummary.self, command, timeout: .read, executable: executable)
            command = Artifacts.listCommand
            let data = try await KedvioCLI.run(command, timeout: .read, executable: executable, limit: Artifacts.listLimit)
            // Off the main thread, so a very long list can't freeze the window.
            let items = try await Task.detached { try Artifacts.decodeList(data) }.value
            load = .loaded(ArtifactsSnapshot(summary: summary, items: items))
            checked = Date()
            staleFailure = nil
        } catch is CancellationError {
            if load.value == nil { load = .idle }
        } catch {
            let message = Artifacts.message(for: error, command: command)
            if load.value != nil { staleFailure = message } else { load = .failed(message) }
        }
    }

    func open(_ artifact: Artifact) {
        expandPhase = .loading
        sheet = .expand(artifact)
        Task { await expand(artifact) }
    }

    func expand(_ artifact: Artifact) async {
        expandPhase = .loading
        do {
            // `run`, not `text`: a missing or unreadable artifact exits non-zero and must show the CLI's error.
            let data = try await KedvioCLI.run(Artifacts.expandCommand(artifact.id), timeout: .read, executable: executable)
            let text = String(decoding: data, as: UTF8.self)
            guard sheet?.id == ArtifactsSheet.expand(artifact).id else { return }
            expandPhase = .loaded(text)
        } catch is CancellationError {
            return
        } catch {
            guard sheet?.id == ArtifactsSheet.expand(artifact).id else { return }
            expandPhase = .failed(CLIMessage.text(for: error))
        }
    }
}

/// Artifacts: original outputs behind every fold, restorable with `kedvio expand`.
struct ArtifactsView: View {
    /// The sidebar's name for this page, shown as its title.
    static let title = "Artifacts"
    @ObservedObject var state: ArtifactsState
    /// Moves to another page, for the empty state's Open Optimizer.
    var open: (WorkspaceSection) -> Void = { _ in }

    var body: some View {
        KedvioPage(
            title: "Stored artifacts", subtitle: "Original tool outputs, kept so a fold can be expanded.",
            inlineAction: AnyView(
                HStack(spacing: 10) {
                    RefreshButton(busy: state.load.isLoading) { Task { await state.refresh() } }
                    revealAction
                }), refresh: { await state.refresh() }
        ) {
            EmptyView()
        } content: {
            content
        } footer: {
            Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
            CommandChip(command: "artifacts list")
            CommandChip(command: "expand <id>")
            Spacer(minLength: 0)
        }
        // Outputs come and go, and Settings can change the limits, so each visit reads them again.
        .task { await state.refresh() }
        .sheet(item: $state.sheet) { sheet in
            switch sheet {
            case .expand(let artifact):
                ExpandSheet(state: state, artifact: artifact, root: state.load.value?.summary.root).kedvioSheet()
            case .prune(let figures):
                PruneSheet(figures: figures) { await state.refresh() }
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                    .kedvioSheet()
            }
        }
    }

    @ViewBuilder private var revealAction: some View {
        if let snapshot = state.load.value, snapshot.summary.data.artifactCount > 0 {
            let root = snapshot.summary.root
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root).appendingPathComponent("artifacts")])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .buttonStyle(.kedvioSecondarySmall)
        }
    }

    @ViewBuilder private var content: some View {
        if let snapshot = state.load.value {
            let figures = snapshot.summary.data
            if let message = state.staleFailure {
                InlineError(message) { Task { await state.refresh() } }
            }
            if snapshot.items.isEmpty && figures.artifactCount == 0 {
                ContextPlaceholder(
                    title: "No stored originals yet",
                    detail:
                        "When the optimizer folds a long tool output, the original is kept here so you or an agent can expand it. Originals stay on this Mac.",
                    action: "Open Optimizer", perform: { open(.optimizer) },
                    footnote: "Output folding is turned on per client there")
            } else {
                storage(snapshot.items, figures: figures)
                if snapshot.items.isEmpty {
                    ContextResultMessage(message: "No stored artifacts", symbol: "archivebox", empty: true)
                } else {
                    artifactList(snapshot.items, figures: figures)
                }
            }
        } else if let message = state.load.failure {
            KedvioCard(nil) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { Task { await state.refresh() } }.buttonStyle(.kedvioSecondarySmall)
                }
            }
        } else {
            ProgressView("Reading storage…").controlSize(.small).frame(maxWidth: .infinity, minHeight: 56)
        }
    }

    /// Artifacts' centrepiece: how much of the storage cap the originals use, with pruning beside it.
    private func storage(_ items: [Artifact], figures: StorageSummary.Figures) -> some View {
        let cap = Double(max(figures.megabytes, 1)) * 1_048_576
        let oldest = items.map(\.createdAt).min()
        var detail =
            (figures.limitsDamaged ? "" : "of \(figures.megabytes) MB · ")
            + "\(figures.artifactCount.usFormatted()) \(figures.artifactCount == 1 ? "original" : "originals")"
        if let oldest { detail += " · oldest " + Artifacts.age(oldest, now: Date()) }
        if figures.automaticCleanup == true { detail += " · deleted after \(figures.days) \(figures.days == 1 ? "day" : "days")" }
        if figures.limitsDamaged { detail += " · limits can't be read, set them again in Settings" }
        return KedvioCard(nil) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(KedvioFormat.bytes(figures.artifactBytes)).font(KedvioFont.metric).monospacedDigit()
                    Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    Spacer(minLength: 8)
                    Button("Review prune") { state.sheet = .prune(figures) }
                        .buttonStyle(.kedvioSecondarySmall)
                        .help("Moves originals older than \(figures.days) days or above \(figures.megabytes) MB into a recovery backup")
                }
                if !figures.limitsDamaged { ContextBudgetBar(value: Double(figures.artifactBytes) / cap) }
            }
        }
    }

    private func artifactList(_ items: [Artifact], figures: StorageSummary.Figures) -> some View {
        let sorted = Artifacts.sorted(items, by: state.sort)
        let visible = state.showAll ? sorted : Array(sorted.prefix(50))
        let hidden = items.count - visible.count
        let now = Date()
        return KedvioCard("Stored originals", flush: true) {
            // The storage card above carries the size; the list header only counts.
            Text("\(items.count.usFormatted()) \(items.count == 1 ? "original" : "originals")").monospacedDigit()
        } content: {
            LazyVStack(spacing: 0) {
                HStack(spacing: 9) {
                    Text("Client").frame(minWidth: 96, alignment: .leading)
                    Text("Original")
                    Spacer(minLength: 8)
                    Text("Kept").frame(width: 72, alignment: .trailing)
                    Text("Size").frame(width: 72, alignment: .trailing)
                    Color.clear.frame(width: 62, height: 1)
                }
                .tableHeader().accessibilityHidden(true)
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                    CardRow(first: index == 0) {
                        Text(item.source).help(item.source).font(KedvioFont.bodyMedium).lineLimit(1).truncationMode(.tail)
                            .frame(minWidth: 96, alignment: .leading)
                        Text(Artifacts.displayID(item.id, head: 8, tail: 8)).font(KedvioFont.mono)
                            .foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                            .help(item.id)
                        Spacer(minLength: 8)
                        Text(Artifacts.age(item.createdAt, now: now) + " ago").font(KedvioFont.caption.monospacedDigit())
                            .foregroundStyle(KedvioTheme.inkTertiary)
                            .frame(width: 72, alignment: .trailing)
                        Text(KedvioFormat.bytes(item.byteCount)).font(KedvioFont.body.monospacedDigit())
                            .foregroundStyle(KedvioTheme.inkSecondary)
                            .frame(width: 72, alignment: .trailing)
                        Button("Expand") { state.open(item) }.buttonStyle(.kedvioSecondarySmall).frame(width: 62, alignment: .trailing)
                    }
                }
                if hidden > 0 {
                    CardRow {
                        Text("\(hidden.usFormatted()) more").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                        Spacer()
                        Button("Show all") { state.showAll = true }.buttonStyle(.kedvioGhostSmall)
                    }
                }
            }
        }
    }
}

private struct ArtifactID: View {
    let id: String

    var body: some View {
        // A short id is enough to tell rows apart; the full hash is on hover and in the detail.
        ViewThatFits(in: .horizontal) {
            CodeTag(Artifacts.displayID(id, head: 8, tail: 8))
            CodeTag(Artifacts.displayID(id, head: 4, tail: 8))
        }
        .help(id)
        .accessibilityLabel("Id " + Artifacts.displayID(id, head: 8, tail: 8))
    }
}

enum ArtifactFiles {
    static func url(_ id: String, root: String) -> URL {
        URL(fileURLWithPath: root).appendingPathComponent("artifacts").appendingPathComponent(id + ".log")
    }

    @MainActor static func reveal(_ id: String, root: String) {
        NSWorkspace.shared.activateFileViewerSelecting([url(id, root: root)])
    }
}

// MARK: - Sheets

/// One stored output: the first lines `kedvio expand` prints, selectable in a mono well, with Copy.
private struct ExpandSheet: View {
    @ObservedObject var state: ArtifactsState
    let artifact: Artifact
    let root: String?
    @Environment(\.dismiss) private var dismiss

    private var subtitle: String {
        "\(artifact.source) · \(artifact.lineCount.usFormatted()) lines · \(KedvioFormat.bytes(artifact.byteCount)) · \(Artifacts.age(artifact.createdAt, now: Date())) ago"
    }

    var body: some View {
        SheetScaffold(title: "Stored output", subtitle: subtitle, size: .large, keyboardScrolls: true) {
            HStack(spacing: KedvioTheme.Space.m) {
                ArtifactID(id: artifact.id)
                Spacer(minLength: KedvioTheme.Space.m)
                Button("Copy id") { Pasteboard.copy(artifact.id) }.buttonStyle(.kedvioGhostSmall)
            }
            switch state.expandPhase {
            case .loading:
                VStack(alignment: .leading, spacing: KedvioTheme.Space.l) {
                    SkeletonBlock(height: SkeletonMetric.rowTextHeight)
                    SkeletonBlock(height: SkeletonMetric.rowTextHeight)
                    SkeletonBlock(height: SkeletonMetric.rowTextHeight)
                }
                .padding(KedvioTheme.Space.l)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.chart, alignment: .topLeading)
                .modifier(ShimmerModifier())
                .modifier(OutputWell())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading stored output")
            case .loaded(let text):
                Text(text)
                    .font(KedvioFont.mono).foregroundStyle(KedvioTheme.ink)
                    .lineSpacing(KedvioTheme.Space.xxs)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(KedvioTheme.Space.l)
                    .modifier(OutputWell())
                if artifact.lineCount > Artifacts.expandHead {
                    Text("First \(Artifacts.expandHead) of \(artifact.lineCount.usFormatted()) lines. The full output is in the file.")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
            case .failed(let message):
                InlineError(message) { Task { await state.expand(artifact) } }
            }
        } footer: {
            // The chip shortens the ID on screen; what it copies is whole.
            CommandChip(command: KedvioCLI.display(["expand", artifact.id])).frame(maxWidth: 260, alignment: .leading)
            Spacer(minLength: KedvioTheme.Space.m)
            if let root {
                Button("Show in Finder") { ArtifactFiles.reveal(artifact.id, root: root) }.buttonStyle(.kedvioGhost)
            }
            Button("Copy output") { if case .loaded(let text) = state.expandPhase { Pasteboard.copy(text) } }
                .buttonStyle(.kedvioSecondary)
                .disabled(!state.expandPhase.isLoaded)
            Button("Done") { dismiss() }.buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
        }
    }
}

extension ExpandPhase {
    fileprivate var isLoaded: Bool { if case .loaded = self { true } else { false } }
}

/// The sunken ground for command output.
private struct OutputWell: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
        content
            .background(KedvioTheme.surfaceSunken, in: shape)
            .overlay { shape.strokeBorder(ControlEdge(quiet: KedvioTheme.hairline)).allowsHitTesting(false) }
    }
}

@MainActor
private final class PruneForm: ObservableObject {
    @Published var days: String
    @Published var maxMb: String
    @Published var review: PruneChange?

    init(days: Int, maxMb: Int) {
        self.days = String(days)
        self.maxMb = String(maxMb)
    }
}

/// The prune limits, then the reviewed plan in the same sheet. Nothing is written until the
/// person applies the plan in `ChangeReview`.
enum PruneSheetSteps {
    static let titles = ["Limits", "Confirm", "Result"]
}

private struct PruneSheet: View {
    @StateObject private var form: PruneForm
    let refresh: () async -> Void
    @Environment(\.dismiss) private var dismiss

    init(figures: StorageSummary.Figures, refresh: @escaping () async -> Void) {
        _form = StateObject(wrappedValue: PruneForm(days: figures.days, maxMb: figures.megabytes))
        self.refresh = refresh
    }

    var body: some View {
        if let review = form.review {
            ChangeReview(
                change: .prune(review), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue,
                editLimits: { form.review = nil }, refresh: refresh)
        } else {
            let request = Artifacts.pruneRequest(days: form.days, maxMb: form.maxMb)
            SheetScaffold(
                title: "Prune stored artifacts",
                subtitle: "Move older outputs into a recovery backup, then the oldest until within the size limit.",
                reviewViewport: true, reviewStep: 0, stepTitles: PruneSheetSteps.titles
            ) {
                HStack(alignment: .top, spacing: KedvioTheme.Space.l) {
                    LabeledField(label: "Older than (days)", text: $form.days, prompt: "7")
                    LabeledField(label: "Keep at most (MB)", text: $form.maxMb, prompt: "50")
                }
                if request == nil {
                    Text("Use whole numbers: days from 1, megabytes from 1.")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
            } footer: {
                Button("Cancel") { dismiss() }.buttonStyle(.kedvioSecondary).keyboardShortcut(.cancelAction)
                Button("Review changes") { form.review = request }
                    .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
                    .disabled(request == nil)
            }
        }
    }
}
