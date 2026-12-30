import AppKit

/// Scrolls the control that Tab just focused into view. SwiftUI moves focus to controls outside
/// the visible part of a scroll view without scrolling to them. One hook covers every page and
/// sheet; clicks never scroll.
@MainActor
enum FocusReveal {
    private static var monitor: Any?
    private static let tab: UInt16 = 48

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == tab {
                let window = event.window
                // After the window has handled the key and moved focus.
                DispatchQueue.main.async {
                    // A sheet or search closing on the same key leaves nothing to reveal.
                    if let view = window?.firstResponder as? NSView { reveal(view) }
                }
            }
            return event
        }
    }

    /// The margin keeps the next control in view too: SwiftUI visits controls it can see first.
    static func reveal(_ view: NSView) {
        guard view.enclosingScrollView != nil else { return }
        view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -60))
    }
}
