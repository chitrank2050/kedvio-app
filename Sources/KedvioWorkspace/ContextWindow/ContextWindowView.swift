import SwiftUI

/// Content-free transcript timeline from `kedvio metrics transcripts timeline --json`.
struct TranscriptTimeline: Decodable, Sendable {
    struct Counts: Decodable, Sendable {
        let input: Int?
        let read: Int?
        let write: Int?
        let output: Int?
    }

    struct Point: Decodable, Sendable {
        let at: Date
        let session: String
        let model: String?
        let window: Int?
        let agent: Bool?
        let counts: Counts

        var context: Int { counts.input ?? 0 }
    }

    struct Compaction: Decodable, Sendable {
        let at: Date
        let session: String
        let before: Int?
        let after: Int?
        let automatic: Bool?
    }

    let enabled: Bool
    let points: [Point]
    let compactions: [Compaction]
}

/// The part of `transcripts status --json` (and `refresh --json`) the page uses.
struct TranscriptStatus: Decodable, Sendable {
    struct Coverage: Decodable, Sendable {
        /// Transcript files the CLI has still to read.
        let backlog: Int?
        /// Responses skipped as copies of ones already folded into the totals.
        let retired: Int?
        /// 1 when the last refresh stopped at the identity cap; the next one carries on.
        let capacity: Int?
    }

    let enabled: Bool?
    let accepted: Int?
    let coverage: Coverage?
    /// End of the latest folded span: older responses count in the totals but have no timeline.
    let retiredBefore: String?

    private enum CodingKeys: String, CodingKey {
        case enabled, accepted, coverage
        case retiredBefore = "retired_before"
    }

    /// `retiredBefore` as a date, when the CLI sent one it can read.
    var foldedBefore: Date? { retiredBefore.flatMap { try? Date($0, strategy: .iso8601) } }
}

/// What the page shows for one client: its timeline analysed, and the replays.
struct ContextInsight: Sendable {
    let analysis: ContextAnalysis
    let compaction: ContextTuning.Compaction?
    let mainCache: ContextTuning.Cache?
    let agentCache: ContextTuning.Cache?
    /// The client's own setting for each, when set (Claude Code settings, Codex config).
    let compactSetting: Int?
    let mainCacheSetting: String?
    let agentCacheSetting: String?

    init(client: TranscriptClient, timeline: TranscriptTimeline?, history: TranscriptTimeline?) {
        let analysis = ContextAnalysis(timeline: timeline)
        self.analysis = analysis
        let prices: ContextTuning.Prices = client == .claude ? .anthropic : .openAI
        let main = analysis.sessions.filter { !$0.isAgent }
        let model = main.compactMap(\.model).first
        let window = main.compactMap(\.window).max()
        if client == .claude {
            let settings = ClientSettings.claude()
            compactSetting = settings.autoCompactWindow
            mainCacheSetting = settings.promptCacheTtl
            agentCacheSetting = settings.subagentPromptCacheTtl
            mainCache = ContextTuning.cache(analysis.sessions, agents: false, prices: prices)
            agentCache = ContextTuning.cache(analysis.sessions, agents: true, prices: prices)
        } else {
            compactSetting = ClientSettings.codexCompactLimit()
            mainCacheSetting = nil
            agentCacheSetting = nil
            mainCache = nil
            agentCache = nil
        }
        // Claude Code accepts windows from 100K; Codex has no lower bound worth replaying below 50K.
        compaction = ContextTuning.compaction(
            analysis.sessions,
            history: ContextAnalysis(timeline: history ?? timeline).sessions,
            minimum: client == .claude ? 100_000 : 50_000,
            maximum: ContextTuning.modelWindow(model: model, reported: window),
            now: compactSetting.map(Double.init), prices: prices)
    }
}

/// Figures derived from one client's timeline.
struct ContextAnalysis: Sendable {
    struct Session: Identifiable, Sendable {
        let id: String
        let points: [TranscriptTimeline.Point]
        let compactions: [TranscriptTimeline.Compaction]
        var start: Date { points.first?.at ?? .distantPast }
        var end: Date { points.last?.at ?? .distantPast }
        var duration: TimeInterval { end.timeIntervalSince(start) }
        var peak: Int { points.map(\.context).max() ?? 0 }
        var window: Int? { points.compactMap(\.window).last }
        var model: String? { points.compactMap(\.model).last }
        var isAgent: Bool { points.allSatisfy { $0.agent == true } }
    }

    let points: [TranscriptTimeline.Point]
    let compactions: [TranscriptTimeline.Compaction]
    let sessions: [Session]

    init(timeline: TranscriptTimeline?) {
        // A response with no input is an error reply, not a turn of the conversation.
        points = (timeline?.points ?? []).filter { $0.context > 0 }.sorted { $0.at < $1.at }
        compactions = (timeline?.compactions ?? []).sorted { $0.at < $1.at }
        let grouped = Dictionary(grouping: points, by: \.session)
        let compacted = Dictionary(grouping: compactions, by: \.session)
        sessions = grouped.map { Session(id: $0.key, points: $0.value, compactions: compacted[$0.key] ?? []) }
            .sorted { ($0.end, $0.id) > ($1.end, $1.id) }
    }

    var peak: TranscriptTimeline.Point? { points.max { $0.context < $1.context } }
    /// The middle session's largest context: what a typical session reaches.
    var medianPeak: Int? {
        let peaks = sessions.map(\.peak).sorted()
        guard !peaks.isEmpty else { return nil }
        return peaks.count % 2 == 1 ? peaks[peaks.count / 2] : (peaks[peaks.count / 2 - 1] + peaks[peaks.count / 2]) / 2
    }
    var input: Int { points.reduce(0) { $0 + ($1.counts.input ?? 0) } }
    var cacheRead: Int { points.reduce(0) { $0 + ($1.counts.read ?? 0) } }
    var cacheShare: Double? { input > 0 ? Double(cacheRead) / Double(input) : nil }
}

@MainActor
final class ContextWindowState: ObservableObject {
    struct Reading {
        var timeline: TranscriptTimeline?
        var status: TranscriptStatus?
        var insight: ContextInsight
        /// Why Kedvio couldn't read this client, in the CLI's words.
        var issue: String?
        /// Transcript files left when the refresh stopped at its time cap.
        var remaining: Int?
        /// What Kedvio already held, shown while new transcript lines are read.
        var provisional = false
    }

    /// One refresh may run this long in all before the page shows what it has.
    nonisolated static let refreshCap: TimeInterval = 180
    /// A call visits only a few files in turn, so a long transcript moves once a round. This many
    /// calls in a row with nothing new means the files left can't be read now, or are a live session
    /// growing as fast as it is read.
    /// ponytail: one round of up to 480 files; larger histories finish over several visits.
    nonisolated static let refreshIdleCalls = 120

    @Published private(set) var readings: [TranscriptClient: Reading] = [:]
    @Published private(set) var loading = false
    @Published private(set) var checkedAt: Date?
    /// The client chosen in the sessions card; nil follows the first recommendation.
    @Published var client: TranscriptClient?
    /// The transcript consent under review, opened from the page's own Allow button.
    @Published var consent: TranscriptChange?
    private var loadedSince: Date?
    private var generation = 0
    private var work: Task<[TranscriptClient: Raw], Never>?

    /// Clients Kedvio couldn't read on the last load, in page order.
    var issues: [(client: TranscriptClient, message: String)] {
        TranscriptClient.allCases.compactMap { client in readings[client]?.issue.map { (client, $0) } }
    }

    var enabled: [TranscriptClient] {
        TranscriptClient.allCases.filter { readings[$0]?.timeline?.enabled == true }
    }

    /// Clients known to be off: read without a failure and not enabled. A client that failed to
    /// report isn't known to be off, so it is never asked for consent again.
    var off: [TranscriptClient] {
        TranscriptClient.allCases.filter { client in
            guard let reading = readings[client], reading.issue == nil else { return false }
            return reading.timeline?.enabled != true
        }
    }

    /// What the replay recommends for each client Kedvio reads.
    var advice: [TranscriptClient: ContextAdvice] {
        enabled.reduce(into: [:]) { result, client in
            guard let insight = readings[client]?.insight else { return }
            result[client] = ContextAdvice(compaction: insight.compaction, setting: insight.compactSetting)
        }
    }

    /// The client whose sessions show: the chosen one, else the first card that has any.
    var sessionsClient: TranscriptClient? {
        let candidates = ContextRecommendations.order(advice).filter {
            readings[$0]?.insight.analysis.sessions.isEmpty == false && enabled.contains($0)
        }
        return candidates.first { $0 == client } ?? candidates.first
    }

    /// Days the shown readings cover.
    var days: Int {
        guard let loadedSince, let checkedAt else { return 7 }
        return (Calendar.current.dateComponents([.day], from: loadedSince, to: checkedAt).day ?? 6) + 1
    }

    /// The starts of those days, oldest first. The sessions chart takes its axis from here, not from
    /// the page's range, which changes before the new readings land.
    var dates: [Date] {
        guard let loadedSince else { return [] }
        return (0..<days).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: loadedSince) }
    }

    /// Whether the refresh loop should call `refresh` again: only while the CLI reports files left,
    /// while calls still bring something, and never past the time cap.
    nonisolated static func shouldContinue(status: TranscriptStatus, idle: Int, elapsed: TimeInterval) -> Bool {
        guard (status.coverage?.backlog ?? 0) > 0 else { return false }
        return idle < refreshIdleCalls && elapsed < refreshCap
    }

    /// Whether a call read enough to keep going: a file finished, or more than a live session's
    /// trickle of new responses.
    nonisolated static func progressed(from last: TranscriptStatus, to next: TranscriptStatus) -> Bool {
        (next.coverage?.backlog ?? 0) < (last.coverage?.backlog ?? 0) || (next.accepted ?? 0) > (last.accepted ?? 0) + 20
    }

    func load(since: Date, force: Bool = false) async {
        if !force, loadedSince == since, !readings.isEmpty, !readings.values.contains(where: \.provisional) { return }
        // A new read replaces the one running: only the newest may publish.
        work?.cancel()
        generation += 1
        let current = generation
        loading = true
        // With nothing to show for this period, first what Kedvio already holds, which takes a
        // moment; then again once new transcript lines are read, which can take a while.
        let passes = readings.isEmpty || loadedSince != since ? [false, true] : [true]
        for refresh in passes {
            let task = Task.detached(priority: .userInitiated) { await Self.read(since: since, refresh: refresh) }
            work = task
            let result = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            guard current == generation else { return }
            if task.isCancelled || Task.isCancelled { break }
            // Only the full read reports a failure: it is about to try again.
            if !refresh, result.values.contains(where: { $0.issue != nil }) { continue }
            publish(result, since: since, provisional: !refresh)
        }
        work = nil
        loading = false
    }

    private func publish(_ result: [TranscriptClient: Raw], since: Date, provisional: Bool) {
        var next: [TranscriptClient: Reading] = [:]
        for (client, raw) in result {
            // A failed read keeps what was shown before for that client.
            if raw.timeline == nil, raw.issue != nil, var previous = readings[client] {
                previous.issue = raw.issue
                previous.provisional = false
                next[client] = previous
                continue
            }
            next[client] = Reading(
                timeline: raw.timeline, status: raw.status, insight: raw.insight,
                issue: raw.issue, remaining: raw.remaining, provisional: provisional)
        }
        readings = next
        checkedAt = Date()
        loadedSince = since
    }

    /// Stops a running read and its CLI process: the page went away.
    func cancel() {
        guard let work else { return }
        work.cancel()
        self.work = nil
        generation += 1
        loading = false
    }

    struct Raw: Sendable {
        var timeline: TranscriptTimeline?
        var status: TranscriptStatus?
        var insight: ContextInsight
        /// The first failure while reading this client; what was read before it is kept.
        var issue: String?
        var remaining: Int?
    }

    /// Decodes a transcript command's JSON (ISO dates, its own key names). A shape the app can't
    /// read names the command and the field.
    nonisolated static func decode<T: Decodable>(_ type: T.Type, _ data: Data, command: [String]) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch let error as DecodingError {
            throw CLIError(.decoding, message: CLIMessage.decoding(error, command: CoreCatalogue.label(command)))
        }
    }

    /// The CLI reads only the folder it was allowed to, so a folder that moved since needs a new OK.
    nonisolated static func refreshIssue(_ message: String, client: TranscriptClient) -> String {
        guard message.contains("root differs from transcript consent") else { return message }
        return
            "\(client.name) now uses \(Home.abbreviate(client.folder)), and Kedvio was allowed to read another folder. To change it, press Turn off, run `kedvio metrics transcripts --client \(client.rawValue) reset` in a terminal, then allow it again."
    }

    /// Brings each enabled client's counts up to date when asked to, then reads its timeline. Refresh visits a
    /// few files per call, so it repeats while files are left and calls still bring something, up to
    /// the time cap; the next visit carries on. Cancelling stops the running CLI process.
    nonisolated private static func read(since: Date, refresh: Bool) async -> [TranscriptClient: Raw] {
        let started = Date()
        // A timeline carries ~150 bytes a response and up to 20,000 responses: about 3 MB.
        func call<T: Decodable>(_ type: T.Type, _ arguments: [String], timeout: KedvioCLI.Timeout) async throws -> T {
            let data = try await KedvioCLI.run(arguments, timeout: timeout, limit: 8 << 20)
            return try decode(type, data, command: arguments)
        }
        var readings: [TranscriptClient: Raw] = [:]
        for client in TranscriptClient.allCases {
            let base = ["metrics", "transcripts", "--client", client.rawValue]
            var status: TranscriptStatus?
            var timeline: TranscriptTimeline?
            var history: TranscriptTimeline?
            var issue: String?
            var remaining: Int?
            do {
                status = try await call(TranscriptStatus.self, base + ["status", "--json"], timeout: .read)
                if refresh, status?.enabled == true {
                    var idle = 0
                    var mark: TranscriptStatus?
                    while true {
                        let refreshed = try await call(
                            TranscriptStatus.self,
                            base + ["refresh", "--root", client.absoluteRoot, "--json"],
                            timeout: .slowRead)
                        status = refreshed
                        if let last = mark, !progressed(from: last, to: refreshed) {
                            idle += 1
                        } else {
                            idle = 0
                            mark = refreshed
                        }
                        if !shouldContinue(status: refreshed, idle: idle, elapsed: Date().timeIntervalSince(started)) {
                            let left = refreshed.coverage?.backlog ?? 0
                            remaining = left > 0 ? left : nil
                            break
                        }
                    }
                }
            } catch {
                if Task.isCancelled || error is CancellationError { return readings }
                // Counts already read still show; the page says refresh failed.
                issue = refreshIssue(CLIMessage.text(for: error), client: client)
            }
            do {
                timeline = try await call(
                    TranscriptTimeline.self,
                    base + ["timeline", "--json", "--since", since.formatted(.iso8601)], timeout: .slowRead)
                if timeline?.enabled == true {
                    history = try await call(TranscriptTimeline.self, base + ["timeline", "--json"], timeout: .slowRead)
                }
            } catch {
                if Task.isCancelled || error is CancellationError { return readings }
                issue = issue ?? CLIMessage.text(for: error)
            }
            readings[client] = Raw(
                timeline: timeline, status: status,
                insight: ContextInsight(client: client, timeline: timeline, history: history),
                issue: issue, remaining: remaining)
        }
        return readings
    }
}

/// Insights › Context window, one page: a card per client with the settings that would have spent
/// the fewest tokens, and how full its sessions got, under the page's figures.
/// Token counts and times only.
struct ContextWindowView: View {
    let report: ActivityReport?
    /// Days in the range. The sessions come from the clients' own files, so they load even when the report can't.
    let dayCount: Int
    /// When the report was last read or failed to; nil until then, so the two reads don't compete.
    let attemptedAt: Date?
    let reportFailed: Bool
    let rtkCommands: [RecordedEvent]?
    /// RTK's own totals, as Overview and Compression count them.
    let rtk: DashboardTotals.RTK?
    @ObservedObject var state: ContextWindowState
    let openCompression: () -> Void

    private var since: Date {
        report?.days.first?.date
            ?? Calendar.current.date(byAdding: .day, value: 1 - dayCount, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    private var added: [ContextFigures.Source] {
        guard let report else { return [] }
        let lines = CompressionBreakdown.lines(
            records: report.recordedEvents ?? [], rtk: rtk?.status == "available" ? rtk : nil,
            commands: rtkCommands ?? [], range: report.days.map(\.date))
        return ContextFigures.added(lines: lines, calls: report.toolCalls ?? [])
    }

    var body: some View {
        let added = added
        VStack(alignment: .leading, spacing: KedvioTheme.Metric.gap) {
            if let report {
                KPIStrip(
                    ContextFigures.cells(
                        added: added,
                        folded: report.estimatedTokens, saved: report.tokensSaved(rtk: rtk?.savedByDay ?? [:]), state: state,
                        openCompression: openCompression))
            } else if !reportFailed {
                SkeletonChart(height: KedvioTheme.Metric.kpiMinHeight)
            }
            if state.readings.isEmpty {
                // Until the first read lands (or the report gives it a period): the final frame.
                ContextSkeleton()
            } else {
                // A client read before that failed this time keeps its card, with the reason above.
                ForEach(state.issues.filter { state.enabled.contains($0.client) }, id: \.client) { issue in
                    InlineError("Couldn't refresh \(issue.client.name) transcripts. \(issue.message)", retry: retry)
                }
                ContextRecommendations(state: state, retry: retry)
                if let client = state.sessionsClient { ContextSessions(state: state, client: client) }
            }
        }
        // Reloads on each visit and each report refresh, so new transcript lines show up.
        .task(id: attemptedAt) { if attemptedAt != nil { await state.load(since: since, force: true) } }
        // Leaving the page stops the read and its CLI process.
        .onDisappear { state.cancel() }
        .sheet(item: $state.consent) { change in
            ChangeReview(change: .transcripts(change), sample: false, width: KedvioTheme.Metric.Sheet.medium.rawValue) {
                await state.load(since: since, force: true)
            }
            .kedvioSheet()
        }
    }

    private func retry() {
        Task { await state.load(since: since, force: true) }
    }
}

/// The page's figures: what tools added and kept out, which Kedvio always knows, then how full
/// sessions got and how much came from cache once a client is allowed.
@MainActor enum ContextFigures {
    /// What one tool or MCP server put into conversations, in tokens.
    struct Source: Equatable {
        let name: String
        let tokens: Int
    }

    /// Largest first: what Compression lists as Out for each tool, then each MCP server's
    /// responses at 4 bytes a token.
    nonisolated static func added(lines: [CompressionBreakdown.Line], calls: [RecordedEvent]) -> [Source] {
        let tools = lines.map { Source(name: $0.kind == .rtk ? "RTK" : $0.name.capitalized, tokens: $0.tokensAfter) }
        let servers = Dictionary(grouping: calls) { $0.tool ?? "other" }
            .map { Source(name: $0.key, tokens: $0.value.reduce(0) { $0 + $1.inputBytes } / 4) }
        return (tools + servers).filter { $0.tokens > 0 }.sorted { ($0.tokens, $1.name) > ($1.tokens, $0.name) }
    }

    static func cells(
        added: [Source], folded: Int?, saved: Int?, state: ContextWindowState,
        openCompression: (() -> Void)? = nil
    ) -> [KPICell] {
        let read = state.enabled.compactMap { client in state.readings[client].map { (client, $0.insight.analysis) } }
            .filter { !$0.1.points.isEmpty }
        let fullest = read.flatMap { client, analysis in ContextSessions.conversations(analysis).map { (client, $0) } }
            .max { $0.1.peak < $1.1.peak }
        let input = read.reduce(0) { $0 + $1.1.input }
        let cached = read.reduce(0) { $0 + $1.1.cacheRead }
        let unknown =
            state.readings.isEmpty || state.enabled.contains { state.readings[$0]?.provisional == true }
            ? "Reading sessions…" : state.enabled.isEmpty ? "Allow a client to see it" : "No sessions in this range"
        return [
            KPICell(
                "Added by tools", value: added.isEmpty ? nil : KedvioFormat.compact(added.reduce(0) { $0 + $1.tokens }),
                note: added.isEmpty
                    ? "No tool output recorded"
                    : added.prefix(2).map { "\($0.name) ~\(KedvioFormat.compact($0.tokens))" }.joined(separator: " · "),
                help: "Estimated tokens of recorded tool output that reached the model in this range. Opens Compression, tool by tool.",
                action: openCompression),
            KPICell(
                "Kept out by tools", value: saved.map(KedvioFormat.compact),
                note: saved.map { "Folding ~\(KedvioFormat.compact(folded ?? 0)) · RTK ~\(KedvioFormat.compact($0 - (folded ?? 0)))" }
                    ?? "Nothing measured",
                valueTint: (saved ?? 0) > 0 ? KedvioTheme.signal : nil,
                help: "The same figure as Tokens saved on Overview."),
            KPICell(
                "Fullest session", value: fullest.map { KedvioFormat.compact($0.1.peak) },
                note: fullest.map { "\($0.0.name) · \($0.1.end.formatted(.dateTime.month(.abbreviated).day()))" } ?? unknown,
                help: "The largest context any session reached in this range."),
            KPICell(
                "Read from cache", value: input > 0 ? ContextFormat.percent(Double(cached) / Double(input)) : nil,
                note: read.isEmpty
                    ? unknown
                    : read.map { client, analysis in
                        read.count == 1 ? client.name : "\(client.name) \(ContextFormat.percent(analysis.cacheShare ?? 0))"
                    }.joined(separator: " · "),
                help: "Share of input read back from the prompt cache, at a tenth of the cost."),
        ]
    }
}

/// The first row's refresh: the report and, through it, the transcripts read for the same period.
struct ContextRefreshButton: View {
    @ObservedObject var state: ContextWindowState
    let busy: Bool
    let help: String
    let action: () -> Void

    var body: some View { RefreshButton(busy: busy || state.loading, help: help, action: action) }
}

/// The page's first-load frame: two client cards at their final height.
private struct ContextSkeleton: View {
    var body: some View {
        AdaptivePair {
            SkeletonChart(height: 260)
        } trailing: {
            SkeletonChart(height: 260)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading Context window")
    }
}

/// The footer's Terminal equivalents: only for clients the person allowed.
struct ContextCommands: View {
    @ObservedObject var state: ContextWindowState

    nonisolated static func commands(allowed: [TranscriptClient], selected: TranscriptClient?) -> [String] {
        guard let first = allowed.first else { return ["metrics transcripts --help"] }
        let client = allowed.first { $0 == selected } ?? first
        return [
            "metrics transcripts --client \(client.rawValue) status",
            "metrics transcripts --client \(client.rawValue) timeline",
        ]
    }

    var body: some View {
        ForEach(Self.commands(allowed: state.enabled, selected: state.sessionsClient), id: \.self) { command in
            CommandChip(command: command)
        }
    }
}

/// The page's own number formats, beside the shared `KedvioFormat`.
enum ContextFormat {
    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(KedvioFormat.us))
    }
}
