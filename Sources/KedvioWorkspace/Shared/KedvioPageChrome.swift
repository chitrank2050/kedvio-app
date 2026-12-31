import SwiftUI

/// The title bar's refresh control, the same on every page: an icon that turns into a spinner
/// while a read is running.
struct RefreshButton: View {
    let busy: Bool
    var help = "Refresh (⌘R)"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.kedvioGhost)
        .disabled(busy)
        .accessibilityLabel(busy ? "Refreshing" : "Refresh")
        .help(help)
    }
}

/// Page header shared by every destination: title, one-line subtitle, actions at the right.
/// Carries a page's actions up to the window's title bar, beside the breadcrumb.
struct PageToolbarKey: PreferenceKey {
    static var defaultValue: AnyView? { nil }
    static func reduce(value: inout AnyView?, nextValue: () -> AnyView?) { value = nextValue() ?? value }
}

extension View {
    /// Places `actions` in the title bar while this page is on screen.
    func pageToolbar<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        preference(key: PageToolbarKey.self, value: AnyView(HStack(spacing: 8) { actions() }.fixedSize()))
    }
}

/// The page's content column: the responsive gutter on both sides, capped at `max`, and
/// centred once the window is wider than that. Form pages pass `Metric.formMax`.
private struct PageColumn: ViewModifier {
    var max: CGFloat
    var bottom = false
    var top = true
    @Environment(\.pageGutter) private var gutter

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, gutter)
            // Clear room above the header for focus rings at the top of the scroll.
            .padding(.top, top ? 10 : 0)
            .padding(.bottom, bottom ? gutter : 0)
            .frame(maxWidth: max + gutter * 2, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

extension View {
    /// Places a page's content in the shared, centred content column.
    func pageColumn(max: CGFloat = KedvioTheme.Metric.contentMax, bottomGutter: Bool = false, top: Bool = true) -> some View {
        modifier(PageColumn(max: max, bottom: bottomGutter, top: top))
    }
}

/// What a page says about its data, trailing its title.
enum PageStatus: Equatable {
    case none
    /// "Checked 7:07 PM".
    case checked(Date)
    /// A refresh is running while the last data stays on screen.
    case refreshing
    /// The last refresh failed; the message is the CLI's own (`CLIMessage.text(for:)`).
    case failed(String)
}

/// The top of every workspace page: the title (the sidebar's name for it), one sentence on what
/// it holds, its status trailing the title, and optionally the page's sub-view control.
struct PageHeader: View {
    let title: String
    let subtitle: String
    var status: PageStatus = .none
    var views: AnyView? = nil
    var inlineAction: AnyView? = nil

    init(title: String, subtitle: String, status: PageStatus = .none, views: AnyView? = nil, inlineAction: AnyView? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.views = views
        self.inlineAction = inlineAction
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The breadcrumb is the title, so the page opens with its one sentence, as before the
            // redesign; the status trails it.
            HStack(alignment: .center, spacing: KedvioTheme.Space.m) {
                Text(subtitle)
                    .font(KedvioFont.body).foregroundStyle(KedvioTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel(subtitle.isEmpty ? title : title + ". " + subtitle)
                if status != .none {
                    PageStatusView(status: status).fixedSize()
                }
                if let inlineAction {
                    inlineAction.fixedSize()
                }
            }
            if let views {
                views.padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The trailing status of a `PageHeader`. Its line is always laid out, so the header keeps its
/// height whether or not there is a status.
private struct PageStatusView: View {
    let status: PageStatus
    @StateObject private var popover = PopoverState()

    var body: some View {
        Group {
            switch status {
            case .none:
                Text(" ").accessibilityHidden(true)
            case .checked(let date):
                Text("Checked " + KedvioFormat.checked(date)).monospacedDigit()
            case .refreshing:
                HStack(spacing: KedvioTheme.Space.s) {
                    ProgressView().controlSize(.mini)
                    Text("Refreshing…")
                }
            case .failed(let message):
                Button {
                    popover.shown.toggle()
                } label: {
                    HStack(spacing: KedvioTheme.Space.xs) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(KedvioTheme.warning)
                            .accessibilityHidden(true)
                        Text("Couldn't refresh").foregroundStyle(KedvioTheme.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show what the CLI said")
                .popover(isPresented: $popover.shown, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: KedvioTheme.Space.m) {
                        Text(message)
                            .font(KedvioFont.caption).foregroundStyle(KedvioTheme.ink)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Copy message") { Pasteboard.copy(message) }.buttonStyle(.kedvioGhostSmall)
                    }
                    .padding(KedvioTheme.Space.l)
                    .frame(width: 320, alignment: .leading)
                }
            }
        }
        .font(KedvioFont.footnote)
        .foregroundStyle(KedvioTheme.inkTertiary)
        .lineLimit(1)
        .fixedSize()
    }
}

/// Whether a popover is open, without the SwiftUI macro plugin.
final class PopoverState: ObservableObject {
    @Published var shown = false
}

/// A destination: `PageHeader` at the top of the scrolling column, its content, and an optional
/// sticky footer bar. ⌘R runs `refresh` when one is supplied.
struct KedvioPage<Actions: View, Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    var status: PageStatus = .none
    var views: AnyView? = nil
    var inlineAction: AnyView? = nil
    var refresh: (() async -> Void)? = nil
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    init(
        title: String, subtitle: String, status: PageStatus = .none, views: AnyView? = nil,
        inlineAction: AnyView? = nil, refresh: (() async -> Void)? = nil, @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.views = views
        self.inlineAction = inlineAction
        self.refresh = refresh
        self.actions = actions()
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: KedvioTheme.Metric.section) {
                    PageHeader(title: title, subtitle: subtitle, status: status, views: views, inlineAction: inlineAction)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pageColumn(bottomGutter: true)
            }
            .pageToolbar { actions }
            .scrollBounceBehavior(.basedOnSize)
            // Tab reaches the cards below the fold before the footer.
            .focusSection()
            if Footer.self != EmptyView.self {
                PageFooter { footer }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(KedvioTheme.canvas)
        .background {
            if let refresh {
                Button("Refresh") { Task { await refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

extension KedvioPage where Footer == EmptyView {
    init(
        title: String, subtitle: String, status: PageStatus = .none, views: AnyView? = nil,
        inlineAction: AnyView? = nil, refresh: (() async -> Void)? = nil,
        @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title, subtitle: subtitle, status: status, views: views, inlineAction: inlineAction, refresh: refresh,
            actions: actions, content: content, footer: { EmptyView() })
    }
}

/// The window's bottom bar: equivalent CLI commands and status, pinned on the bar material.
private struct FooterNoteHiddenKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set by `PageFooter` when its line is too narrow for the trailing note.
    var footerNoteHidden: Bool {
        get { self[FooterNoteHiddenKey.self] }
        set { self[FooterNoteHiddenKey.self] = newValue }
    }
}

/// The quiet note at the end of a page footer; it gives way before the commands do.
struct FooterNote: View {
    let text: String
    @Environment(\.footerNoteHidden) private var hidden

    init(_ text: String) { self.text = text }

    var body: some View {
        if !hidden {
            Text(text).foregroundStyle(KedvioTheme.inkTertiary).lineLimit(1)
        }
    }
}

struct PageFooter<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // Everything when it fits; then without the trailing note; then the commands scroll.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }.lineLimit(1).fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 8) { content }.lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .environment(\.footerNoteHidden, true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { content }.lineLimit(1).fixedSize()
                    .padding(.trailing, 24)
            }
            .environment(\.footerNoteHidden, true)
            // A soft trailing edge, so commands that run past the bar read as scrollable rather
            // than cut off.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 32)
                }
            }
        }
        .font(KedvioFont.caption)
        .foregroundStyle(KedvioTheme.inkSecondary)
        .padding(.horizontal, KedvioTheme.Layout.barInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: KedvioTheme.Metric.bar)
        .background(KedvioTheme.canvas)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// A page-level heading between groups of cards: a small label, a line of context and controls.
struct PageSection<Accessory: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var accessory: Accessory

    init(_ title: String, detail: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.detail = detail
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(KedvioFont.cardTitle)
                    .foregroundStyle(KedvioTheme.ink)
                Text(detail).font(KedvioFont.caption).foregroundStyle(KedvioTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }
}

extension PageSection where Accessory == EmptyView {
    init(_ title: String, detail: String) {
        self.init(title, detail: detail) { EmptyView() }
    }
}
