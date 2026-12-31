import SwiftUI

/// The faint shape behind an empty card: what the data area will hold once it has data.
enum EmptyGhost {
    case none
    /// Columns on a baseline: charts (Overview, Compression).
    case bars
    /// Table rows: lists (Events).
    case rows
    /// Ranked bars from one edge: breakdowns (Clients).
    case ranked
}

/// A page's empty state: the page keeps its own chrome and only the data area becomes this card,
/// at the height of the data it stands in for. A glyph tile, a short title, one sentence on where
/// the data comes from, and at most one action that fixes the cause, over faint ghost marks in the
/// shape of that data. Anything else the state needs (a row per client, say) goes in `content`.
struct EmptyCard<Content: View, Actions: View>: View {
    /// Deprecated: every empty card is neutral now. Kept so callers compile; page briefs drop it.
    enum Tone { case accent, neutral }

    let title: String
    let detail: String
    var symbol: String?
    var tone: Tone = .accent
    var ghost: EmptyGhost = .none
    var minHeight: CGFloat?
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    init(
        _ title: String, detail: String, symbol: String? = nil, tone: Tone = .accent,
        ghost: EmptyGhost = .none, minHeight: CGFloat? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
        self.ghost = ghost
        self.minHeight = minHeight ?? (ghost == .none ? EmptyCardMetric.plainMinHeight : EmptyCardMetric.minHeight)
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            // A quiet glyph at most: never an accent tile, so the title and the action lead.
            if let symbol {
                Image(systemName: symbol)
                    .font(KedvioFont.glyphLarge)
                    .foregroundStyle(KedvioTheme.inkTertiary)
                    .frame(width: 32, height: 32)
                    .background(
                        KedvioTheme.control,
                        in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                    )
                    .padding(.bottom, KedvioTheme.Space.l)
                    .accessibilityHidden(true)
            }
            Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(KedvioFont.body).foregroundStyle(KedvioTheme.inkTertiary)
                .multilineTextAlignment(.center).lineSpacing(KedvioTheme.Space.xxs)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: EmptyCardMetric.textWidth)
                .padding(.top, KedvioTheme.Space.xs)
            if Content.self != EmptyView.self { content.frame(maxWidth: 560).padding(.top, KedvioTheme.Space.xl) }
            if Actions.self != EmptyView.self {
                HStack(spacing: KedvioTheme.Space.m) { actions }.padding(.top, KedvioTheme.Space.xl)
            }
        }
        .padding(.vertical, EmptyCardMetric.verticalPadding)
        .padding(.horizontal, KedvioTheme.Space.xxl)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background { GhostMarks(kind: ghost).padding(KedvioTheme.Metric.cardPadding) }
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
    }
}

/// A single trailing closure is the action; a card with content passes `content:` and `actions:`.
extension EmptyCard where Content == EmptyView {
    init(
        _ title: String, detail: String, symbol: String? = nil, tone: Tone = .accent,
        ghost: EmptyGhost = .none, minHeight: CGFloat? = nil, @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            title, detail: detail, symbol: symbol, tone: tone, ghost: ghost, minHeight: minHeight,
            content: { EmptyView() }, actions: actions)
    }
}

extension EmptyCard where Content == EmptyView, Actions == EmptyView {
    init(
        _ title: String, detail: String, symbol: String? = nil, tone: Tone = .accent,
        ghost: EmptyGhost = .none, minHeight: CGFloat? = nil
    ) {
        self.init(
            title, detail: detail, symbol: symbol, tone: tone, ghost: ghost, minHeight: minHeight,
            content: { EmptyView() }, actions: { EmptyView() })
    }
}

enum EmptyCardMetric {
    /// Least height of an empty card standing in for a chart or table.
    static let minHeight: CGFloat = 220
    /// Least height of a plain empty or error card.
    static let plainMinHeight: CGFloat = 180
    /// Empty and error cards: 36 above and below the text.
    static let verticalPadding: CGFloat = 36
    /// The longest line of an empty card's sentence.
    static let textWidth: CGFloat = 420
}

/// Static, faint marks in the shape of the data to come. They fade out toward the centre, so the
/// card's text always sits on clear ground. Decorative: hidden from accessibility.
struct GhostMarks: View {
    let kind: EmptyGhost
    @Environment(\.colorScheme) private var scheme

    private static let columns: [CGFloat] = [0.38, 0.62, 0.45, 0.8, 0.52, 0.7, 0.9, 0.58, 0.66, 0.48, 0.74, 0.84, 0.6, 0.92]
    private static let widths: [CGFloat] = [0.92, 0.7, 0.84, 0.6, 0.78, 0.66, 0.88, 0.56]
    private static let ranks: [CGFloat] = [0.86, 0.64, 0.48, 0.34, 0.22]

    var body: some View {
        Group {
            switch kind {
            case .none:
                EmptyView()
            case .bars:
                GeometryReader { proxy in
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(Self.columns.enumerated()), id: \.offset) { _, value in
                            UnevenRoundedRectangle(
                                topLeadingRadius: KedvioTheme.Radius.mark, topTrailingRadius: KedvioTheme.Radius.mark, style: .continuous
                            )
                            .fill(KedvioTheme.chartBase)
                            // Low columns: the shape of a chart, never a fake reading of one.
                            .frame(height: proxy.size.height * 0.55 * value)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            case .rows:
                GeometryReader { proxy in
                    let count = max(3, Int(proxy.size.height / 34))
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<count, id: \.self) { index in
                            HStack(spacing: 12) {
                                Capsule().fill(KedvioTheme.chartBase)
                                    .frame(width: proxy.size.width * 0.5 * Self.widths[index % Self.widths.count], height: 8)
                                Spacer(minLength: 0)
                                Capsule().fill(KedvioTheme.chartBase).frame(width: 56, height: 8)
                            }
                            .frame(maxHeight: .infinity)
                            if index < count - 1 { Rectangle().fill(KedvioTheme.hairline).frame(height: 1) }
                        }
                    }
                }
            case .ranked:
                GeometryReader { proxy in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(Self.ranks.enumerated()), id: \.offset) { _, value in
                            RoundedRectangle(cornerRadius: KedvioTheme.Radius.mark, style: .continuous)
                                .fill(KedvioTheme.chartBase)
                                .frame(width: proxy.size.width * value, height: 12)
                                .frame(maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        // Paper shows the same marks more strongly than Graphite, so it takes a lighter hand.
        .opacity((kind == .bars ? 0.55 : 0.7) * (scheme == .light ? 0.75 : 1))
        .mask {
            EllipticalGradient(
                stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 0.95)],
                center: .center)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The one error state: the empty card's frame with a danger glyph, "Couldn't read <thing>", the
/// CLI's own message (selectable, three lines, the rest behind Show details), Retry and Copy.
/// Use it where there is no data to keep; when stale data is on screen use `PageStatus.failed`.
struct ErrorCard: View {
    let title: String
    let message: String
    var retry: (() -> Void)?
    /// Replaces Retry when the fix is somewhere else (Open setup).
    var action: (label: String, perform: () -> Void)?
    /// The file at fault, offered in Finder beside Retry.
    var file: URL?
    var minHeight: CGFloat = EmptyCardMetric.plainMinHeight
    @StateObject private var details = PopoverState()

    init(
        _ title: String, message: String, minHeight: CGFloat = EmptyCardMetric.plainMinHeight,
        file: URL? = nil, retry: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.minHeight = minHeight
        self.file = file
        self.retry = retry
    }

    /// No Kedvio CLI: the one failure with its own words and the setup action.
    static func missingCLI(openSetup: @escaping () -> Void) -> ErrorCard {
        var card = ErrorCard("Kedvio CLI not found", message: CLIMessage.text(for: CoreCatalogue.Failure.missingCLI))
        card.action = ("Open setup", openSetup)
        return card
    }

    private var long: Bool { message.count > 240 || message.filter { $0 == "\n" }.count > 2 }

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "xmark.octagon")
                .font(KedvioFont.glyphLarge)
                .foregroundStyle(KedvioTheme.danger)
                .padding(.bottom, KedvioTheme.Space.m)
                .accessibilityHidden(true)
            Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(details.shown ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: EmptyCardMetric.textWidth)
                .padding(.top, KedvioTheme.Space.xs)
            if long {
                Button(details.shown ? "Hide details" : "Show details") {
                    withAnimation(KedvioMotion.disclosure) { details.shown.toggle() }
                }
                .buttonStyle(.kedvioGhostSmall)
                .padding(.top, KedvioTheme.Space.xs)
            }
            HStack(spacing: KedvioTheme.Space.m) {
                if let action {
                    Button(action.label, action: action.perform).buttonStyle(.kedvioSecondary)
                } else if let retry {
                    Button("Retry", action: retry).buttonStyle(.kedvioSecondary)
                }
                if let file {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.kedvioSecondary)
                }
                Button("Copy message") { Pasteboard.copy(message) }.buttonStyle(.kedvioGhost)
            }
            .padding(.top, KedvioTheme.Space.xl)
        }
        .padding(.vertical, EmptyCardMetric.verticalPadding)
        .padding(.horizontal, KedvioTheme.Space.xxl)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .modifier(SurfaceCard())
        .accessibilityElement(children: .contain)
    }
}

/// An error inside a form, row or sheet: a warning glyph and the message in `danger`, selectable,
/// up to three lines, with Copy (and Retry when given).
struct InlineError: View {
    let message: String
    var retry: (() -> Void)?

    init(_ message: String, retry: (() -> Void)? = nil) {
        self.message = message
        self.retry = retry
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: KedvioTheme.Space.s) {
            Image(systemName: "exclamationmark.triangle").font(KedvioFont.glyphSmall)
                .foregroundStyle(KedvioTheme.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.danger)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: KedvioTheme.Space.m)
            HStack(spacing: KedvioTheme.Space.xs) {
                if let retry { Button("Retry", action: retry).buttonStyle(.kedvioGhostSmall) }
                Button("Copy") { Pasteboard.copy(message) }.buttonStyle(.kedvioGhostSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Error: " + message)
    }
}

// MARK: - Loading

/// The loading shimmer: `skeleton → skeletonHighlight → skeleton`, 1.4 s, repeating. Static under
/// Reduce Motion and while the window is not active.
struct ShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active
    @StateObject private var phase = ShimmerPhase()

    func body(content: Content) -> some View {
        let moving = !reduceMotion && active != .inactive
        content
            .overlay {
                if moving {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [KedvioTheme.skeleton, KedvioTheme.skeletonHighlight, KedvioTheme.skeleton],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 2.4)
                        .offset(x: phase.start ? -proxy.size.width * 1.4 : 0)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                    .onAppear {
                        withAnimation(KedvioMotion.shimmer) { phase.start = true }
                    }
                    .onDisappear { phase.start = false }
                }
            }
    }
}

private final class ShimmerPhase: ObservableObject {
    @Published var start = false
}

/// One skeleton block.
struct SkeletonBlock: View {
    var width: CGFloat? = nil
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous)
            .fill(KedvioTheme.skeleton)
            .frame(width: width, height: height)
    }
}

/// Sizes of skeleton marks, shared so every loading state has one look.
enum SkeletonMetric {
    static let titleHeight: CGFloat = 12
    static let lineHeight: CGFloat = 5
    static let rowTextHeight: CGFloat = 10
    static let kpiValueHeight: CGFloat = 17
    static let kpiLabelHeight: CGFloat = 8
}

/// A `KPIStrip` loading: the same grid, a number bar and a label bar per cell.
struct SkeletonKPIStrip: View {
    let count: Int
    @Environment(\.pageLayout) private var layout

    init(count: Int) { self.count = count }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        let columns = KPIStrip.columns(count: count, layout: layout)
        Grid(horizontalSpacing: KedvioTheme.Stroke.edge, verticalSpacing: KedvioTheme.Stroke.edge) {
            ForEach(Array(stride(from: 0, to: max(count, 1), by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + columns, max(count, 1)), id: \.self) { _ in
                        GeometryReader { proxy in
                            VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                                SkeletonBlock(width: proxy.size.width * 0.54, height: SkeletonMetric.kpiValueHeight)
                                SkeletonBlock(width: proxy.size.width * 0.36, height: SkeletonMetric.kpiLabelHeight)
                            }
                        }
                        .modifier(ShimmerModifier())
                        .padding(.horizontal, KedvioTheme.Space.xl)
                        .padding(.vertical, KedvioTheme.Space.l)
                        .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.kpiMinHeight)
                        .background(KedvioTheme.surface)
                    }
                }
            }
        }
        .background(KedvioTheme.line)
        .clipShape(shape)
        .overlay { shape.strokeBorder(ControlEdge(quiet: KedvioTheme.line)).allowsHitTesting(false) }
        .accessibilityHidden(true)
    }
}

/// Table rows loading: a name bar and a trailing value bar per row, inside a flush card.
struct SkeletonRows: View {
    let count: Int
    var tall = false

    init(count: Int, tall: Bool = false) {
        self.count = count
        self.tall = tall
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                if index > 0 {
                    Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator).padding(
                        .leading, KedvioTheme.Space.xl)
                }
                GeometryReader { proxy in
                    HStack {
                        SkeletonBlock(width: proxy.size.width * 0.4, height: SkeletonMetric.rowTextHeight)
                        Spacer(minLength: 0)
                        SkeletonBlock(width: proxy.size.width * 0.12, height: SkeletonMetric.rowTextHeight)
                    }
                    .frame(maxHeight: .infinity)
                }
                .modifier(ShimmerModifier())
                .padding(.horizontal, KedvioTheme.Space.xl)
                .frame(height: tall ? KedvioTheme.Metric.rowTall : KedvioTheme.Metric.row)
            }
        }
        .modifier(SurfaceCard())
        .accessibilityHidden(true)
    }
}

/// A chart card loading: its height, and only the baseline.
struct SkeletonChart: View {
    var height: CGFloat = KedvioTheme.Metric.chart

    var body: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.l) {
            GeometryReader { proxy in
                SkeletonBlock(width: proxy.size.width * 0.38, height: SkeletonMetric.titleHeight)
            }
            .frame(height: SkeletonMetric.titleHeight)
            .modifier(ShimmerModifier())
            Spacer(minLength: 0)
            Rectangle().fill(KedvioTheme.chartBase).frame(height: 1)
        }
        .padding(KedvioTheme.Space.xl)
        .frame(maxWidth: .infinity)
        .frame(height: height + KedvioTheme.Space.xl * 2 + SkeletonMetric.titleHeight + KedvioTheme.Space.l)
        .modifier(SurfaceCard())
        .accessibilityHidden(true)
    }
}
