import Foundation

/// Replays one client's own responses under other settings to find the ones that would have spent
/// the fewest tokens. Tokens are weighed as vendors charge them: a cache read is a tenth of an input
/// token and a cache write costs more than one. Only sizes and times are used, never content, so the
/// replay measures tokens alone, not how well the agent kept its task after a compaction.
struct ContextTuning: Sendable {
    /// Cost of one setting relative to the leanest setting tried.
    struct Curve: Sendable {
        let values: [Double]
        /// Extra tokens over the leanest value tried, as a fraction (0 = leanest).
        let extra: [Double]
        let now: Double?
        let nowExtra: Double?
        /// Values within 1% of the leanest.
        let lean: ClosedRange<Double>
        var leanest: Double { values[extra.firstIndex(of: 0) ?? 0] }
    }

    struct Compaction: Sendable {
        /// Mean growth of the context per response, in tokens.
        let growth: Int
        /// Context left right after a compaction.
        let after: Int
        /// Extra context the agent reads back in the responses after a compaction.
        let reread: Int
        /// No compaction was recorded, so `after` is an assumption.
        let assumed: Bool
        /// Compactions recorded in the period.
        let observed: Int
        /// Compactions on record in all history, which calibrate `after` and `reread`.
        let recorded: Int
        /// The current window: the client setting, or where it compacted automatically.
        let trigger: Int?
        let fromSetting: Bool
        let curve: Curve
        /// Tokens the period would have spent at the leanest window, weighed as vendors charge them.
        let leanestCost: Double
        /// Compactions the replay makes at the leanest window.
        let compactionsAtLeanest: Int
    }

    struct Cache: Sendable {
        enum Lifetime: String, CaseIterable, Sendable {
            case fiveMinutes = "5m"
            case oneHour = "1h"
        }
        let calls: Int
        /// Share of responses within 5 minutes of the previous one, 5 to 60 minutes after, and later.
        let within5: Double
        let within60: Double
        /// Cost of each lifetime over the cheaper one, as a fraction.
        let extra: [Lifetime: Double]
        /// The lifetime the client used, inferred from cache reads after pauses of 6 to 60 minutes.
        let inferred: Lifetime?
        var leanest: Lifetime { extra[.fiveMinutes] == 0 ? .fiveMinutes : .oneHour }
    }

    /// Vendor weights per token, relative to an uncached input token.
    struct Prices {
        let read: Double
        let write: Double
        let writeHour: Double

        static let anthropic = Prices(read: 0.1, write: 1.25, writeHour: 2)
        /// OpenAI caches automatically: reads at a tenth, no write premium.
        static let openAI = Prices(read: 0.1, write: 1, writeHour: 1)
    }

    /// The contexts of one session, oldest first, and the minutes between responses.
    struct Run {
        let contexts: [Double]
        let gaps: [TimeInterval]
        let reads: [Double]
    }

    // MARK: Auto-compact window

    /// Replays the period's sessions under compaction windows from `minimum` to `maximum`.
    /// `history` (every session Kedvio has read) calibrates what a compaction leaves and what the
    /// agent reads back after one; only compactions the client recorded count, never a guess from a
    /// falling context. The current window is the client setting when set, otherwise the size at
    /// which the client compacted automatically.
    static func compaction(
        _ sessions: [ContextAnalysis.Session], history: [ContextAnalysis.Session],
        minimum: Double, maximum: Double, now configured: Double?,
        prices: Prices
    ) -> Compaction? {
        let runs = sessions.filter { !$0.isAgent && $0.points.count >= 3 }.map(run)
        guard !runs.isEmpty else { return nil }

        var deltas: [Double] = []
        for run in runs {
            for index in run.contexts.indices.dropFirst() where !isDrop(run.contexts[index - 1], run.contexts[index]) {
                deltas.append(max(0, run.contexts[index] - run.contexts[index - 1]))
            }
        }
        let growth = deltas.isEmpty ? 0 : deltas.reduce(0, +) / Double(deltas.count)

        var afters: [Double] = []
        var triggers: [Double] = []
        var rereads: [Double] = []
        for session in history where !session.isAgent {
            let points = session.points
            for compaction in session.compactions {
                guard let next = points.firstIndex(where: { $0.at >= compaction.at }) else { continue }
                let after = compaction.after.map(Double.init) ?? Double(points[next].context)
                afters.append(after)
                if compaction.automatic == true, let before = compaction.before { triggers.append(Double(before)) }
                if next + 3 < points.count {
                    rereads.append(Double(points[next + 3].context - points[next].context))
                }
            }
        }
        let observed = sessions.filter { !$0.isAgent }.reduce(0) { $0 + $1.compactions.count }
        let recorded = afters.count
        let assumed = afters.isEmpty
        let after = median(afters) ?? min(maximum * 0.25, 60_000)
        let reread = max(0, (rereads.isEmpty ? 0 : rereads.reduce(0, +) / Double(rereads.count)) - 3 * growth)
        let trigger = configured ?? median(triggers)

        // Above one and a half times the largest context seen nothing changes: no window there is
        // ever reached. The model's limit caps it.
        let largest = max(runs.flatMap(\.contexts).max() ?? 0, trigger ?? 0)
        let maximum = min(maximum, max(minimum * 2, (largest * 1.5 / 10_000).rounded(.up) * 10_000))
        let low = max(minimum, ((after + reread + 5 * growth) / 10_000).rounded(.up) * 10_000)
        guard maximum > low else { return nil }
        // Round 10K steps, so any value the page suggests is one a person would type.
        let step = max(10_000, ((maximum - low) / 48 / 10_000).rounded(.up) * 10_000)
        var values = Array(stride(from: low, through: maximum, by: step))
        if values.last != maximum { values.append(maximum) }
        if let trigger, trigger >= low, trigger <= maximum, !values.contains(trigger) { values.append(trigger) }
        values.sort()
        let results = values.map { replay(runs, window: $0, growth: growth, restart: after + reread, prices: prices) }
        let costs = results.map(\.cost)
        guard let best = costs.min(), best > 0 else { return nil }
        let extra = costs.map { max(0, $0 / best - 1) }
        let leanValues = values.indices.filter { extra[$0] <= 0.01 }.map { values[$0] }
        let nowExtra = trigger.flatMap { value in values.firstIndex(of: value).map { extra[$0] } }
        let curve = Curve(
            values: values, extra: extra, now: trigger, nowExtra: nowExtra,
            lean: (leanValues.min() ?? values[0])...(leanValues.max() ?? values[0]))
        let leanIndex = extra.firstIndex(of: 0) ?? 0
        return Compaction(
            growth: Int(growth), after: Int(after), reread: Int(reread), assumed: assumed,
            observed: observed, recorded: recorded, trigger: trigger.map(Int.init), fromSetting: configured != nil,
            curve: curve, leanestCost: best, compactionsAtLeanest: results[leanIndex].compactions)
    }

    /// Tokens a run of sessions would spend if the client compacted at `window`.
    private static func replay(
        _ runs: [Run], window: Double, growth: Double, restart: Double,
        prices: Prices
    ) -> (cost: Double, compactions: Int) {
        var cost = 0.0
        var compactions = 0
        for run in runs {
            var context = min(run.contexts[0], window)
            cost += prices.write * context
            for index in run.contexts.indices.dropFirst() {
                let previous = run.contexts[index - 1]
                let observed = run.contexts[index]
                // A compaction the client made is replaced by the window being replayed.
                let step = isDrop(previous, observed) ? growth : max(0, observed - previous)
                if context + step > window {
                    compactions += 1
                    // The summary reads the whole cached context; the next response starts cold.
                    cost += prices.read * context
                    context = min(restart, window)
                    cost += prices.write * context
                } else {
                    cost += prices.read * context + prices.write * step
                    context += step
                }
            }
        }
        return (cost, compactions)
    }

    // MARK: Prompt-cache lifetime

    /// Replays the sessions with a 5-minute and a 1-hour cache.
    static func cache(_ sessions: [ContextAnalysis.Session], agents: Bool, prices: Prices) -> Cache? {
        let runs = sessions.filter { $0.isAgent == agents && $0.points.count >= 2 }.map(run)
        let gaps = runs.flatMap(\.gaps)
        guard !gaps.isEmpty else { return nil }
        var costs: [Cache.Lifetime: Double] = [:]
        for lifetime in Cache.Lifetime.allCases {
            let (limit, write) = lifetime == .fiveMinutes ? (5.0 * 60, prices.write) : (60.0 * 60, prices.writeHour)
            var cost = 0.0
            for run in runs {
                cost += write * run.contexts[0]
                for index in run.contexts.indices.dropFirst() {
                    let previous = run.contexts[index - 1]
                    let context = run.contexts[index]
                    if run.gaps[index - 1] <= limit, !isDrop(previous, context) {
                        cost += prices.read * min(previous, context) + write * max(0, context - previous)
                    } else {
                        cost += write * context
                    }
                }
            }
            costs[lifetime] = cost
        }
        guard let best = costs.values.min(), best > 0 else { return nil }
        // After a pause the 5-minute cache can't survive, a response that still reads most of its
        // input from cache shows the 1-hour lifetime. Minute stamps make 5–6 minutes ambiguous.
        var shares: [Double] = []
        for run in runs {
            for index in run.gaps.indices where run.gaps[index] > 6 * 60 && run.gaps[index] <= 60 * 60 {
                let context = run.contexts[index + 1]
                if context > 0 { shares.append(run.reads[index + 1] / context) }
            }
        }
        let inferred = median(shares).map { $0 >= 0.5 ? Cache.Lifetime.oneHour : .fiveMinutes }
        let count = Double(gaps.count)
        return Cache(
            calls: gaps.count + runs.count,
            within5: Double(gaps.filter { $0 <= 5 * 60 }.count) / count,
            within60: Double(gaps.filter { $0 > 5 * 60 && $0 <= 60 * 60 }.count) / count,
            extra: costs.mapValues { max(0, $0 / best - 1) },
            inferred: inferred)
    }

    // MARK: Helpers

    private static func run(_ session: ContextAnalysis.Session) -> Run {
        let points = session.points
        return Run(
            contexts: points.map { Double($0.context) },
            gaps: zip(points, points.dropFirst()).map { $1.at.timeIntervalSince($0.at) },
            reads: points.map { Double($0.counts.read ?? 0) })
    }

    /// A fall of more than 30% from a sizeable context is a compaction.
    static func isDrop(_ previous: Double, _ context: Double) -> Bool {
        previous >= 40_000 && context < previous * 0.7
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Largest context the model accepts, for the replay's upper bound. Claude Opus and Sonnet take
    /// a million tokens; other Claude models 200K. Codex reports its own window.
    static func modelWindow(model: String?, reported: Int?) -> Double {
        if let reported { return Double(reported) }
        guard let model else { return 200_000 }
        return model.contains("opus") || model.contains("sonnet") ? 1_000_000 : 200_000
    }
}

/// Settings the clients read, so the page can say what "now" is. Read only; Kedvio never writes them
/// from the app.
enum ClientSettings {
    struct Claude {
        var autoCompactWindow: Int?
        var promptCacheTtl: String?
        var subagentPromptCacheTtl: String?
    }

    static func claude(folder: String = TranscriptClient.claude.folder) -> Claude {
        let url = URL(fileURLWithPath: folder + "/settings.json")
        guard let data = try? Data(contentsOf: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return Claude() }
        let env = json["env"] as? [String: Any] ?? [:]
        func window(_ value: Any?) -> Int? {
            if let number = value as? Int { return number }
            if let text = value as? String { return Int(text) }
            return nil
        }
        return Claude(
            autoCompactWindow: window(env["CLAUDE_CODE_AUTO_COMPACT_WINDOW"]) ?? window(json["autoCompactWindow"]),
            promptCacheTtl: env["CLAUDE_CODE_PROMPT_CACHE_TTL"] as? String ?? json["promptCacheTtl"] as? String,
            subagentPromptCacheTtl: env["CLAUDE_CODE_SUBAGENT_PROMPT_CACHE_TTL"] as? String
                ?? json["subagentPromptCacheTtl"] as? String)
    }

    /// `model_auto_compact_token_limit` from Codex's `config.toml`, when set at the top level.
    static func codexCompactLimit(folder: String = TranscriptClient.codex.folder) -> Int? {
        let url = URL(fileURLWithPath: folder + "/config.toml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { break }
            let parts = trimmed.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "model_auto_compact_token_limit" {
                return Int(parts[1].replacingOccurrences(of: "_", with: ""))
            }
        }
        return nil
    }
}
