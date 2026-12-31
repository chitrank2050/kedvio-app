import SwiftUI

/// The Add tools sheet's state: the client, the ticked tools, and the plan under review.
@MainActor
final class SetupModel: ObservableObject {
    @Published var client: Client
    @Published var selected: Set<String> = []
    @Published var reviewing: SetupChange?

    init(client: Client) { self.client = client }

    /// A tool this flow can set up for `client`: not set up there, not switched off there, offered
    /// by the CLI for install, and not one that needs the client's own executable (those go
    /// through the tool's own Install review, which asks for it).
    nonisolated static func installable(_ tool: Tool, client: Client, sample: Bool) -> Bool {
        tool.states[client] == .missing && !tool.disabled.contains(client) && !tool.requiresClientExecutable
            && (sample || tool.supportedActions.contains(.install))
    }

    /// Why a tool can't be ticked for `client`, in a few words; nil when it can.
    nonisolated static func unavailableReason(_ tool: Tool, client: Client, sample: Bool) -> String? {
        guard let state = tool.states[client] else { return "Not offered for \(client.rawValue)" }
        if tool.disabled.contains(client) { return "Switched off in \(client.rawValue)" }
        if state != .missing { return state.rawValue }
        if tool.requiresClientExecutable { return "Needs the client's executable: use Install in its row" }
        if !sample && !tool.supportedActions.contains(.install) {
            return tool.unavailableReasons[.install] ?? "The CLI doesn't offer Install for it now"
        }
        return nil
    }

    /// The chosen tools for the current client, in catalogue order; nil when none is chosen.
    func change(catalogue: [Tool], sample: Bool) -> SetupChange? {
        let tools = catalogue.filter { selected.contains($0.id) && Self.installable($0, client: client, sample: sample) }
        return tools.isEmpty ? nil : SetupChange(client: client, tools: tools)
    }

    /// Ticks every tool that can be set up for the current client.
    func selectAll(catalogue: [Tool], sample: Bool) {
        selected = Set(catalogue.filter { Self.installable($0, client: client, sample: sample) }.map(\.id))
    }
}

/// Add tools: choose a client, tick catalogue tools, then review one `setup-client` plan.
struct SetupFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var state: WorkspaceState
    let width: CGFloat
    @StateObject private var model: SetupModel

    init(state: WorkspaceState, width: CGFloat) {
        self.state = state
        self.width = width
        _model = StateObject(wrappedValue: SetupModel(client: state.compactClient))
    }

    private var catalogue: [Tool] { state.sample ? Tool.examples : state.catalogue }
    private var change: SetupChange? { model.change(catalogue: catalogue, sample: state.sample) }

    var body: some View {
        if let review = model.reviewing {
            ChangeReview(change: .setup(review), sample: state.sample, width: width) { await state.refresh() }
        } else {
            picker
                .onAppear { model.selectAll(catalogue: catalogue, sample: state.sample) }
                .onChange(of: model.client) { _, _ in model.selectAll(catalogue: catalogue, sample: state.sample) }
        }
    }

    private var picker: some View {
        let chosen = change?.tools ?? []
        let available = catalogue.filter { SetupModel.installable($0, client: model.client, sample: state.sample) }
        return SheetScaffold(
            title: "Add tools",
            subtitle: "Choose a client and the tools to set up. Kedvio shows the plan before it writes anything.",
            size: .medium
        ) {
            SheetSteps(steps: ["Choose", "Review", "Apply"], current: 0)
            VStack(alignment: .leading, spacing: KedvioTheme.Space.s) {
                Eyebrow("Client")
                SegmentedChoice(options: Client.allCases.map { ($0.rawValue, $0) }, selection: $model.client, equalWidths: true)
                    .accessibilityLabel("Client")
            }
            KedvioCard("Tools", flush: true) {
                if available.count > 1 {
                    Button(chosen.count == available.count ? "Clear" : "Select all") {
                        if chosen.count == available.count {
                            model.selected = []
                        } else {
                            model.selectAll(catalogue: catalogue, sample: state.sample)
                        }
                    }
                    .buttonStyle(.kedvioGhostSmall)
                }
            } content: {
                VStack(spacing: 0) {
                    ForEach(catalogue) { tool in
                        Rectangle().fill(KedvioTheme.hairline).frame(height: KedvioTheme.Stroke.separator)
                        row(tool)
                    }
                }
            }
            if let change {
                CommandChip(
                    command: KedvioCLI.display([
                        "setup", "--client", change.client.coreID, "--tools", change.tools.map(\.id).joined(separator: ","),
                    ]))
            } else {
                Text(
                    available.isEmpty
                        ? "Every catalogue tool is already set up in \(model.client.rawValue), or needs its own review."
                        : "Tick at least one tool to review."
                )
                .font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(.kedvioSecondary).keyboardShortcut(.cancelAction)
            Button(chosen.isEmpty ? "Review" : "Review \(chosen.count) \(chosen.count == 1 ? "tool" : "tools")") {
                model.reviewing = change
            }
            .buttonStyle(.kedvioPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(change == nil)
        }
        .frame(width: width)
    }

    /// One catalogue tool: a checkbox, its name, and its catalogue version or why it can't be ticked.
    private func row(_ tool: Tool) -> some View {
        let reason = SetupModel.unavailableReason(tool, client: model.client, sample: state.sample)
        let checked = reason == nil && model.selected.contains(tool.id)
        return SetupRow(enabled: reason == nil) {
            if checked { model.selected.remove(tool.id) } else { model.selected.insert(tool.id) }
        } content: {
            CheckMark(on: checked).opacity(reason == nil ? 1 : 0.4)
            Text(tool.name).font(KedvioFont.bodyMedium)
                .foregroundStyle(reason == nil ? KedvioTheme.ink : KedvioTheme.inkTertiary)
                .lineLimit(1)
            Spacer(minLength: KedvioTheme.Space.m)
            Text(reason ?? tool.catalogVersion ?? "")
                .font(KedvioFont.caption).monospacedDigit()
                .foregroundStyle(KedvioTheme.inkTertiary)
                .lineLimit(1).truncationMode(.tail)
                .help(reason ?? "Catalogue version")
        }
        .accessibilityLabel(tool.name + (reason.map { ", " + $0 } ?? tool.catalogVersion.map { ", version " + $0 } ?? ""))
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// A checklist row: 40 tall, inset 16, square hover wash; the whole row toggles.
private struct SetupRow<Content: View>: View {
    let enabled: Bool
    let toggle: () -> Void
    @ViewBuilder var content: Content
    @StateObject private var pointer = HoverState()
    @Environment(\.rowInset) private var inset

    var body: some View {
        HStack(spacing: KedvioTheme.Space.m) { content }
            .padding(.horizontal, inset)
            .frame(maxWidth: .infinity, minHeight: KedvioTheme.Metric.row, alignment: .leading)
            .background(Rectangle().fill(pointer.inside && enabled ? KedvioTheme.hover : .clear))
            .contentShape(Rectangle())
            .onHover { pointer.inside = $0 }
            .onTapGesture { if enabled { toggle() } }
            .focusable(enabled, interactions: .activate)
            .onKeyPress(.space) {
                if enabled { toggle() }
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { toggle() } }
    }
}

/// A 14pt checkbox: a faint edge at rest, accent fill and a white tick when on.
private struct CheckMark: View {
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: KedvioTheme.Radius.tag, style: .continuous)
        ZStack {
            shape.fill(on ? KedvioTheme.accent : Color.clear)
            shape.strokeBorder(on ? KedvioTheme.accent : KedvioTheme.controlBorder, lineWidth: KedvioTheme.Stroke.edge)
            if on {
                Image(systemName: "checkmark").font(KedvioFont.glyphSmall).foregroundStyle(KedvioTheme.onAccent)
            }
        }
        .frame(width: KedvioTheme.Space.xl - KedvioTheme.Space.xxs, height: KedvioTheme.Space.xl - KedvioTheme.Space.xxs)
        .kedvioAnimation(.hover, value: on)
        .accessibilityHidden(true)
    }
}
