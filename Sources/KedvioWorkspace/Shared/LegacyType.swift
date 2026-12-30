import SwiftUI

/// The type scale the Overview and Events pages were designed with, kept as it was so those
/// pages look exactly as before the redesign.
enum LegacyFont {
    /// The one hero figure per view.
    static let display = Font.system(size: 34, weight: .semibold).monospacedDigit()
    /// Page title, once per page.
    static let title = Font.system(size: 22, weight: .bold)
    /// Stat tile values.
    static let metric = Font.system(size: 20, weight: .semibold).monospacedDigit()
    /// Inline values in lists, meters and totals.
    static let figure = Font.system(size: 14, weight: .semibold).monospacedDigit()
    /// Card and section titles.
    static let cardTitle = Font.system(size: 13, weight: .semibold)
    /// Sheet titles: one step above card titles.
    static let sheetTitle = Font.system(size: 15, weight: .semibold)
    /// The Overview period figure, the largest number in the app.
    /// Proportional digits: tabular figures look loose at display size; they stay for columns.
    static let hero = Font.system(size: 34, weight: .semibold)
    /// Button labels: regular, small (row and toolbar buttons) and the committing primary.
    static let button = Font.system(size: 13, weight: .medium)
    static let buttonSmall = Font.system(size: 12, weight: .medium)
    static let buttonStrong = Font.system(size: 13, weight: .semibold)
    /// Segmented controls and filter chips.
    static let control = Font.system(size: 12, weight: .medium)
    /// Badge, keycap and counter text.
    static let badge = Font.system(size: 11, weight: .semibold)
    /// Mono at badge size: code tags and command chips.
    static let codeSmall = Font.system(size: 11, weight: .medium, design: .monospaced)
    /// SF Symbols sized to sit inside text: inside badges, beside 13pt text, and as a tile glyph.
    static let glyphSmall = Font.system(size: 9, weight: .bold)
    static let glyph = Font.system(size: 11, weight: .semibold)
    static let glyphLarge = Font.system(size: 15, weight: .semibold)

    /// Letter spacing for display sizes, so large text stays tight and crisp.
    enum Tracking {
        static let hero: CGFloat = -0.9
        static let display: CGFloat = -0.8
        static let title: CGFloat = -0.3
        static let metric: CGFloat = -0.3
        static let sheetTitle: CGFloat = -0.2
        static let label: CGFloat = 0.6
    }
    /// Section labels, table headers, tile labels: sentence case.
    static let eyebrow = Font.system(size: 11, weight: .semibold)
    /// The small uppercase label above a list (tracking `Tracking.label`).
    static let sectionLabel = Font.system(size: 11, weight: .semibold)
    /// Second line of a two-line row and the context line under a breadcrumb.
    static let sub = Font.system(size: 11.5)
    /// Badges and small trailing counts.
    static let micro = Font.system(size: 11, weight: .medium).monospacedDigit()
    /// Commands, paths, config keys and versions.
    static let mono = Font.system(size: 12, design: .monospaced)
    static let body = Font.system(size: 13)
    static let bodyEmphasis = Font.system(size: 13, weight: .semibold)
    /// Row subtitles and secondary detail.
    static let caption = Font.system(size: 12)
    /// Timestamps, footnotes, axis labels.
    static let footnote = Font.system(size: 11)
}
