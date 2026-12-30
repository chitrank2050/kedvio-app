import SwiftUI

// MARK: - Shared

/// A workspace folder row: path field, Choose…, and remembered between launches.
struct ContextWorkspacePicker: View {
    @Binding var path: String
    var label = "Workspace"
    var directory = true

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            LabeledField(label: label, text: $path, prompt: directory ? "/path/to/folder" : "/path/to/file", mono: true)
            Button("Choose") {
                choosePath(into: $path, directory: directory)
            }
            .buttonStyle(.kedvioSecondary)
        }
    }
}

/// The path picker and input fields share one row when space allows.
struct ContextToolInputs<Picker: View, Fields: View>: View {
    @ViewBuilder var picker: Picker
    @ViewBuilder var fields: Fields

    /// In a card, like Pack's settings, so every Context tool's form reads the same way.
    var body: some View {
        KedvioCard(nil, padding: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 8) {
                    picker
                    fields
                }
                .frame(minWidth: 620, idealWidth: 620, maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 12) {
                    picker
                    HStack(alignment: .bottom, spacing: 8) {
                        fields
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

/// The empty tool result, with an action when the form needs an input to run.
struct ContextPlaceholder: View {
    let title: String
    let detail: String
    var action: String? = nil
    var perform: (() -> Void)? = nil
    var footnote: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(KedvioFont.bodyEmphasis).foregroundStyle(KedvioTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .multilineTextAlignment(.center).lineSpacing(3)
                .frame(maxWidth: 540)
                .fixedSize(horizontal: false, vertical: true)
            if let action, let perform {
                Button(action: perform) {
                    Text(action)
                        .font(KedvioFont.body)
                        .foregroundStyle(KedvioTheme.inkSecondary)
                        .padding(.horizontal, KedvioTheme.Space.l)
                        .frame(height: KedvioTheme.Metric.control)
                        .overlay {
                            RoundedRectangle(cornerRadius: KedvioTheme.Radius.control, style: .continuous)
                                .strokeBorder(ControlEdge())
                                .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .modifier(RowHover())
                }
                .buttonStyle(.plain)
                .padding(.top, KedvioTheme.Space.s)
            }
            if let footnote {
                Text(footnote).font(KedvioFont.footnote).foregroundStyle(KedvioTheme.inkTertiary)
                    .multilineTextAlignment(.center).padding(.top, 2)
            }
        }
        .padding(.vertical, KedvioTheme.Space.xxxl)
        .padding(.horizontal, KedvioTheme.Space.xxxl)
        .frame(maxWidth: .infinity, minHeight: 148)
        .modifier(ContextPlaceholderBackground())
    }
}

/// A one-line placeholder card for failed and empty results.
struct ContextResultMessage: View {
    let message: String
    let symbol: String

    var empty = false

    var body: some View {
        let label = Label(message, systemImage: symbol)
            .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
        if empty {
            Text(message)
                .font(KedvioFont.bodyEmphasis)
                .foregroundStyle(KedvioTheme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(KedvioTheme.Space.xxxl)
                .frame(maxWidth: .infinity, minHeight: 148)
                .modifier(ContextPlaceholderBackground())
        } else {
            KedvioCard(nil) { label }
        }
    }
}

struct ContextToolRunButton: View {
    let title: String
    let busy: Bool
    var disabled = false
    var symbol: String? = nil
    var busyTitle = "Working…"
    var mutedAccentWhenDisabled = false
    /// False once a result shows its own primary action: one filled button per view.
    var prominent = true
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            // Both labels share one frame, so the action keeps its width
            // when the title turns into "Working…".
            ZStack {
                Group {
                    if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
                }
                .opacity(busy ? 0 : 1)
                .accessibilityHidden(busy)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).tint(KedvioTheme.inkTertiary)
                    Text(busyTitle)
                }
                .opacity(busy ? 1 : 0)
                .accessibilityHidden(!busy)
            }
        }
        Group {
            if prominent {
                button.buttonStyle(KedvioPrimaryButtonStyle(mutedAccentWhenDisabled: mutedAccentWhenDisabled))
            } else {
                button.buttonStyle(.kedvioSecondarySmall)
            }
        }
            .controlSize(.small)
            .disabled(busy || disabled)
            .keyboardShortcut(.return, modifiers: .command)
    }
}

/// A thin budget bar; warning when the selection is over budget.
struct ContextBudgetBar: View {
    let value: Double
    var tint: Color = KedvioTheme.dataMid

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                MeterTrack()
                Capsule().fill(tint)
                    .frame(width: max(6, proxy.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

struct ContextPlaceholderBackground: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.surface, style: .continuous)
        content
            .background(KedvioTheme.surface, in: shape)
            .overlay {
                shape.strokeBorder(ControlEdge(), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)
            }
    }
}

struct ContextToolProgress: View {
    let label: String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView(label).controlSize(.small)
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.kedvioSecondary)
        }
        .padding(12)
        .frame(minHeight: 56)
        .modifier(SurfaceCard())
    }
}
