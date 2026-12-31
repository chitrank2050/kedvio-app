import SwiftUI

extension View {
    /// For a scroll view with nothing in it to Tab to: Tab stops on it and the arrow, Page and
    /// Home/End keys scroll it. SwiftUI's own focusable scroll view gets those keys and ignores them.
    @ViewBuilder func keyboardScrolls(_ enabled: Bool = true) -> some View {
        if enabled { modifier(KeyboardScroll()) } else { self }
    }
}

private struct KeyboardScroll: ViewModifier {
    @StateObject private var probe = KeyboardScrollProbe()

    func body(content: Content) -> some View {
        content
            .background(ProbeView(probe: probe))
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end]) { press in
                guard let scroll = probe.scrollView else { return .ignored }
                KeyboardScrollProbe.scroll(scroll, key: press.key)
                return .handled
            }
    }

    private struct ProbeView: NSViewRepresentable {
        let probe: KeyboardScrollProbe
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            probe.view = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

@MainActor
final class KeyboardScrollProbe: ObservableObject {
    weak var view: NSView?

    /// The scroll view drawn exactly over the probe.
    var scrollView: NSScrollView? {
        guard let view, let root = view.window?.contentView else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        func find(_ candidate: NSView) -> NSScrollView? {
            if let scroll = candidate as? NSScrollView,
                scroll.convert(scroll.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(frame),
                abs(scroll.bounds.height - frame.height) < 2
            {
                return scroll
            }
            for child in candidate.subviews { if let scroll = find(child) { return scroll } }
            return nil
        }
        return find(root)
    }

    static func scroll(_ scroll: NSScrollView, key: KeyEquivalent) {
        let clip = scroll.contentView
        let page = clip.bounds.height
        let line: CGFloat = 40
        let end = max(0, (scroll.documentView?.frame.height ?? 0) - page)
        let y = clip.bounds.minY
        let target: CGFloat =
            switch key {
            case .upArrow: y - line
            case .downArrow: y + line
            // Keep a line of the last page in view.
            case .pageUp: y - page + line
            case .pageDown: y + page - line
            case .home: 0
            case .end: end
            default: y
            }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(target, 0), end)))
        scroll.reflectScrolledClipView(clip)
    }
}
