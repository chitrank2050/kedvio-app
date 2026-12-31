import AppKit
import SwiftUI

/// Label, one value and one line of context. Never a bare number. (Monoline stat order.)
struct ContextTile: View {
    let label: String
    let value: String?
    let context: String
    var contextTint: Color? = nil
    /// Where the figure comes from, shown on hover.
    var help: String? = nil
    /// Money in the savings green.
    var valueTint: Color? = nil
    /// A share (0…1) drawn as a thin bar under the context.
    var meter: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value ?? "—")
                .font(KedvioFont.metric)
                .tracking(KedvioFont.Tracking.metric).lineLimit(1)
                .foregroundStyle(valueTint ?? KedvioTheme.ink)
            Text(label)
                .font(KedvioFont.sectionLabel)
                .foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                .padding(.top, KedvioTheme.Space.s)
            Text(context)
                .font(KedvioFont.caption)
                .foregroundStyle(contextTint ?? KedvioTheme.inkTertiary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.top, KedvioTheme.Space.xs)
            if let meter {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        MeterTrack()
                        Capsule().fill(KedvioTheme.signal).frame(width: proxy.size.width * min(max(meter, 0), 1))
                    }
                }
                .frame(height: 4)
                .padding(.top, 8)
                .accessibilityHidden(true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .padding(.vertical, KedvioTheme.Space.xxs)
        .modifier(TileGround())
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// The exact `kedvio` command behind an action, monospaced on a sunken chip. Click to copy.
struct CommandChip: View {
    let command: String
    /// For a command that works on the folder it runs in: where to go first.
    var folder: String? = nil

    private var start: String { (folder.map { "cd \(KedvioCLI.display([$0])) && " } ?? "") + "kedvio" }

    var body: some View {
        Button {
            Pasteboard.copy(start + " " + command)
        } label: {
            HStack(spacing: 4) {
                Text(start).lineLimit(1).truncationMode(.middle).foregroundStyle(KedvioTheme.inkTertiary)
                Text(command).foregroundStyle(KedvioTheme.ink).lineLimit(1).truncationMode(.middle)
                Image(systemName: "doc.on.doc").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkTertiary)
            }
            .font(KedvioFont.codeSmall)
            .padding(.horizontal, 8).frame(height: 22)
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous).strokeBorder(
                    ControlEdge(quiet: KedvioTheme.hairline))
            }
        }
        .buttonStyle(.plain)
        .help("Copy \(start) \(command)")
        .accessibilityLabel("Copy command: \(start) \(command)")
    }
}

/// A thin capsule for a 0…1 share on a `chartBase` track.
struct ShareBar: View {
    let value: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                MeterTrack()
                Capsule().fill(KedvioTheme.dataMid)
                    .frame(width: max(height, proxy.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A tile's ground: a cell of the strip when it sits in a `TileGrid`, its own card otherwise.
private struct TileGround: ViewModifier {
    @Environment(\.inStatStrip) private var inStrip

    func body(content: Content) -> some View {
        if inStrip {
            content
                // The cards' 16 pt inset, so tile text lines up with the cards below.
                .padding(.horizontal, KedvioTheme.Space.xl).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Rectangle().fill(KedvioTheme.surface))
        } else {
            content
                .padding(KedvioTheme.Space.l)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .modifier(SurfaceCard())
        }
    }
}

/// One figure of a `KPIStrip`: the value (with an optional quieter unit and a trailing accessory
/// such as a delta), its label under it, and an optional one-line note.
struct KPICell: Identifiable {
    let id: String
    let label: String
    /// Nil shows an em dash: the figure is unknown, never zero.
    let value: String?
    var unit: String? = nil
    var note: String? = nil
    var valueTint: Color? = nil
    var help: String? = nil
    /// Opens the page behind the figure; the cell then shows a chevron and a hover wash.
    var action: (() -> Void)? = nil

    init(
        _ label: String, value: String?, unit: String? = nil, note: String? = nil,
        valueTint: Color? = nil, help: String? = nil, action: (() -> Void)? = nil
    ) {
        self.id = label
        self.label = label
        self.value = value
        self.unit = unit
        self.note = note
        self.valueTint = valueTint
        self.help = help
        self.action = action
    }
}

/// Numbers in one container: cells divided by 1 pt lines (the `line` colour showing through a
/// 1 pt grid gap), never a border per cell. Wide: one row; otherwise 2 × 2 for four and three
/// across (one column when compact) for three, so four never leaves an orphan.
struct KPIStrip: View {
    let cells: [KPICell]
    /// Shown in one spanning cell when `cells` is empty.
    var empty: String = "No figures for this period yet."
    @Environment(\.pageLayout) private var layout

    init(_ cells: [KPICell], empty: String = "No figures for this period yet.") {
        self.cells = cells
        self.empty = empty
    }

    /// Columns for `count` cells at a page width.
    static func columns(count: Int, layout: KedvioTheme.Layout.Width) -> Int {
        guard count > 0 else { return 1 }
        switch layout {
        case .wide: return min(count, 4)
        case .regular: return count == 4 ? 2 : min(count, 3)
        case .compact: return count == 4 ? 2 : count == 3 ? 1 : min(count, 2)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        Group {
            if cells.isEmpty {
                Text(empty)
                    .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .multilineTextAlignment(.center)
                    .padding(KedvioTheme.Space.xl)
                    .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.kpiMinHeight)
                    .background(KedvioTheme.surface)
            } else {
                let columns = Self.columns(count: cells.count, layout: layout)
                Grid(horizontalSpacing: KedvioTheme.Stroke.edge, verticalSpacing: KedvioTheme.Stroke.edge) {
                    ForEach(Array(stride(from: 0, to: cells.count, by: columns)), id: \.self) { start in
                        GridRow {
                            ForEach(cells[start..<min(start + columns, cells.count)]) { cell in
                                KPICellView(cell: cell)
                            }
                        }
                    }
                }
                .background(KedvioTheme.line)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(ControlEdge(quiet: KedvioTheme.line), lineWidth: KedvioTheme.Stroke.edge).allowsHitTesting(false) }
    }
}

private struct KPICellView: View {
    let cell: KPICell
    @StateObject private var pointer = HoverState()

    var body: some View {
        if let action = cell.action {
            Button(action: action) { figure.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { pointer.inside = $0 }
                .onDisappear { pointer.inside = false }
        } else {
            figure
        }
    }

    private var figure: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(cell.value ?? "—")
                    .font(KedvioFont.metric).tracking(KedvioFont.Tracking.metric)
                    .foregroundStyle(cell.valueTint ?? KedvioTheme.ink)
                    .lineLimit(1).minimumScaleFactor(0.72)
                if let unit = cell.unit {
                    Text(unit).font(KedvioFont.bodyMedium).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
                }
            }
            HStack(spacing: KedvioTheme.Space.xs) {
                Text(cell.label)
                if cell.action != nil { Image(systemName: "chevron.right").font(KedvioFont.glyphSmall) }
            }
            .font(KedvioFont.sectionLabel)
            .foregroundStyle(pointer.inside ? KedvioTheme.ink : KedvioTheme.inkTertiary).lineLimit(1)
            if let note = cell.note {
                Text(note).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        // The cards' inset, so the figures line up with the cards below.
        .padding(.horizontal, KedvioTheme.Metric.cardPadding)
        .padding(.vertical, KedvioTheme.Space.l - 1)
        .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.kpiMinHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(pointer.inside ? KedvioTheme.hover : .clear)
        .background(KedvioTheme.surface)
        .help(cell.help ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.label)
        .accessibilityValue([cell.value ?? "unknown", cell.unit, cell.note].compactMap { $0 }.joined(separator: " "))
    }
}

/// A 7 pt status dot. Live: signal with a soft halo; off: faint; failed and warning are glyphs,
/// so state never rests on colour alone.
struct StatusDot: View {
    enum State { case live, off, warning, failed }
    let state: State

    init(_ state: State) { self.state = state }

    var body: some View {
        Group {
            switch state {
            case .live:
                Circle().fill(KedvioTheme.signal).frame(width: 7, height: 7)
                    .background(Circle().fill(KedvioTheme.signalSoft).frame(width: 13, height: 13))
            case .off:
                Circle().fill(KedvioTheme.inkFaint).frame(width: 7, height: 7)
            case .warning:
                Image(systemName: "exclamationmark").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.warning)
            case .failed:
                Image(systemName: "xmark").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.danger)
            }
        }
        .frame(width: 13, height: 13)
        .accessibilityHidden(true)
    }
}

/// Window chrome line: one device pixel of `hairline` (sidebar edge, title-bar bottom, footer top).
struct Hairline: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    @Environment(\.displayScale) private var scale
    @Environment(\.tableRuleColor) private var ruleColor

    var body: some View {
        let width = 1 / max(scale, 1)
        Rectangle().fill(axis == .horizontal ? ruleColor : KedvioTheme.hairline)
            .frame(width: axis == .vertical ? width : nil, height: axis == .horizontal ? width : nil)
            .accessibilityHidden(true)
    }
}
