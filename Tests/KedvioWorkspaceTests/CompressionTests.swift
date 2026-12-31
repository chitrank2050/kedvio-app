import Foundation
import Testing

@testable import KedvioWorkspace

@Suite @MainActor struct CompressionTests {
    private let calendar = Calendar.current

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)))!
    }

    private func fold(_ tool: String, on offset: Int, input: Int, output: Int, failedOpen: Bool = false) -> RecordedEvent {
        RecordedEvent(
            timestamp: day(offset).addingTimeInterval(3_600), client: "codex", source: "fold", tool: tool,
            inputBytes: input, measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output,
            failedOpen: failedOpen)
    }

    private func dateText(_ offset: Int) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day(offset))
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    /// RTK's summary as the CLI reports it: an all-time total plus its daily ledger.
    private func rtk() throws -> DashboardTotals.RTK {
        let json = """
            {"status": "available", "total_commands": 900, "estimated_tokens_saved": 12000000,
             "estimated_input_tokens": 15000000, "estimated_output_tokens": 3000000,
             "daily": [
               {"date": "\(dateText(0))", "commands": 4, "input_tokens": 1000, "output_tokens": 200, "saved_tokens": 800},
               {"date": "\(dateText(-30))", "commands": 50, "input_tokens": 90000, "output_tokens": 1000, "saved_tokens": 89000}
             ]}
            """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(DashboardTotals.RTK.self, from: Data(json.utf8))
    }

    @Test func reductionPercent() {
        #expect(CompressionBreakdown.reductionPercent(before: 0, after: 0) == nil)
        #expect(CompressionBreakdown.reductionPercent(before: 0, after: 10) == nil)
        #expect(CompressionBreakdown.reductionPercent(before: 100, after: 25) == 75)
        // Output larger than input is no reduction, never a negative one.
        #expect(CompressionBreakdown.reductionPercent(before: 100, after: 150) == 0)
        let value = CompressionBreakdown.reductionPercent(before: 3, after: 1)
        #expect(value.map { !$0.isNaN && $0 > 66 && $0 < 67 } == true)
    }

    @Test func rankedTopFiveFoldsRestIntoOther() {
        let items: [(label: String, series: String, value: Int)] = [
            ("a", CompressionBreakdown.foldSeries, 70), ("b", CompressionBreakdown.foldSeries, 60),
            ("c", CompressionBreakdown.rtkSeries, 50), ("d", CompressionBreakdown.foldSeries, 40),
            ("e", CompressionBreakdown.foldSeries, 30), ("f", CompressionBreakdown.foldSeries, 20),
            ("g", CompressionBreakdown.rtkSeries, 10),
        ]
        let ranked = CompressionBreakdown.ranked(items)
        #expect(ranked.order == ["a", "b", "c", "d", "e", "Other (2)"])
        #expect(ranked.order.count <= RankedBars.slots)
        let other = ranked.segments.filter { $0.label == "Other (2)" }
        #expect(other.first { $0.series == CompressionBreakdown.foldSeries }?.value == 20)
        #expect(other.first { $0.series == CompressionBreakdown.rtkSeries }?.value == 10)
        // Five or fewer: no Other row.
        #expect(CompressionBreakdown.ranked(Array(items.prefix(5))).order == ["a", "b", "c", "d", "e"])
    }

    @Test func rtkTotalsSeparateFromRange() throws {
        let range = (-6...0).map(day)
        let records = [
            fold("fold", on: 0, input: 4_000, output: 400),
            fold("fold", on: -1, input: 2_000, output: 1_000, failedOpen: true),
            // Outside the range: must not count.
            fold("fold", on: -20, input: 900_000, output: 0),
        ]
        let lines = CompressionBreakdown.lines(records: records, rtk: try rtk(), commands: [], range: range)
        let fold = try #require(lines.first { $0.kind == .fold })
        #expect(fold.runs == 2)
        #expect(fold.before == 6_000)
        #expect(fold.failedOpen == 1)
        let engine = try #require(lines.first { $0.kind == .rtk })
        // The range's ledger day only; neither the 30-days-ago day nor the 12M all-time total.
        #expect(engine.saved == 800)
        #expect(engine.runs == 4)
        // Sorted by tokens saved: the fold saved (3,600 + 1,000) / 4 = 1,150 > 800.
        #expect(lines.map(\.kind) == [.fold, .rtk])
        // The footnote splits this range's total by source; RTK's 12M all-time total appears nowhere.
        let cells = CompressionBreakdown.figures(lines: lines, records: records, rtk: try rtk(), range: range)
        #expect(cells.first?.value == KedvioFormat.compact(1_150 + 800))
        #expect(cells.first?.note == "Folding ~\(KedvioFormat.compact(1_150)) · RTK ~800")
    }

    /// Context window's "Added by tools" is the sum of Per tool's Out column, which it opens.
    @Test func contextWindowAgreesWithPerTool() throws {
        let records = [fold("outline", on: 0, input: 4_000, output: 400), fold("bash", on: 0, input: 4_000, output: 3_600)]
        let lines = CompressionBreakdown.lines(records: records, rtk: try rtk(), commands: [], range: (-6...0).map(day))
        let rows = ContextFigures.added(lines: lines, calls: [])
        #expect(rows.map(\.name) == ["Bash", "RTK", "Outline"])
        #expect(rows.map(\.tokens) == [900, 200, 100])
    }

    @Test func rtkWithoutLedgerDaysUsesRangeCommandsOnly() throws {
        let range = (-6...0).map(day)
        var summary = try rtk()
        summary.daily = nil
        var inRange = RecordedEvent(
            timestamp: day(0), client: nil, source: RecordedEvent.rtkCommandSource, tool: nil,
            inputBytes: 0, measuredInputTokens: 500, measuredOutputTokens: 100, outputBytes: 0)
        inRange.rtkSavedTokens = 400
        var old = RecordedEvent(
            timestamp: day(-40), client: nil, source: RecordedEvent.rtkCommandSource, tool: nil,
            inputBytes: 0, measuredInputTokens: 9_000, measuredOutputTokens: 0, outputBytes: 0)
        old.rtkSavedTokens = 9_000
        let lines = CompressionBreakdown.lines(records: [], rtk: summary, commands: [inRange, old], range: range)
        #expect(lines.count == 1)
        #expect(lines.first?.saved == 400)
        #expect(CompressionBreakdown.lines(records: [], rtk: summary, commands: [], range: range).isEmpty)
    }
}
