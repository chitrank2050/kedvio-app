import SwiftUI

@MainActor
final class ReviewState: ObservableObject {
    /// Where a review is, derived from the published state so the sheet and tests read one answer.
    enum Stage: Equatable {
        /// `manage plan` is running.
        case loading
        /// The CLI refused to plan the change; its reason.
        case refused(String)
        /// A plan to read and apply.
        case review
        /// The plan expired or went stale before it was applied; one sentence why.
        case expired(String)
        /// `manage apply` is running.
        case applying
        /// The apply ended without a readable result.
        case unconfirmed
        /// The CLI reported how the apply ended.
        case result

        /// Review → Apply → Result, for `SheetSteps`.
        var step: Int {
            switch self {
            case .loading, .refused, .review, .expired: 0
            case .applying: 1
            case .unconfirmed, .result: 2
            }
        }
    }

    @Published private(set) var preview: ChangePreview?
    @Published private(set) var previewIssue: String?
    @Published private(set) var applying = false
    @Published var confirming = false
    @Published private(set) var result: ChangePreview.Result?
    @Published private(set) var unconfirmed = false
    @Published private(set) var needsReview = false
    /// Why the sheet needs another review or could not confirm a result, in words.
    @Published private(set) var message: String?
    /// The CLI's own words when an apply could not be confirmed; nil when it said nothing.
    @Published private(set) var detail: String?
    /// An apply has run past `escapeAfter`: the sheet may close and the page's next refresh shows the result.
    @Published private(set) var stillApplying = false
    /// When the running apply started, for the elapsed-seconds line.
    @Published private(set) var applyStarted: Date?
    /// "Check again" is reading the operation record.
    @Published private(set) var checking = false
    /// The change being reviewed, kept by onboarding's review screen between load and apply.
    var request: ReviewRequest?

    private let executable: URL?
    private let applyTimeout: KedvioCLI.Timeout
    private let escapeAfter: TimeInterval
    /// The plan last sent to `manage apply`, so "Check again" can read its operation record.
    private var applied: ChangePreview?

    init(executable: URL? = nil, applyTimeout: KedvioCLI.Timeout = .write, escapeAfter: TimeInterval = 20) {
        self.executable = executable
        self.applyTimeout = applyTimeout
        self.escapeAfter = escapeAfter
    }

    /// Close and Esc work except during the first `escapeAfter` seconds of an apply.
    var dismissDisabled: Bool { applying && !stillApplying }

    var stage: Stage {
        if result != nil { return .result }
        if unconfirmed { return .unconfirmed }
        if applying { return .applying }
        if needsReview { return .expired(message ?? ChangePreview.expiredMessage) }
        if preview != nil { return .review }
        if let previewIssue { return .refused(previewIssue) }
        return .loading
    }

    func load(_ change: ReviewRequest) async {
        confirming = false
        preview = nil
        previewIssue = nil
        needsReview = false
        message = nil
        do {
            preview = try await ChangePreview.load(for: change, executable: executable)
        } catch {
            let text = CLIMessage.text(for: error)
            previewIssue = text.isEmpty ? nil : text
        }
    }

    func apply(_ preview: ChangePreview) async {
        guard !applying, result == nil else { return }
        guard Date() < preview.expiresAt else {
            self.preview = nil
            needsReview = true
            message = ChangePreview.expiredMessage
            return
        }
        applied = preview
        message = nil
        applying = true
        stillApplying = false
        applyStarted = Date()
        let escape = escapeAfter
        let timer = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(escape * 1_000_000_000))
            if self?.applying == true { self?.stillApplying = true }
        }
        defer {
            timer.cancel()
            applying = false
            stillApplying = false
            applyStarted = nil
        }
        do {
            result = try await preview.apply(timeout: applyTimeout)
        } catch ChangePreview.ApplyFailure.stale {
            self.preview = nil
            needsReview = true
            message = ChangePreview.staleMessage
        } catch {
            unconfirmed = true
            let reason = CLIMessage.text(for: error)
            detail = reason.isEmpty ? nil : reason
            message = ChangePreview.unconfirmedMessage + (reason.isEmpty ? "" : " " + reason)
        }
        Self.announce(stage: stage, result: result)
    }

    /// Applies the plan on screen. One that expired or went stale is prepared again and left for
    /// another look, so a plan nobody has seen is never applied.
    func applyReviewed() async {
        guard let request, let preview else { return }
        await apply(preview)
        guard needsReview else { return }
        let reason = message
        await load(request)
        if self.preview != nil { message = reason }
    }

    /// Reads the operation record of an unconfirmed apply again (`manage operation --id`).
    func checkAgain() async {
        guard unconfirmed, !checking, let applied else { return }
        checking = true
        defer { checking = false }
        do {
            result = try await applied.operation()
            unconfirmed = false
            detail = nil
            message = nil
        } catch {
            let reason = CLIMessage.text(for: error)
            if !reason.isEmpty { detail = reason }
        }
        Self.announce(stage: stage, result: result)
    }

    /// VoiceOver hears how an apply ended without moving focus.
    private static func announce(stage: Stage, result: ChangePreview.Result?) {
        let words: String
        switch stage {
        case .result: words = ReviewOutcome.title(for: result?.status ?? "")
        case .unconfirmed: words = "Kedvio couldn't confirm the result"
        case .expired(let message): words = message
        default: return
        }
        AccessibilityNotification.Announcement(words).post()
    }
}

/// The one path for every write: review the plan, apply it, then read the result.
struct ChangeReview: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state = ReviewState()
    let change: ReviewRequest
    let sample: Bool
    var size: KedvioTheme.Metric.Sheet = .medium
    /// The most room the presenter offers the sheet, from callers that predate `window`. Prefer `window`.
    var width: CGFloat? = nil
    /// The width of the presenting window; the scaffold keeps its margin from the window's edges.
    var window: CGFloat? = nil
    var editLimits: (() -> Void)? = nil
    let refresh: () async -> Void

    private var scaffoldWindow: CGFloat? {
        window ?? width.map { $0 + KedvioTheme.Metric.Sheet.windowMargin }
    }

    private var stage: ReviewState.Stage { sample ? .review : state.stage }

    private var step: Int {
        if stage.step == 2 { return 2 }
        if editLimits != nil || stage == .applying { return 1 }
        return stage == .review && state.confirming ? 1 : 0
    }

    var body: some View {
        SheetScaffold(
            title: change.title, subtitle: change.subject, size: size, window: scaffoldWindow,
            reviewViewport: true, reviewStep: step,
            stepTitles: editLimits == nil ? ["Review", "Confirm", "Result"] : PruneSheetSteps.titles
        ) {
            content
        } footer: {
            footer
        }
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .interactiveDismissDisabled(state.dismissDisabled)
        .task { if !sample { await state.load(change) } }
    }

    // MARK: Body

    @ViewBuilder private var content: some View {
        if sample, case .tool(let request) = change {
            let name = request.entry.tool.name
            let scope = request.scope
            let text =
                switch request.action {
                case .install: "Add the \(name) registration to \(scope)."
                case .remove: "Remove the \(name) registration from \(scope)."
                case .repair: "Rewrite the \(name) registration in \(scope)."
                case .update: "Update \(name) to the catalogue version for \(scope)."
                case .rollback: "Restore the previous \(name) version for \(scope)."
                }
            let groups = ChangePreview.groups([
                .init(
                    change: text, path: nil,
                    network: request.action == .install || request.action == .update)
            ])
            summaryLine(groups, expiresAt: nil)
            EffectList(groups: groups)
            Text("Sample preview. Nothing is planned or changed.")
                .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
        } else {
            switch stage {
            case .loading:
                Text("Preparing preview…")
                    .font(KedvioFont.body)
                    .foregroundStyle(KedvioTheme.inkSecondary)
            case .refused(let issue):
                InlineError(issue)
                Text("Nothing was changed.").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            case .review:
                if let preview = state.preview {
                    let groups = ChangePreview.groups(preview.effects)
                    if state.confirming {
                        Text("Apply these changes?").font(KedvioFont.cardTitle)
                    }
                    executableLine
                    summaryLine(groups, expiresAt: preview.expiresAt)
                    planned(groups)
                }
            case .expired(let message):
                Notice(
                    symbol: "exclamationmark.triangle", tint: KedvioTheme.warning, title: message,
                    detail: "Nothing was changed.")
            case .applying:
                applyingLine
                if let preview = state.preview { planned(ChangePreview.groups(preview.effects)) }
            case .unconfirmed:
                Notice(
                    symbol: "exclamationmark.triangle", tint: KedvioTheme.warning,
                    title: "Kedvio couldn't confirm the result",
                    detail: "Check the operation record again, or the refreshed configuration before retrying.")
                if let detail = state.detail { InlineError(detail) }
            case .result:
                if let result = state.result { ReviewOutcome(result: result) }
            }
        }
    }

    /// The plan's effects. When the change adds text to a file, the text itself stands in for the
    /// CLI's sentence about that file, which names the lines only by their ids.
    @ViewBuilder private func planned(_ groups: [ChangePreview.EffectGroup]) -> some View {
        if let added = change.addedLines {
            AddedLines(lines: added.lines, path: added.path)
            // The CLI may name the same file through a link's target.
            let real = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
            let rest = groups.filter { $0.paths.map(real) != [real(added.path)] }
            if !rest.isEmpty { EffectList(groups: rest) }
        } else {
            EffectList(groups: groups)
        }
    }

    /// The selected client executable for tools that need one: the plan writes beside it.
    @ViewBuilder private var executableLine: some View {
        if let executable = change.clientExecutable {
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
                Text("Client").font(KedvioFont.eyebrow).foregroundStyle(KedvioTheme.inkTertiary)
                Text(executable.path.replacingOccurrences(of: Home.path, with: "~"))
                    .font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(executable.path)
            }
        }
    }

    /// "3 changes across 12 paths" with how long the plan stays valid, trailing.
    private func summaryLine(_ groups: [ChangePreview.EffectGroup], expiresAt: Date?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
            Text(ChangePreview.summary(groups))
                .font(KedvioFont.footnote.monospacedDigit()).foregroundStyle(KedvioTheme.inkTertiary)
            Spacer(minLength: 0)
            if let expiresAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(expiresAt.timeIntervalSince(context.date)))
                    Text(remaining > 0 ? "Valid for \(remaining / 60):\(String(format: "%02d", remaining % 60))" : "Expired")
                        .font(KedvioFont.footnote.monospacedDigit())
                        .foregroundStyle(remaining > 0 ? KedvioTheme.inkTertiary : KedvioTheme.warning)
                }
            }
        }
    }

    /// Elapsed time gives feedback without continuous motion.
    private var applyingLine: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(state.applyStarted ?? context.date)))
                Text("Applying \(ChangePreview.summary(ChangePreview.groups(state.preview?.effects ?? []))) · \(seconds) s")
                    .font(KedvioFont.caption.monospacedDigit()).foregroundStyle(KedvioTheme.inkSecondary)
            }
            if state.stillApplying {
                Text("Still applying. You can close this sheet; the page shows the result after its next refresh.")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Backups are written first and every write is verified.")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
            }
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        if sample {
            Button("Close") { dismiss() }.buttonStyle(.kedvioSecondary).keyboardShortcut(.cancelAction)
        } else {
            switch stage {
            case .result:
                Button("Done") { dismiss() }
                    .buttonStyle(.kedvioPrimary)
                    .keyboardShortcut(.defaultAction)
                    .background {
                        Button("Close") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
                    }
            case .unconfirmed:
                closeButton("Close")
                Button(state.checking ? "Checking…" : "Check again") { Task { await state.checkAgain() } }
                    .buttonStyle(.kedvioPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.checking)
            case .refused:
                closeButton("Close")
                reviewAgainButton
            case .expired:
                closeButton("Cancel")
                reviewAgainButton
            case .loading:
                closeButton("Cancel")
                Button("Preparing…") {}.buttonStyle(.kedvioPrimary).disabled(true)
            case .applying:
                if state.stillApplying { closeButton("Close") }
                Button("Applying…") {}.buttonStyle(.kedvioPrimary).disabled(true)
            case .review:
                if let editLimits {
                    Button("Back", action: editLimits).buttonStyle(.kedvioGhost)
                } else if state.confirming {
                    Button("Back") { state.confirming = false }.buttonStyle(.kedvioGhost)
                }
                closeButton("Cancel")
                if let preview = state.preview {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if !state.applying && context.date >= preview.expiresAt {
                            reviewAgainButton
                        } else if editLimits == nil && !state.confirming {
                            Button("Continue") { state.confirming = true }
                                .buttonStyle(.kedvioPrimary)
                                .keyboardShortcut(.defaultAction)
                        } else {
                            commitButton(disabled: false) {
                                guard !state.applying else { return }
                                Task {
                                    await state.apply(preview)
                                    // Runs even when the sheet was closed during a long apply.
                                    await refresh()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func closeButton(_ title: String) -> some View {
        Button(title) { if !state.dismissDisabled { dismiss() } }
            .buttonStyle(.kedvioSecondary)
            .keyboardShortcut(.cancelAction)
            .disabled(stage == .applying && state.dismissDisabled)
    }

    private var reviewAgainButton: some View {
        Button("Review again") { Task { await state.load(change) } }
            .buttonStyle(.kedvioPrimary)
            .keyboardShortcut(.defaultAction)
    }

    /// The committing action: danger for changes that take something away.
    @ViewBuilder private func commitButton(disabled: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(change.confirmTitle, action: action)
            .keyboardShortcut(.defaultAction)
            .disabled(disabled)
        if change.destructive {
            button.buttonStyle(.kedvioDanger)
        } else {
            button.buttonStyle(.kedvioPrimary)
        }
    }
}

/// Text a change adds to a file, exactly as it will be written.
private struct AddedLines: View {
    let lines: [String]
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                Text("Added to Kedvio's section of the file. Everything outside it stays as it is.")
                    .font(KedvioFont.body).foregroundStyle(KedvioTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(path.replacingOccurrences(of: Home.path, with: "~"))
                    .font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkTertiary)
                    .lineLimit(1).truncationMode(.middle).help(path)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
                    Text("+").foregroundStyle(KedvioTheme.signal).accessibilityHidden(true)
                    Text(verbatim: line).foregroundStyle(KedvioTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(KedvioFont.mono)
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, KedvioTheme.Space.xl)
        .padding(.vertical, KedvioTheme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lines to add")
    }
}

/// The planned changes: one row per change sentence with every path it writes, in a flush card.
private struct EffectList: View {
    let groups: [ChangePreview.EffectGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 { Hairline().padding(.leading, KedvioTheme.Space.xl) }
                EffectRow(group: group)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Planned changes")
    }
}

private struct EffectRow: View {
    let group: ChangePreview.EffectGroup

    /// Downloads, file writes, or a change with no file of its own.
    private var symbol: String {
        group.network ? "arrow.down.circle" : group.paths.isEmpty ? "gearshape" : "doc"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
            Image(systemName: symbol).font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkTertiary)
                .frame(width: KedvioTheme.Space.xl)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
                    Text(group.change).font(KedvioFont.body).foregroundStyle(KedvioTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if group.network { TagChip("Network").help("Downloads from the network") }
                }
                ForEach(group.paths, id: \.self) { path in
                    Text(path.replacingOccurrences(of: Home.path, with: "~"))
                        .font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkTertiary)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(path)
                }
            }
        }
        .padding(.horizontal, KedvioTheme.Space.xl)
        .padding(.vertical, KedvioTheme.Space.l)
        .frame(minHeight: KedvioTheme.Metric.rowTall)
        .accessibilityElement(children: .combine)
    }
}

/// A one-sentence state inside a sheet: glyph and title on one baseline, a quieter line under it.
private struct Notice: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
                Image(systemName: symbol).font(KedvioFont.glyph).foregroundStyle(tint).accessibilityHidden(true)
                Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What a reviewed change did: the outcome in words, then the steps it committed, each checked.
struct ReviewOutcome: View {
    let result: ChangePreview.Result

    static func title(for status: String) -> String {
        switch status {
        case "completed": "Change applied"
        case "partial": "Partly applied"
        case "failed": "Not applied"
        case "cancelled": "Cancelled"
        default: words(status)
        }
    }

    private var symbol: (name: String, tint: Color) {
        switch result.status {
        case "completed": ("checkmark", KedvioTheme.signal)
        case "partial": ("exclamationmark.triangle", KedvioTheme.warning)
        case "failed": ("xmark.octagon", KedvioTheme.danger)
        default: ("circle", KedvioTheme.inkTertiary)
        }
    }

    var body: some View {
        Notice(
            symbol: symbol.name, tint: symbol.tint, title: Self.title(for: result.status),
            detail: result.message
                ?? (result.committed.isEmpty
                    ? "Nothing needed to change."
                    : "Every step was checked after it was written."))
        if !result.committed.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(result.committed.indices, id: \.self) { index in
                    if index > 0 { Hairline().padding(.leading, KedvioTheme.Space.xl) }
                    HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
                        Image(systemName: "checkmark").font(KedvioFont.glyph)
                            .foregroundStyle(KedvioTheme.signal)
                            .frame(width: KedvioTheme.Space.xl)
                            .accessibilityHidden(true)
                        Text(Self.words(result.committed[index]))
                            .font(KedvioFont.body).foregroundStyle(KedvioTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, KedvioTheme.Space.xl)
                    .padding(.vertical, KedvioTheme.Space.m)
                    .frame(minHeight: KedvioTheme.Metric.row)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Done: " + Self.words(result.committed[index]))
                }
            }
            .modifier(SurfaceCard())
        }
    }

    /// The CLI reports steps as ids ("selected_optimizer_configuration"); show them as words.
    static func words(_ id: String) -> String {
        let spaced = id.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}
