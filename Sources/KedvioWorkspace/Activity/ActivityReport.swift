import Foundation

struct ActivityDay: Identifiable {
    let date: Date
    let events: Int
    let estimatedTokens: Int?
    var inputBytes: Int? = nil
    var outputBytes: Int? = nil
    var id: Date { date }
}

struct ActivityReport {
    let days: [ActivityDay]
    let checkedAt: Date

    let eventCount: Int
    let estimatedTokens: Int?
    var ledgerMissing = false
    /// Events that carry savings: folds, conversions and RTK rewrites. MCP tool calls are costs,
    /// not savings, so they are kept apart in `toolCalls` (Kedvio CLI 0.4.6 and later).
    var recordedEvents: [RecordedEvent]? = nil
    var toolCalls: [RecordedEvent]? = nil
    /// Damaged lines passed over in the history file; everything else in it is counted.
    var skippedLines = 0

    static func load(dayCount: Int = 7) async throws -> ActivityReport {
        let calendar = Calendar.current
        let checkedAt = Date.now
        let today = calendar.startOfDay(for: checkedAt)
        return try await Task.detached(priority: .userInitiated) {
            let executable = try CoreCatalogue.resolveExecutable()
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            func read(from start: Date, through end: Date) throws -> ReportPayload {
                let output = try CoreCatalogue.run(
                    [
                        "savings", "--json",
                        "--since", formatter.string(from: start),
                        "--until", formatter.string(from: end),
                    ], executable: executable, timeout: .read)
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let result = try decoder.decode(ReportPayload.self, from: output)
                guard ["available", "empty", "missing", "corrupt"].contains(result.ledgerStatus) else {
                    throw CoreCatalogue.Failure.unavailable
                }
                return result
            }
            guard let start = calendar.date(byAdding: .day, value: 1 - dayCount, to: today) else {
                throw CoreCatalogue.Failure.unavailable
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let history = try? ActivitySources.readEvents(since: start, until: checkedAt, decoder: decoder)
            if let history, history.skipped > 0 {
                // The CLI stops at a damaged line, or adds up an impossible size. The app reads around both.
                return mended(
                    events: history.events.filter { !$0.isToolCall }, toolCalls: history.events.filter(\.isToolCall),
                    skipped: history.skipped, days: dayCount, checkedAt: checkedAt)
            }
            let period = try read(from: start, through: checkedAt)
            let ledger = history?.events ?? (period.ledgerStatus == "missing" ? [] : nil)
            let events = ledger?.filter { !$0.isToolCall }
            let toolCalls = ledger?.filter(\.isToolCall)
            let ledgerMissing = period.ledgerStatus == "missing" && period.eventCount == 0
            if period.ledgerStatus == "corrupt" {
                // The CLI gave up at a damaged line. The app reads around it.
                guard let history, let events else { throw CoreCatalogue.Failure.damagedHistory }
                return mended(events: events, toolCalls: toolCalls, skipped: history.skipped, days: dayCount, checkedAt: checkedAt)
            }
            let groups = events.flatMap { rows in
                rows.count == period.eventCount ? Dictionary(grouping: rows) { calendar.startOfDay(for: $0.timestamp) } : nil
            }
            let days = try ((1 - dayCount)...0).map { offset in
                guard let start = calendar.date(byAdding: .day, value: offset, to: today),
                    let next = calendar.date(byAdding: .day, value: 1, to: start)
                else {
                    throw CoreCatalogue.Failure.unavailable
                }
                if let groups { return ActivityDay(date: start, records: groups[start] ?? []) }
                let result = try read(from: start, through: min(checkedAt, next.addingTimeInterval(-0.001)))
                return ActivityDay(
                    date: start, events: result.eventCount,
                    estimatedTokens: result.eventCount > 0 ? result.estimatedTokensSaved.map { min($0, 1 << 50) } : nil,
                    // A day the CLI added up from damaged sizes; capped so that the range can't overflow.
                    inputBytes: result.inputBytes.map { min($0, 1 << 50) },
                    outputBytes: result.outputBytes.map { min($0, 1 << 50) })
            }
            return ActivityReport(
                days: days, checkedAt: checkedAt, eventCount: period.eventCount,
                estimatedTokens: period.eventCount > 0 ? period.estimatedTokensSaved : nil,
                ledgerMissing: ledgerMissing, recordedEvents: events, toolCalls: toolCalls,
                skippedLines: history?.skipped ?? 0)
        }.value
    }

    /// A report worked out from the events the app could read, for a history the CLI won't open.
    static func mended(events: [RecordedEvent], toolCalls: [RecordedEvent]?, skipped: Int, days count: Int, checkedAt: Date) -> Self {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: checkedAt)
        let groups = Dictionary(grouping: events) { calendar.startOfDay(for: $0.timestamp) }
        let days = ((1 - count)...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { ActivityDay(date: $0, records: groups[$0] ?? []) }
        let tokens = ActivityDay(date: today, records: events).estimatedTokens
        return Self(
            days: days, checkedAt: checkedAt, eventCount: events.count, estimatedTokens: tokens,
            recordedEvents: events, toolCalls: toolCalls, skippedLines: skipped)
    }

    private struct ReportPayload: Decodable {
        let ledgerStatus: String
        let eventCount: Int
        let estimatedTokensSaved: Int?
        let inputBytes: Int?
        let outputBytes: Int?
    }
}

extension ActivityReport {
    /// Tokens saved over the range: folds from the ledger plus RTK's estimate for each day. One
    /// figure for the Overview tile, the sidebar and Compression, so they never disagree.
    func tokensSaved(rtk: [Date: Int]) -> Int? {
        let commands = days.compactMap { rtk[$0.date] }
        guard estimatedTokens != nil || !commands.isEmpty else { return nil }
        // Capped, so an impossible total from the CLI can't overflow.
        return min(estimatedTokens ?? 0, 1 << 50) + commands.reduce(0, +)
    }

    /// One day's folds plus RTK; nil when neither recorded anything.
    func saved(on day: ActivityDay, rtk: [Date: Int]) -> Int? {
        guard day.estimatedTokens != nil || rtk[day.date] != nil else { return nil }
        return (day.estimatedTokens ?? 0) + (rtk[day.date] ?? 0)
    }

    /// One day in words. Folds plus RTK whichever tab the chart is on, so it matches Events.
    func detail(of day: ActivityDay, rtk: [Date: Int]) -> String {
        let saved = saved(on: day, rtk: rtk)
        guard day.events > 0 || saved != nil else { return "No observations" }
        let savings =
            saved.map { "\($0.usFormatted()) tokens saved" + ((rtk[day.date] ?? 0) > 0 ? " incl. RTK estimate" : "") }
            ?? "Estimate unavailable"
        return "\(savings) · \(day.events.usFormatted()) \(day.events == 1 ? "event" : "events")"
    }
}

extension ActivityDay {
    init(date: Date, records: [RecordedEvent]) {
        let compressed = records.filter { $0.source != "rtk" }
        let input = compressed.reduce(0) { $0 + $1.inputBytes }
        let output = compressed.reduce(0) { $0 + $1.outputBytes }
        let measuredIn = records.compactMap(\.measuredInputTokens)
        let measuredOut = records.compactMap(\.measuredOutputTokens)
        let difference = measuredIn.reduce(0, +) - measuredOut.reduce(0, +)
        let estimate: Int?
        if !measuredIn.isEmpty, !measuredOut.isEmpty, difference >= 0 {
            estimate = difference
        } else {
            estimate = input > 0 || output > 0 ? max(0, input - output) / 4 : nil
        }
        self.init(date: date, events: records.count, estimatedTokens: estimate, inputBytes: input, outputBytes: output)
    }
}
