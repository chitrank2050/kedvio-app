import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct OverviewTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func event(_ iso: String, client: String = "claude", input: Int = 4_000, output: Int = 400) -> RecordedEvent {
        RecordedEvent(
            timestamp: ISO8601DateFormatter().date(from: iso)!, client: client, source: "hook", tool: "fold",
            inputBytes: input, measuredInputTokens: nil, measuredOutputTokens: nil, outputBytes: output)
    }

    private func day(_ offset: Int, tokens: Int?, events: Int = 1) -> ActivityDay {
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_765_000_000))
        return ActivityDay(date: calendar.date(byAdding: .day, value: offset, to: start)!, events: events, estimatedTokens: tokens)
    }

    @Test func tokensSavedSumsPeriod() {
        let days = [day(0, tokens: 100), day(1, tokens: nil, events: 0), day(2, tokens: 250)]
        let report = ActivityReport(days: days, checkedAt: days[2].date, eventCount: 2, estimatedTokens: 350)
        #expect(report.tokensSaved(rtk: [:]) == 350)
        // RTK's estimate counts only on the report's days.
        let rtk = [days[1].date: 40, days[2].date: 10, days[0].date.addingTimeInterval(-86_400 * 5): 999]
        #expect(report.tokensSaved(rtk: rtk) == 400)
        let none = ActivityReport(days: days, checkedAt: days[2].date, eventCount: 0, estimatedTokens: nil)
        #expect(none.tokensSaved(rtk: [:]) == nil)
    }

    @Test func dayInWordsCountsRTK() {
        let days = [day(0, tokens: 114, events: 27), day(1, tokens: nil, events: 0), day(2, tokens: nil, events: 1)]
        let report = ActivityReport(days: days, checkedAt: days[2].date, eventCount: 28, estimatedTokens: 114)
        let rtk = [days[0].date: 3_186]
        #expect(report.detail(of: days[0], rtk: rtk) == "3,300 tokens saved incl. RTK estimate · 27 events")
        #expect(report.detail(of: days[0], rtk: [:]) == "114 tokens saved · 27 events")
        #expect(report.detail(of: days[1], rtk: rtk) == "No observations")
        #expect(report.detail(of: days[2], rtk: rtk) == "Estimate unavailable · 1 event")
    }

    @Test func activityDayFromRecordsBucketsByLocalDay() {
        // 23:50 and 00:10 India time are one minute apart in UTC terms but on different local days.
        let late = event("2026-12-03T18:20:00Z")  // 23:50 IST, 3 Dec
        let early = event("2026-12-03T18:40:00Z")  // 00:10 IST, 4 Dec
        let groups = Dictionary(grouping: [late, early]) { calendar.startOfDay(for: $0.timestamp) }
        #expect(groups.count == 2)
        let dayOne = calendar.startOfDay(for: late.timestamp)
        let built = ActivityDay(date: dayOne, records: groups[dayOne] ?? [])
        #expect(built.events == 1)
        #expect(built.estimatedTokens == (4_000 - 400) / 4)
        #expect(built.inputBytes == 4_000)
    }

}
