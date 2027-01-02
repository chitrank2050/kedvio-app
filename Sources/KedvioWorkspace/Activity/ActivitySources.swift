import CryptoKit
import Darwin
import Foundation
import os

struct RecordedEvent: Decodable, Identifiable {
    var id = 0
    let timestamp: Date
    var client: String?
    let source: String
    let tool: String?
    let inputBytes: Int
    let measuredInputTokens: Int?
    let measuredOutputTokens: Int?
    let outputBytes: Int
    var failedOpen: Bool? = nil
    /// Coarse command category without arguments (`git`, `search` …); RTK hooks since core 0.4.3.
    var commandCategory: String? = nil
    /// For a command from RTK's own history: its label (`cargo test`), RTK's saved-token estimate
    /// and how long it ran. Never read from Kedvio's ledger.
    var commandLabel: String? = nil
    var rtkSavedTokens: Int? = nil
    var durationMs: Int? = nil
    /// RTK 1.x leaves very large outputs out of its totals, so no page adds this command up.
    var rtkExcluded = false
    /// For an MCP tool call: whether the call failed. Its server is `tool`, its tool name
    /// `commandCategory`, and `inputBytes` the size of the text the response added.
    var toolFailed: Bool? = nil

    /// No size is negative and no single output comes near a terabyte, and a million such events still add up safely.
    var hasPlausibleCounts: Bool {
        [inputBytes, outputBytes, measuredInputTokens, measuredOutputTokens, durationMs]
            .allSatisfy { (0..<1e12).contains(Double($0 ?? 0)) } && abs(Double(rtkSavedTokens ?? 0)) < 1e12
    }

    enum CodingKeys: String, CodingKey {
        case timestamp, client, source, tool, inputBytes, outputBytes, measuredInputTokens, measuredOutputTokens, failedOpen,
            commandCategory, durationMs, toolFailed
    }
}

struct DashboardTotals: Decodable {
    let ledgerStatus: String
    let eventCount: Int
    let estimatedTokensSaved: Int?
    let rtkSummary: RTK

    struct RTK: Decodable {
        let status: String
        let totalCommands: Int?
        let estimatedTokensSaved: Int?
        /// RTK's own per-day estimates; absent from cores before 0.4.3.
        var daily: [Day]? = nil

        struct Day: Decodable {
            /// Local calendar date, `YYYY-MM-DD`.
            let date: String
            let commands: Int
            var inputTokens: Int? = nil
            var outputTokens: Int? = nil
            let savedTokens: Int
        }

        /// Estimated tokens RTK saved, by local start of day.
        var savedByDay: [Date: Int] {
            datedDays.reduce(into: [:]) { $0[$1.date, default: 0] += $1.day.savedTokens }
        }

        /// RTK's estimated input, output and saved tokens and its commands over `range`, or nil when
        /// this core reports no days.
        func ledger(in range: [Date]) -> (input: Int, output: Int, saved: Int, commands: Int)? {
            guard status == "available", daily != nil else { return nil }
            let inRange = Set(range)
            return datedDays.filter { inRange.contains($0.date) }.reduce((0, 0, 0, 0)) {
                ($0.0 + ($1.day.inputTokens ?? 0), $0.1 + ($1.day.outputTokens ?? 0), $0.2 + $1.day.savedTokens, $0.3 + $1.day.commands)
            }
        }

        /// RTK's saved tokens and commands over `range`, or nil when this core reports no days.
        func totals(in range: [Date]) -> (tokens: Int, commands: Int)? {
            guard status == "available", daily != nil else { return nil }
            let inRange = Set(range)
            return datedDays.filter { inRange.contains($0.date) }
                .reduce((0, 0)) { ($0.0 + $1.day.savedTokens, $0.1 + $1.day.commands) }
        }

        private var datedDays: [(date: Date, day: Day)] {
            guard status == "available", let daily else { return [] }
            let calendar = Calendar.current
            // RTK writes Gregorian dates whatever calendar this Mac uses.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = calendar.timeZone
            return daily.compactMap { day in
                // Impossible counts would overflow when a range is added up.
                guard
                    [day.commands, day.savedTokens, day.inputTokens ?? 0, day.outputTokens ?? 0]
                        .allSatisfy({ abs(Double($0)) < 1e12 })
                else { return nil }
                let parts = day.date.split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3,
                    let date = gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
                else { return nil }
                return (calendar.startOfDay(for: date), day)
            }
        }
    }
}

/// `kedvio savings --include-rtk-commands`: RTK's own commands, labelled without arguments.
/// Cores before 0.4.5 reject the flag; the app then has no per-command rows.
struct RTKCommandsPayload: Decodable {
    struct Report: Decodable {
        let status: String
        let commands: [Row]
        /// The list stopped at the CLI's own limit; older commands need another call.
        var truncated: Bool? = nil
    }
    struct Row: Decodable {
        let timestamp: String
        let label: String
        let category: String
        let inputTokens: Int
        let outputTokens: Int
        let savedTokens: Int
        /// Missing when RTK didn't record it.
        let durationMs: Int?
        let codexSandbox: Bool
        /// Absent from cores before 0.4.17.
        var excludedFromTotals: Bool? = nil
    }
    let rtkCommands: Report?
}

extension DashboardTotals {
    /// The CLI gives up on a history file with a damaged line, and adds up impossible sizes. The app
    /// passes over both, so the all-time figure still counts everything around them.
    func mended() -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // No history saves a hundred billion tokens: the CLI added up an impossible size.
        guard ledgerStatus == "corrupt" || (estimatedTokensSaved ?? 0) > 100_000_000_000,
            let read = try? ActivitySources.readEvents(since: .distantPast, until: .distantFuture, decoder: decoder)
        else { return self }
        let events = read.events.filter { !$0.isToolCall }
        let tokens = ActivityDay(date: .now, records: events).estimatedTokens ?? 0
        return Self(
            ledgerStatus: "available", eventCount: events.count, estimatedTokensSaved: tokens,
            rtkSummary: rtkSummary)
    }
}

struct ActivitySources {
    let totals: DashboardTotals?
    /// RTK's commands over the last two months as event rows, newest first; nil when this core
    /// cannot list them.
    var rtkCommands: [RecordedEvent]? = nil
    /// Why the savings report couldn't be read, in the CLI's words; nil when it was, including
    /// when RTK simply isn't installed.
    var issue: String? = nil

    private struct PeriodKey: Hashable { let first, end: Date, rewrites: Int }
    /// Commands matched to clients, by period. Every view reads them on each redraw, so they are
    /// worked out once; copies share it, and a refresh starts a new one.
    private let matched = OSAllocatedUnfairLock<[PeriodKey: [RecordedEvent]]>(initialState: [:])

    /// Tokens RTK saved, by local start of day. RTK's own totals when it reports them; otherwise
    /// summed from its command history, which stays on disk after RTK itself is removed.
    var rtkSavedByDay: [Date: Int] {
        let summary = totals?.rtkSummary.savedByDay ?? [:]
        guard summary.isEmpty, let rtkCommands else { return summary }
        let calendar = Calendar.current
        return rtkCommands.reduce(into: [:]) { result, row in
            guard !row.rtkExcluded, let saved = row.rtkSavedTokens else { return }
            result[calendar.startOfDay(for: row.timestamp), default: 0] += saved
        }
    }

    /// Days of RTK commands the app asks for: enough for the 30-day range and its comparison.
    nonisolated static let commandDays = 62
    /// The CLI lists at most 5,000 commands a call, about 1.4 MB.
    nonisolated static let pageBytes = 8 << 20
    /// ponytail: 100,000 commands, 1,600 a day. Past that the CLI should send daily totals instead.
    nonisolated static let pageLimit = 20

    static func loadTotals() async -> Self {
        await Task.detached(priority: .utility) {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            var issue: String?
            var totals: DashboardTotals?
            do {
                let data = try CoreCatalogue.run(["savings", "--json", "--include-rtk"], timeout: .read)
                do { totals = try decoder.decode(DashboardTotals.self, from: data).mended() } catch {
                    issue = "kedvio savings returned output this version of the app can't read."
                }
            } catch {
                issue = error.localizedDescription
            }
            let commands = loadCommands(decoder: decoder)
            return Self(totals: totals, rtkCommands: commands.rows, issue: issue ?? commands.issue)
        }.value
    }

    /// RTK command rows within `days`, newest first. Rows from RTK's main history carry no client;
    /// `rewrites` (the period's hook events) name one where the timing leaves no doubt. Commands
    /// RTK recorded after `until` (when the rewrites were read) wait for the next refresh: their
    /// rewrites aren't loaded yet, so they would show without a client.
    func rtkCommands(in days: [ActivityDay], rewrites: [RecordedEvent] = [], until: Date? = nil) -> [RecordedEvent]? {
        guard let rtkCommands, let first = days.first?.date, let last = days.last?.date,
            let next = Calendar.current.date(byAdding: .day, value: 1, to: last)
        else { return nil }
        let end = min(next, until ?? next)
        let key = PeriodKey(first: first, end: end, rewrites: rewrites.count)
        if let known = matched.withLock({ $0[key] }) { return known }
        let rows = Self.attribute(
            rtkCommands.filter { $0.timestamp >= first && $0.timestamp < end },
            rewrites: rewrites.filter(\.isHook))
        matched.withLock { $0[key] = rows }
        return rows
    }

    /// A hook rewrite fires right before the command it rewrote starts, so a command that starts
    /// within `window` seconds after a rewrite ran in that rewrite's client. A command that starts
    /// as the previous attributed one ends is the next step of the same chain (`a && b`). RTK
    /// stamps the end of a run, so the start is the stamp less the duration. What none of these
    /// settle stays without a client.
    static func attribute(_ commands: [RecordedEvent], rewrites: [RecordedEvent], window: TimeInterval = 5) -> [RecordedEvent] {
        let hooks = rewrites.filter { $0.client != nil }.sorted { $0.timestamp < $1.timestamp }
        guard !hooks.isEmpty else { return commands }
        var previous: (end: Date, client: String)?
        var result = commands
        let codex = commands.filter { $0.client == "codex" }.map(\.timestamp)
        for index in result.indices.sorted(by: { result[$0].timestamp < result[$1].timestamp })
        where result[index].client == nil {
            let end = result[index].timestamp
            let start = end.addingTimeInterval(-Double(result[index].durationMs ?? 0) / 1000)
            // Last rewrite at or just before the start (half a second of clock slack).
            var low = 0
            var high = hooks.count
            while low < high {
                let middle = (low + high) / 2
                if hooks[middle].timestamp <= start.addingTimeInterval(0.5) { low = middle + 1 } else { high = middle }
            }
            let source: String
            if low > 0, start.timeIntervalSince(hooks[low - 1].timestamp) <= window, let client = hooks[low - 1].client {
                source = client
            } else if let chain = previous, abs(start.timeIntervalSince(chain.end)) <= 1 {
                source = chain.client
            } else if low > 0, start.timeIntervalSince(hooks[low - 1].timestamp) <= 600,
                let client = hooks[low - 1].client,
                !codex.contains(where: { $0 >= start.addingTimeInterval(-120) && $0 <= end.addingTimeInterval(120) })
            {
                // A later step of a long rewritten line (`build; check; ls`): the rewrite fired
                // minutes before. Taken only while Codex ran nothing nearby, since Codex's approved
                // commands land in the same history without a rewrite.
                source = client
            } else {
                continue
            }
            result[index].client = source
            previous = (end, source)
        }
        return result
    }

    /// Every page the CLI has, newest first. Each call asks for what came before the last row of the
    /// one before, that instant included, and drops the rows already held from it. A page that fails
    /// leaves the newer ones in place and says where they stop. Nil rows: this core can't list them.
    static func allCommands(_ page: (_ until: String?) throws -> RTKCommandsPayload.Report?)
        -> (rows: [RTKCommandsPayload.Row]?, issue: String?)
    {
        var rows: [RTKCommandsPayload.Row] = []
        for number in 1...pageLimit {
            let report: RTKCommandsPayload.Report?
            do { report = try page(rows.last?.timestamp) } catch {
                let message = error.localizedDescription
                guard let oldest = rows.last else {
                    // Cores before 0.4.5 don't know the flag: no rows, and nothing went wrong.
                    return (nil, message.lowercased().contains("unexpected argument") ? nil : message)
                }
                return (rows, "RTK commands before \(day(oldest)) couldn't be read. \(message)")
            }
            guard let report else { return (nil, nil) }
            let held = rows.last.map { last in rows.reversed().prefix { $0.timestamp == last.timestamp }.count } ?? 0
            let older = report.commands.dropFirst(held)
            rows += older
            guard report.truncated == true, !older.isEmpty else { return (rows, nil) }
            if number == pageLimit, let oldest = rows.last {
                return (rows, "Only the latest \(rows.count.usFormatted()) RTK commands are listed, back to \(day(oldest)).")
            }
        }
        return (rows, nil)
    }

    private static func date(_ row: RTKCommandsPayload.Row) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(row.timestamp))
            ?? (try? Date.ISO8601FormatStyle().parse(row.timestamp))
    }

    private static func day(_ row: RTKCommandsPayload.Row) -> String {
        date(row)?.formatted(.dateTime.day().month(.abbreviated)) ?? row.timestamp
    }

    private static func loadCommands(decoder: JSONDecoder) -> (rows: [RecordedEvent]?, issue: String?) {
        let since = Calendar.current.date(byAdding: .day, value: -commandDays, to: .now) ?? .now
        let stamp = since.formatted(.iso8601)
        let (rows, issue) = allCommands { until in
            let data = try CoreCatalogue.run(
                ["savings", "--json", "--include-rtk-commands", "--since", stamp]
                    + (until.map { ["--until", $0] } ?? []), timeout: .read, limit: pageBytes)
            do { return try decoder.decode(RTKCommandsPayload.self, from: data).rtkCommands } catch {
                throw CoreCatalogue.Failure.failed(
                    command: "kedvio savings", reason: "It returned output this version of the app can't read.")
            }
        }
        return (
            rows?.enumerated().compactMap { index, row in
                guard let date = date(row) else { return nil }
                let event = RecordedEvent(
                    id: -1 - index, timestamp: date, client: row.codexSandbox ? "codex" : nil,
                    source: RecordedEvent.rtkCommandSource, tool: "rtk", inputBytes: 0,
                    measuredInputTokens: row.inputTokens, measuredOutputTokens: row.outputTokens,
                    outputBytes: 0, commandCategory: row.category, commandLabel: row.label,
                    rtkSavedTokens: row.savedTokens, durationMs: row.durationMs,
                    rtkExcluded: row.excludedFromTotals ?? false)
                return event.hasPlausibleCounts ? event : nil
            }, issue
        )
    }

    /// The history in range, newest first, and how many damaged lines were passed over to read it.
    static func readEvents(since start: Date, until end: Date, decoder: JSONDecoder) throws -> (events: [RecordedEvent], skipped: Int) {
        let ledger = KedvioPaths.ledger
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) { return date }
            return try Date.ISO8601FormatStyle().parse(value)
        }
        let (snapshot, skipped) = try readSnapshot(ledger, decoder: decoder)
        return (
            snapshot.enumerated().compactMap { index, value -> RecordedEvent? in
                guard value.timestamp >= start, value.timestamp <= end, value.source != "schema_compact" else { return nil }
                var event = value
                event.id = index
                return event
            }.sorted { ($0.timestamp, $0.id) > ($1.timestamp, $1.id) }, skipped
        )
    }

    struct Header: Decodable {
        struct Version: Decodable {
            let schemaVersion: Int
            let stagingBatch: String?
            let lastStagingBatch: String?
        }
        let header: Version
    }

    private static func readSnapshot(_ ledger: URL, decoder: JSONDecoder) throws -> ([RecordedEvent], Int) {
        let lock = try FileHandle(forReadingFrom: ledger.deletingPathExtension().appendingPathExtension("lock"))
        let deadline = Date.now.addingTimeInterval(0.5)
        while flock(lock.fileDescriptor, LOCK_SH | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date.now < deadline else { throw CoreCatalogue.Failure.unavailable }
            Thread.sleep(forTimeInterval: 0.005)
        }
        defer { _ = flock(lock.fileDescriptor, LOCK_UN) }
        let (header, durable, skipped) = try readLedger(ledger, decoder: decoder)
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let directory = temporary.appendingPathComponent("kedvio-metrics")
        guard isPrivateDirectory(temporary), isPrivateDirectory(directory) else { return (durable, skipped) }
        let hash = SHA256.hash(data: Data(ledger.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let (batch, sealed, skippedSealed) = try readLedger(directory.appendingPathComponent(hash + ".batch"), decoder: decoder)
        let (_, pending, skippedPending) = try readLedger(directory.appendingPathComponent(hash + ".jsonl"), decoder: decoder)
        let staged = batch?.stagingBatch == header?.lastStagingBatch ? [] : sealed
        return (
            merged(durable, with: staged + pending),
            skipped + skippedSealed + skippedPending
        )
    }

    /// The CLI's own rule, so both count the same events: it drops the oldest tool calls past 3,000
    /// first, then the oldest of everything past 10,000. The file itself can hold more for a while.
    static func merged(_ kept: [RecordedEvent], with new: [RecordedEvent]) -> [RecordedEvent] {
        let events = (kept + new).sorted { $0.timestamp < $1.timestamp }
        var surplus = events.count { $0.isToolCall } - 3_000
        return Array(
            events.filter { event in
                guard surplus > 0, event.isToolCall else { return true }
                surplus -= 1
                return false
            }.suffix(10_000))
    }

    private static func isPrivateDirectory(_ url: URL) -> Bool {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else { return false }
        return metadata.st_uid == geteuid() && metadata.st_mode & S_IFMT == S_IFDIR && metadata.st_mode & 0o077 == 0
    }

    /// One history file. A line that isn't an event is passed over and counted, as the CLI does,
    /// so it costs itself and not the rest; an unfinished last line is a write in progress and isn't
    /// counted. A newer CLI's format is told by the header's version, not by its lines.
    static func readLedger(_ url: URL, decoder: JSONDecoder) throws -> (Header.Version?, [RecordedEvent], skipped: Int) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (nil, [], 0)
        }
        let lines = data.split(separator: 10)
        guard let first = lines.first else { return (nil, [], 0) }
        let header = try decoder.decode(Header.self, from: first).header
        guard header.schemaVersion == 2 else { throw CoreCatalogue.Failure.incompatible }
        var skipped = 0
        let events = lines.dropFirst().enumerated().compactMap { index, line -> RecordedEvent? in
            do {
                let event = try decoder.decode(RecordedEvent.self, from: line)
                // An impossible size is damage too: adding a few of them up would overflow and crash.
                guard event.hasPlausibleCounts else {
                    skipped += 1
                    return nil
                }
                return event
            } catch  where index == lines.count - 2 && data.last != 10 {
                return nil
            } catch {
                skipped += 1
                return nil
            }
        }
        return (header, events, skipped)
    }
}

/// Kedvio's data folder: `KEDVIO_ROOT` when set (as the CLI honours it), else Application Support.
enum KedvioPaths {
    /// The recorded history the Activity pages read.
    static var ledger: URL { root.appendingPathComponent("metrics.jsonl") }
    static var root: URL { root(override: ProcessInfo.processInfo.environment["KEDVIO_ROOT"], home: Home.url) }

    /// Under `Home`, like everything else: asking macOS for the folder ignores `HOME`, and would
    /// show another home's history next to this one's.
    static func root(override: String?, home: URL) -> URL {
        if let override, !override.isEmpty { return URL(fileURLWithPath: override) }
        return home.appendingPathComponent("Library/Application Support/Kedvio")
    }
}
