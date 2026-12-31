import AppKit
import SwiftUI
import Testing

@testable import KedvioWorkspace

@MainActor @Suite struct KeyboardScrollTests {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    @Test func keysScrollAndStopAtBothEnds() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        scroll.documentView = Flipped(frame: NSRect(x: 0, y: 0, width: 200, height: 1_000))
        func after(_ key: KeyEquivalent) -> CGFloat {
            KeyboardScrollProbe.scroll(scroll, key: key)
            return scroll.contentView.bounds.minY
        }
        #expect(after(.upArrow) == 0)
        #expect(after(.downArrow) == 40)
        #expect(after(.pageDown) == 200)
        #expect(after(.pageUp) == 40)
        #expect(after(.end) == 800)
        #expect(after(.pageDown) == 800)
        #expect(after(.home) == 0)
    }

    @Test func findsTheScrollViewItCoversNotTheOneAround() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let page = Flipped(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let inner = NSScrollView(frame: NSRect(x: 20, y: 20, width: 200, height: 100))
        let cover = NSView(frame: inner.frame)
        page.addSubview(inner)
        page.addSubview(cover)
        outer.documentView = page
        window.contentView = outer
        let probe = KeyboardScrollProbe()
        #expect(probe.scrollView == nil)
        probe.view = cover
        #expect(probe.scrollView === inner)
    }
}
