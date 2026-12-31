import SwiftUI

/// `pack … --explain`: the files a pack would hold, without their content.
struct PackSelection: Decodable {
    struct File: Decodable, Identifiable {
        let path: String
        let contentBytes: Int
        let estimatedContentTokens: Int
        let mode: String
        var id: String { path }
    }
    struct Omissions: Decodable {
        let counts: [String: Int]
        let total: Int
    }
    let estimatedBundleTokens: Int
    let maxTokens: Int
    let files: [File]
    let omissions: Omissions

    /// The folder every path starts with, ending in `/`, or "" when they differ.
    static func sharedFolder(_ paths: [String]) -> String {
        guard paths.count > 1, var prefix = paths.first else { return "" }
        for path in paths.dropFirst() { while !path.hasPrefix(prefix) { prefix.removeLast() } }
        guard let slash = prefix.lastIndex(of: "/") else { return "" }
        return String(prefix[...slash])
    }

    var share: Double { Double(estimatedBundleTokens) / Double(max(maxTokens, 1)) }
}

@MainActor
final class PackState: ContextRun<PackSelection> {
    /// The CLI stops counting once a selection passes the budget: what it said it reached.
    struct OverBudget: Equatable {
        let estimated: Int
        let limit: Int
    }

    @Published var workspace = ContextWorkspace.initial { didSet { if workspace != oldValue { forget() } } }
    @Published var include = ""
    @Published var exclude = ""
    @Published var changedSince = ""
    @Published var maxTokens = "40000" {
        didSet {
            let clean = digits(maxTokens)
            if clean != maxTokens { maxTokens = clean }
        }
    }
    @Published var redact = true
    @Published var notice: ContextNotice?
    /// Set when the last preview failed because the selection is over budget.
    @Published var overBudget: OverBudget?
    /// The settings the selection on screen was read with. Copy and Save use these, never fields
    /// edited since, so turning redaction off after a preview can't export unseen secrets.
    @Published private(set) var previewed: [String] = []
    /// The CLI to run; nil finds the installed one.
    var executable: URL?
    /// Tests replace this, so they never touch the person's clipboard.
    var putOnClipboard: @MainActor (String) -> Void = { Pasteboard.copy($0) }
    private var actionTask: Task<Void, Never>?

    var canRun: Bool { !workspace.trimmed.isEmpty && (Int(maxTokens) ?? 0) > 0 }

    /// `pack <folder> --max-tokens N [--include p]… [--exclude p]… [--changed-since ref] [--no-redact]`.
    /// Patterns are comma-separated in the fields; each becomes its own flag.
    nonisolated static func arguments(
        workspace: String, include: String, exclude: String, changedSince: String,
        maxTokens: String, redact: Bool
    ) -> [String] {
        var args = ["pack", workspace, "--max-tokens", maxTokens]
        for pattern in patterns(include) { args += ["--include", pattern] }
        for pattern in patterns(exclude) { args += ["--exclude", pattern] }
        let since = changedSince.trimmed
        if !since.isEmpty { args += ["--changed-since", since] }
        if !redact { args.append("--no-redact") }
        return args
    }

    nonisolated static func patterns(_ field: String) -> [String] {
        field.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Reads "Token budget exceeded: estimated 1556302 tokens exceeds maximum limit of 40000".
    nonisolated static func overBudget(in message: String) -> OverBudget? {
        guard message.localizedCaseInsensitiveContains("budget exceeded") else { return nil }
        let numbers = message.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count >= 2 else { return nil }
        return OverBudget(estimated: numbers[numbers.count - 2], limit: numbers[numbers.count - 1])
    }

    /// An include pattern for the source folder this workspace really has. Read from the listing, so
    /// the case is the folder's own: patterns are case-sensitive even where the disk isn't.
    nonisolated static func sourcePattern(in workspace: String) -> String? {
        let path = (workspace.trimmed as NSString).expandingTildeInPath
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
        return ["src", "Sources", "lib", "app"].first(where: names.contains).map { $0 + "/**" }
    }

    /// A budget with room above the CLI's "at least" estimate, rounded up to 10K.
    nonisolated static func raisedBudget(for estimated: Int) -> Int {
        (estimated * 5 / 4 + 9_999) / 10_000 * 10_000
    }

    var arguments: [String] {
        // The CLI gets no shell, so `~` must be expanded here.
        Self.arguments(
            workspace: (workspace.trimmed as NSString).expandingTildeInPath, include: include, exclude: exclude, changedSince: changedSince,
            maxTokens: maxTokens, redact: redact)
    }

    func preview() {
        guard canRun else { return }
        actionTask?.cancel()
        notice = nil
        overBudget = nil
        guard let folder = ContextPath.folder(workspace) else {
            load = .failed(ContextPath.missing(workspace))
            return
        }
        ContextWorkspace.remember(folder)
        let args = arguments
        launch { [weak self, executable] in
            do {
                let selection = try await KedvioCLI.decode(
                    PackSelection.self, args + ["--explain"], timeout: .heavy, executable: executable)
                try Task.checkCancellation()
                self?.previewed = args
                return selection
            } catch let error as CLIError {
                self?.overBudget = Self.overBudget(in: error.message)
                throw error
            }
        }
    }

    func copy() {
        let args = previewed
        perform("Copying the pack") { [executable, putOnClipboard] in
            // `run`, not `text`: a failed pack must not land on the clipboard as if it worked.
            let text = String(decoding: try await KedvioCLI.run(args, timeout: .heavy, executable: executable), as: UTF8.self)
            putOnClipboard(text)
            return "Copied ≈\(KedvioFormat.compact((text.utf8.count + 3) / 4)) tokens to the clipboard"
        }
    }

    func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "kedvio-pack.xml"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(to: url)
    }

    func save(to url: URL) {
        let args = previewed + ["--output", url.path]
        perform("Saving the pack") { [executable] in
            _ = try await KedvioCLI.run(args, timeout: .heavy, executable: executable)
            return "Saved to \(ContextPath.display(url.path))"
        }
    }

    private func perform(_ working: String, _ work: @escaping @MainActor @Sendable () async throws -> String) {
        actionTask?.cancel()
        notice = .working(working)
        actionTask = Task { [weak self] in
            do {
                let done = try await work()
                guard !Task.isCancelled else { return }
                self?.notice = .done(done)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.notice = .failed(CLIMessage.text(for: error))
            }
        }
    }

    override func cancel() {
        actionTask?.cancel()
        if notice?.isWorking == true { notice = nil }
        super.cancel()
    }
}

/// Pack: bundle workspace text with redaction and an estimated token budget.
struct PackView: View {
    static let title = "Pack"
    @ObservedObject var state: PackState
    private let fileLimit = 40

    var body: some View {
        KedvioPage(
            title: "Context pack",
            subtitle: ContextPath.subtitle("Choose files and see their tokens before exporting", in: state.workspace, from: true),
            inlineAction: AnyView(
                ContextToolRunButton(
                    title: state.load.value == nil ? "Preview selection" : "Preview again", busy: state.load.isLoading,
                    disabled: !state.canRun, symbol: "shippingbox",
                    prominent: state.load.value == nil
                ) { state.preview() }
            )
        ) {
            EmptyView()
        } content: {
            // One column, like Outline: settings, then the selection. The whole page scrolls.
            settings
            results
        } footer: {
            Label("Same in Terminal", systemImage: "terminal").foregroundStyle(KedvioTheme.inkTertiary)
            CommandChip(
                command: KedvioCLI.display(
                    PackState.arguments(
                        workspace: ContextPath.footer(state.workspace), include: state.include, exclude: state.exclude,
                        changedSince: state.changedSince, maxTokens: state.maxTokens, redact: state.redact)))
            Spacer()
            FooterNote("Preview is read-only; Save writes only the file you choose")
        }
    }

    private var settings: some View {
        KedvioCard(nil, padding: 12) {
            VStack(alignment: .leading, spacing: 12) {
                ContextWorkspacePicker(path: $state.workspace)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 8) {
                        patternFields
                        limitFields
                    }
                    .frame(minWidth: 640)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .bottom, spacing: 8) { patternFields }
                        HStack(alignment: .bottom, spacing: 8) {
                            limitFields
                            Spacer(minLength: 0)
                        }
                    }
                }
                Rectangle().fill(KedvioTheme.hairline).frame(height: 1)
                    .padding(.horizontal, -12)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Redact secrets").font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                        Text("Mask keys, tokens and .env values").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                    Toggle("Redact secrets", isOn: $state.redact)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(KedvioTheme.accent)
                }
            }
        }
    }

    @ViewBuilder private var patternFields: some View {
        LabeledField(label: "Include", text: $state.include, prompt: "src/**, *.md", mono: true)
        LabeledField(label: "Exclude", text: $state.exclude, prompt: "target/**", mono: true)
    }

    @ViewBuilder private var limitFields: some View {
        LabeledField(label: "Changed since", text: $state.changedSince, prompt: "main", width: 140, mono: true)
        LabeledField(label: "Max tokens", text: $state.maxTokens, prompt: "40000", width: ContextMetric.fieldS)
    }

    @ViewBuilder private var results: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            switch state.load {
            case .idle:
                ContextPlaceholder(
                    title: "Nothing selected yet",
                    detail:
                        "Takes the files your include and exclude patterns match and estimates the tokens of each file and the bundle. Secrets are masked when Redact secrets is on. Copy or save only after you've seen it.",
                    action: state.workspace.trimmed.isEmpty ? "Choose folder" : nil,
                    perform: { choosePath(into: $state.workspace) },
                    footnote: state.workspace.trimmed.isEmpty
                        ? "Or paste a path in the Workspace field above"
                        : state.canRun ? "Press ⌘↩ or Preview selection above" : "Set a token budget above to start")
            case .loading:
                ContextToolProgress(label: "Selecting files…", cancel: state.cancel)
            case .failed(let message):
                if let over = state.overBudget {
                    overBudgetCard(over)
                } else {
                    ContextPlaceholder(
                        title: "Couldn't preview the pack", detail: message,
                        action: "Choose folder", perform: { choosePath(into: $state.workspace) })
                }
            case .loaded(let selection):
                budgetCard(selection)
                if selection.files.isEmpty {
                    ContextResultMessage(message: "No files matched the selection", symbol: "shippingbox", empty: true)
                } else {
                    filesCard(selection)
                }
            }
        }
    }

    private func overBudgetCard(_ over: PackState.OverBudget) -> some View {
        let covered = Double(over.limit) / Double(max(over.estimated, 1))
        return KedvioCard("Token budget") {
            StatusPill(.warn, "Over budget")
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text("At least \(KedvioFormat.compact(over.estimated)) of \(KedvioFormat.compact(over.limit)) tokens")
                    .font(KedvioFont.metric)
                ContextBudgetBar(value: covered, tint: KedvioTheme.warning)
                Text(
                    "The budget covers at most \(covered.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))) of this selection"
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                Text(
                    "Kedvio stops counting once a selection passes the budget, so the full size may be larger. Narrow it with Include, set Changed since to a branch, or raise Max tokens."
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    let raised = PackState.raisedBudget(for: over.estimated)
                    Button("Raise to \(KedvioFormat.compact(raised)) tokens") {
                        state.maxTokens = String(raised)
                        state.preview()
                    }
                    .buttonStyle(.kedvioSecondarySmall)
                    if state.include.isEmpty, let source = PackState.sourcePattern(in: state.workspace) {
                        Button("Try \(source) only") {
                            state.include = source
                            state.preview()
                        }
                        .buttonStyle(.kedvioGhostSmall)
                    }
                }
            }
        }
    }

    private func budgetCard(_ selection: PackSelection) -> some View {
        let share = Double(selection.estimatedBundleTokens) / Double(max(selection.maxTokens, 1))
        let over = share > 1
        // Only files the budget dropped; most omissions just don't match the patterns.
        let left = selection.omissions.counts.filter { $0.key.contains("budget") }.values.reduce(0, +)
        // The budget leads the result; saving it is the page's one filled button.
        return KedvioCard("Token budget") {
            HStack(spacing: 8) {
                Button {
                    state.copy()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.kedvioSecondarySmall)
                Button("Save pack") { state.save() }.buttonStyle(.kedvioPrimary).controlSize(.small)
            }
            .disabled(state.notice?.isWorking == true)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(KedvioFormat.compact(selection.estimatedBundleTokens))
                        .font(KedvioFont.metric).monospacedDigit().foregroundStyle(over ? KedvioTheme.warning : KedvioTheme.ink)
                    Text(
                        "of \(KedvioFormat.compact(selection.maxTokens)) tokens · \(selection.files.count.usFormatted()) \(selection.files.count == 1 ? "file" : "files")"
                            + (state.previewed.contains("--no-redact") ? "" : " · secrets masked")
                    )
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                }
                ContextBudgetBar(value: share, tint: over ? KedvioTheme.warning : KedvioTheme.dataMid)
                if left > 0 {
                    Text("\(left.usFormatted()) \(left == 1 ? "file" : "files") left out to stay under budget")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                }
                if state.previewed != state.arguments {
                    Text("Settings changed since this preview. Preview again to use them.")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.warning)
                }
                noticeView
            }
        }
    }

    private func filesCard(_ selection: PackSelection) -> some View {
        let total = selection.files.count
        let truncated = total > fileLimit
        let folder = PackSelection.sharedFolder(selection.files.map(\.path))
        return KedvioCard("Included files", flush: true) {
            Text(
                (truncated ? "\(fileLimit) of \(total.usFormatted())" : "\(total.usFormatted()) \(total == 1 ? "file" : "files")")
                    + (folder.isEmpty ? "" : " in \(folder)"))
        } content: {
            LazyVStack(spacing: 0) {
                ForEach(Array(selection.files.prefix(fileLimit).enumerated()), id: \.element.id) { index, file in
                    CardRow(first: index == 0) {
                        Text(file.path.dropFirst(folder.count)).help(file.path).font(KedvioFont.mono).lineLimit(1).truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if file.mode != "full" { Text(file.mode).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary) }
                        ShareBar(
                            value: Double(file.estimatedContentTokens)
                                / Double(max(selection.files.map(\.estimatedContentTokens).max() ?? 1, 1)), height: 4
                        )
                        .frame(width: ContextMetric.rankBar)
                        Text(KedvioFormat.compact(file.estimatedContentTokens) + " tokens").font(KedvioFont.body.monospacedDigit())
                            .foregroundStyle(KedvioTheme.inkSecondary)
                    }
                }
                if truncated {
                    let more = total - fileLimit
                    CardRow {
                        Text("+\(more.usFormatted()) more \(more == 1 ? "file" : "files") in the pack")
                            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var noticeView: some View {
        switch state.notice {
        case .working(let text):
            HStack(spacing: KedvioTheme.Space.s) {
                ProgressView().controlSize(.mini)
                Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary).lineLimit(1)
            }
        case .done(let text):
            Label(text, systemImage: "checkmark")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
        case .failed(let message):
            InlineError(message)
        case nil:
            EmptyView()
        }
    }

}
