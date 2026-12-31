import SwiftUI

/// Lays chips left to right and wraps them onto new lines when the row is full.
struct WrappingRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

/// Stat tiles that always fill the row: as many columns as fit (never more than there are tiles),
/// equal widths and heights within each row. A shorter last row stretches to the full width.
struct TileGrid<Content: View>: View {
    var minimum: CGFloat = 190
    @ViewBuilder var content: Content

    /// One card divided into cells by 1pt lines: the line colour shows through the gaps between cells.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        EqualTilesLayout(minimum: minimum, spacing: 1) { content }
            .environment(\.inStatStrip, true)
            .background(KedvioTheme.hairline)
            .clipShape(shape)
            .overlay { shape.strokeBorder(ControlEdge(quiet: KedvioTheme.line)).allowsHitTesting(false) }
    }
}

struct EqualTilesLayout: Layout {
    let minimum: CGFloat
    let spacing: CGFloat

    /// The fewest rows that fit, filled evenly: 4 tiles with room for 3 become 2 × 2, 5 become 3 + 2.
    func columns(for width: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 1 }
        let fit = max(1, Int((width + spacing) / (minimum + spacing)))
        let rows = (count + fit - 1) / fit
        return (count + rows - 1) / rows
    }

    private func tileWidth(_ tiles: Int, in width: CGFloat) -> CGFloat {
        (width - spacing * CGFloat(tiles - 1)) / CGFloat(tiles)
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (columns: Int, heights: [CGFloat]) {
        let columns = columns(for: width, count: subviews.count)
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let row = subviews[start..<min(start + columns, subviews.count)]
            let tileWidth = tileWidth(row.count, in: width)
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: tileWidth, height: nil)).height }.max() ?? 0)
        }
        return (columns, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimum * CGFloat(max(subviews.count, 1))
        let layout = rows(subviews, width: width)
        let height = layout.heights.reduce(0, +) + spacing * CGFloat(max(layout.heights.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (rowIndex, height) in layout.heights.enumerated() {
            let start = rowIndex * layout.columns
            let tileWidth = tileWidth(min(layout.columns, subviews.count - start), in: bounds.width)
            for column in 0..<layout.columns {
                let index = start + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (tileWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: tileWidth, height: height))
            }
            y += height + spacing
        }
    }
}

/// Two cards side by side with matching heights, stacked when the window is too narrow.
///
/// Decides by the width it is offered, not by the cards' ideal widths: a card of wrapping prose
/// has an ideal width of one long line, so asking whether the pair "fits" always says no.
struct AdaptivePair<Leading: View, Trailing: View>: View {
    var breakpoint: CGFloat = KedvioTheme.Layout.pair
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        PairLayout(breakpoint: breakpoint, spacing: KedvioTheme.Metric.gap) {
            leading
            trailing
        }
        .environment(\.cardFillsHeight, true)
    }
}

/// Places two views in equal columns of the taller one's height at or above `breakpoint`, else
/// one above the other at their own heights.
private struct PairLayout: Layout {
    let breakpoint: CGFloat
    let spacing: CGFloat

    private func columns(_ width: CGFloat) -> Bool { width >= breakpoint }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        let side = columns(width)
        let column = side ? (width - spacing) / 2 : width
        return subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? breakpoint
        let heights = heights(subviews, width: width)
        if columns(width) { return CGSize(width: width, height: heights.max() ?? 0) }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(subviews, width: bounds.width)
        if columns(bounds.width) {
            let column = (bounds.width - spacing) / 2
            let height = heights.max() ?? 0
            for (index, subview) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(index) * (column + spacing)
                subview.place(
                    at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: column, height: height))
            }
        } else {
            var y = bounds.minY
            for (index, subview) in subviews.enumerated() {
                subview.place(
                    at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: heights[index]))
                y += heights[index] + spacing
            }
        }
    }
}

/// Lays its children on top of each other at the tallest child's height, so switching which one
/// is visible never changes the size of the card around them.
struct SteadyStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(
                at: bounds.origin, anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

extension View {
    /// Keeps the view in the layout but hides it from sight, the pointer and VoiceOver when `visible`
    /// is false. Use inside a `SteadyStack`.
    func shown(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
