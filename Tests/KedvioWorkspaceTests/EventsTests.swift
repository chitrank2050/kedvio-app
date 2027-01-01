import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct ZeroFilterTests {
    private func fold(input: Int, output: Int, failedOpen: Bool = false) -> RecordedEvent {
        var event = RecordedEvent(
            timestamp: .now, client: "claude", source: "hook", tool: "fold", inputBytes: input,
            measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output)
        event.failedOpen = failedOpen
        return event
    }

    @Test func hidesFoldsThatSavedNothingButKeepsFailures() {
        let filter = EventHistoryFilter(day: nil)
        let saving = fold(input: 4_000, output: 400)
        let rows = [saving, fold(input: 400, output: 400), fold(input: 400, output: 400, failedOpen: true)]
        filter.hideZero = true
        #expect(filter.matching(rows).count == 2)
        #expect(filter.hiddenAsZero(rows) == 1)
        filter.hideZero = false
        #expect(filter.matching(rows).count == 3)
        #expect(filter.hiddenAsZero(rows) == 0)
    }

    @Test func rewritesIgnoreIt() {
        let filter = EventHistoryFilter(day: nil)
        filter.hideZero = true
        filter.kind = .hooks
        let rewrite = RecordedEvent(
            timestamp: .now, client: "claude", source: "rtk", tool: "rtk", inputBytes: 40,
            measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 40)
        #expect(filter.matching([rewrite]).count == 1)
    }
}

@Suite @MainActor struct EventsTests {
    @Test func tableShowsTokensWithoutUnits() {
        let fold = event(id: 1, input: 4_000, output: 400)
        #expect(fold.tokenSizes?.input == "~1K tok")
        #expect(fold.tokenSizes?.output == "~100 tok")
        let command = RecordedEvent(
            id: 2, timestamp: .now, client: nil, source: RecordedEvent.rtkCommandSource, tool: "rtk",
            inputBytes: 0, measuredInputTokens: 337, measuredOutputTokens: 103, outputBytes: 0)
        #expect(command.tokenSizes?.input == "337 tok")
        #expect(command.tokenSizes?.output == "103 tok")
        #expect(event(id: 3, source: "mcp", tool: "github").tokenSizes == nil)
        #expect(EventHistoryTable.byteCount(184) == "184 B")
    }

    /// RTK 1.x leaves very large outputs out of its totals: listed with their sizes, added up nowhere.
    @Test func commandsRTKExcludesAreListedButNotCounted() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = { (extra: String) in
            Data(
                """
                {"timestamp":"2026-12-20T10:00:00Z","label":"read","category":"file","input_tokens":11000,"output_tokens":453,
                 "saved_tokens":10547,"duration_ms":5,"codex_sandbox":false\(extra)}
                """.utf8)
        }
        #expect(try decoder.decode(RTKCommandsPayload.Row.self, from: json("")).excludedFromTotals == nil)
        let unknown = String(decoding: json(""), as: UTF8.self).replacingOccurrences(of: "\"duration_ms\":5", with: "\"duration_ms\":null")
        #expect(try decoder.decode(RTKCommandsPayload.Row.self, from: Data(unknown.utf8)).durationMs == nil)
        #expect(try decoder.decode(RTKCommandsPayload.Row.self, from: json(",\"excluded_from_totals\":true")).excludedFromTotals == true)

        var small = RecordedEvent(
            id: 1, timestamp: .now, client: "claude", source: RecordedEvent.rtkCommandSource, tool: "rtk",
            inputBytes: 0, measuredInputTokens: 500, measuredOutputTokens: 100, outputBytes: 0)
        small.rtkSavedTokens = 400
        var large = RecordedEvent(
            id: 2, timestamp: .now, client: "claude", source: RecordedEvent.rtkCommandSource, tool: "rtk",
            inputBytes: 0, measuredInputTokens: 11_000, measuredOutputTokens: 453, outputBytes: 0)
        large.rtkSavedTokens = 10_547
        large.rtkExcluded = true
        #expect(large.tokenSizes?.input == "11K tok")
        #expect([small, large].compactMap(\.savedTokens) == [400])
        let total = CompressionBreakdown.topCommands([small, large], range: [Calendar.current.startOfDay(for: .now)]).rows
        #expect(total.compactMap(\.saved).reduce(0, +) == 400)
        #expect(!EventHistoryFilter(day: nil).hidesAsZero(large, kind: .all))
    }

    private func event(
        id: Int, client: String? = "claude", source: String = "hook", tool: String? = "fold",
        input: Int = 4_000, output: Int = 400, at date: Date = .now
    ) -> RecordedEvent {
        RecordedEvent(
            id: id, timestamp: date, client: client, source: source, tool: tool, inputBytes: input,
            measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output)
    }

    private var sample: [RecordedEvent] {
        var command = event(id: -1, client: nil, source: RecordedEvent.rtkCommandSource, tool: "rtk", input: 0, output: 0)
        command.commandLabel = "cargo test"
        command.rtkSavedTokens = 900
        var call = event(id: 6, source: "mcp", tool: "github", input: 2_000, output: 0)
        call.toolFailed = true
        return [
            event(id: 1), event(id: 2, client: "codex"), event(id: 3, tool: "grep"),
            event(id: 4, source: "rtk", tool: "rtk", input: 40, output: 40),
            event(id: 5, input: 400, output: 400), command, call,
        ]
    }

    @Test func filterByKindAndClient() {
        let filter = EventHistoryFilter(day: nil)
        filter.hideZero = true
        filter.kind = .folds
        filter.client = sample[0].clientName
        // Folds from that client that saved something: 1 and 3 (5 saved nothing, 2 is another client).
        #expect(filter.matching(sample).map(\.id).sorted() == [1, 3])
        filter.tool = "grep"
        #expect(filter.matching(sample).map(\.id) == [3])
        filter.query = "nothing-like-this"
        #expect(filter.matching(sample).isEmpty)
        #expect(filter.isFiltered)
        filter.clear()
        #expect(!filter.isFiltered)
        // All: folds and RTK commands, never rewrites or tool calls.
        #expect(filter.matching(sample).map(\.id).sorted() == [-1, 1, 2, 3])
    }

    @Test func sortingDefaultsToNewestAndCanOrderBySize() {
        let newest = Date(timeIntervalSince1970: 200)
        let rows = [
            event(id: 1, input: 400, output: 300, at: newest),
            event(id: 2, input: 700, output: 100, at: newest.addingTimeInterval(-1)),
        ]
        let filter = EventHistoryFilter(day: nil)
        filter.hideZero = false

        #expect(filter.order == .newest)
        #expect(filter.matching(rows).map(\.id) == [1, 2])
        filter.order = .input
        #expect(filter.matching(rows).map(\.id) == [2, 1])
        filter.order = .output
        #expect(filter.matching(rows).map(\.id) == [1, 2])
    }
}
