import Foundation
import Testing
@testable import KedvioWorkspace

private func status(backlog: Int?) throws -> TranscriptStatus {
    let coverage = backlog.map { #","coverage":{"backlog":\#($0)}"# } ?? ""
    return try JSONDecoder().decode(TranscriptStatus.self, from: Data(#"{"enabled":true\#(coverage)}"#.utf8))
}

private func compaction(now: Double?, nowExtra: Double?, extra: [Double] = [0.1, 0, 0.5]) -> ContextTuning.Compaction {
    .init(growth: 500, after: 37_000, reread: 0, assumed: false, observed: 1, recorded: 1, trigger: now.map(Int.init), fromSetting: false,
          curve: .init(values: [60_000, 70_000, 270_000], extra: extra, now: now, nowExtra: nowExtra, lean: 70_000...70_000),
          leanestCost: 1_000_000, compactionsAtLeanest: 4)
}

@Suite struct ContextAdviceVerdicts {
    @Test func leanerWindowCountsItsSaving() {
        let advice = ContextAdvice(compaction: compaction(now: 270_000, nowExtra: 0.5), setting: nil)
        #expect(advice.verdict == .leaner)
        #expect(advice.better == 70_000)
        #expect(advice.tokens == 500_000)
        #expect(abs(advice.fewer - 1.0 / 3) < 0.001)
        #expect(advice.limit == 70_000)
    }

    @Test func aFewPercentIsNotWorthAChange() {
        let advice = ContextAdvice(compaction: compaction(now: 70_000, nowExtra: 0.03), setting: nil)
        #expect(advice.verdict == .lean)
        #expect(advice.better == nil)
        #expect(advice.limit == 70_000)
    }

    @Test func noWindowSetMeansTheModelLimit() {
        #expect(ContextAdvice(compaction: compaction(now: nil, nowExtra: nil), setting: nil).verdict == .leaner)
        #expect(ContextAdvice(compaction: compaction(now: nil, nowExtra: nil, extra: [0.1, 0, 0]), setting: nil).verdict == .lean)
    }

    @Test func nothingIsClaimedOutsideTheReplay() {
        let below = ContextAdvice(compaction: compaction(now: 40_000, nowExtra: nil), setting: 40_000)
        #expect(below.verdict == .belowRange)
        #expect(below.better == nil)
        let none = ContextAdvice(compaction: nil, setting: 150_000)
        #expect(none.verdict == .tooLittle)
        #expect(none.now == 150_000)
        #expect(none.limit == nil)
    }

    @Test func biggestSavingLeads() {
        let big = ContextAdvice(compaction: compaction(now: 270_000, nowExtra: 0.5), setting: nil)
        let small = ContextAdvice(compaction: compaction(now: 270_000, nowExtra: 0.1), setting: nil)
        let lean = ContextAdvice(compaction: compaction(now: 70_000, nowExtra: 0), setting: nil)
        #expect(ContextRecommendations.order([.claude: small, .codex: big]) == [.codex, .claude])
        #expect(ContextRecommendations.order([.claude: lean, .codex: small]) == [.codex, .claude])
        #expect(ContextRecommendations.order([.codex: lean]) == [.codex, .claude])
        #expect(ContextRecommendations.order([:]) == [.claude, .codex])
    }
}

@Suite struct ContextClientStrips {
    @Test func everyReasonForNoCardIsNamed() {
        let little = ContextAdvice(compaction: nil, setting: nil)
        let below = ContextAdvice(compaction: compaction(now: 40_000, nowExtra: nil), setting: 40_000)
        #expect(!little.compares && !below.compares)
        #expect(ContextRecommendations.unread(nil, hasSessions: false, issue: nil).pill == "Not read yet")
        let failed = ContextRecommendations.unread(nil, hasSessions: false, issue: "No database.")
        #expect(failed.failed && failed.text == "No database.")
        #expect(ContextRecommendations.unread(little, hasSessions: false, issue: nil).pill == "Quiet")
        #expect(ContextRecommendations.unread(little, hasSessions: true, issue: nil).pill == "Not enough yet")
        #expect(ContextRecommendations.unread(below, hasSessions: true, issue: nil).text.contains("40K"))
    }

    @Test @MainActor func figuresShowToolsBeforeAnyClientIsRead() {
        let rows = [ContextFigures.Source(name: "RTK", tokens: 110_000),
                    ContextFigures.Source(name: "Outline", tokens: 21_000)]
        let cells = ContextFigures.cells(added: rows, folded: 745_000, saved: 759_000, state: ContextWindowState())
        #expect(cells.map(\.value) == ["131K", "759K", nil, nil])
        #expect(cells[0].note == "RTK ~110K · Outline ~21K")
        #expect(cells[1].note == "Folding ~745K · RTK ~14K")
        let empty = ContextFigures.cells(added: [], folded: nil, saved: nil, state: ContextWindowState())
        #expect(empty.allSatisfy { $0.value == nil })
    }
}

@Suite struct ContextRefreshLoop {
    /// Two transcripts over 200 MB once looked like "not enough sessions": reading stopped after a
    /// fixed number of calls while each round still brought more.
    @Test func longTranscriptsKeepTheLoopGoing() throws {
        let last = try status(backlog: 2)
        #expect(ContextWindowState.progressed(from: last, to: try status(backlog: 1)))
        #expect(!ContextWindowState.progressed(from: last, to: last))
        let little = ContextAdvice(compaction: nil, setting: nil)
        #expect(ContextRecommendations.unread(little, hasSessions: true, issue: nil, remaining: 2).pill == "Still reading")
        // Saved figures shown first are no verdict either.
        #expect(ContextRecommendations.unread(little, hasSessions: false, issue: nil, reading: true).pill == "Reading")
        #expect(ContextRecommendations.unread(nil, hasSessions: false, issue: nil, kept: true).pill == "Off")
    }

    @Test func refreshLoopStopsOnZeroBacklog() throws {
        #expect(!ContextWindowState.shouldContinue(status: try status(backlog: 0), idle: 1, elapsed: 1))
        #expect(!ContextWindowState.shouldContinue(status: try status(backlog: nil), idle: 1, elapsed: 1))
        #expect(ContextWindowState.shouldContinue(status: try status(backlog: 12), idle: 1, elapsed: 1))
    }

    @Test func refreshLoopStopsAtCap() throws {
        let left = try status(backlog: 40)
        #expect(ContextWindowState.shouldContinue(status: left, idle: 119, elapsed: 179))
        #expect(!ContextWindowState.shouldContinue(status: left, idle: 120, elapsed: 10))
        #expect(!ContextWindowState.shouldContinue(status: left, idle: 0, elapsed: 180))
    }
}

@Suite struct ContextFooter {
    @Test func footerCommandsOnlyForAllowedClients() {
        let none = ContextCommands.commands(allowed: [], selected: .claude)
        #expect(none == ["metrics transcripts --help"])
        let codex = ContextCommands.commands(allowed: [.codex], selected: .claude)
        #expect(codex.count == 2)
        #expect(codex.allSatisfy { $0.contains("--client codex") })
        let both = ContextCommands.commands(allowed: [.claude, .codex], selected: .codex)
        #expect(both.allSatisfy { $0.contains("--client codex") })
    }
}

@Suite struct ContextInsightFigures {
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func point(_ session: String, _ minute: Double, _ context: Int, agent: Bool = false) -> TranscriptTimeline.Point {
        .init(at: start.addingTimeInterval(minute * 60), session: session, model: "gpt-5.5", window: 400_000,
              agent: agent, counts: .init(input: context, read: context / 2, write: nil, output: 10))
    }

    @Test func contextInsightPeakAndMedian() {
        let peaks = ["a": 50_000, "b": 120_000, "c": 80_000, "d": 300_000, "e": 10_000]
        var points: [TranscriptTimeline.Point] = []
        for (offset, (session, peak)) in peaks.sorted(by: { $0.key < $1.key }).enumerated() {
            points.append(point(session, Double(offset * 10), peak / 2))
            points.append(point(session, Double(offset * 10 + 1), peak))
        }
        // An error reply with no input isn't a turn.
        points.append(point("e", 60, 0))
        let timeline = TranscriptTimeline(enabled: true, points: points, compactions: [])
        let insight = ContextInsight(client: .codex, timeline: timeline, history: timeline)
        #expect(insight.analysis.sessions.count == 5)
        #expect(insight.analysis.points.count == 10)
        #expect(insight.analysis.peak?.context == 300_000)
        #expect(insight.analysis.peak?.session == "d")
        #expect(insight.analysis.medianPeak == 80_000)
        #expect(insight.analysis.cacheShare == 0.5)
        #expect(insight.mainCache == nil)
    }

    @Test func medianOfEvenCountAverages() {
        let timeline = TranscriptTimeline(enabled: true, points: [point("a", 0, 100), point("b", 1, 300)], compactions: [])
        #expect(ContextAnalysis(timeline: timeline).medianPeak == 200)
        #expect(ContextAnalysis(timeline: nil).medianPeak == nil)
    }

    @Test func responsesSpreadByDay() {
        let dates = (0..<7).map { start.addingTimeInterval(Double($0) * 86_400) }
        let day = 1_440.0
        // 10K to 110K in one day, then a lone response on the last.
        let points = (1...11).map { point("a", day + Double($0), $0 * 10_000) } + [point("b", 6 * day, 390_000)]
        let spread = ContextSessions.spread(points, dates: dates, limit: 100_000)
        #expect(spread.days.count == 7)
        #expect(spread.days[0] == nil)
        #expect(spread.days[1] == .init(low: 20_000, typical: 60_000, high: 100_000, responses: 11))
        #expect(spread.days[6] == .init(low: 390_000, typical: 390_000, high: 390_000, responses: 1))
        // Right at the limit is within it.
        #expect((spread.past, spread.total) == (2, 12))
        #expect(ContextSessions.share(spread) == 17)
        #expect(ContextSessions.spread(points, dates: dates, limit: nil).past == 0)
    }

    @Test func subagentsAreLeftOutOfTheSpread() {
        let mixed = [point("b", 2, 90_000), point("agent", 1, 20_000, agent: true), point("a", 0, 60_000)]
        let main = ContextSessions.responses(ContextAnalysis(timeline: .init(enabled: true, points: mixed, compactions: [])))
        #expect(main.map(\.session) == ["a", "b"])
        // With nothing else recorded, subagents are what there is to show.
        let only = ContextSessions.responses(ContextAnalysis(timeline: .init(enabled: true, points: [mixed[1]], compactions: [])))
        #expect(only.count == 1)
    }

    @Test func shareNeverRoundsToAllOrNone() {
        #expect(ContextSessions.share(.init(days: [], total: 5_906, past: 5_905)) == 99)
        #expect(ContextSessions.share(.init(days: [], total: 5_906, past: 1)) == 1)
        #expect(ContextSessions.share(.init(days: [], total: 4, past: 4)) == 100)
        #expect(ContextSessions.share(.init(days: [], total: 0, past: 0)) == 0)
    }

    @Test func scaleIsRoundAndHoldsTheLimit() {
        func scale(_ high: Int, _ limit: Int?) -> [Int] {
            let day = ContextSessions.Day(low: 1, typical: 1, high: high, responses: 1)
            let scale = ContextSessions.scale(.init(days: [nil, day], total: 1, past: 0), limit: limit)
            return [scale.step, scale.top]
        }
        #expect(scale(799_000, 100_000) == [200_000, 800_000])
        #expect(scale(330_000, 90_000) == [100_000, 400_000])
        #expect(scale(30_000, 100_000) == [50_000, 150_000])
        #expect(scale(0, nil)[1] > 0)
    }
}

@Suite struct ContextTimelineDecoding {
    @Test func timelineWithDates() throws {
        let json = """
            {"schema":1,"adapter":"claude_code","enabled":true,
             "points":[{"at":"2026-12-07T02:08:00Z","session":"371e","model":"claude-opus-5-5",
                        "counts":{"input":276038,"read":275879,"write":157,"output":246}}],
             "compactions":[{"at":"2026-12-07T02:09:00Z","session":"371e","before":300000,"after":30000,"automatic":true}]}
            """
        let timeline = try ContextWindowState.decode(TranscriptTimeline.self, Data(json.utf8),
                                                     command: ["metrics", "transcripts", "timeline", "--json"])
        #expect(timeline.points.first?.context == 276_038)
        #expect(timeline.points.first?.at == Date(timeIntervalSince1970: 1_796_609_280))
        #expect(timeline.compactions.first?.automatic == true)
    }

    @Test func statusKeepsRetiredBefore() throws {
        let status = try ContextWindowState.decode(TranscriptStatus.self,
                                                   Data(#"{"enabled":true,"retired_before":"2026-11-30T10:00:00Z","coverage":{"backlog":3}}"#.utf8),
                                                   command: ["metrics", "transcripts", "status", "--json"])
        #expect(status.foldedBefore != nil)
        #expect(status.coverage?.backlog == 3)
    }

    @Test func unreadableOutputNamesTheCommand() {
        do {
            _ = try ContextWindowState.decode(TranscriptTimeline.self, Data(#"{"enabled":true,"points":"no"}"#.utf8),
                                              command: ["metrics", "transcripts", "timeline", "--json"])
            Issue.record("expected a decoding failure")
        } catch let error as CLIError {
            #expect(error.kind == .decoding)
            #expect(error.message.contains("metrics transcripts timeline"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
