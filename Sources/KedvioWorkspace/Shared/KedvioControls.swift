import AppKit
import SwiftUI

/// A sunken input field with an eyebrow label.
struct LabeledField: View {
    let label: String
    @Binding var text: String
    var prompt: String = ""
    var width: CGFloat? = nil
    /// Mono only for paths, patterns and commands; numbers and free text read in SF Pro.
    var mono = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(label)
            TextField(text: $text, prompt: Text(prompt).foregroundStyle(KedvioTheme.inkTertiary)) { Text(label) }
                .textFieldStyle(.plain)
                .font(mono ? KedvioFont.mono : KedvioFont.body)
                .focused($focused)
                .padding(.horizontal, 10)
                .frame(height: KedvioTheme.Metric.control)
                .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                        .strokeBorder(ControlEdge(active: focused ? KedvioTheme.accent : nil))
                }
                .background {
                    RoundedRectangle(cornerRadius: KedvioTheme.Radius.control + 3, style: .continuous)
                        .fill(KedvioTheme.accentSoft).padding(-3).opacity(focused ? 1 : 0)
                }
                .kedvioAnimation(.hover, value: focused)
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Secondary, ghost and danger buttons in the compact Instrument sizes.
struct KedvioSecondaryButtonStyle: ButtonStyle {
    enum Variant { case secondary, ghost, danger }
    var small = false
    var variant: Variant = .secondary
    var fullWidth = false
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        SecondaryLabel(configuration: configuration, small: small, variant: variant, fullWidth: fullWidth)
    }

    private struct SecondaryLabel: View {
        let configuration: ButtonStyle.Configuration
        let small: Bool
        let variant: Variant
        let fullWidth: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.rowActionWidth) private var minWidth
        @StateObject private var pointer = HoverState()
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: small ? KedvioTheme.Radius.chip : KedvioTheme.Radius.control, style: .continuous)
            configuration.label
                .lineLimit(1)
                .fixedSize()
                .font(small ? KedvioFont.buttonSmall : KedvioFont.button)
                .foregroundStyle(variant == .danger ? KedvioTheme.danger : variant == .ghost ? KedvioTheme.inkSecondary : KedvioTheme.ink)
                .padding(.horizontal, small ? 8 : 12)
                .frame(minWidth: variant == .ghost ? nil : minWidth)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: small ? KedvioTheme.Metric.controlSmall : KedvioTheme.Metric.control)
                .background(variant == .ghost ? Color.clear : KedvioTheme.control, in: shape)
                .background {
                    if configuration.isPressed { shape.fill(KedvioTheme.segment.opacity(0.7)) } else if pointer.inside && enabled { shape.fill(KedvioTheme.hover) }
                }
                .overlay { if variant != .ghost { shape.strokeBorder(ControlEdge()) } }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { pointer.inside = $0 }
        }
    }
}

extension ButtonStyle where Self == KedvioSecondaryButtonStyle {
    static var kedvioSecondary: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle() }
    static var kedvioSecondarySmall: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle(small: true) }
    static var kedvioGhost: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle(variant: .ghost) }
    static var kedvioGhostSmall: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle(small: true, variant: .ghost) }
    static var kedvioSecondaryFull: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle(fullWidth: true) }
    static var kedvioDangerOutline: KedvioSecondaryButtonStyle { KedvioSecondaryButtonStyle(variant: .danger) }
}

/// Hover state without the SwiftUI macro plugin, which Command Line Tools builds lack.
final class HoverState: ObservableObject {
    @Published var inside = false
}

/// An identifier the CLI uses (a mechanism, key or id): mono on a sunken chip, never a status.
struct CodeTag: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(KedvioFont.codeSmall)
            .foregroundStyle(KedvioTheme.inkSecondary)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous).strokeBorder(ControlEdge(quiet: KedvioTheme.hairline)) }
            .fixedSize()
    }
}

/// The destructive commit of a sheet: danger label on a soft danger fill. Never the default action
/// on its own; it confirms a plan the person has read.
struct KedvioDangerButtonStyle: ButtonStyle {
    var fullWidth = false
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        DangerLabel(configuration: configuration, fullWidth: fullWidth)
    }

    private struct DangerLabel: View {
        let configuration: ButtonStyle.Configuration
        let fullWidth: Bool
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
            configuration.label
                .lineLimit(1).fixedSize()
                .font(KedvioFont.buttonStrong)
                .foregroundStyle(KedvioTheme.danger)
                .padding(.horizontal, 12)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(minHeight: KedvioTheme.Metric.control)
                .background(KedvioTheme.dangerSoft, in: shape)
                .background { if configuration.isPressed { shape.fill(KedvioTheme.dangerSoft) } }
                .overlay { shape.strokeBorder(KedvioTheme.danger.opacity(0.5)) }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
    }
}

extension ButtonStyle where Self == KedvioDangerButtonStyle {
    static var kedvioDanger: KedvioDangerButtonStyle { KedvioDangerButtonStyle() }
    static var kedvioDangerFull: KedvioDangerButtonStyle { KedvioDangerButtonStyle(fullWidth: true) }
}

/// A small raised key that teaches a keyboard route.
struct Keycap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(KedvioFont.badge.weight(.medium))
            .foregroundStyle(KedvioTheme.inkSecondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(KedvioTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous).strokeBorder(ControlEdge(quiet: KedvioTheme.hairline)) }
            .modifier(KedvioTheme.Shadow.Key())
            .accessibilityHidden(true)
    }
}

/// Picks a folder or file with the standard open panel.
enum PathPicker {
    @MainActor static func choose(directory: Bool) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// The one segmented control: a 28 pt track (control fill, hairline edge, 2 pt inset) and a
/// raised thumb that slides to the chosen segment. `equalWidths` gives every segment the widest
/// label's width; `compactFallback` turns it into a menu at the same height when it doesn't fit.
/// The caller names the group with `.accessibilityLabel`.
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value
    var equalWidths = false
    var compactFallback = false
    /// SF Symbols shown in place of the labels, one per option; the labels stay as their names.
    var symbols: [String]? = nil

    init(options: [(label: String, value: Value)], selection: Binding<Value>,
         equalWidths: Bool = false, compactFallback: Bool = false, symbols: [String]? = nil) {
        self.options = options
        self._selection = selection
        self.equalWidths = equalWidths
        self.compactFallback = compactFallback
        self.symbols = symbols
    }

    var body: some View {
        if compactFallback {
            ViewThatFits(in: .horizontal) {
                SegmentTrack(options: options, selection: $selection, equalWidths: equalWidths, symbols: symbols)
                SegmentMenu(options: options, selection: $selection)
            }
        } else {
            SegmentTrack(options: options, selection: $selection, equalWidths: equalWidths, symbols: symbols)
        }
    }
}

private struct SegmentTrack<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value
    let equalWidths: Bool
    var symbols: [String]? = nil
    @Namespace private var segment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let track = RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
        Group {
            if equalWidths {
                // Every segment as wide as the widest label: a hidden copy of each label sets it.
                EqualWidthRow(spacing: KedvioTheme.Space.xxs) { buttons }
            } else {
                HStack(spacing: KedvioTheme.Space.xxs) { buttons }
            }
        }
        .kedvioAnimation(.selection, value: selection)
        .padding(KedvioTheme.Space.xxs)
        .frame(height: KedvioTheme.Metric.control)
        .background(KedvioTheme.segmentTrack, in: track)
        .overlay { track.strokeBorder(ControlEdge()) }
        .fixedSize()
        // One group: a label the caller sets names it, and each segment keeps its own name.
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(Array(options.enumerated()), id: \.element.value) { index, option in
            let selected = option.value == selection
            // The thumb animates on its own; the choice itself changes at once, so the content it
            // switches never cross-fades two views on top of each other.
            Button { selection = option.value } label: {
                Group {
                    if let symbol = symbols?[index] { Image(systemName: symbol) } else { Text(option.label) }
                }
                    .font(KedvioFont.segmentLabel)
                    .foregroundStyle(selected ? KedvioTheme.ink : KedvioTheme.controlLabel)
                    .lineLimit(1)
                    .padding(.horizontal, symbols == nil ? SegmentMetric.labelInset : 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: SegmentMetric.height)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: KedvioTheme.Radius.chip, style: .continuous)
                                .fill(KedvioTheme.segment)
                                .modifier(KedvioTheme.Shadow.Raised())
                                .matchedGeometryEffect(id: "segment", in: segment)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(symbols == nil ? "" : option.label)
            .accessibilityLabel(option.label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        }
    }
}

enum SegmentMetric {
    /// A segment inside the 28 pt track's 2 pt inset.
    static let height: CGFloat = 24
    /// Space either side of a segment's label.
    static let labelInset: CGFloat = 12
}

/// A menu of choices at the segmented control's height: its fallback when it doesn't fit, and
/// for more choices than segments can hold.
struct SegmentMenu<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
        Menu {
            // A toggle's tick is the system's own; an icon on a menu item may not be drawn.
            ForEach(options, id: \.value) { option in
                Toggle(option.label, isOn: Binding(get: { option.value == selection }, set: { _ in selection = option.value }))
            }
        } label: {
            HStack(spacing: KedvioTheme.Space.xs) {
                Text(options.first { $0.value == selection }?.label ?? "Choose")
                Image(systemName: "chevron.up.chevron.down").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.inkTertiary)
            }
            .font(KedvioFont.control).foregroundStyle(KedvioTheme.ink)
            .padding(.horizontal, SegmentMetric.labelInset)
            .frame(height: KedvioTheme.Metric.control)
            .background(KedvioTheme.control, in: shape)
            .overlay { shape.strokeBorder(ControlEdge()) }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // A label the caller sets replaces the visible text, so the choice is spoken as the value.
        .accessibilityValue(options.first { $0.value == selection }?.label ?? "Not set")
    }
}

/// Lays its children in a row, each as wide as the widest.
private struct EqualWidthRow: Layout {
    var spacing: CGFloat

    private func widest(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = widest(subviews)
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: width * CGFloat(subviews.count) + spacing * CGFloat(max(subviews.count - 1, 0)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = widest(subviews)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// A short label on a sunken ground with a hairline edge: a fact about a row (a command's
/// category, a kind), never a state. States use `StatusChip`'s dot.
struct TagChip: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(KedvioFont.eyebrow)
            .foregroundStyle(KedvioTheme.inkSecondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(KedvioTheme.surfaceSunken, in: RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous).strokeBorder(ControlEdge(quiet: KedvioTheme.hairline)) }
    }
}

/// The committing action of a view: the accent fill, never the signal colour.
struct KedvioPrimaryButtonStyle: ButtonStyle {
    var fullWidth = false
    var neutral = false
    var mutedAccentWhenDisabled = false
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        PrimaryLabel(configuration: configuration, fullWidth: fullWidth, neutral: neutral, mutedAccentWhenDisabled: mutedAccentWhenDisabled)
    }

    private struct PrimaryLabel: View {
        let configuration: ButtonStyle.Configuration
        let fullWidth: Bool
        let neutral: Bool
        let mutedAccentWhenDisabled: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        @Environment(\.rowActionWidth) private var minWidth

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: size == .small && minWidth != nil ? KedvioTheme.Radius.chip : KedvioTheme.Radius.control, style: .continuous)
            let disabledInk = mutedAccentWhenDisabled ? KedvioTheme.accent : KedvioTheme.inkTertiary
            let disabledFill = mutedAccentWhenDisabled ? KedvioTheme.accentSoft : KedvioTheme.selected
            configuration.label
                .lineLimit(1)
                .fixedSize()
                .font(size == .small ? KedvioFont.buttonSmall : size == .large ? KedvioFont.buttonStrong : KedvioFont.button)
                // Disabled, it drops to a plain control with readable text instead of fading the
                // filled button into a blank box.
                .foregroundStyle(enabled ? (neutral ? KedvioTheme.onAction : KedvioTheme.onAccent) : disabledInk)
                .padding(.horizontal, size == .small ? 8 : 12)
                .frame(minWidth: minWidth)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: size == .small ? KedvioTheme.Metric.controlSmall : size == .large ? KedvioTheme.Metric.controlLarge : KedvioTheme.Metric.control)
                .background(enabled ? (neutral ? KedvioTheme.action : KedvioTheme.accent).opacity(configuration.isPressed ? 0.85 : 1) : disabledFill,
                            in: shape)
                .contentShape(shape)
        }
    }
}

extension ButtonStyle where Self == KedvioPrimaryButtonStyle {
    static var kedvioPrimary: KedvioPrimaryButtonStyle { KedvioPrimaryButtonStyle() }
    static var kedvioPrimaryFull: KedvioPrimaryButtonStyle { KedvioPrimaryButtonStyle(fullWidth: true) }
}
