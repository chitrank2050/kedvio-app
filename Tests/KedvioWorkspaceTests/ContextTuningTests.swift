import Foundation
import Testing
@testable import KedvioWorkspace

/// Builds sessions the way the page does: points through `ContextAnalysis`.
private struct Builder {
    private(set) var points: [TranscriptTimeline.Point] = []
    private(set) var compactions: [TranscriptTimeline.Compaction] = []
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    /// One response per context, `minutes` apart. `read` is the share of input read from cache.
    mutating func session(_ id: String, contexts: [Int], minutes: Double, read: Double = 0.9, agent: Bool = false) {
        for (index, context) in contexts.enumerated() {
            points.append(.init(at: start.addingTimeInterval(Double(index) * minutes * 60), session: id,
                                model: "claude-opus-5-5", window: nil, agent: agent,
                                counts: .init(input: context, read: Int(Double(context) * read), write: nil, output: 100)))
        }
    }

    /// A compaction the client recorded, at the time of response `index` in session `id`.
    mutating func compaction(_ id: String, atResponse index: Int, minutes: Double, before: Int, after: Int) {
        compactions.append(.init(at: start.addingTimeInterval(Double(index) * minutes * 60), session: id,
                                 before: before, after: after, automatic: true))
    }

    var sessions: [ContextAnalysis.Session] {
        ContextAnalysis(timeline: TranscriptTimeline(enabled: true, points: points, compactions: compactions)).sessions
    }
}

/// Grows by `step` to `peak`, falls to `after`, and grows again to `peak`.
private func sawtooth(from start: Int, step: Int, peak: Int, after: Int) -> (contexts: [Int], drop: Int) {
    let first = Array(stride(from: start, through: peak, by: step))
    let second = Array(stride(from: after, through: peak, by: step))
    return (first + second, first.count)
}

@Suite struct CompactionReplay {
    @Test func dropThreshold() {
        #expect(ContextTuning.isDrop(40_000, 27_999))
        #expect(!ContextTuning.isDrop(40_000, 28_000))
        #expect(!ContextTuning.isDrop(39_999, 1))
    }

    private func recorded() -> [ContextAnalysis.Session] {
        var builder = Builder()
        for id in ["a", "b", "c"] {
            let run = sawtooth(from: 20_000, step: 5_000, peak: 300_000, after: 30_000)
            builder.session(id, contexts: run.contexts, minutes: 1)
            builder.compaction(id, atResponse: run.drop, minutes: 1, before: 300_000, after: 30_000)
        }
        return builder.sessions
    }

    @Test func leanestIsInsideTheRange() throws {
        let sessions = recorded()
        let result = try #require(ContextTuning.compaction(sessions, history: sessions, minimum: 100_000,
                                                           maximum: 1_000_000, now: nil, prices: .anthropic))
        #expect(!result.assumed)
        #expect(result.recorded == 3)
        #expect(result.growth == 5_000)
        #expect(result.after == 30_000)
        #expect(result.trigger == 300_000)
        #expect(!result.fromSetting)
        #expect(result.curve.extra.min() == 0)
        #expect(result.curve.extra.allSatisfy { $0.isFinite && $0 >= 0 })
        #expect((100_000...1_000_000).contains(result.curve.leanest))
        #expect(result.curve.values == result.curve.values.sorted())
    }

    @Test func noRecordsMeansAssumed() throws {
        var builder = Builder()
        builder.session("a", contexts: Array(stride(from: 20_000, through: 300_000, by: 5_000)), minutes: 1)
        let sessions = builder.sessions
        let result = try #require(ContextTuning.compaction(sessions, history: sessions, minimum: 100_000,
                                                           maximum: 1_000_000, now: nil, prices: .anthropic))
        #expect(result.assumed)
        #expect(result.recorded == 0)
        #expect(result.trigger == nil)
    }

    @Test func clientSettingIsNow() throws {
        let sessions = recorded()
        let result = try #require(ContextTuning.compaction(sessions, history: sessions, minimum: 100_000,
                                                           maximum: 1_000_000, now: 150_000, prices: .anthropic))
        #expect(result.fromSetting)
        #expect(result.trigger == 150_000)
        #expect(result.curve.values.contains(150_000))
        #expect(result.curve.nowExtra != nil)
    }

    @Test func agentsAndShortSessionsAreLeftOut() {
        var builder = Builder()
        builder.session("agent", contexts: Array(stride(from: 20_000, through: 300_000, by: 5_000)), minutes: 1, agent: true)
        builder.session("short", contexts: [50_000, 60_000], minutes: 1)
        let sessions = builder.sessions
        #expect(ContextTuning.compaction(sessions, history: sessions, minimum: 100_000,
                                         maximum: 1_000_000, now: nil, prices: .anthropic) == nil)
    }
}

@Suite struct CacheReplay {
    private func cache(minutes: Double, count: Int = 10) -> ContextTuning.Cache? {
        var builder = Builder()
        builder.session("a", contexts: (0..<count).map { 50_000 + $0 * 1_000 }, minutes: minutes)
        return ContextTuning.cache(builder.sessions, agents: false, prices: .anthropic)
    }

    @Test func shortGapsPreferFiveMinutes() throws {
        let result = try #require(cache(minutes: 1))
        #expect(result.leanest == .fiveMinutes)
        #expect(result.within5 == 1)
        #expect(result.calls == 10)
        let hour = try #require(result.extra[.oneHour])
        #expect(hour > 0)
    }

    @Test func twentyMinuteGapsPreferAnHour() throws {
        let result = try #require(cache(minutes: 20))
        #expect(result.leanest == .oneHour)
        #expect(result.within60 == 1)
        // Most input still came from cache after 20-minute pauses: the client used the hour.
        #expect(result.inferred == .oneHour)
    }

    @Test func longGapsStayFinite() throws {
        let result = try #require(cache(minutes: 90))
        #expect(result.within5 == 0)
        #expect(result.within60 == 0)
        #expect(result.leanest == .fiveMinutes)
        #expect(result.extra.values.allSatisfy { $0.isFinite })
    }

    @Test func oneResponseIsNotEnough() {
        #expect(cache(minutes: 1, count: 1) == nil)
    }
}
