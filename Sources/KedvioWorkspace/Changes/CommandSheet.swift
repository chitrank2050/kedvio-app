import SwiftUI

/// A `kedvio` command run from a button: what it does, the exact command, then its output.
/// Used where the CLI has no reviewed plan action; reviewed plans use `ChangeReview` instead.
struct CommandAction: Identifiable {
    let title: String
    let detail: String
    let arguments: [String]
    /// Read-only commands (checks, dry runs) run as soon as the sheet opens; the rest wait for the confirm button.
    var readOnly = false
    var destructive = false
    var confirmTitle = "Run"
    /// Shown after a read-only run to offer the real change, such as repair after its dry run.
    var followUp: (() -> CommandAction)? = nil
    /// Working directory, for commands that act on a repository (learn).
    var directory: String? = nil
    /// How long the run may take; nil picks one from the command (`CommandRunState.timeout(for:)`).
    var timeout: KedvioCLI.Timeout? = nil
    var id: String { arguments.joined(separator: " ") }
}

@MainActor
final class CommandRunState: ObservableObject {
    enum Phase: Equatable {
        /// A write command waits for the person to press the confirm button.
        case awaitingConfirm
        case running
        /// Finished with exit status 0; the trimmed standard output.
        case done(String)
        /// The CLI's own reason it failed.
        case failed(String)
    }

    @Published var phase: Phase
    @Published var action: CommandAction
    /// When the running command started, for the elapsed-seconds line.
    @Published private(set) var started: Date?
    /// A write has run past `escapeAfter`: Close works again and the run carries on.
    @Published private(set) var stillRunning = false
    /// The sheet closed while a write was still running; the caller refreshes when it ends.
    var closedEarly = false

    private let executable: URL?
    private let escapeAfter: TimeInterval

    init(action: CommandAction, executable: URL? = nil, escapeAfter: TimeInterval = 20) {
        self.action = action
        self.executable = executable
        self.escapeAfter = escapeAfter
        phase = Self.initialPhase(for: action)
    }

    /// Read-only commands start running on open; anything that writes waits for its confirm button.
    static func initialPhase(for action: CommandAction) -> Phase {
        action.readOnly ? .running : .awaitingConfirm
    }

    /// The caller's timeout, or: reads 60 s, installs and repository work 180 s, other writes 120 s.
    static func timeout(for action: CommandAction) -> KedvioCLI.Timeout {
        if let timeout = action.timeout { return timeout }
        if action.readOnly { return .slowRead }
        return ["update", "learn"].contains(action.arguments.first ?? "") ? .heavy : .write
    }

    /// The phase a finished run leaves: its output on exit 0 (warnings included), the CLI's own
    /// message on anything else. Nil when the run was cancelled.
    static func phase(after outcome: Result<String, Error>) -> Phase? {
        switch outcome {
        case .success(let output):
            return .done(output.trimmingCharacters(in: .whitespacesAndNewlines))
        case .failure(let error):
            let message = CLIMessage.text(for: error)
            return message.isEmpty ? nil : .failed(message)
        }
    }

    /// Lines in the output, for sizing the sheet and the output well.
    static func lineCount(_ output: String) -> Int {
        output.isEmpty ? 0 : output.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var isRunning: Bool { phase == .running }
    /// Close works for read-only runs (closing cancels them) and for writes after `escapeAfter`.
    var dismissDisabled: Bool { isRunning && !action.readOnly && !stillRunning }

    func run(_ action: CommandAction) async {
        phase = .running
        started = Date()
        stillRunning = false
        let escape = escapeAfter
        let timer = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(escape * 1_000_000_000))
            if self?.phase == .running { self?.stillRunning = true }
        }
        defer {
            timer.cancel()
            started = nil
            stillRunning = false
        }
        let outcome: Result<String, Error>
        do {
            let data = try await KedvioCLI.run(
                action.arguments, in: action.directory,
                timeout: Self.timeout(for: action), executable: executable)
            outcome = .success(String(decoding: data, as: UTF8.self))
        } catch {
            outcome = .failure(error)
        }
        if let next = Self.phase(after: outcome) {
            phase = next
            AccessibilityNotification.Announcement(Self.announcement(next)).post()
        } else {
            phase = Self.initialPhase(for: action) == .running ? .failed("Cancelled.") : .awaitingConfirm
        }
    }

    private static func announcement(_ phase: Phase) -> String {
        if case .failed(let message) = phase { return "Failed. " + message }
        return "Finished"
    }
}

struct CommandSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state: CommandRunState
    let onFinish: () async -> Void

    init(action: CommandAction, onFinish: @escaping () async -> Void = {}) {
        _state = StateObject(wrappedValue: CommandRunState(action: action))
        self.onFinish = onFinish
    }

    private var current: CommandAction { state.action }

    /// Long output gets the large sheet.
    private var size: KedvioTheme.Metric.Sheet {
        if case .done(let output) = state.phase, CommandRunState.lineCount(output) > CommandOutput.largeAfter { return .large }
        return .medium
    }

    var body: some View {
        SheetScaffold(title: current.title, subtitle: current.detail, size: size) {
            VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
                CommandChip(command: KedvioCLI.display(current.arguments))
                Text(
                    current.readOnly
                        ? "Read-only. Nothing is changed."
                        : "Changes your setup when you press \(current.confirmTitle)."
                )
                .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
            }
            Group { phaseContent }
                .kedvioAnimation(.disclosure, value: state.phase)
        } footer: {
            footer
        }
        .interactiveDismissDisabled(state.dismissDisabled)
        .task { if current.readOnly { await state.run(current) } }
    }

    @ViewBuilder private var phaseContent: some View {
        switch state.phase {
        case .awaitingConfirm:
            EmptyView()
        case .running:
            VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
                ProgressView().progressViewStyle(.linear).tint(KedvioTheme.accent)
                    .accessibilityLabel("Running")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(state.started ?? context.date)))
                    Text("Running `\(CoreCatalogue.label(current.arguments))` · \(seconds) s")
                        .font(KedvioFont.caption.monospacedDigit()).foregroundStyle(KedvioTheme.inkSecondary)
                }
                if state.stillRunning {
                    Text("Still running. You can close this sheet; the page refreshes when the command ends.")
                        .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .done(let output):
            CommandOutput(output: output)
        case .failed(let message):
            InlineError(message)
        }
    }

    @ViewBuilder private var footer: some View {
        Button(isFinished ? "Done" : state.stillRunning ? "Close" : "Cancel") { close() }
            .buttonStyle(.kedvioSecondary)
            .keyboardShortcut(.cancelAction)
            .disabled(state.dismissDisabled)
        switch state.phase {
        case .awaitingConfirm:
            confirmButton(current.confirmTitle, destructive: current.destructive) { run(current) }
        case .running where !current.readOnly:
            confirmButton(current.confirmTitle, destructive: current.destructive) {}.disabled(true)
        case .done:
            if let next = current.followUp?() {
                // The real change after its dry run: shown, never run without its own confirm.
                confirmButton(next.confirmTitle, destructive: next.destructive) {
                    state.action = next
                    state.phase = CommandRunState.initialPhase(for: next)
                    if next.readOnly { run(next) }
                }
            }
        default:
            EmptyView()
        }
    }

    private func confirmButton(_ title: String, destructive: Bool, action: @escaping () -> Void) -> some View {
        Group {
            if destructive {
                Button(title, action: action).buttonStyle(.kedvioDanger)
            } else {
                Button(title, action: action).buttonStyle(.kedvioPrimary)
            }
        }
        .keyboardShortcut(.defaultAction)
    }

    /// Writes run outside the sheet's lifetime, so closing after `escapeAfter` leaves them running.
    private func run(_ action: CommandAction) {
        Task {
            await state.run(action)
            if state.closedEarly { await onFinish() }
        }
    }

    private func close() {
        if isFinished {
            Task { await onFinish() }
        } else if state.isRunning {
            state.closedEarly = true
        }
        dismiss()
    }

    private var isFinished: Bool {
        switch state.phase {
        case .done, .failed: true
        default: false
        }
    }
}

/// A finished command's output: a sunken mono well showing up to `visibleLines` lines, then scrolling.
struct CommandOutput: View {
    let output: String
    static let visibleLines = 12
    static let largeAfter = 20

    private var lines: Int { CommandRunState.lineCount(output) }

    private var text: some View {
        Text(output)
            .font(KedvioFont.mono).foregroundStyle(KedvioTheme.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(KedvioTheme.Space.m)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
                Image(systemName: "checkmark").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.signal)
                    .accessibilityHidden(true)
                Text("Finished").font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                Text(lines == 1 ? "1 line" : "\(lines) lines")
                    .font(KedvioFont.footnote.monospacedDigit()).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 0)
                if !output.isEmpty {
                    Button("Copy output") { Pasteboard.copy(output) }.buttonStyle(.kedvioGhostSmall)
                }
            }
            if output.isEmpty {
                Text("The command printed nothing.").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            } else {
                // A hidden copy, cut at `visibleLines` as wrapped, sets the well's height; longer text scrolls inside it.
                Text(output)
                    .font(KedvioFont.mono)
                    .lineLimit(Self.visibleLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hidden()
                    .padding(KedvioTheme.Space.m)
                    .overlay {
                        ViewThatFits(in: .vertical) {
                            text
                            ScrollView { text }.keyboardScrolls()
                        }
                    }
                    .background(
                        KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                            .strokeBorder(ControlEdge(quiet: KedvioTheme.hairline))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Output")
            }
        }
    }
}
