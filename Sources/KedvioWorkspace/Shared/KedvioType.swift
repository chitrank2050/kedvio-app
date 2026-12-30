import SwiftUI

/// Type roles. Exactly six sizes (11, 12, 13, 15, 20, 28) and three weights (regular, medium,
/// semibold); hierarchy comes from weight and ink level, not size jumps. SF Pro for everything
/// people read, monospaced digits for values, SF Mono only for commands, paths and keys.
/// The only place in the app that names a point size.
enum KedvioFont {
    /// One per screen at most: the Overview period figure, the Onboarding page title.
    /// Proportional digits: tabular figures look loose at this size. Tracking `Tracking.hero`.
    static let hero = Font.system(size: 28, weight: .semibold)
    /// `PageHeader` title, once per page. Tracking `Tracking.pageTitle`.
    static let pageTitle = Font.system(size: 15, weight: .semibold)
    /// KPI values. Tracking `Tracking.metric`.
    static let metric = Font.system(size: 20, weight: .semibold).monospacedDigit()
    /// Sheet titles and section headings inside a long page (Settings groups).
    static let sheetTitle = Font.system(size: 15, weight: .semibold)
    /// Card titles.
    static let cardTitle = Font.system(size: 13, weight: .semibold)
    /// Inline emphasised values; add `.monospacedDigit()` for numbers.
    static let bodyEmphasis = Font.system(size: 13, weight: .semibold)
    /// Row names, list primary text, empty-state titles.
    static let bodyMedium = Font.system(size: 13, weight: .medium)
    /// Body text and page subtitles.
    static let body = Font.system(size: 13)
    /// Buttons: regular, small (row and toolbar buttons) and the committing primary.
    static let button = Font.system(size: 13, weight: .medium)
    static let buttonSmall = Font.system(size: 12, weight: .medium)
    static let buttonStrong = Font.system(size: 13, weight: .semibold)
    /// Segmented labels and filter chips.
    static let segmentLabel = Font.system(size: 12.5)
    static let control = Font.system(size: 12, weight: .medium)
    /// Row subtitles, descriptions in cards, error text.
    static let caption = Font.system(size: 12)
    /// Commands, paths, keys and versions in body text.
    static let mono = Font.system(size: 12, design: .monospaced)
    /// Table headers and field labels, sentence case.
    static let eyebrow = LegacyFont.eyebrow
    /// Compact labels for metrics and table columns.
    static let sectionLabel = Font.system(size: 12, weight: .medium)
    /// Timestamps, axis labels, footer notes.
    static let footnote = Font.system(size: 11)
    /// Trailing counts and badges with numbers.
    static let micro = Font.system(size: 11, weight: .medium).monospacedDigit()
    /// Badges and status words (sentence case, never uppercase).
    static let badge = Font.system(size: 11, weight: .semibold)
    /// Command chips and code tags.
    static let codeSmall = Font.system(size: 11, weight: .medium, design: .monospaced)
    /// SF Symbols sized to sit with text: inside badges, beside 13 pt text, in a 32 pt tile.
    static let glyphSmall = Font.system(size: 11, weight: .semibold)
    /// The chevron after a name that opens its row: well under the cap height, so the name leads.
    static let disclosure = Font.system(size: 9, weight: .semibold)
    static let glyph = Font.system(size: 13, weight: .medium)
    static let glyphLarge = Font.system(size: 15, weight: .semibold)

    /// Letter spacing: large text a little tighter, uppercase labels a little looser.
    enum Tracking {
        static let hero: CGFloat = -0.5
        static let pageTitle: CGFloat = -0.1
        static let metric = LegacyFont.Tracking.metric
        static let sheetTitle: CGFloat = -0.1
        static let label = LegacyFont.Tracking.label
    }
}

/// Sentence-case field label or table header.
struct Eyebrow: View {
    let text: String
    var color: Color = KedvioTheme.inkTertiary

    init(_ text: String, color: Color = KedvioTheme.inkTertiary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text).font(KedvioFont.eyebrow).foregroundStyle(color).lineLimit(1)
    }
}
