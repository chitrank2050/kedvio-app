import SwiftUI

/// `manage query --kind learn-preview --json`: guideline suggestions drawn from recent commits,
/// with the snapshot id a reviewed `apply-learned-rules` plan needs. Nothing is written.
struct LearnPreview: Decodable {
    struct Rule: Decodable, Identifiable, Equatable {
        let id: String
        let reason: String
        let ruleText: String

        /// `- **Verification**: Execute targeted tests…` → ("Verification", "Execute targeted tests…").
        var parts: (title: String?, body: String) { LearnPreview.parts(ruleText) }
    }

    /// A warning is a sentence, or an object carrying one.
    struct Warning: Decodable, Equatable {
        let message: String
        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                message = text
            } else {
                struct Object: Decodable { let message: String }
                message = try Object(from: decoder).message
            }
        }
    }

    let rules: [Rule]
    let snapshotId: String
    var warnings: [Warning]? = nil

    /// The CLI found no recurring failure pattern: nothing to add to the instruction file.
    /// The commit count the CLI's reason names ("Detected 3 commits …"), if any.
    static func commits(_ reason: String) -> Int? {
        guard let r = reason.range(of: #"\d+(?= commits?\b)"#, options: .regularExpression) else { return nil }
        return Int(reason[r])
    }

    var nothingToLearn: Bool { Self.nothingToLearn(rules) }

    static func nothingToLearn(_ rules: [Rule]) -> Bool { rules.isEmpty }

    /// "Detected 1 commit(s)" → "Detected 1 commit"; "3 commit(s)" → "3 commits".
    static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: #"\b1 (\w+)\(s\)"#, with: "1 $1", options: .regularExpression)
            .replacingOccurrences(of: #"(\w+)\(s\)"#, with: "$1s", options: .regularExpression)
    }

    static func parts(_ text: String) -> (title: String?, body: String) {
        var line = text.trimmed
        if line.hasPrefix("- ") { line.removeFirst(2) }
        guard line.hasPrefix("**"), let close = line.range(of: "**", range: line.index(line.startIndex, offsetBy: 2)..<line.endIndex)
        else { return (nil, line) }
        let title = String(line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound])
        var rest = line[close.upperBound...]
        if rest.hasPrefix(":") { rest.removeFirst() }
        return (title, String(rest).trimmed)
    }

    /// The query's envelope: `{"data": …}` on success, `{"error": {"code", "message"}}` on failure
    /// (with a non-zero exit and nothing on stderr, so the message is read from here).
    private struct Envelope: Decodable {
        struct Failure: Decodable {
            let code: String
            let message: String
        }
        let data: LearnPreview?
        let error: Failure?
    }

    static func decode(_ data: Data) throws -> LearnPreview {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope: Envelope
        do {
            envelope = try decoder.decode(Envelope.self, from: data)
        } catch let error as DecodingError {
            throw CLIError(.decoding, message: CLIMessage.decoding(error, command: "manage query --kind learn-preview"))
        }
        if let failure = envelope.error { throw CLIError(message: failure.message) }
        guard let preview = envelope.data else {
            throw CLIError(
                .decoding,
                message:
                    "Kedvio couldn't read the CLI's `manage query --kind learn-preview` output (field `data`). Update Kedvio or the CLI.")
        }
        return preview
    }
}

@MainActor
final class LearnState: ContextRun<LearnPreview> {
    @Published var workspace = ContextWorkspace.initial { didSet { if workspace != oldValue { forget() } } }
    @Published var target = "AGENTS.md" { didSet { if target != oldValue { forget() } } }
    @Published var commits = "50" {
        didSet {
            let clean = digits(commits)
            if clean != commits { commits = clean }
        }
    }
    /// Rule ids the person keeps; every rule starts selected.
    @Published var selected: Set<String> = []
    @Published var change: LearnedRulesChange?
    /// The instruction file the preview on screen was made for.
    @Published private(set) var previewed = ""

    /// The CLI reads at most 200 commit subjects for a preview.
    static let maxCommits = 200

    var canRun: Bool {
        guard let count = Int(commits) else { return false }
        return !workspace.trimmed.isEmpty && !target.trimmed.isEmpty && (1...Self.maxCommits).contains(count)
    }

    /// The instruction file as the CLI wants it: an absolute path inside the workspace.
    nonisolated static func targetPath(workspace: String, target: String) -> String {
        let target = target.trimmed
        if target.hasPrefix("/") || target.hasPrefix("~") { return (target as NSString).expandingTildeInPath }
        return ((workspace.trimmed as NSString).expandingTildeInPath as NSString).appendingPathComponent(target)
    }

    var targetPath: String { Self.targetPath(workspace: workspace, target: target) }

    nonisolated static func previewArguments(workspace: String, target: String, commits: String) -> [String] {
        [
            "manage", "query", "--kind", "learn-preview", "--workspace", (workspace.trimmed as NSString).expandingTildeInPath,
            "--target", targetPath(workspace: workspace, target: target), "--commit-count", commits, "--json",
        ]
    }

    func run() {
        guard canRun else { return }
        guard let folder = ContextPath.folder(workspace) else {
            load = .failed(ContextPath.missing(workspace))
            return
        }
        ContextWorkspace.remember(folder)
        let args = Self.previewArguments(workspace: workspace, target: target, commits: commits)
        let path = targetPath
        launch { [weak self] in
            let data = try await KedvioCLI.run(args, timeout: .heavy, acceptFailureOutput: true)
            let preview = try LearnPreview.decode(data)
            self?.selected = Set(preview.rules.map(\.id))
            self?.previewed = path
            return preview
        }
    }

    /// Reviews the kept guidelines of the preview on screen. The file is the one that preview read,
    /// whatever the fields say by now.
    func review(_ preview: LearnPreview) {
        let kept = preview.rules.filter { selected.contains($0.id) }
        guard !kept.isEmpty else { return }
        change = LearnedRulesChange(snapshotID: preview.snapshotId, rules: kept, target: previewed)
    }
}

/// Learn: turn recent failure patterns into workspace guidelines the person approves.
struct LearnView: View {
    static let title = "Learn"
    @ObservedObject var state: LearnState

    var body: some View {
        KedvioPage(
            title: "Learn from failures",
            subtitle: ContextPath.subtitle("Find recurring failures and review suggested guidelines", in: state.workspace),
            inlineAction: AnyView(
                ContextToolRunButton(
                    title: state.load.value == nil ? "Analyze" : "Analyze again", busy: state.load.isLoading, disabled: !state.canRun,
                    symbol: "lightbulb",
                    prominent: state.load.value?.nothingToLearn ?? true
                ) { state.run() }
            )
        ) {
            EmptyView()
        } content: {
            ContextToolInputs {
                ContextWorkspacePicker(path: $state.workspace)
            } fields: {
                LabeledField(label: "Target", text: $state.target, prompt: "AGENTS.md", width: ContextMetric.fieldM, mono: true)
                LabeledField(label: "Commits", text: $state.commits, prompt: "50", width: ContextMetric.fieldS)
            }
            switch state.load {
            case .idle:
                ContextPlaceholder(
                    title: "No analysis yet",
                    detail:
                        "Reads the repository's recent commits for failures that keep coming back and drafts guidelines for your instruction file. You choose what to keep; this preview writes nothing.",
                    action: state.workspace.trimmed.isEmpty ? "Choose repository" : nil,
                    perform: { choosePath(into: $state.workspace) },
                    footnote: state.workspace.trimmed.isEmpty
                        ? "Or paste a path in the Workspace field above"
                        : state.canRun ? "Press ⌘↩ or Analyze above" : "Fill in the fields above to start")
            case .loading:
                ContextToolProgress(label: "Reading recent failures…", cancel: state.cancel)
            case .failed(let message):
                ContextPlaceholder(
                    title: "Couldn't analyze the repository", detail: message,
                    action: "Choose repository", perform: { choosePath(into: $state.workspace) })
            case .loaded(let preview):
                if preview.nothingToLearn {
                    ContextResultMessage(
                        message:
                            "Nothing new to add. Recent commits show no recurring failures, or \((state.previewed as NSString).lastPathComponent) already covers them.",
                        symbol: "checkmark", empty: true)
                } else {
                    rules(preview)
                }
                warnings(preview)
            }
        } footer: {
            Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
            CommandChip(
                command: KedvioCLI.display([
                    "learn", "--dry-run", "--target", ContextPath.footer(state.targetPath), "--commits", state.commits,
                ]),
                folder: state.workspace.trimmed.isEmpty ? nil : ContextPath.footer(state.workspace))
            Spacer()
            FooterNote("Analyze is a dry run · nothing is written")
        }
        .sheet(item: $state.change) { change in
            ChangeReview(change: .learnedRules(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) { state.run() }
                .kedvioSheet()
        }
    }

    private func rules(_ preview: LearnPreview) -> some View {
        let file = (state.previewed as NSString).lastPathComponent
        return KedvioCard(
            preview.rules.count == 1 ? "1 guideline for \(file)" : "\(preview.rules.count) guidelines for \(file)", flush: true
        ) {
            Text("\(state.selected.count) of \(preview.rules.count) kept").monospacedDigit()
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(preview.rules.enumerated()), id: \.element.id) { index, rule in
                    CardRow(first: index == 0) {
                        Toggle(isOn: binding(rule.id)) {
                            VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                                let parts = rule.parts
                                Text(parts.title ?? parts.body).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                                if parts.title != nil {
                                    Text(parts.body).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text(LearnPreview.tidy(rule.reason)).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox)
                        .tint(KedvioTheme.accent)
                        .textSelection(.enabled)
                        if let commits = LearnPreview.commits(rule.reason) {
                            Text(commits == 1 ? "1 commit" : "\(commits) commits")
                                .font(KedvioFont.caption.monospacedDigit()).foregroundStyle(KedvioTheme.inkSecondary)
                                .fixedSize()
                        }
                    }
                }
                Hairline()
                HStack(spacing: KedvioTheme.Space.m) {
                    Text("Nothing is written until you add it.")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                        .help(state.previewed)
                    Spacer(minLength: KedvioTheme.Space.m)
                    Button("Add \(state.selected.count) to \(file)") { state.review(preview) }
                        .buttonStyle(.kedvioPrimary)
                        .disabled(state.selected.isEmpty)
                        .help(state.selected.isEmpty ? "Keep at least one guideline to add it" : "Shows the exact change before writing")
                }
                .padding(.horizontal, KedvioTheme.Metric.cardPadding)
                .padding(.vertical, KedvioTheme.Space.l)
            }
        }
    }

    @ViewBuilder private func warnings(_ preview: LearnPreview) -> some View {
        ForEach(Array((preview.warnings ?? []).enumerated()), id: \.offset) { _, warning in
            Label(warning.message, systemImage: "exclamationmark.triangle")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.warning)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { state.selected.contains(id) },
            set: { keep in if keep { state.selected.insert(id) } else { state.selected.remove(id) } })
    }
}
