import AppKit
import SwiftUI

@MainActor
final class ChartReveal: ObservableObject {
    @Published private(set) var progress: CGFloat = 1
    private var playback: Task<Void, Never>?

    func play() {
        playback?.cancel()
        playback = Task {
            progress = 0
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            withAnimation(KedvioMotion.reveal) { progress = 1 }
        }
    }
}

struct ChartWindowObserver: NSViewRepresentable {
    let onShow: () -> Void

    func makeNSView(context: Context) -> Observer { Observer() }
    func updateNSView(_ view: Observer, context: Context) { view.onShow = onShow }

    final class Observer: NSView {
        var onShow: (() -> Void)?
        private var visible = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            visible = false
            guard let window else { return }
            center.addObserver(
                self, selector: #selector(checkVisibility), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            checkVisibility()
        }

        @objc private func checkVisibility() {
            let nowVisible = window?.occlusionState.contains(.visible) == true
            if nowVisible && !visible { onShow?() }
            visible = nowVisible
        }
    }
}
