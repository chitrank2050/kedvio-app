import SwiftUI

/// Motion tokens. One moving thing per interaction, nothing over 0.24 s except the first chart
/// reveal and the skeleton shimmer, no springs that overshoot, and only fades under Reduce Motion.
enum KedvioMotion {
    enum Token {
        /// Hover and colour changes.
        case hover
        /// Button press (the scale lives in the button styles: `pressScale`, `pressScaleIcon`).
        case press
        /// Sidebar highlight, segmented thumb, sidebar toggle.
        case selection
        /// Page and sub-view changes: opacity and a 4 pt rise.
        case page
        /// Expand and collapse, Show details.
        case disclosure
        /// The first reveal of a chart's data.
        case reveal
        /// Skeleton shimmer, repeating.
        case shimmer
    }

    static let hover = Animation.easeOut(duration: 0.14)
    static let press = Animation.easeOut(duration: 0.12)
    static let selection = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.24)
    static let page = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.24)
    static let disclosure = Animation.easeOut(duration: 0.2)
    static let reveal = Animation.easeOut(duration: 0.24)
    static let shimmer = Animation.easeInOut(duration: 1.4).repeatForever(autoreverses: false)

    /// Scale of a pressed button; icon-only buttons press a little deeper.
    static let pressScale: CGFloat = 0.97
    static let pressScaleIcon: CGFloat = 0.92
    /// How far a page or sub-view rises as it appears.
    static let pageRise: CGFloat = 4

    static func curve(_ token: Token) -> Animation {
        switch token {
        case .hover: hover
        case .press: press
        case .selection: selection
        case .page: page
        case .disclosure: disclosure
        case .reveal: reveal
        case .shimmer: shimmer
        }
    }

    /// The animation for `token`, or what Reduce Motion allows instead: a short fade for page and
    /// disclosure changes and colour changes, nothing for movement, reveals and repeating motion.
    static func animation(_ token: Token, reduceMotion: Bool) -> Animation? {
        guard reduceMotion else { return curve(token) }
        switch token {
        case .hover, .page, .disclosure: return .easeOut(duration: 0.14)
        case .press, .selection, .reveal, .shimmer: return nil
        }
    }
}

extension View {
    /// `.animation` through the motion tokens, honouring Reduce Motion.
    func kedvioAnimation<V: Equatable>(_ token: KedvioMotion.Token, value: V) -> some View {
        modifier(KedvioAnimation(token: token, value: value))
    }
}

private struct KedvioAnimation<V: Equatable>: ViewModifier {
    let token: KedvioMotion.Token
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(KedvioMotion.animation(token, reduceMotion: reduceMotion), value: value)
    }
}
