import AppKit
import SwiftUI

/// First-run onboarding.
///
/// Three screens: a welcome that shows what Kedvio does, a setup screen to choose agents, and a
/// review screen that shows each chosen change, one at a time, before it is made. Every change goes
/// through the same reviewed plans as the rest of the app; onboarding writes nothing itself apart
/// from installing the CLI when asked.
struct OnboardingView: View {
    @ObservedObject var setup: SetupState
    @ObservedObject var workspace: WorkspaceState
    /// Leaves onboarding for the workspace, on the given page.
    let finish: (WorkspaceSection) -> Void

    @StateObject private var model = OnboardingModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size = CGSize(width: 740, height: 500)
    /// The column every screen shares: the widest sheet, so onboarding reads as the app's own sheets.
    static let column = KedvioTheme.Metric.Sheet.large.rawValue

    var body: some View {
        VStack(spacing: 0) {
            HeaderDragSurface().frame(height: KedvioTheme.Metric.control)
            // Each screen carries its own buttons; there is no shared footer.
            page
        }
        .background(KedvioTheme.surface.ignoresSafeArea())
        // The height comes from the window, which `OnboardingWindowShape` sets to `size`.
        .frame(width: Self.size.width)
        .frame(maxHeight: .infinity)
        .task {
            await setup.refresh()
            model.resume(cliInstalled: setup.cli != nil)
            if setup.cli != nil {
                await workspace.refresh()
            }
            await model.readClients()
        }
    }

    // MARK: Page

    @ViewBuilder private var page: some View {
        switch model.page {
        case .welcome:
            WelcomePage(model: model) { model.show(.setup) }
                .modifier(PageEntrance(reduceMotion: reduceMotion))
                .id(model.page)
        case .setup:
            SetupPage(
                model: model, setup: setup, workspace: workspace,
                installed: { await afterInstall() },
                back: model.startedSetUp ? nil : { model.show(.welcome) },
                leave: leave
            )
            // A new identity per screen: the old one goes at once, the new one plays its entrance.
            .modifier(PageEntrance(reduceMotion: reduceMotion))
            .id(model.page)
        case .review:
            if let step = model.currentStep {
                ReviewPage(model: model, setup: setup, step: step)
                    .modifier(PageEntrance(reduceMotion: reduceMotion))
                    .id(model.reviewIndex)
            }
        }
    }

    /// The one way out: the workspace on Overview, where the first savings will show.
    private func leave() {
        if model.anyClientOn { setup.agentTurnedOn() }
        model.reset()
        finish(.activity)
    }

    /// Everything the rows read comes through the CLI, so read it once it is there.
    private func afterInstall() async {
        guard setup.cli != nil else { return }
        await workspace.refresh()
        await model.readClients()
    }
}

// MARK: - Model

@MainActor
final class OnboardingModel: ObservableObject {
    enum Page: Int { case welcome, setup, review }

    @Published private(set) var page: Page = .welcome
    @Published private(set) var integrations: ClientIntegrations?
    /// Why the clients couldn't be read, in the CLI's words, so the page can say so and offer a retry.
    @Published private(set) var clientsIssue: String?
    @Published private(set) var readingClients = false
    @Published private(set) var present: [Client: Bool] = [:]
    /// Whether the welcome example has folded on its own once; Back doesn't replay it.
    var demoPlayed = false
    /// The CLI was there before onboarding opened, so the welcome is skipped and there's no Back.
    private(set) var startedSetUp = false

    /// The screen reached last, kept so closing the window mid-way comes back to it.
    static let pageKey = "onboarding.page"
    private let defaults: UserDefaults
    private let locateCLI: () throws -> URL

    init(defaults: UserDefaults = .standard, locateCLI: @escaping () throws -> URL = { try CoreCatalogue.resolveExecutable() }) {
        self.defaults = defaults
        self.locateCLI = locateCLI
    }

    /// Someone who already has the CLI goes straight to the checklist; everyone else comes back
    /// to the screen they left. The checklist reads its own state, so it is never a dead end.
    func resume(cliInstalled: Bool) {
        startedSetUp = cliInstalled
        if cliInstalled {
            page = .setup
        } else {
            // Reviews aren't kept across launches, so a window closed mid-review reopens on setup.
            let saved = Page(rawValue: defaults.integer(forKey: Self.pageKey)) ?? .welcome
            page = saved == .review ? .setup : saved
        }
    }

    /// Moves to `next`. Review is reached only through `start`, with changes queued from setup.
    func show(_ next: Page) {
        guard next != .review || !reviewSteps.isEmpty else { return }
        page = next
        defaults.set(page.rawValue, forKey: Self.pageKey)
    }

    func reset() {
        defaults.removeObject(forKey: Self.pageKey)
        page = .welcome
        demoPlayed = false
    }

    // MARK: Clients

    /// Clients in the app's order, found on this Mac first.
    var found: [Client] { Client.allCases.filter { present[$0] == true } }
    var missing: [Client] { Client.allCases.filter { present[$0] == false } }

    func registration(for client: Client) -> ClientIntegrations.Registration? {
        integrations?.integrations.first { $0.client == client.coreID && $0.mechanism != "scoped_mcp" }
    }

    func isOn(_ client: Client) -> Bool { registration(for: client)?.status == "configured" }
    var anyClientOn: Bool { found.contains(where: isOn) }
    var clientsOn: [Client] { found.filter(isOn) }

    // MARK: Selection

    /// The agents chosen to turn on. Every agent found on this Mac starts chosen.
    @Published var selected: Set<Client> = []
    /// Whether to also turn on the savings record. On by default; it still goes through review.
    @Published var includeSavings = true
    private var preselected = false
    /// The agents chosen that are on this Mac; Continue needs at least one.
    var chosen: Set<Client> { selected.intersection(found) }

    enum Step: Hashable {
        case agent(Client)
        case savings
    }

    /// The changes to review on the third screen, one at a time, and which one is showing.
    @Published private(set) var reviewSteps: [Step] = []
    @Published private(set) var reviewIndex = 0
    var currentStep: Step? { reviewSteps.indices.contains(reviewIndex) ? reviewSteps[reviewIndex] : nil }
    var running: Bool { page == .review }

    func toggle(_ client: Client) {
        if selected.contains(client) { selected.remove(client) } else { selected.insert(client) }
    }

    /// The reviewed change behind a step, or nil when there is nothing left to change.
    func request(for step: Step, recordingOn: Bool) -> ReviewRequest? {
        switch step {
        case .agent(let client):
            guard !isOn(client), let change = registration(for: client)?.optimizerChanges.first(where: \.enabled) else { return nil }
            return .optimizer(change)
        case .savings:
            return recordingOn ? nil : .recording(RecordingChange(enabled: true))
        }
    }

    /// The changes to review: each chosen agent that isn't on yet, then the savings record.
    nonisolated static func steps(chosen: Set<Client>, isOn: (Client) -> Bool, includeSavings: Bool, recordingOn: Bool) -> [Step] {
        var steps = Client.allCases.filter { chosen.contains($0) && !isOn($0) }.map(Step.agent)
        if includeSavings && !recordingOn { steps.append(.savings) }
        return steps
    }

    /// Opens the review screen. Review needs the CLI: every change is a plan the CLI prepares, so
    /// setup can't be skipped without it.
    func start(recordingOn: Bool, cliInstalled: Bool) {
        guard cliInstalled, page == .setup else { return }
        let steps = Self.steps(chosen: chosen, isOn: isOn, includeSavings: includeSavings, recordingOn: recordingOn)
        guard !steps.isEmpty else { return }
        reviewSteps = steps
        reviewIndex = 0
        show(.review)
    }

    /// The next change, or back to setup, now showing what is on, after the last one.
    func next() {
        if reviewIndex + 1 < reviewSteps.count {
            reviewIndex += 1
        } else {
            reviewSteps = []
            reviewIndex = 0
            show(.setup)
        }
    }

    /// Prepares the current change's plan for review. It only asks the CLI for the plan: nothing
    /// is applied until the person presses Turn on. False when there is nothing to change.
    func prepare(_ review: ReviewState, recordingOn: Bool) async -> Bool {
        guard let step = currentStep, let request = request(for: step, recordingOn: recordingOn) else { return false }
        review.request = request
        await review.load(request)
        return true
    }

    func readClients() async {
        readingClients = true
        defer { readingClients = false }
        var presence: [Client: Bool] = [:]
        for client in Client.allCases { presence[client] = ClientPresence.installed(client) }
        present = presence
        if !preselected {
            preselected = true
            selected = Set(found)
        }
        // Without the CLI there is nothing to read yet, and that isn't an error worth showing.
        do {
            _ = try locateCLI()
        } catch {
            integrations = nil
            clientsIssue = nil
            return
        }
        do {
            integrations = try await ClientIntegrations.load()
            clientsIssue = nil
        } catch {
            let text = CLIMessage.text(for: error)
            clientsIssue = text.isEmpty ? nil : text
        }
    }
}

// MARK: - Shared page parts

/// A page's entrance: it fades up and rises `KedvioMotion.pageRise` as it appears; under Reduce
/// Motion it only fades. Pages switch without a SwiftUI transition, so the outgoing page never
/// lingers under the new one.
private struct PageEntrance: ViewModifier {
    let reduceMotion: Bool
    @StateObject private var shown = Flag()

    func body(content: Content) -> some View {
        content
            .opacity(shown.on ? 1 : 0)
            .offset(y: shown.on || reduceMotion ? 0 : KedvioMotion.pageRise)
            .onAppear {
                withAnimation(KedvioMotion.animation(.page, reduceMotion: reduceMotion)) {
                    shown.on = true
                }
            }
    }

    @MainActor final class Flag: ObservableObject { @Published var on = false }
}

/// A screen's title: the one `hero` line on the screen, with its sentence under it.
private struct OnboardingTitle: View {
    let title: String
    let subtitle: String
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: KedvioTheme.Space.xs) {
            Text(title)
                .font(KedvioFont.hero).tracking(KedvioFont.Tracking.hero)
                .foregroundStyle(KedvioTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The trailing state of a row: a status dot and one word.
private struct RowStatus: View {
    let dot: StatusDot.State
    let text: String

    var body: some View {
        HStack(spacing: KedvioTheme.Space.s) {
            StatusDot(dot)
            Text(text).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .lineLimit(2).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Welcome

/// The first impression: one centred composition, one moment of motion. The example output
/// folds and the token count drops; everything else stays still.
private struct WelcomePage: View {
    @ObservedObject var model: OnboardingModel
    let start: () -> Void
    @StateObject private var fold = FoldState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let markSide = KedvioTheme.Space.huge + KedvioTheme.Space.xl

    var body: some View {
        VStack(spacing: 0) {
            // A fixed top, so the heading stays put while the example opens and closes below it.
            KedvioMark()
                .frame(width: Self.markSide, height: Self.markSide)
                .padding(.top, KedvioTheme.Space.xxl)
            OnboardingTitle(
                title: "Your agent reads less",
                subtitle: "Kedvio folds repeated command output before your agent reads it.",
                alignment: .center
            )
            .padding(.top, KedvioTheme.Space.xl)
            FoldDemo(fold: fold) { toggle() }
                .padding(.top, KedvioTheme.Space.xxxl)
            result.padding(.top, KedvioTheme.Space.xl)
            // Only Claude Code and OpenCode have an output hook; Codex gets reading guidance instead.
            Text("Errors and exit codes are always kept. In Codex, Kedvio guides how files are read instead.")
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .padding(.top, KedvioTheme.Space.m)
            Spacer(minLength: 0)
            Button("Set up Kedvio", action: start)
                .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
                .padding(.bottom, KedvioTheme.Space.xxxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Fold once on its own, the first visit only. With Reduce Motion it starts folded.
            if model.demoPlayed || reduceMotion {
                fold.folded = true
                model.demoPlayed = true
                return
            }
            model.demoPlayed = true
            do {
                try await Task.sleep(for: .seconds(1.4))
            } catch {
                return
            }
            toggle()
        }
    }

    /// The one number, large: before, after, and how much less. The figures swap; they don't count.
    private var result: some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.m) {
            if fold.folded {
                Text("~\(FoldExample.before) →")
                    .font(KedvioFont.metric).foregroundStyle(KedvioTheme.inkTertiary)
                    .transition(.opacity)
            }
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.xs) {
                Text("~" + (fold.folded ? FoldExample.after : FoldExample.before))
                    .font(KedvioFont.hero).monospacedDigit()
                    .foregroundStyle(fold.folded ? KedvioTheme.signal : KedvioTheme.ink)
                Text("tokens").font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.inkTertiary)
            }
            if fold.folded {
                Text("\(FoldExample.less)% less")
                    .font(KedvioFont.badge).monospacedDigit().foregroundStyle(KedvioTheme.signal)
                    .padding(.horizontal, KedvioTheme.Space.s).padding(.vertical, KedvioTheme.Space.xxs)
                    .background(KedvioTheme.signalSoft, in: Capsule())
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            fold.folded
                ? "About \(FoldExample.after) tokens, \(FoldExample.less)% less than \(FoldExample.before)"
                : "About \(FoldExample.before) tokens")
    }

    private func toggle() {
        withAnimation(KedvioMotion.animation(.page, reduceMotion: reduceMotion)) {
            fold.folded.toggle()
        }
    }
}

@MainActor final class FoldState: ObservableObject {
    @Published var folded = false
}

/// The welcome example: output Kedvio's Claude Code hook really folds, with the size it measured.
/// Tokens are bytes / 4, as everywhere in the app.
enum FoldExample {
    static let command = "./deploy.sh staging"
    static let first = "Deploying web to staging"
    static let repeated = "Waiting for the health check"
    static let times = 118
    static let last = "Healthy, deployed in 121s"
    static let output = first + "\n" + String(repeating: repeated + "\n", count: times) + last + "\n"
    /// What CLI 0.5.0's `optimize-hook` returned for `output`: the three lines below plus its note
    /// on where the original is saved.
    static let foldedBytes = 355

    static var before: String { (output.utf8.count / 4).usFormatted() }
    static var after: String { (foldedBytes / 4).usFormatted() }
    static var less: Int { Int((100 * (1 - Double(foldedBytes) / Double(output.utf8.count))).rounded()) }
}

/// A deploy's output as a plain terminal card. Folded, it keeps the command, the count and the
/// result in one fixed height, so nothing below it moves. Clicking it shows the original.
/// Its geometry is the one place in onboarding with literal sizes (spec §16).
private struct FoldDemo: View {
    @ObservedObject var fold: FoldState
    let toggle: () -> Void

    /// Enough repeats to run past the card's fade.
    private static let shownRepeats = 6
    private static let width: CGFloat = 520
    /// The output area's fixed height. The original is taller and is cut off with a fade.
    private static let outputHeight: CGFloat = 104
    private static let lineHeight: CGFloat = 18
    private static let labelWidth: CGFloat = 92

    var body: some View {
        // The hand-off, top to bottom: what the agent runs, then what it reads once Kedvio has
        // trimmed the output in between.
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    label("Agent runs")
                    Text("$ " + FoldExample.command).font(KedvioFont.mono).foregroundStyle(KedvioTheme.ink)
                    Spacer(minLength: KedvioTheme.Space.m)
                    Text(fold.folded ? "Example, click for the original" : "Example, click to fold")
                        .font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                }
                .padding(.horizontal, KedvioTheme.Space.xl).padding(.vertical, KedvioTheme.Space.l)
                Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
                HStack(alignment: .top, spacing: 0) {
                    label(fold.folded ? "Agent reads" : "It prints")
                    // Every line stays in place; a folded one closes to zero height, like an
                    // accordion, so nothing overlaps while it animates.
                    VStack(alignment: .leading, spacing: 0) {
                        row("Kedvio folded \(FoldExample.times - 1) lines", visible: fold.folded, tint: KedvioTheme.accent, mono: false)
                        row(FoldExample.first, visible: true, tint: KedvioTheme.inkSecondary)
                        row(
                            "\(FoldExample.repeated) [repeated \(FoldExample.times) times]", visible: fold.folded,
                            tint: KedvioTheme.inkSecondary)
                        ForEach(0..<Self.shownRepeats, id: \.self) { _ in
                            row(FoldExample.repeated, visible: !fold.folded, tint: KedvioTheme.inkSecondary)
                        }
                        row(FoldExample.last, visible: fold.folded, tint: KedvioTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, KedvioTheme.Space.xl).padding(.vertical, KedvioTheme.Space.l)
                // One height in both states, so nothing below the card moves. Folded, the kept
                // lines stay at the top, so folding reads as lines closing upwards.
                .frame(height: Self.outputHeight, alignment: .top)
                .mask {
                    // The fade marks where the original is cut off; it is a mask, not a fill.
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.7),
                            .init(color: .black.opacity(fold.folded ? 1 : 0), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
                .clipped()
            }
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
                    .strokeBorder(ControlEdge(quiet: KedvioTheme.line), lineWidth: KedvioTheme.Stroke.edge)
            )
            .contentShape(RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(width: Self.width)
        .accessibilityLabel(
            fold.folded
                ? "Example: the agent runs a deploy, and after Kedvio folds \(FoldExample.times - 1) repeated lines it reads three"
                : "Example: the agent runs a deploy, which prints the same waiting line \(FoldExample.times) times"
        )
        .accessibilityHint(fold.folded ? "Shows the original output" : "Folds the output")
    }

    private func label(_ text: String) -> some View {
        Text(text).font(KedvioFont.eyebrow).foregroundStyle(KedvioTheme.inkTertiary)
            .frame(width: Self.labelWidth, alignment: .leading)
    }

    private func row(_ text: String, visible: Bool, tint: Color, mono: Bool = true) -> some View {
        Text(text)
            .font(mono ? KedvioFont.mono : KedvioFont.control)
            .lineLimit(1)
            .foregroundStyle(tint)
            .frame(height: visible ? Self.lineHeight : 0, alignment: .top)
            .opacity(visible ? 1 : 0)
            .clipped()
    }
}

// MARK: - Setup

/// Turning Kedvio on. Both parts are required for any savings: the CLI, and at least one agent.
/// The person picks their agents; Continue installs the CLI if needed, then shows each chosen
/// change for review, one after another. Nothing is written without that review.
private struct SetupPage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var setup: SetupState
    @ObservedObject var workspace: WorkspaceState
    /// Reads what depends on the CLI, once it is installed.
    let installed: () async -> Void
    let back: (() -> Void)?
    let leave: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasCLI: Bool { setup.cli != nil }
    private var done: Bool { hasCLI && model.anyClientOn && !model.running }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The workspace's own parts: grouped cards, 48 pt rows, status dots and small
            // switches, so setup reads as the app it leads into.
            OnboardingTitle(title: done ? "Kedvio is on" : "Turn Kedvio on", subtitle: subtitle)
            agentsCard.padding(.top, KedvioTheme.Space.xxl)
            kedvioCard.padding(.top, KedvioTheme.Space.l)
            notes.frame(maxWidth: .infinity, minHeight: KedvioTheme.Space.huge, alignment: .topLeading)
                .padding(.top, KedvioTheme.Space.m)
            Spacer(minLength: 0)
            bottomBar
        }
        .frame(width: OnboardingView.column)
        .padding(.top, KedvioTheme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kedvioAnimation(.page, value: done)
    }

    private var subtitle: String {
        if done {
            return
                "Start a new \(model.clientsOn.map(\.rawValue).formatted(.list(type: .or))) session. Savings appear on Overview after the agent runs a command."
        }
        return "Choose the agents you use. You approve each change before it's made."
    }

    // MARK: Agents

    private var agentsCard: some View {
        KedvioCard(title: nil, flush: true, accessory: { EmptyView() }) {
            VStack(spacing: 0) {
                ForEach(Array(Client.allCases.enumerated()), id: \.element) { index, client in
                    if index > 0 { SetupDivider() }
                    let missing = model.present[client] == false
                    SetupRow(
                        title: client.rawValue,
                        subtitle: missing ? "Not on this Mac" : Self.effect[client] ?? "",
                        dimmed: missing
                    ) {
                        ClientIcon(name: client.rawValue, size: KedvioTheme.Metric.controlSmall)
                            .saturation(missing ? 0 : 1)
                    } trailing: {
                        trailing(for: client)
                    }
                }
            }
        }
        .disabled(model.running || setup.installing)
    }

    @ViewBuilder private func trailing(for client: Client) -> some View {
        switch state(of: client) {
        case .reading:
            SkeletonBlock(width: KedvioTheme.Metric.control, height: KedvioTheme.Space.xl)
                .modifier(ShimmerModifier())
                .accessibilityLabel("Reading")
        case .missing:
            EmptyView()
        case .on:
            RowStatus(dot: .live, text: "On")
        case .unavailable(let reason):
            RowStatus(dot: .warning, text: reason)
        case .choosable where done:
            Button("Turn on") {
                model.selected = [client]
                model.includeSavings = false
                model.start(recordingOn: true, cliInstalled: hasCLI)
            }
            .buttonStyle(.kedvioSecondarySmall)
        case .choosable:
            Toggle(
                "Turn on \(client.rawValue)",
                isOn: Binding(
                    get: { model.selected.contains(client) },
                    set: { _ in model.toggle(client) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch).controlSize(.small).tint(KedvioTheme.accent)
        }
    }

    enum RowState: Equatable {
        case reading, choosable, on
        case unavailable(String)
        case missing
    }

    private func state(of client: Client) -> RowState {
        guard let present = model.present[client] else { return .reading }
        if !present { return .missing }
        // Before the CLI exists nothing can be read back yet; every agent found can be chosen.
        guard hasCLI else { return .choosable }
        if model.isOn(client) { return .on }
        guard let registration = model.registration(for: client) else {
            return model.readingClients ? .reading : .choosable
        }
        if registration.optimizerChanges.contains(where: \.enabled) { return .choosable }
        return .unavailable(registration.reason.isEmpty ? "Not available" : registration.reason)
    }

    /// What turning Kedvio on does for each agent, in plain words. The exact file and change are
    /// on the review screen. Codex has no output hook, so it gets reading guidance instead.
    static let effect: [Client: String] = [
        .claude: "Trims command output",
        .codex: "Guides how files are read",
        .openCode: "Trims command output",
    ]

    // MARK: Kedvio

    /// What Kedvio itself needs: the command, and (optional) the savings record.
    private var kedvioCard: some View {
        KedvioCard(title: nil, flush: true, accessory: { EmptyView() }) {
            VStack(spacing: 0) {
                SetupRow(title: "Kedvio command", subtitle: commandDetail) {
                    RowSymbol(symbol: "terminal")
                } trailing: {
                    commandStatus
                }
                SetupDivider()
                SetupRow(
                    title: "Record savings",
                    subtitle: "Keeps token counts, never content, on this Mac. Overview shows them.",
                    info:
                        "Nothing is recorded until you approve it on the next screen. It's the same as running kedvio metrics enable in Terminal; kedvio metrics disable turns it off again."
                ) {
                    RowSymbol(symbol: "chart.bar.xaxis")
                } trailing: {
                    if setup.recording == true {
                        RowStatus(dot: .live, text: "On")
                    } else if done {
                        // No Continue any more to act on a switch, so open the review directly.
                        Button("Turn on") {
                            model.selected = []
                            model.includeSavings = true
                            model.start(recordingOn: false, cliInstalled: hasCLI)
                        }
                        .buttonStyle(.kedvioSecondarySmall)
                    } else {
                        Toggle("Record savings", isOn: $model.includeSavings)
                            .labelsHidden()
                            .toggleStyle(.switch).controlSize(.small).tint(KedvioTheme.accent)
                    }
                }
                .disabled(model.running || setup.installing)
            }
        }
    }

    private var commandDetail: String {
        if let cli = setup.cli { return "Installed at " + Home.abbreviate(cli.path) }
        if setup.installing { return "Installing in \(Self.folder)…" }
        if CLIInstaller.bundled == nil { return "Not in this build. Install the latest release, then check again." }
        return "Continue installs it in \(Self.folder)."
    }

    @ViewBuilder private var commandStatus: some View {
        if hasCLI {
            RowStatus(dot: .live, text: "Installed")
        } else if setup.installing {
            ProgressView().controlSize(.small).accessibilityLabel("Installing")
        } else if setup.installIssue != nil {
            RowStatus(dot: .failed, text: "Not installed")
        } else {
            RowStatus(dot: .off, text: "Not installed")
        }
    }

    // MARK: Notes

    /// The one line under the cards that matters most right now.
    @ViewBuilder private var notes: some View {
        if let issue = setup.installIssue, !hasCLI {
            InlineError(issue)
        } else if let problem = setup.problem, hasCLI {
            InlineError(problem) { Task { await setup.refresh() } }
        } else if let issue = model.clientsIssue, hasCLI {
            InlineError("Couldn't read your agents: \(issue)") { Task { await model.readClients() } }
        } else if !model.present.isEmpty && model.found.isEmpty {
            HStack(spacing: KedvioTheme.Space.m) {
                Text("Kedvio needs Claude Code, Codex or OpenCode. Install one, then check again.")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                Button("Check again") { Task { await model.readClients() } }.buttonStyle(.kedvioGhostSmall)
            }
        } else if let installed = workspace.cliVersion, let bundled = CLIInstaller.bundledVersion,
            installed.compare(bundled, options: .numeric) == .orderedAscending
        {
            updateNote(from: installed, to: bundled)
        } else if done, let cli = setup.cli, let line = TerminalPath.fix(cli: cli) {
            HStack(spacing: KedvioTheme.Space.m) {
                Text("Terminal can't find kedvio yet. To use it there, paste this line into Terminal and open a new window.")
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                CopyButton(copy: ContextCopy(label: "Copy line", text: line, help: line), small: true)
            }
        }
    }

    /// An older CLI: one button swaps the program when it is Kedvio's own copy.
    @ViewBuilder private func updateNote(from installed: String, to bundled: String) -> some View {
        if let issue = setup.updateIssue {
            InlineError(issue) { update() }
        } else {
            let own = setup.cli.map { CLIInstaller.canUpdate($0) } == true && CLIInstaller.bundled != nil
            HStack(spacing: KedvioTheme.Space.m) {
                Text(
                    "Your kedvio is \(installed); this app includes \(bundled). "
                        + (own ? "Updating keeps your history and a copy of \(installed)." : "Update it the way you installed it.")
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                if own {
                    Button(setup.installing ? "Updating…" : "Update") { update() }
                        .buttonStyle(.kedvioSecondarySmall).disabled(setup.installing || model.running)
                        .accessibilityLabel("Update kedvio to \(bundled)")
                }
            }
        }
    }

    private func update() {
        Task {
            await setup.update()
            if setup.updateIssue == nil { await installed() }
        }
    }

    private static var folder: String {
        Home.abbreviate(CLIInstaller.destination.deletingLastPathComponent().path)
    }

    // MARK: Bottom

    /// Back at the leading edge, the one action at the trailing edge, as in the app. No skip:
    /// without the CLI and an agent Kedvio has nothing to measure. Closing the window keeps the
    /// place, and the menu bar brings it back.
    private var bottomBar: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            if let back, !done {
                Button("Back", action: back)
                    .buttonStyle(.kedvioGhost)
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(model.running || setup.installing)
            }
            Spacer()
            primary
        }
        .frame(height: KedvioTheme.Metric.control)
        .padding(.bottom, KedvioTheme.Space.xxl)
    }

    @ViewBuilder private var primary: some View {
        if done {
            Button("Open Kedvio", action: leave)
                .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
        } else if setup.installing {
            Text("Installing the kedvio command…").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
        } else if !hasCLI && CLIInstaller.bundled == nil {
            Button("Check again") {
                Task {
                    await setup.refresh()
                    await installed()
                }
            }
            .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
        } else {
            Button(model.chosen.isEmpty ? "Choose an agent" : "Continue") { Task { await run() } }
                .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
                .disabled(model.chosen.isEmpty || model.running)
        }
    }

    /// Installs the CLI if it isn't there, then queues a review for each chosen change.
    private func run() async {
        if !hasCLI {
            guard await setup.install() else { return }
            await installed()
        }
        model.start(recordingOn: setup.recording == true, cliInstalled: setup.cli != nil)
    }
}

// MARK: - Review

/// The third screen: each chosen change, one at a time, in plain words with the files it writes.
/// It runs the same reviewed plan as the rest of the app; nothing is written until Turn on.
private struct ReviewPage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var setup: SetupState
    let step: OnboardingModel.Step
    @StateObject private var review = ReviewState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var position: String { "\(model.reviewIndex + 1) of \(model.reviewSteps.count)" }
    private var applied: Bool { review.result?.status == "completed" }
    private var failed: Bool {
        review.unconfirmed || (review.result.map { $0.status != "completed" } ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                OnboardingTitle(
                    title: "Review changes",
                    subtitle: "Nothing is written until you turn it on."
                        + (model.currentStep == .savings ? "" : " Kedvio backs up each file first."))
                Spacer()
                Text(position).font(KedvioFont.micro).foregroundStyle(KedvioTheme.inkTertiary)
            }
            changeCard.padding(.top, KedvioTheme.Space.xxl)
            status.frame(maxWidth: .infinity, minHeight: KedvioTheme.Space.huge, alignment: .topLeading)
                .padding(.top, KedvioTheme.Space.m)
            Spacer(minLength: 0)
            bottomBar
        }
        .frame(width: OnboardingView.column)
        .padding(.top, KedvioTheme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kedvioAnimation(.page, value: applied)
        .task { await prepare() }
    }

    // MARK: Card

    private var changeCard: some View {
        KedvioCard(title: nil, flush: true, accessory: { EmptyView() }) {
            VStack(alignment: .leading, spacing: 0) {
                SetupRow(title: title, subtitle: summary) {
                    icon
                } trailing: {
                    if applied { RowStatus(dot: .live, text: "On").transition(.opacity) }
                }
                SetupDivider(leading: 0)
                VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                    Text("Files it changes").font(KedvioFont.eyebrow).foregroundStyle(KedvioTheme.inkTertiary)
                    files
                }
                .padding(KedvioTheme.Metric.cardPadding)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch step {
        case .agent(let client): ClientIcon(name: client.rawValue, size: KedvioTheme.Metric.controlSmall)
        case .savings: RowSymbol(symbol: "chart.bar.xaxis")
        }
    }

    private var title: String {
        switch step {
        case .agent(let client): client.rawValue
        case .savings: "Record savings"
        }
    }

    /// What the change does, in plain words; the CLI's own wording is for the app's other pages.
    private var summary: String {
        switch step {
        case .agent(.codex): "Adds reading guidance: outline long files, search narrowly."
        case .agent(.claude): "Adds a hook that trims command output before Claude Code reads it."
        case .agent(.openCode): "Adds a plugin that trims command output before OpenCode reads it."
        case .savings: "Records token counts on this Mac. Never prompts, files or output."
        }
    }

    /// Every file the plan writes, once each, in the order the plan gives them.
    @ViewBuilder private var files: some View {
        if let preview = review.preview {
            let paths = preview.effects.compactMap(\.path).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                ForEach(paths, id: \.self) { path in
                    Text(Home.abbreviate(path))
                        .font(KedvioFont.mono).foregroundStyle(KedvioTheme.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(path)
                }
            }
            .padding(KedvioTheme.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
        } else if let issue = review.previewIssue {
            InlineError(issue) { Task { await prepare() } }
        } else {
            // The file well at its final size while the CLI prepares the plan.
            VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                SkeletonBlock(width: OnboardingView.column * 0.55, height: SkeletonMetric.rowTextHeight)
                SkeletonBlock(width: OnboardingView.column * 0.35, height: SkeletonMetric.rowTextHeight)
            }
            .modifier(ShimmerModifier())
            .padding(KedvioTheme.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preparing the change")
        }
    }

    // MARK: Status

    @ViewBuilder private var status: some View {
        if review.applying && !applied {
            ProgressView().progressViewStyle(.linear).tint(KedvioTheme.accent)
                .accessibilityLabel("Turning on")
        } else if failed {
            InlineError(
                review.message ?? review.result?.message
                    ?? "Kedvio couldn't confirm the change. Skip it and turn it on later from Optimizer.")
        } else if !applied, let message = review.message {
            Text(message).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
        } else if let preview = review.preview, !applied {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, Int(preview.expiresAt.timeIntervalSince(context.date)))
                Text(
                    remaining > 0
                        ? "This plan stays valid for \(remaining / 60):\(String(format: "%02d", remaining % 60))."
                        : "This plan expired. Turn on prepares it again."
                )
                .font(KedvioFont.caption.monospacedDigit()).foregroundStyle(KedvioTheme.inkTertiary)
            }
        }
    }

    // MARK: Buttons

    private var bottomBar: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            dots
            Spacer()
            if !applied {
                Button(failed ? "Next" : "Skip") { model.next() }
                    .buttonStyle(.kedvioGhost)
                    .keyboardShortcut(failed ? .defaultAction : nil)
                    .disabled(review.dismissDisabled)
            }
            if !failed {
                Button("Turn on") { Task { await apply() } }
                    .buttonStyle(.kedvioPrimary).keyboardShortcut(.defaultAction)
                    .disabled(review.preview == nil || review.applying || applied)
            }
        }
        .frame(height: KedvioTheme.Metric.control)
        .padding(.bottom, KedvioTheme.Space.xxl)
    }

    private var dots: some View {
        HStack(spacing: KedvioTheme.Space.s) {
            ForEach(model.reviewSteps.indices, id: \.self) { index in
                Capsule()
                    .fill(
                        index == model.reviewIndex
                            ? KedvioTheme.accent
                            : index < model.reviewIndex ? KedvioTheme.inkTertiary : KedvioTheme.hairlineStrong
                    )
                    .frame(
                        width: index == model.reviewIndex ? KedvioTheme.Space.xl : KedvioTheme.Space.s,
                        height: KedvioTheme.Space.s)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Change \(position)")
    }

    // MARK: Actions

    /// Asks the CLI for the plan, never more. Nothing is applied on reaching this screen.
    private func prepare() async {
        let prepared = await model.prepare(review, recordingOn: setup.recording == true)
        if !prepared {
            model.next()
        }
    }

    /// Applies the reviewed plan, reads the result back, and moves on once it's confirmed.
    private func apply() async {
        await review.applyReviewed()
        switch step {
        case .agent: await model.readClients()
        case .savings: await setup.refresh()
        }
        guard applied else { return }
        AccessibilityNotification.Announcement("\(title) is on").post()
        do {
            try await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 700))
        } catch {
            return
        }
        model.next()
    }
}

/// A row separator inside a setup card, inset to the text column.
private struct SetupDivider: View {
    var leading: CGFloat = KedvioTheme.Metric.cardPadding + KedvioTheme.Metric.controlSmall + KedvioTheme.Space.l

    var body: some View {
        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
            .padding(.leading, leading)
    }
}

/// A setup row: icon, name over one quiet line, and a trailing control, all centred on one
/// line so icons, text and switches share a vertical middle. 48 pt, inset 16.
private struct SetupRow<Icon: View, Trailing: View>: View {
    let title: String
    let subtitle: String
    /// Shown on hover over a small info symbol after the title.
    var info: String? = nil
    /// A row that can't be chosen (the agent isn't on this Mac): quieter text, same contrast floor.
    var dimmed = false
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: KedvioTheme.Space.l) {
            icon.frame(width: KedvioTheme.Metric.controlSmall, height: KedvioTheme.Metric.controlSmall)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xxs) {
                HStack(spacing: KedvioTheme.Space.xs) {
                    Text(title).font(KedvioFont.bodyMedium)
                        .foregroundStyle(dimmed ? KedvioTheme.inkTertiary : KedvioTheme.ink).lineLimit(1)
                    if let info {
                        Image(systemName: "info.circle")
                            .font(KedvioFont.footnote)
                            .foregroundStyle(KedvioTheme.inkTertiary)
                            .help(info)
                            .accessibilityLabel(info)
                    }
                }
                Text(subtitle).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .lineLimit(1).truncationMode(.middle).help(subtitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // No layoutPriority here: it would squeeze the status word beside it out of the row.
            trailing
        }
        .padding(.horizontal, KedvioTheme.Metric.cardPadding)
        .frame(height: KedvioTheme.Metric.rowTall)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Window

/// Fixes the workspace window at the onboarding size while onboarding shows, and gives it back
/// its size and resizing afterwards. Onboarding runs in the workspace window because, on macOS 14,
/// SwiftUI opens the first window scene at launch whatever else is set.
struct OnboardingWindowShape: NSViewRepresentable {
    let active: Bool

    final class Probe: NSView {
        var active = false { didSet { if oldValue != active { apply() } } }
        private var shaped = false
        private var savedFrame: NSRect?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window else { return }
            if active, !shaped {
                shaped = true
                savedFrame = window.frame
                window.styleMask.remove(.resizable)
                window.standardWindowButton(.zoomButton)?.isEnabled = false
                // The content runs under the title bar, so the frame itself is the onboarding size.
                let size = OnboardingView.size
                window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
                window.center()
            } else if !active, shaped {
                shaped = false
                window.styleMask.insert(.resizable)
                window.standardWindowButton(.zoomButton)?.isEnabled = true
                let size = WorkspaceApp.windowSize
                let fallback = NSRect(
                    x: window.frame.midX - size.width / 2, y: window.frame.midY - size.height / 2,
                    width: size.width, height: size.height)
                let target = savedFrame.flatMap { $0.width > OnboardingView.size.width + 1 ? $0 : nil } ?? fallback
                window.setFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.active = active
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) { view.active = active }
}

/// Whether onboarding is open, kept across launches so quitting mid-way comes back to it.
enum FirstRunGate {
    static let key = "setup.open"
    /// Brings onboarding back in place of the workspace; it closes again from its last page.
    static func open() { UserDefaults.standard.set(true, forKey: key) }
}
