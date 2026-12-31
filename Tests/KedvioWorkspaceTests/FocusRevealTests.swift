import AppKit
import Testing

@testable import KedvioWorkspace

@MainActor @Suite struct FocusRevealTests {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    @Test func scrollsOnlyWhenTheControlIsOutOfView() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let page = Flipped(frame: NSRect(x: 0, y: 0, width: 200, height: 1_000))
        scroll.documentView = page
        func control(at y: CGFloat) -> NSView {
            let view = NSView(frame: NSRect(x: 0, y: y, width: 100, height: 20))
            page.addSubview(view)
            return view
        }
        FocusReveal.reveal(control(at: 70))
        #expect(scroll.contentView.bounds.minY == 0)
        let below = control(at: 600)
        FocusReveal.reveal(below)
        #expect(scroll.contentView.bounds.contains(below.frame))
        // Back up, as Shift-Tab does.
        let top = control(at: 0)
        FocusReveal.reveal(top)
        #expect(scroll.contentView.bounds.contains(top.frame))
    }
}
