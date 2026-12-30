import SwiftUI

/// Progress through a sheet as one slim segmented bar and the current step in words: done
/// segments in signal, the current one in ink, the rest a track. Shared by Setup and every
/// reviewed change.
struct SheetSteps: View {
    let steps: [String]
    /// Index of the current step.
    let current: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(steps.indices, id: \.self) { index in
                    Capsule()
                        .fill(index < current ? KedvioTheme.signal : index == current ? KedvioTheme.ink : KedvioTheme.chartBase)
                        .frame(height: 3)
                }
            }
            HStack(spacing: 6) {
                Text("Step \(min(current, steps.count - 1) + 1) of \(steps.count)")
                    .foregroundStyle(KedvioTheme.inkTertiary)
                Text(steps.indices.contains(current) ? steps[current] : "")
                    .fontWeight(.medium).foregroundStyle(KedvioTheme.ink)
            }
            .font(KedvioFont.caption).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(steps.count), \(steps.indices.contains(current) ? steps[current] : "")")
    }
}

/// The frame every sheet shares: a title row, a hairline, padded content that scrolls past
/// `Metric.Sheet.maxHeight`, a hairline and a trailing button row. Widths come from three sizes
/// and always leave `windowMargin` to the window's edges.
struct SheetScaffold<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String? = nil
    var size: KedvioTheme.Metric.Sheet = .medium
    /// The width of the window presenting the sheet; nil when unknown.
    var window: CGFloat? = nil
    /// Multi-step reviews keep a stable viewport while the stage replaces its content.
    var reviewViewport = false
    var reviewStep: Int? = nil
    /// For content that is mostly text to read, not controls to Tab through.
    var keyboardScrolls = false
    var stepTitles = ["Review", "Confirm", "Result"]
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    /// The sheet width for a size in a window: the size, or less when the window is narrow.
    static func width(for size: KedvioTheme.Metric.Sheet, window: CGFloat) -> CGFloat {
        min(size.rawValue, max(window - KedvioTheme.Metric.Sheet.windowMargin, 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: KedvioTheme.Space.xs) {
                Text(title).font(KedvioFont.sheetTitle).tracking(KedvioFont.Tracking.sheetTitle)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(KedvioTheme.Space.xxl)
            Hairline()
            if reviewViewport {
                VStack(alignment: .leading, spacing: 0) {
                    if let reviewStep {
                        SheetSteps(steps: stepTitles, current: reviewStep)
                            .padding(.horizontal, KedvioTheme.Space.xxl)
                            .padding(.top, KedvioTheme.Space.xl)
                    }
                    // Short plans have no scroll container. Keep long plans fully readable.
                    ViewThatFits(in: .vertical) {
                        bodyContent.fixedSize(horizontal: false, vertical: true)
                        ScrollView { bodyContent }
                            .scrollBounceBehavior(.basedOnSize)
                            .keyboardScrolls()
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(minHeight: 100, idealHeight: 250, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView { bodyContent }
                    .keyboardScrolls(keyboardScrolls)
                    .frame(maxHeight: KedvioTheme.Metric.Sheet.maxHeight)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Hairline()
            HStack(spacing: KedvioTheme.Space.m) {
                Spacer(minLength: 0)
                footer()
            }
            .padding(.horizontal, KedvioTheme.Space.xxl)
            .padding(.vertical, reviewViewport ? 0 : KedvioTheme.Space.l)
            .frame(height: reviewViewport ? 56 : nil)
        }
        .frame(width: window.map { Self.width(for: size, window: $0) } ?? size.rawValue)
        .frame(height: reviewViewport ? 400 : nil)
        .background(KedvioTheme.canvas)
        .tint(KedvioTheme.accent)
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: KedvioTheme.Space.l) { content() }
            .padding(.horizontal, KedvioTheme.Space.xxl)
            .padding(.top, reviewStep == nil ? KedvioTheme.Space.xxl : KedvioTheme.Space.l)
            .padding(.bottom, KedvioTheme.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
