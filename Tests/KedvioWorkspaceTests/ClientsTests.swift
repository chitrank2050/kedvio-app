import Foundation
import Testing
@testable import KedvioWorkspace

@Suite struct ClientBreakdownTests {
    private func event(_ hour: Int, _ tool: String) -> RecordedEvent {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour, minute: 30))!
        return RecordedEvent(timestamp: date, client: "codex", source: "hook", tool: tool, inputBytes: 0,
                             measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: 0)
    }

    @Test func countsEachLocalHourByClient() {
        let segments = ClientBreakdown.hourly([event(9, "a"), event(9, "b"), event(23, "a")])
        #expect(segments.count == 2)
        #expect(segments.first { $0.label == "09" }?.value == 2)
        #expect(segments.first { $0.label == "23" }?.value == 1)
        #expect(segments.allSatisfy { $0.series == "Codex" || !$0.series.isEmpty })
    }

    @Test func toolsRankThenFoldTheTail() {
        let records = [event(1, "rtk"), event(2, "outline"), event(3, "rtk"), event(4, "map"), event(5, "fold")]
        let kept = ClientBreakdown.tools(records, limit: 4)
        #expect(kept.order == ["rtk", "fold", "map", "outline"])
        let folded = ClientBreakdown.tools(records, limit: 3)
        #expect(folded.order == ["rtk", "fold", "Other (2 tools)"])
        #expect(folded.segments.first { $0.label == "Other (2 tools)" }?.value == 2)
        #expect(folded.segments.first { $0.label == "rtk" }?.value == 2)
    }
}

@Suite struct ClientTableTests {
    private func event(_ client: String, input: Int = 0, output: Int = 0) -> RecordedEvent {
        RecordedEvent(timestamp: Date(timeIntervalSince1970: 1_800_000_000), client: client, source: "fold",
                      tool: "fold", inputBytes: input, measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output)
    }

    @Test func sharesSumToOneHundred() {
        // Thirds would round to 33 + 33 + 33 = 99; the largest remainder takes the missing point.
        #expect(ClientBreakdown.shares([1, 1, 1]).reduce(0, +) == 100)
        #expect(ClientBreakdown.shares([2, 1, 1, 1, 1, 1]).reduce(0, +) == 100)
        #expect(ClientBreakdown.shares([7, 3]) == [70, 30])
        #expect(ClientBreakdown.shares([0, 0]) == [0, 0])
        #expect(ClientBreakdown.shares([]) == [])
        let rows = ClientBreakdown.rows([event("codex"), event("codex"), event("claude"), event("opencode")])
        #expect(rows.map(\.share).reduce(0, +) == 100)
    }

    @Test func columnsForLayout() {
        #expect(ClientBreakdown.columns(for: .wide).count == 5)
        #expect(ClientBreakdown.columns(for: .regular).count == 4)
        #expect(!ClientBreakdown.columns(for: .regular).contains(.lastActive))
        #expect(ClientBreakdown.columns(for: .compact).count == 2)
        // Savings stay visible at every width.
        let widths: [KedvioTheme.Layout.Width] = [.compact, .regular, .wide]
        #expect(widths.allSatisfy { ClientBreakdown.columns(for: $0).contains(.saved) })
    }

    @Test func tableLayoutFollowsSharedBreakpoints() {
        #expect(BreakdownTable.layout(1120) == .wide)
        #expect(BreakdownTable.layout(KedvioTheme.Layout.table) == .wide)
        #expect(BreakdownTable.layout(680) == .regular)
        #expect(BreakdownTable.layout(492) == .compact)
    }

    @Test func rowsRankByEventsAndCarrySavings() {
        let rows = ClientBreakdown.rows([event("codex", input: 4_000, output: 400), event("codex"), event("claude")])
        #expect(rows.map(\.events) == [2, 1])
        #expect(rows.first?.name == "Codex")
        #expect(rows.first?.saved == 900)
        #expect(ClientBreakdown.idle(rows) == [.openCode])
    }

    @Test func lastActiveIsShort() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ClientBreakdown.lastActive(now.addingTimeInterval(-20), now: now) == "now")
        #expect(ClientBreakdown.lastActive(now.addingTimeInterval(-12 * 60), now: now) == "12m ago")
        #expect(ClientBreakdown.lastActive(now.addingTimeInterval(-3 * 3_600), now: now) == "3h ago")
        #expect(ClientBreakdown.lastActive(now.addingTimeInterval(-2 * 86_400), now: now) == "2d ago")
    }
}
