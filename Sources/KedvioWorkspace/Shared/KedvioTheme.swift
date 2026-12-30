import AppKit
import SwiftUI

/// Kedvio Instrument v3 tokens: soft graphite (dark) and paper (light) grounds, solid lines and
/// one signal hue that means "saved". Mirrors the Kedvio design system's tokens.json.
enum KedvioTheme {
    /// Window ground behind every page.
    static let canvas = adaptive(dark: 0x1A1A1E, light: 0xF4F4F6)
    /// Sidebar ground and the opaque fallback for sidebar vibrancy.
    static let sidebar = adaptive(dark: 0x1E1E22, light: 0xECECEF)
    /// Cards, grouped lists, tables, inspectors.
    static let surface = adaptive(dark: 0x232327, light: 0xFFFFFF)
    /// Sheets, popovers and the selected segment: anything floating above a surface.
    static let surfaceRaised = adaptive(dark: 0x28282D, light: 0xFFFFFF)
    /// Every 28pt control in a row — text fields, search fields, segmented tracks, secondary
    /// buttons — shares this fill, so a row of controls reads as one height and one weight.
    static let control = adaptive(dark: 0x2D2D33, light: 0xF1F1F4)
    /// Code wells, command chips, code tags.
    static let surfaceSunken = adaptive(dark: 0x1F1F23, light: 0xF9F9FB)
    /// The open page in the sidebar: a clear step above `hover`, on the sidebar's ground.
    static let rowSelected = adaptive(dark: 0x2D2D33, light: 0xFFFFFF)
    /// Row, tile and ghost-button hover: a translucent wash that works on glass and surfaces.
    static let hover = adaptive(dark: 0xFFFFFF, light: 0x000000, darkAlpha: 0.05, lightAlpha: 0.04)
    /// Selected sidebar row and table row. Never the signal colour.
    static let selected = adaptive(dark: 0x33345A, light: 0xECEBFB)
    /// Card edges and dividers. Decorative only.
    static let hairline = adaptive(dark: 0x2C2C32, light: 0xECECF0)
    /// The selected thumb of a segmented control: one step lighter than the `control` track in
    /// Graphite, white on Paper, always with a small shadow so it reads as raised.
    static let segmentTrack = adaptive(dark: 0xFFFFFF, light: 0xE6E6EB, darkAlpha: 0.035)
    static let controlLabel = adaptive(dark: 0xA1A1AA, light: 0x63636B)
    static let segment = adaptive(dark: 0x4A4A52, light: 0xFFFFFF)
    /// Card and list edges: one solid line, never translucent.
    static let line = adaptive(dark: 0x333339, light: 0xE3E3E8)
    /// Neutral chart columns and the hover step above them; the pinned column alone is `signal`.
    static let bar = adaptive(dark: 0x4A4A55, light: 0xCFCFD6)
    static let barHover = adaptive(dark: 0x5C5C68, light: 0xB9B9C2)
    /// Lowest-contrast text: disabled labels, placeholder glyphs, the sidebar guide line.
    static let inkFaint = adaptive(dark: 0x6E6E78, light: 0xB9B9C2)
    /// Outline badges, chart rules and, through `ControlEdge`, control edges.
    static let hairlineStrong = adaptive(dark: 0x3A3A41, light: 0xDCDCE2)
    /// Opaque 3:1 boundary for toggles, checkboxes and Increase Contrast edges.
    static let controlBorder = adaptive(dark: 0x6B6E76, light: 0x7D8087)
    /// Titles, values and primary labels.
    static let ink = adaptive(dark: 0xEDEDF1, light: 0x1C1C21)
    /// Descriptions, secondary columns, unselected sidebar rows; 6.7:1 on every ground.
    static let inkSecondary = adaptive(dark: 0xB9B9C1, light: 0x4B4B53)
    /// Timestamps, units, section labels; 4.6:1 on every ground.
    static let inkTertiary = adaptive(dark: 0x9C9CA6, light: 0x63636B)
    /// Primary button fill: the inverse of the ground, one per view.
    static let action = adaptive(dark: 0xEDEDF1, light: 0x1C1C21)
    /// Label on an action fill.
    static let onAction = adaptive(dark: 0x1A1A1E, light: 0xFFFFFF)
    /// Kedvio's accent, #A8B4F7: interaction (focus, links, switches,
    /// checkboxes, active filters, progress) and the selected data mark. Text-safe: 7.9:1 on cards
    /// in Graphite, 5.8:1 on the Paper canvas.
    static let accent = adaptive(dark: 0xA5B4FC, light: 0x4F46E5)
    /// Ground under an active filter, a selected accent control or an accent pill (#2B2C45).
    static let accentSoft = adaptive(dark: 0x2B2C47, light: 0xEEEDFD)
    /// Outline of an accent control where an edge is needed.
    static let accentLine = adaptive(dark: 0xA5B4FC, light: 0x4F46E5, darkAlpha: 0.45, lightAlpha: 0.35)
    /// Glyph on a solid accent fill (switch thumb, checkbox tick).
    static let onAccent = adaptive(dark: 0x14142A, light: 0xFFFFFF)

    /// One-hue data: every ordinary column is the accent dimmed, hover and ranking
    /// bars one step up, and the selected column the full `accent`. Each clears 3:1 for a mark.
    static let dataMuted = adaptive(dark: 0x6C7299, light: 0x8A90CF)
    /// Hovered column, ranking and share bars (#8992C6).
    static let dataMid = adaptive(dark: 0x8992C6, light: 0x6970C9)
    /// Categorical series for several entities in one chart, in this fixed order; never cycled.
    /// A fifth and later entity folds into "Other" in `bar`. Validated with the dataviz checks
    /// (lightness band, chroma floor, colour-blind and normal separation, 3:1 contrast) in both
    /// appearances. Green, amber and red stay out: they mean savings, warning and danger.
    static let series: [Color] = [
        adaptive(dark: 0x6A78CD, light: 0x4F46E5), // periwinkle
        adaptive(dark: 0x15A8AE, light: 0x0097AB), // teal
        adaptive(dark: 0xB3621E, light: 0xD67523), // orange
        adaptive(dark: 0xAF4A88, light: 0xA12D79)  // plum
    ]
    /// The savings hue: tokens saved, reduction, the live dot, "Configured" and finished steps.
    /// Same green in both appearances; text-safe.
    static let signal = adaptive(dark: 0x6FD99B, light: 0x127140)
    /// The softer step of a one-hue chart: every column but the pinned one. Stronger on paper,
    /// where a light green on white otherwise falls below a readable 3:1 for a mark.
    static let signalMuted = adaptive(dark: 0x4A4A55, light: 0xCFCFD6)
    /// Ground under a signal badge or a selected chart column.
    static let signalSoft = adaptive(dark: 0x1E3A2B, light: 0xE4F6EC)
    /// Outline of a signal mark where an edge is needed.
    static let signalLine = adaptive(dark: 0x6FD99B, light: 0x147A45, darkAlpha: 0.35, lightAlpha: 0.30)
    /// Glyph on a solid signal disc or checkbox.
    static let onSignal = adaptive(dark: 0x062413, light: 0xFFFFFF)
    /// Second data series only: input bytes beside output, "before" in a comparison.
    static let dataInput = adaptive(dark: 0x7AA7FF, light: 0x2B5EC1)
    /// Inactive bars, meter tracks and chart gridlines.
    static let chartBase = adaptive(dark: 0x2C2C32, light: 0xECECF0)
    /// Drift, pending review, stale data. Always with a symbol and a word.
    static let warning = adaptive(dark: 0xF2B544, light: 0x925306)
    static let warningSoft = adaptive(dark: 0x3F3220, light: 0xFBF0DF)
    /// Failure or invalid config. Always with a word.
    static let danger = adaptive(dark: 0xFF7A6E, light: 0xBA2D27)
    static let dangerSoft = adaptive(dark: 0xFF7A6E, light: 0xC4302A, darkAlpha: 0.12, lightAlpha: 0.07)
    /// Tint laid over the menu bar panel's glass.
    static let glassTint = adaptive(dark: 0x141518, light: 0xF7F7F5, darkAlpha: 0.14, lightAlpha: 0.25)
    /// Ground of a grouped list inside the translucent panel: one fill per group.
    static let glassFill = adaptive(dark: 0xFFFFFF, light: 0xFFFFFF, darkAlpha: 0.05, lightAlpha: 0.60)
    /// Hover wash and neutral icon tiles on glass.
    static let glassFillHover = adaptive(dark: 0xFFFFFF, light: 0x000000, darkAlpha: 0.07, lightAlpha: 0.05)
    /// One-pixel edge for glass groups and the panel shell.
    static let glassStroke = adaptive(dark: 0xFFFFFF, light: 0x000000, darkAlpha: 0.08, lightAlpha: 0.06)

    /// Loading placeholders: the control fill, and the step the shimmer passes over it.
    static let skeleton = control
    static let skeletonHighlight = adaptive(dark: 0x36363D, light: 0xE9E9EE)

    /// Spacing scale. Nothing else in padding or spacing (except the `Metric` constants).
    enum Space {
        /// Segmented track inset, value–unit gaps.
        static let xxs: CGFloat = 2
        /// Icon–text inside badges, label–value in a KPI cell.
        static let xs: CGFloat = 4
        /// Chip internal gaps.
        static let s: CGFloat = 6
        /// Toolbar item gap, icon–label in rows, button groups.
        static let m: CGFloat = 8
        /// Between cards in a stack, header to sub-nav.
        static let l: CGFloat = 12
        /// Card padding, row horizontal inset.
        static let xl: CGFloat = 16
        /// Between page sections, sheet padding.
        static let xxl: CGFloat = 20
        /// Wide gutter.
        static let xxxl: CGFloat = 24
        /// Empty and error card vertical padding.
        static let huge: CGFloat = 32
    }

    /// Radius scale, always `style: .continuous`; inner radii are concentric with the 24 pt menu panel.
    enum Radius {
        /// Chart bar tops, legend swatches.
        static let mark: CGFloat = 3
        /// Badges, code tags, keycaps, skeleton blocks.
        static let tag: CGFloat = 5
        /// Chips, segmented thumb, small buttons.
        static let chip: CGFloat = 6
        /// Text fields, buttons, segmented track, sidebar rows.
        static let control: CGFloat = 8
        /// Cards, lists, KPI strip, popovers.
        static let surface: CGFloat = 12
        /// Sheets and the onboarding window panels.
        static let sheet: CGFloat = 16
        /// The menu-bar panel only.
        static let window: CGFloat = 24
    }

    /// Line widths: card and list edges, separators inside a card.
    enum Stroke {
        static let edge: CGFloat = 1
        static let separator: CGFloat = 1
    }

    /// Shadows live only here, and only on things that float. Resting cards have none.
    enum Shadow {
        /// A segmented thumb or a selected row raised a step above its track.
        struct Raised: ViewModifier {
            @Environment(\.colorScheme) private var scheme
            func body(content: Content) -> some View {
                if scheme == .dark {
                    content
                        .overlay(alignment: .top) {
                            Capsule().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.horizontal, 3)
                        }
                        .shadow(color: .black.opacity(0.30), radius: 1, y: 1)
                } else {
                    content
                        .shadow(color: .black.opacity(0.08), radius: 0.25)
                        .shadow(color: .black.opacity(0.14), radius: 1, y: 1)
                }
            }
        }

        /// Popovers and the chart hover readout.
        struct Popover: ViewModifier {
            @Environment(\.colorScheme) private var scheme
            func body(content: Content) -> some View {
                let dark = scheme == .dark
                content
                    .shadow(color: .black.opacity(dark ? 0.30 : 0.06), radius: 4, y: 2)
                    .shadow(color: .black.opacity(dark ? 0.55 : 0.16), radius: 22, y: 16)
            }
        }

        /// The 1 pt shadow a keycap casts so it reads as a key.
        struct Key: ViewModifier {
            func body(content: Content) -> some View {
                content.shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
            }
        }
    }

    /// Shared metrics on a 4pt grid.
    enum Metric {
        static let control: CGFloat = 28
        static let controlSmall: CGFloat = 22
        static let controlLarge: CGFloat = 34
        static let sidebarRow: CGFloat = 30
        /// One-line table and list rows.
        static let row: CGFloat = 40
        /// Two-line rows (name over a subtitle).
        static let rowTall: CGFloat = 48
        /// Two-line rows inside a data table: ~11 pt above and below the text, so the rules clear it.
        static let tableRowTall: CGFloat = 52
        /// A table's column-label band.
        static let tableHeader: CGFloat = 28
        /// Least height of a KPI cell.
        static let kpiMinHeight: CGFloat = 58
        static let cardPadding: CGFloat = 16
        static let gap: CGFloat = 12
        static let section: CGFloat = 16
        /// Deprecated: use `Space.xxl` (sheet padding). Kept for page files; remove with them.
        static let page: CGFloat = 20
        /// The compact page head row (title, sentence, status).
        static let pageHead: CGFloat = 34
        static let sidebarWidth: CGFloat = 212
        /// The sidebar in windows narrower than `Layout.roomyWindow`, so content keeps its room.
        static let sidebarNarrow: CGFloat = 184
        /// The collapsed sidebar: icons only, every page still one click away.
        static let sidebarRail: CGFloat = 52
        static let contentMax: CGFloat = 1120
        /// Form pages (Settings): narrower, centred.
        static let formMax: CGFloat = 720
        /// Height of the window's title bar.
        static let titleBar: CGFloat = 46
        /// Height of the window's bottom bars: the page footer and the sidebar's Settings bar share it,
        /// so their top hairlines meet in one line across the window.
        static let bar: CGFloat = 40
        /// Chart heights: in a card, inline in a row or tile, and in the menu-bar panel.
        static let chart: CGFloat = 160
        static let chartInline: CGFloat = 72
        static let chartMenu: CGFloat = 58

        /// Sheet widths. The width actually used is `SheetScaffold.width(for:window:)`, so every
        /// size fits the narrowest window.
        enum Sheet: CGFloat, CaseIterable {
            case small = 420
            case medium = 540
            case large = 640
            /// Taller content scrolls inside the sheet; its header and footer stay.
            static let maxHeight: CGFloat = 560
            /// Room kept between a sheet and the window's edges.
            static let windowMargin: CGFloat = 52
        }
    }

    /// Responsive steps, read from the width of the content column (the window minus the sidebar),
    /// so hiding the sidebar gives a page its larger layout. Every page uses these and nothing else.
    enum Layout {
        enum Width: Int, Comparable {
            case compact, regular, wide
            static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        }

        /// Below this a page is compact: smallest gutter, one column, icon-only toolbars.
        static let regular: CGFloat = 600
        /// From this a page is wide: the largest gutter and full toolbar labels.
        static let wide: CGFloat = 900
        /// Two related cards sit side by side from this content width; below it they stack.
        static let pair: CGFloat = 720
        /// Tables show every column from this content width; below it they drop secondary columns.
        static let table: CGFloat = 820
        /// Windows at least this wide keep the full sidebar.
        static let roomyWindow: CGFloat = 900

        static func width(_ value: CGFloat) -> Width {
            value >= wide ? .wide : value >= regular ? .regular : .compact
        }

        /// Side margin of the content column: tighter as the window narrows.
        static func gutter(_ width: Width) -> CGFloat {
            switch width {
            case .compact: 16
            case .regular: 20
            case .wide: 24
            }
        }

        /// Distance from a page edge to its responsive, centered content column.
        static func contentInset(pageWidth: CGFloat, maximum: CGFloat = Metric.contentMax) -> CGFloat {
            max(gutter(width(pageWidth)), (pageWidth - maximum) / 2)
        }

        /// Inset used by the sticky footer.
        static let barInset: CGFloat = 20

        static func sidebar(window: CGFloat) -> CGFloat {
            window >= roomyWindow ? Metric.sidebarWidth : Metric.sidebarNarrow
        }
    }

    private static func adaptive(dark: UInt32, light: UInt32, darkAlpha: CGFloat = 1, lightAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}


/// The edge of a control, card or label: `active` (focus, a chosen filter) when given, else a
/// `quiet` line that becomes the 3:1 `controlBorder` with Increase Contrast.
struct ControlEdge: ShapeStyle {
    var active: Color? = nil
    var quiet = KedvioTheme.hairlineStrong

    func resolve(in environment: EnvironmentValues) -> Color {
        active ?? (environment.colorSchemeContrast == .increased ? KedvioTheme.controlBorder : quiet)
    }
}

/// The unfilled part of a meter. Increase Contrast outlines it rather than brightening it, so the
/// filled part still stands out.
struct MeterTrack: View {
    var body: some View {
        Capsule().fill(KedvioTheme.chartBase)
            .overlay { Capsule().strokeBorder(ControlEdge(quiet: .clear)) }
    }
}

/// Native window material bridged into SwiftUI.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

/// Translucent shell for the menu bar panel. Liquid Glass on macOS 26 and later, the popover
/// material before that, and opaque canvas when transparency is reduced.
struct GlassShell: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.window, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content.background(KedvioTheme.canvas, in: shape)
        } else if #available(macOS 26.0, *) {
            // Regular (frosted) glass: the clear variant let bright wallpapers wash out the text.
            content.glassEffect(.regular.tint(KedvioTheme.glassTint), in: shape)
        } else {
            content.background {
                ZStack {
                    VisualEffect(material: .popover)
                    KedvioTheme.glassTint
                }
                .clipShape(shape)
            }
        }
    }
}

/// A grouped list or card that sits on the glass shell. Falls back to an opaque surface.
struct GlassCard: ViewModifier {
    var radius: CGFloat = KedvioTheme.Radius.surface
    var highlighted = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(highlighted ? KedvioTheme.surfaceSunken : KedvioTheme.surface, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? KedvioTheme.controlBorder : KedvioTheme.line)
                    .allowsHitTesting(false)
            }
    }
}

/// A continuous opaque ground behind navigation and its title bar.
struct SidebarMaterial: View {
    var body: some View { KedvioTheme.canvas }
}

private struct SidebarRow: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let selected: Bool
    let emphasized: Bool
    let height: CGFloat
    let selection: Namespace.ID
    @StateObject private var pointer = HoverState()

    func body(content: Content) -> some View {
        content
            .environment(\.rowHovered, pointer.inside)
            .font(emphasized ? KedvioFont.bodyMedium : KedvioFont.body)
            .foregroundStyle(emphasized || pointer.inside ? KedvioTheme.ink : KedvioTheme.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: height)
            .background {
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                if selected {
                    shape.fill(KedvioTheme.rowSelected)
                        .modifier(KedvioTheme.Shadow.Raised())
                        .overlay { if contrast == .increased { shape.strokeBorder(KedvioTheme.controlBorder, lineWidth: 2) } }
                        .matchedGeometryEffect(id: "selectedRow", in: selection)
                } else if pointer.inside {
                    shape.fill(KedvioTheme.hover)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { pointer.inside = inside } }
            .onDisappear { pointer.inside = false }
    }
}

private struct RowHoveredKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The pointer is over the sidebar row this view sits in.
    var rowHovered: Bool {
        get { self[RowHoveredKey.self] }
        set { self[RowHoveredKey.self] = newValue }
    }
}

/// The quiet ink of a sidebar icon, count or group label: it steps up with the row it sits in.
struct SidebarAccessory: ViewModifier {
    var selected = false
    @Environment(\.rowHovered) private var hovered

    func body(content: Content) -> some View {
        content.foregroundStyle(selected ? KedvioTheme.ink : hovered ? KedvioTheme.inkSecondary : KedvioTheme.inkTertiary)
    }
}

/// The hover wash for a row that is not part of the sidebar selection (Settings, footer links).
struct RowHover: ViewModifier {
    @StateObject private var pointer = HoverState()

    func body(content: Content) -> some View {
        content
            .environment(\.rowHovered, pointer.inside)
            .foregroundStyle(pointer.inside ? KedvioTheme.ink : KedvioTheme.inkSecondary)
            .background {
                if pointer.inside {
                    RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous).fill(KedvioTheme.hover)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { pointer.inside = inside } }
            .onDisappear { pointer.inside = false }
    }
}

extension View {
    /// One selection shape for every sidebar level: full-row fill at the control radius.
    func sidebarRow(selected: Bool, emphasized: Bool, height: CGFloat, selection: Namespace.ID) -> some View {
        modifier(SidebarRow(selected: selected, emphasized: emphasized, height: height, selection: selection))
    }
}

/// Number formatting for every figure in the app: US grouping and K / M / B compact notation,
/// independent of the system region (no lakh or crore grouping).
enum KedvioFormat {
    static let us = Locale(identifier: "en_US")
    private static let locale = us

    /// Compact notation, by hand so it never depends on the region: below 1,000 the number itself;
    /// then K, M, B with one decimal below 10 (".0" dropped), none from 10 up, and two decimals for
    /// billions below 10. A value that would round up to 1,000 of a unit moves to the next unit
    /// (999,500 → "1M", never "1000K").
    static func compact(_ value: Int) -> String {
        let sign = value < 0 ? "-" : ""
        let magnitude = Double(value.magnitude)
        guard magnitude >= 1_000 else { return sign + String(value.magnitude) }
        let units: [(Double, String)] = [(1e3, "K"), (1e6, "M"), (1e9, "B"), (1e12, "T")]
        var index = units.lastIndex { magnitude >= $0.0 } ?? 0
        func text(_ i: Int) -> String {
            let scaled = magnitude / units[i].0
            let decimals = scaled >= 10 ? 0 : (units[i].1 == "B" || units[i].1 == "T") ? 2 : 1
            var out = String(format: "%.\(decimals)f", scaled)
            if out.contains(".") {
                while out.hasSuffix("0") { out.removeLast() }
                if out.hasSuffix(".") { out.removeLast() }
            }
            return out
        }
        while index < units.count - 1, (Double(text(index)) ?? 0) >= 1_000 { index += 1 }
        return sign + text(index) + units[index].1
    }

    static func grouped(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// When a report was checked: the time alone today ("6:58 PM"), the day too otherwise
    /// ("2 Dec, 6:58 PM"), so a window left open overnight never passes old data off as current.
    static func checked(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    static func bytes(_ value: Int) -> String {
        value == 0 ? "0 B" : Int64(value).formatted(.byteCount(style: .file).locale(locale))
    }
}

/// Clears the hosting window's own background so the glass shell shows the desktop behind it.
struct TransparentWindow: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            guard #available(macOS 26.0, *) else { return }
            // The menu bar extra adds its own frosted menu material behind the content.
            // Liquid Glass replaces it, so hide that layer once the hierarchy exists.
            DispatchQueue.main.async { [weak window] in
                guard let root = window?.contentView?.superview else { return }
                Self.hideSystemMaterial(in: root)
            }
        }

        private static func hideSystemMaterial(in view: NSView) {
            if type(of: view) == NSVisualEffectView.self {
                view.isHidden = true
                return
            }
            view.subviews.forEach(hideSystemMaterial(in:))
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

extension BinaryInteger {
    /// US-grouped digits, e.g. 794,601.
    func usFormatted() -> String { Int(self).formatted(.number.locale(KedvioFormat.us)) }
}

extension BinaryFloatingPoint {
    /// US-grouped whole number, e.g. 1,204,331.
    func usFormatted() -> String { Double(self).formatted(.number.precision(.fractionLength(0)).locale(KedvioFormat.us)) }
}
