import SwiftUI

/// Quiet text and icon buttons on the menu-bar glass: no fill at rest, a wash on hover, a
/// deeper step while pressed.
struct MenuFooterButtonStyle: ButtonStyle {
    var iconOnly = false

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        FooterLabel(configuration: configuration, iconOnly: iconOnly)
    }

    private struct FooterLabel: View {
        let configuration: ButtonStyle.Configuration
        let iconOnly: Bool
        @StateObject private var pointer = HoverState()
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(!isEnabled ? KedvioTheme.inkFaint : pointer.inside ? KedvioTheme.ink : KedvioTheme.inkSecondary)
                .padding(.horizontal, iconOnly ? 0 : KedvioTheme.Space.s)
                .frame(minHeight: KedvioTheme.Metric.controlSmall)
                .background(
                    configuration.isPressed ? KedvioTheme.selected : pointer.inside ? KedvioTheme.glassFillHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous)
                )
                .scaleEffect(
                    configuration.isPressed && !reduceMotion ? (iconOnly ? KedvioMotion.pressScaleIcon : KedvioMotion.pressScale) : 1
                )
                .animation(KedvioMotion.animation(.press, reduceMotion: reduceMotion), value: configuration.isPressed)
                .contentShape(Rectangle())
                .onHover { inside in withAnimation(KedvioMotion.animation(.hover, reduceMotion: reduceMotion)) { pointer.inside = inside } }
                .onDisappear { pointer.inside = false }
        }
    }
}
