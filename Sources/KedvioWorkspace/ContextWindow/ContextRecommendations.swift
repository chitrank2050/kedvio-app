import SwiftUI

/// What the replay says about one client's auto-compact window.
struct ContextAdvice: Equatable {
    enum Verdict: Equatable {
        /// `better` would have spent noticeably fewer tokens.
        case leaner
        /// Within `worthwhile` of the leanest window replayed: not worth a change.
        case lean
        /// The client already compacts below the smallest window Kedvio can replay.
        case belowRange
        /// No session long enough to replay.
        case tooLittle
    }

    /// Extra tokens below this are noise in an estimate, not a reason to change a setting.
    static let worthwhile = 0.03

    let verdict: Verdict
    /// The window in use; nil when the client compacts only at its model's limit.
    let now: Int?
    let better: Int?
    /// Share of the period's tokens the better window would have saved.
    let fewer: Double
    let tokens: Int
    /// The window sessions are measured against: the better one, or the current one when it is lean.
    let limit: Int?

    init(compaction: ContextTuning.Compaction?, setting: Int?) {
        guard let compaction else {
            self.init(.tooLittle, now: setting)
            return
        }
        let curve = compaction.curve
        let now = compaction.trigger
        if let now, Double(now) < curve.values.first ?? 0 {
            self.init(.belowRange, now: now, limit: now)
            return
        }
        // With no window set, or one past the model's limit, the last window replayed stands in.
        let extra = curve.nowExtra ?? curve.extra.last ?? 0
        if extra <= Self.worthwhile {
            self.init(.lean, now: now, limit: now ?? Int(curve.leanest))
        } else {
            self.init(
                .leaner, now: now, better: Int(curve.leanest), fewer: extra / (1 + extra),
                tokens: Int(compaction.leanestCost * extra), limit: Int(curve.leanest))
        }
    }

    /// Whether there is a replay to draw.
    var compares: Bool { verdict == .leaner || verdict == .lean }

    private init(_ verdict: Verdict, now: Int?, better: Int? = nil, fewer: Double = 0, tokens: Int = 0, limit: Int? = nil) {
        self.verdict = verdict
        self.now = now
        self.better = better
        self.fewer = fewer
        self.tokens = tokens
        self.limit = limit
    }
}

/// One card per client with a window to compare, biggest saving first, then a slim line for each
/// client that isn't read yet, couldn't be, or has too little: the Clients page's two shapes.
struct ContextRecommendations: View {
    @ObservedObject var state: ContextWindowState
    let retry: () -> Void

    var body: some View {
        let advice = state.advice
        let clients = Self.order(advice)
        let compared = clients.filter { advice[$0]?.compares == true }
        let primary = compared.first { advice[$0]?.verdict == .leaner }
        if compared.count == 2 {
            AdaptivePair {
                card(compared[0], advice, primary)
            } trailing: {
                card(compared[1], advice, primary)
            }
        } else if let only = compared.first {
            card(only, advice, primary, wide: true)
        }
        ForEach(clients.filter { !compared.contains($0) }, id: \.self) { strip($0, advice[$0]) }
    }

    /// Biggest saving first, then clients already lean, then those with nothing to say yet.
    nonisolated static func order(_ advice: [TranscriptClient: ContextAdvice]) -> [TranscriptClient] {
        func rank(_ client: TranscriptClient) -> Int {
            switch advice[client]?.verdict {
            case .leaner: 0
            case .lean, .belowRange: 1
            case .tooLittle: 2
            case nil: 3
            }
        }
        let place = Dictionary(uniqueKeysWithValues: TranscriptClient.allCases.enumerated().map { ($1, $0) })
        return TranscriptClient.allCases.sorted {
            (rank($0), -(advice[$0]?.tokens ?? 0), place[$0] ?? 0) < (rank($1), -(advice[$1]?.tokens ?? 0), place[$1] ?? 0)
        }
    }

    @ViewBuilder private func card(
        _ client: TranscriptClient, _ advice: [TranscriptClient: ContextAdvice],
        _ primary: TranscriptClient?, wide: Bool = false
    ) -> some View {
        if let own = advice[client], let insight = state.readings[client]?.insight, let compaction = insight.compaction {
            AdviceCard(
                client: client, advice: own, insight: insight, compaction: compaction, days: state.days,
                primary: client == primary, wide: wide
            ) { state.consent = TranscriptChange(client: client, enabled: false) }
        }
    }

    private func strip(_ client: TranscriptClient, _ advice: ContextAdvice?) -> some View {
        let reading = state.readings[client]
        let words = Self.unread(
            advice, hasSessions: reading?.insight.analysis.points.isEmpty == false, issue: reading?.issue,
            remaining: reading?.remaining, kept: (reading?.status?.accepted ?? 0) > 0,
            reading: reading?.provisional == true)
        return ClientStrip(name: client.name, pill: StatusPill(words.failed ? .danger : .neutral, words.pill), text: words.text) {
            if advice == nil {
                if words.failed {
                    Button("Try again", action: retry).buttonStyle(.kedvioSecondary)
                } else {
                    // Equal choices, so equal buttons: neither client is the page's main action.
                    Button("Allow") { state.consent = TranscriptChange(client: client) }
                        .buttonStyle(.kedvioSecondary)
                        .accessibilityLabel("Allow \(client.name)")
                        .help(
                            "You review the change first. Kedvio reads token counts\(client == .codex ? " and limits" : "") from \(client.root)."
                        )
                }
            } else {
                TurnOffButton(client: client) { state.consent = TranscriptChange(client: client, enabled: false) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Why a client has no card: its state in a word or two, and a sentence.
    nonisolated static func unread(
        _ advice: ContextAdvice?, hasSessions: Bool, issue: String?,
        remaining: Int? = nil, kept: Bool = false, reading: Bool = false
    ) -> (pill: String, text: String, failed: Bool) {
        guard let advice else {
            return issue.map { ("Couldn't read", $0, true) }
                ?? (kept ? ("Off", "Not read any more. Counts read before are kept; allow to carry on from there.", false) : nil)
                ?? ("Not read yet", "Allow to find its leanest auto-compact window. Numbers only, never what was written.", false)
        }
        if advice.verdict == .belowRange {
            return (
                "Can't compare", "Compacts at \(KedvioFormat.compact(advice.now ?? 0)), smaller than any window Kedvio can replay.", false
            )
        }
        // Sessions may be in what is left, so this isn't a verdict on them yet.
        if reading { return ("Reading", "Looking for new sessions…", false) }
        if let remaining {
            return (
                "Still reading", "\(remaining.usFormatted()) long transcript\(remaining == 1 ? "" : "s") left. Refresh to carry on.", false
            )
        }
        return hasSessions
            ? ("Not enough yet", "Needs a session with at least three responses to compare windows.", false)
            : ("Quiet", "Allowed, no sessions in this range.", false)
    }
}

// MARK: - Client card

/// Takes permission back, as quiet as a link: always there, never the card's main action.
private struct TurnOffButton: View {
    let client: TranscriptClient
    let action: () -> Void

    var body: some View {
        Button("Turn off", action: action).buttonStyle(.kedvioGhostSmall)
            .accessibilityLabel("Turn off reading \(client.name)")
            .help("Stops reading \(client.name)'s transcripts. Counts already read stay on this Mac.")
    }
}

/// Copies a line and says so in place for a moment.
private struct CopyButton: View {
    let copy: ContextCopy
    var primary = false
    var small = false
    @StateObject private var copied = HoverState()

    var body: some View {
        let button = Button {
            Pasteboard.copy(copy.text)
            copied.inside = true
        } label: {
            // The resting label holds the width, so the button never jumps.
            Text(copy.label).opacity(copied.inside ? 0 : 1)
                .overlay { if copied.inside { Text("Copied") } }
        }
        .help(copy.help)
        .accessibilityLabel(copied.inside ? "Copied" : copy.label)
        .task(id: copied.inside) {
            guard copied.inside, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            copied.inside = false
        }
        if primary {
            button.buttonStyle(.kedvioPrimary)
        } else if small {
            button.buttonStyle(.kedvioSecondarySmall)
        } else {
            button.buttonStyle(.kedvioSecondary)
        }
    }
}

/// A line to paste into the client. Kedvio never edits the setting itself.
struct ContextCopy: Equatable {
    let label: String
    let text: String
    let help: String

    static func window(_ client: TranscriptClient, _ value: Int) -> ContextCopy {
        client == .claude
            ? ContextCopy(
                label: "Copy /autocompact", text: "/autocompact \(value)",
                help: "Copies /autocompact \(value). Run it in Claude Code to save the window.")
            : ContextCopy(
                label: "Copy setting", text: "model_auto_compact_token_limit = \(value)",
                help: "Copies model_auto_compact_token_limit = \(value) for \(Home.abbreviate(client.folder))/config.toml.")
    }
}

/// Set like a Clients card: figure over its label with a meter beside it, a titled chart, then
/// what to do about it.
private struct AdviceCard: View {
    let client: TranscriptClient
    let advice: ContextAdvice
    let insight: ContextInsight
    let compaction: ContextTuning.Compaction
    let days: Int
    let primary: Bool
    /// The only card: summary beside the chart, as Clients lays out a lone client.
    let wide: Bool
    let turnOff: () -> Void
    @Environment(\.cardFillsHeight) private var fills
    @Environment(\.pageLayout) private var layout
    @StateObject private var hover = ChartHover()

    private var detail: String {
        let responses = insight.analysis.points.count
        let sessions = ContextSessions.conversations(insight.analysis).count
        let counted = "\(responses.usFormatted()) response\(responses == 1 ? "" : "s")"
        // Beside the pill and Turn off, a narrow card has room for the responses only.
        return layout != .wide ? counted : "\(counted) · \(sessions.usFormatted()) session\(sessions == 1 ? "" : "s")"
    }

    /// Where the current window comes from.
    private var source: String {
        if insight.compactSetting != nil {
            return client == .claude ? "Set in Claude Code settings" : "Set in Codex's config.toml"
        }
        return advice.now == nil ? "\(client.name)'s default" : "\(client.name)'s default, as seen when it compacted"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ClientHeader(name: client.name, detail: detail) {
                StatusPill(
                    .ok,
                    advice.verdict == .lean
                        ? "Already lean" : "\(max(1, Int((advice.fewer * 100).rounded())))% fewer" + (layout == .wide ? " tokens" : ""))
                TurnOffButton(client: client, action: turnOff)
            }
            CardRule()
            if wide, layout == .wide {
                HStack(alignment: .top, spacing: KedvioTheme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: 12) {
                        summary
                        cache
                        sentence
                    }.frame(width: 300, alignment: .leading)
                    curve
                }
            } else {
                HStack(alignment: .top, spacing: KedvioTheme.Space.xl) {
                    summary
                    Spacer(minLength: 0)
                    cache.frame(maxWidth: 220)
                }
                curve.padding(.top, 12)
                sentence.padding(.top, 12)
            }
            ForEach(CacheLine.changes(client: client, insight: insight)) { CacheRow(line: $0) }
            if fills { Spacer(minLength: 0) }
            CardRule()
            footer
        }
        .monospacedDigit()
        .padding(KedvioTheme.Metric.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
                let now = advice.now.map { KedvioFormat.compact($0) } ?? "Default"
                if let better = advice.better {
                    Text(now).strikethrough().foregroundStyle(KedvioTheme.inkTertiary)
                    Image(systemName: "arrow.right").font(KedvioFont.glyph).foregroundStyle(KedvioTheme.inkFaint)
                    Text(KedvioFormat.compact(better)).foregroundStyle(KedvioTheme.signal)
                } else {
                    Text(now).foregroundStyle(KedvioTheme.ink)
                }
            }
            .font(KedvioFont.metric).lineLimit(1)
            Text("Auto-compact at").font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
        }
        .fixedSize()
        .help(source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Auto-compact window")
        .accessibilityValue(
            "Now \(advice.now.map { KedvioFormat.compact($0) } ?? "the default")"
                + (advice.better.map { ", recommended \(KedvioFormat.compact($0))" } ?? ""))
    }

    private var cache: some View {
        Meter(label: "Read from cache", value: insight.analysis.cacheShare)
            .help("Share of input \(client.name) read back from its prompt cache, at a tenth of the cost.")
    }

    private var curve: some View {
        VStack(spacing: KedvioTheme.Space.s) {
            HStack {
                Text("Extra tokens by window")
                Spacer()
                Text(readout).foregroundStyle(hover.index == nil ? KedvioTheme.inkTertiary : KedvioTheme.ink)
            }
            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
            ReplayCurve(curve: compaction.curve, lean: advice.verdict == .lean, hover: hover)
        }
    }

    private var sentence: some View {
        Text(Self.sentence(compaction))
            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .help(Self.detail(compaction))
    }

    private var footer: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            if let better = advice.better {
                (Text("~" + KedvioFormat.compact(advice.tokens)).fontWeight(.semibold).foregroundColor(KedvioTheme.ink)
                    + Text(" fewer in \(days) days").foregroundColor(KedvioTheme.inkTertiary))
                Spacer(minLength: KedvioTheme.Space.m)
                CopyButton(copy: .window(client, better), primary: primary)
            } else {
                Text(source).foregroundStyle(KedvioTheme.inkTertiary)
                Spacer(minLength: 0)
            }
        }
        .font(KedvioFont.caption).lineLimit(1)
        .frame(minHeight: KedvioTheme.Metric.control)
    }

    private var readout: String {
        let curve = compaction.curve
        guard let index = hover.index, curve.values.indices.contains(index) else {
            return "Fewest at \(KedvioFormat.compact(Int(curve.leanest)))"
        }
        let extra = curve.extra[index]
        return KedvioFormat.compact(Int(curve.values[index])) + ": "
            + (extra <= 0 ? "fewest tokens" : "+" + ContextFormat.percent(extra) + " tokens")
    }

    /// How these sessions behave, and what the estimate leaves out.
    static func sentence(_ compaction: ContextTuning.Compaction) -> String {
        let growth = "Conversations grow \(KedvioFormat.compact(compaction.growth)) tokens a response"
        let after = KedvioFormat.compact(compaction.after)
        return growth
            + (compaction.assumed
                ? ". None compacted yet, so this assumes one leaves about \(after)." : " and a compaction leaves about \(after).")
            + " What the agent forgets isn't measured."
    }

    /// The rest of the working, on hover.
    static func detail(_ compaction: ContextTuning.Compaction) -> String {
        let times = compaction.compactionsAtLeanest
        var text =
            "At \(KedvioFormat.compact(Int(compaction.curve.leanest))) these sessions would compact \(times.usFormatted()) time\(times == 1 ? "" : "s"); they compacted \(compaction.observed.usFormatted())."
        if compaction.reread > 0 {
            text += " Reading back what a compaction dropped costs about \(KedvioFormat.compact(compaction.reread)) tokens."
        }
        return text
    }
}

/// A prompt cache lifetime worth changing.
struct CacheLine: Identifiable, Equatable {
    let id: String
    let text: String
    let help: String
    let copy: ContextCopy

    static func name(_ lifetime: ContextTuning.Cache.Lifetime) -> String {
        lifetime == .fiveMinutes ? "5 min" : "1 hour"
    }

    /// Codex manages its own prompt cache, so it never has one.
    static func changes(client: TranscriptClient, insight: ContextInsight) -> [CacheLine] {
        guard client == .claude else { return [] }
        let scopes = [
            ("Main", insight.mainCache, insight.mainCacheSetting, "promptCacheTtl"),
            ("Subagents", insight.agentCache, insight.agentCacheSetting, "subagentPromptCacheTtl"),
        ]
        var change: [CacheLine] = []
        for case (let scope, let cache?, let setting, let key) in scopes {
            let now = setting.flatMap(ContextTuning.Cache.Lifetime.init(rawValue:)) ?? cache.inferred
            let best = cache.leanest
            let extra = cache.extra.values.max() ?? 0
            if now != best, extra > ContextAdvice.worthwhile {
                let line = "\"\(key)\": \"\(best.rawValue)\""
                change.append(
                    CacheLine(
                        id: key,
                        text: now.map { "\(scope) \(name($0)) → \(name(best)), \(ContextFormat.percent(extra / (1 + extra))) fewer tokens" }
                            ?? "\(scope): \(name(best)) spends the fewest tokens",
                        help:
                            "\(ContextFormat.percent(cache.within5)) of responses came within 5 minutes of the one before, \(ContextFormat.percent(cache.within60)) after 5 to 60 minutes.",
                        copy: ContextCopy(
                            label: "Copy", text: line, help: "Copies \(line) for \(Home.abbreviate(client.folder))/settings.json.")))
            }
        }
        return change
    }
}

private struct CacheRow: View {
    let line: CacheLine

    var body: some View {
        HStack(spacing: KedvioTheme.Space.m) {
            Text("Prompt cache").font(KedvioFont.control).foregroundStyle(KedvioTheme.ink).fixedSize()
            Text(line.text).font(KedvioFont.caption).monospacedDigit().foregroundStyle(KedvioTheme.inkSecondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: KedvioTheme.Space.m)
            CopyButton(copy: line.copy, small: true)
        }
        .frame(minHeight: KedvioTheme.Metric.controlSmall)
        .padding(.top, KedvioTheme.Space.l)
        .help(line.help)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Replay curve

/// Extra tokens over the leanest window, across the windows replayed: green at the fewest, the
/// accent where the client is now, with the waste between them filled.
private struct ReplayCurve: View {
    let curve: ContextTuning.Curve
    let lean: Bool
    @ObservedObject var hover: ChartHover

    private static let inset: CGFloat = 6
    private static let labelHeight: CGFloat = 18

    /// Centres for two labels under their marks: kept inside the width and `gap` apart.
    nonisolated static func labels(
        _ best: CGFloat, _ now: CGFloat, widths: (CGFloat, CGFloat), width: CGFloat,
        gap: CGFloat = 10
    ) -> (CGFloat, CGFloat) {
        var first = min(max(best, widths.0 / 2), width - widths.0 / 2)
        var second = min(max(now, widths.1 / 2), width - widths.1 / 2)
        let apart = (widths.0 + widths.1) / 2 + gap
        if second >= first, second - first < apart {
            second = min(first + apart, width - widths.1 / 2)
            first = min(first, second - apart)
        } else if first > second, first - second < apart {
            first = min(second + apart, width - widths.0 / 2)
            second = min(second, first - apart)
        }
        return (first, second)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let base = proxy.size.height - Self.labelHeight
            let low = curve.values.first ?? 0
            let high = curve.values.last ?? 1
            let top = max(curve.extra.max() ?? 0, 0.02)
            let x = { (value: Double) in Self.inset + CGFloat((value - low) / max(high - low, 1)) * (width - Self.inset * 2) }
            let y = { (extra: Double) in base - (base - Self.inset) * CGFloat(extra / top) }
            let points = zip(curve.values, curve.extra).map { CGPoint(x: x($0), y: y($1)) }
            // No window set means the last one replayed, the model's own limit.
            let nowValue = curve.now.map { min($0, high) } ?? high
            let nowPoint = CGPoint(x: x(nowValue), y: y(curve.nowExtra ?? curve.extra.last ?? 0))
            let best = CGPoint(x: x(curve.leanest), y: base)
            let nowColour = lean ? KedvioTheme.signal : KedvioTheme.ink
            ZStack(alignment: .topLeading) {
                Rectangle().fill(KedvioTheme.line).frame(height: KedvioTheme.Stroke.edge).offset(y: base)
                if !lean {
                    let from = min(best.x, nowPoint.x)
                    let to = max(best.x, nowPoint.x)
                    Path { path in
                        path.move(to: CGPoint(x: from, y: base))
                        for point in points where point.x >= from && point.x <= to { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: to, y: base))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [KedvioTheme.accent.opacity(0.28), KedvioTheme.accent.opacity(0.02)],
                            startPoint: .top, endPoint: .bottom))
                }
                Path { path in path.addLines(points) }
                    .stroke(
                        stroke(best: best.x / max(width, 1)),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let index = hover.index, points.indices.contains(index) {
                    Rectangle().fill(KedvioTheme.inkFaint).frame(width: KedvioTheme.Stroke.edge, height: base)
                        .offset(x: points[index].x)
                    dot(KedvioTheme.accent, at: points[index], size: 9)
                }
                if !lean { dot(KedvioTheme.signal, at: best) }
                dot(nowColour, at: nowPoint)
                names(best: best.x, now: nowPoint.x, width: width, y: base + Self.labelHeight / 2 + 2)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hover.index = points.indices.min { abs(points[$0].x - location.x) < abs(points[$1].x - location.x) }
                case .ended:
                    hover.index = nil
                }
            }
        }
        .frame(height: 80 + Self.labelHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Extra tokens by auto-compact window")
        .accessibilityValue(
            "Fewest at \(KedvioFormat.compact(Int(curve.leanest)))"
                + (curve.now.map { ", now \(KedvioFormat.compact(Int($0)))" } ?? ""))
    }

    private func stroke(best: CGFloat) -> LinearGradient {
        guard !lean else { return LinearGradient(colors: [KedvioTheme.dataMid], startPoint: .leading, endPoint: .trailing) }
        return LinearGradient(
            stops: [
                .init(color: KedvioTheme.signal, location: best),
                .init(color: KedvioTheme.dataMid, location: min(1, best + 0.3)),
                .init(color: KedvioTheme.accent, location: 1),
            ],
            startPoint: .leading, endPoint: .trailing)
    }

    private func dot(_ fill: Color, at point: CGPoint, size: CGFloat = 12) -> some View {
        Circle().fill(fill)
            .overlay { Circle().strokeBorder(KedvioTheme.surface, lineWidth: 2) }
            .frame(width: size, height: size)
            .position(point)
    }

    @ViewBuilder private func names(best: CGFloat, now: CGFloat, width: CGFloat, y: CGFloat) -> some View {
        let nowText = curve.now.map { KedvioFormat.compact(Int($0)) + " now" } ?? "Default now"
        let bestText = KedvioFormat.compact(Int(curve.leanest))
        // Close enough at this size to keep two short labels apart.
        let widths = (CGFloat(bestText.count) * 6.6, CGFloat(nowText.count) * 6.6)
        let places = Self.labels(best, now, widths: widths, width: width)
        if lean {
            Text(nowText).font(KedvioFont.micro).foregroundStyle(KedvioTheme.signal).fixedSize()
                .position(x: min(max(now, widths.1 / 2), width - widths.1 / 2), y: y)
        } else {
            Text(bestText).font(KedvioFont.micro).foregroundStyle(KedvioTheme.signal).fixedSize().position(x: places.0, y: y)
            Text(nowText).font(KedvioFont.micro).foregroundStyle(KedvioTheme.inkTertiary).fixedSize().position(x: places.1, y: y)
        }
    }
}
