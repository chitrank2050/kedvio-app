import AppKit
import SwiftUI

/// Whether a card should grow to the height its container offers. Only `AdaptivePair` sets it,
/// so a pair's two cards end on one line while every other card keeps its natural height.
private struct CardFillsHeightKey: EnvironmentKey { static let defaultValue = false }

/// The horizontal inset rows use inside a flush card: rows pad their own content by it so their
/// dividers, hover washes and header bands run edge to edge.
private struct RowInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

/// Width of the content column (window minus sidebar), set once by the window for every page.
private struct PageWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 900 }

extension EnvironmentValues {
    var rowInset: CGFloat {
        get { self[RowInsetKey.self] }
        set { self[RowInsetKey.self] = newValue }
    }

    var pageWidth: CGFloat {
        get { self[PageWidthKey.self] }
        set { self[PageWidthKey.self] = newValue }
    }

    var pageLayout: KedvioTheme.Layout.Width { KedvioTheme.Layout.width(pageWidth) }
    var pageGutter: CGFloat { KedvioTheme.Layout.gutter(pageLayout) }

    var cardFillsHeight: Bool {
        get { self[CardFillsHeightKey.self] }
        set { self[CardFillsHeightKey.self] = newValue }
    }
}

/// One surface per section: an optional title row (title and accessory) inside the card, then its
/// content. Never a card in a card.
struct TableContrastKey: EnvironmentKey {
    static let defaultValue = false
}

private struct EventsTablePaletteKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesEventsTablePalette: Bool {
        get { self[EventsTablePaletteKey.self] }
        set { self[EventsTablePaletteKey.self] = newValue }
    }

    var strongerTableContrast: Bool {
        get { self[TableContrastKey.self] }
        set { self[TableContrastKey.self] = newValue }
    }

    var tableRuleColor: Color {
        strongerTableContrast ? KedvioTheme.hairlineStrong : KedvioTheme.hairline
    }
}

struct KedvioCard<Content: View, Accessory: View>: View {
    @Environment(\.usesEventsTablePalette) private var usesEventsTablePalette
    @Environment(\.strongerTableContrast) private var strongerTableContrast
    let title: String?
    var padding: CGFloat = KedvioTheme.Metric.cardPadding
    /// Tables and lists: content runs edge to edge and its rows inset themselves.
    var flush = false
    var headerBottomPadding: CGFloat = 11
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @Environment(\.cardFillsHeight) private var fills

    /// The title sits inside the card, so it can never read as part of the card above.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    SectionLabel(title) { accessory }
                        .padding(.horizontal, padding - 2)
                        .padding(.top, 11)
                        .padding(.bottom, flush ? headerBottomPadding : 0)
                        .background {
                            if usesEventsTablePalette {
                                Rectangle().fill(KedvioTheme.surfaceSunken)
                            } else if flush && strongerTableContrast {
                                Rectangle().fill(KedvioTheme.surfaceRaised)
                            }
                        }
                }
                if flush {
                    content
                        .environment(\.rowInset, padding)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                } else {
                    content
                        .padding(.horizontal, padding)
                        .padding(.top, title == nil ? padding : 10)
                        .padding(.bottom, padding)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if fills { Spacer(minLength: 0) }
            }
            .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
            // Lists and tables run to the card's edge, so their bands and hovers take its corners.
            .clipShape(RoundedRectangle(cornerRadius: flush || usesEventsTablePalette ? KedvioTheme.Radius.surface : 0, style: .continuous))
            .modifier(SurfaceCard())
        }
        .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
    }
}

/// A card's title: sentence-case heading with a quiet hint or a `SectionLink` on the right.
/// Inside a card (`KedvioCard`) for data; above a group only for Settings' grouped rows.
struct SectionLabel<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    init(_ title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(KedvioFont.cardTitle)
                .foregroundStyle(KedvioTheme.ink).lineLimit(1).help(title)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            accessory
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                .controlSize(.small)
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 16)
    }
}

extension SectionLabel where Accessory == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

/// The one way to leave a card for its full page: accent text and a small chevron.
struct SectionLink: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right").font(KedvioFont.glyphSmall)
            }
            .font(KedvioFont.caption.weight(.medium))
            .foregroundStyle(KedvioTheme.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A list row: a 22pt icon, a name over a quiet second line, and trailing figures, all centred. Rows pad themselves so dividers run edge to edge.
struct ListRow<Icon: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var minHeight = KedvioTheme.Metric.row
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 9) {
            icon.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.ink).lineLimit(1).help(title)
                if let subtitle {
                    Text(subtitle).font(LegacyFont.sub).foregroundStyle(KedvioTheme.inkTertiary)
                        .lineLimit(1).truncationMode(.middle).help(subtitle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 14) { trailing }
        }
        .padding(.vertical, 5)
        .frame(minHeight: minHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The neutral icon tile for a row: a symbol on the pill fill.
struct RowSymbol: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(KedvioFont.glyphSmall)
            .foregroundStyle(KedvioTheme.inkSecondary)
            .frame(width: 22, height: 22)
            .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous))
    }
}

/// The one chip shape: 20pt capsule, 6pt dot, 11.5pt word.
struct StatusChip: View {
    let dot: Color
    let text: String
    var ink: Color = KedvioTheme.inkSecondary
    var fill: Color = KedvioTheme.control
    var outlined = false
    var hollow = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(hollow ? .clear : dot)
                .overlay { if hollow { Circle().strokeBorder(KedvioTheme.inkFaint, lineWidth: 1) } }
                .frame(width: 6, height: 6)
            Text(text).font(KedvioFont.caption.weight(.medium)).foregroundStyle(ink).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(fill))
        .overlay { if outlined { Capsule().strokeBorder(ControlEdge()) } }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// One width for the action buttons at the end of a list's rows, so a column of
/// Connect / Disconnect or Compact / Restore buttons lines up. Set on the list with `.rowActions()`.
struct RowActionWidthKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var rowActionWidth: CGFloat? {
        get { self[RowActionWidthKey.self] }
        set { self[RowActionWidthKey.self] = newValue }
    }
}
extension View {
    func rowActions(width: CGFloat = 84) -> some View { environment(\.rowActionWidth, width) }
}

/// True inside a stat strip: tiles drop their own card and become cells of one.
struct InStatStripKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inStatStrip: Bool {
        get { self[InStatStripKey.self] }
        set { self[InStatStripKey.self] = newValue }
    }
}

extension KedvioCard where Accessory == EmptyView {
    init(
        _ title: String?, padding: CGFloat = KedvioTheme.Metric.cardPadding, flush: Bool = false,
        headerBottomPadding: CGFloat = 11, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padding = padding
        self.flush = flush
        self.headerBottomPadding = headerBottomPadding
        self.accessory = EmptyView()
        self.content = content()
    }
}

extension KedvioCard {
    init(
        _ title: String?, padding: CGFloat = KedvioTheme.Metric.cardPadding, flush: Bool = false,
        headerBottomPadding: CGFloat = 11, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padding = padding
        self.flush = flush
        self.headerBottomPadding = headerBottomPadding
        self.accessory = accessory()
        self.content = content()
    }
}

/// Status badge: a symbol and a sentence-case word on a soft fill of the same hue.
struct StatusPill: View {
    enum Kind { case ok, warn, danger, neutral }
    let kind: Kind
    let text: String

    init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }

    private var tint: Color {
        switch kind {
        case .ok: KedvioTheme.signal
        case .warn: KedvioTheme.warning
        case .danger: KedvioTheme.danger
        case .neutral: KedvioTheme.inkSecondary
        }
    }

    /// A quiet chip: a dot and a word. Green is the dot alone; amber and red tint the word too.
    var body: some View {
        StatusChip(
            dot: tint, text: text,
            ink: kind == .ok ? KedvioTheme.inkSecondary : kind == .neutral ? KedvioTheme.inkTertiary : tint,
            fill: background, outlined: kind == .neutral, hollow: kind == .neutral)
    }

    private var background: Color {
        switch kind {
        case .ok: KedvioTheme.control
        case .warn: KedvioTheme.warningSoft
        case .danger: KedvioTheme.dangerSoft
        case .neutral: .clear
        }
    }
}

/// The one card ground: surface, hairline edge, 12pt continuous corners; Paper adds a soft lift.
struct SurfaceCard: ViewModifier {
    var radius: CGFloat = KedvioTheme.Radius.surface
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.strongerTableContrast) private var strongerTableContrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(KedvioTheme.surface, in: shape)
            .overlay {
                shape.strokeBorder(
                    contrast == .increased
                        ? KedvioTheme.controlBorder : strongerTableContrast ? KedvioTheme.hairlineStrong : KedvioTheme.line
                )
                .allowsHitTesting(false)
            }
    }
}

/// Every sheet sits on the raised surface rather than the system's default sheet material.
struct KedvioSheet: ViewModifier {
    func body(content: Content) -> some View {
        content
            .presentationBackground(KedvioTheme.surfaceRaised)
            .tint(KedvioTheme.accent)
    }
}

extension View {
    func kedvioSheet() -> some View { modifier(KedvioSheet()) }
}

/// Copies text to the pasteboard.
enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// A hairline-separated row inside a card.
struct CardRow<Content: View>: View {
    var first = false
    @ViewBuilder var content: Content
    @Environment(\.tableRuleColor) private var ruleColor
    @Environment(\.rowInset) private var inset
    var body: some View {
        VStack(spacing: 0) {
            // Dividers run edge to edge in a flush card; the row's content carries the inset.
            if !first { Rectangle().fill(ruleColor).frame(height: 1) }
            HStack(spacing: 9) { content }
                .padding(.vertical, 5)
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
        }
    }
}

/// A table's column-label band: one row high (40pt), a quiet fill, labels a step stronger than body captions and
/// a hairline below, running edge to edge with the row inset inside.
struct TableHeader: ViewModifier {
    @Environment(\.tableRuleColor) private var ruleColor
    @Environment(\.strongerTableContrast) private var strongerTableContrast
    @Environment(\.rowInset) private var inset
    func body(content: Content) -> some View {
        content
            .font(KedvioFont.badge)
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(KedvioTheme.inkTertiary)
            .padding(.horizontal, inset)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            // An explicit Rectangle: on macOS 26 a bare colour background fills the container's
            // rounded shape, which rounded the band's ends inside the card.
            .background(Rectangle().fill(strongerTableContrast ? KedvioTheme.surfaceRaised : KedvioTheme.surfaceSunken))
            .overlay(alignment: .bottom) { Rectangle().fill(ruleColor).frame(height: 1) }
    }
}

extension View {
    func tableHeader() -> some View { modifier(TableHeader()) }
}

/// A clickable table row that is not a system `Button`: macOS 26 paints its own rounded, inset
/// hover highlight on buttons whatever their style, and table rows must stay square. Behaves as a
/// button for VoiceOver, keyboard (Space / Return) and focus, with a square hover wash and focus ring.
struct TableRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @StateObject private var pointer = HoverState()
    @Environment(\.rowInset) private var inset
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        content
            .padding(.horizontal, inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Rectangle().fill(pointer.inside && enabled ? KedvioTheme.hover : .clear))
            .overlay { TableRowFocusRing() }
            .contentShape(Rectangle())
            .onHover { pointer.inside = $0 }
            .onDisappear { pointer.inside = false }
            .onTapGesture { if enabled { action() } }
            // Keyboard-driven focus only, so opening a page never lands a focus ring on its first row.
            .focusable(interactions: .activate)
            .focusEffectDisabled()
            .onKeyPress(.space) {
                action()
                return .handled
            }
            .onKeyPress(.return) {
                action()
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// The square signal outline a focused table row draws around itself.
private struct TableRowFocusRing: View {
    @Environment(\.isFocused) private var focused
    var body: some View {
        Rectangle().strokeBorder(focused ? KedvioTheme.accent : .clear, lineWidth: 2).allowsHitTesting(false)
    }
}

/// One cell of `SummaryTabs`: a label, a figure with its unit and a line of context.
struct SummaryTab<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    let figure: String
    let unit: String
    let detail: String
    var id: Value { value }
}

/// Summary figures that are also the table's filter: one card divided like `TileGrid`, each cell
/// a button. The chosen cell's figure is full ink with an accent rule along its foot; the rest
/// recede, so the tabs read as a summary first and a control second.
struct SummaryTabs<Value: Hashable>: View {
    let tabs: [SummaryTab<Value>]
    @Binding var selection: Value
    @Environment(\.pageWidth) private var pageWidth

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        // Two to a row on a narrow page, so figures keep their unit beside them.
        let perRow = KedvioTheme.Layout.width(pageWidth) == .compact ? 2 : tabs.count
        VStack(spacing: 1) {
            ForEach(Array(stride(from: 0, to: tabs.count, by: max(perRow, 1))), id: \.self) { start in
                HStack(spacing: 1) {
                    ForEach(tabs[start..<min(start + perRow, tabs.count)]) { tab in cell(tab) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(KedvioTheme.hairline)
        .clipShape(shape)
        .overlay { shape.strokeBorder(ControlEdge(quiet: KedvioTheme.line)).allowsHitTesting(false) }
    }

    private func cell(_ tab: SummaryTab<Value>) -> some View {
        let chosen = tab.value == selection
        return Button {
            selection = tab.value
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(tab.label)
                    .font(KedvioFont.sectionLabel)
                    .foregroundStyle(chosen ? KedvioTheme.inkSecondary : KedvioTheme.inkTertiary)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(tab.figure).font(LegacyFont.metric).tracking(LegacyFont.Tracking.metric)
                        .foregroundStyle(chosen ? KedvioTheme.ink : KedvioTheme.inkSecondary)
                        .contentTransition(.numericText())
                    Text(tab.unit).font(LegacyFont.sub).foregroundStyle(KedvioTheme.inkTertiary)
                }
                .lineLimit(1)
                .padding(.top, 5)
                Text(tab.detail).font(LegacyFont.sub).foregroundStyle(KedvioTheme.inkTertiary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .padding(.top, 2)
            }
            .monospacedDigit()
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(KedvioTheme.surface)
            .overlay(alignment: .bottom) {
                Capsule().fill(chosen ? KedvioTheme.accent : .clear)
                    .frame(height: 2).padding(.horizontal, 16).padding(.bottom, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}
