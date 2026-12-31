import AppKit
import SwiftUI

/// The Kedvio mark, drawn from the geometry of assets/logo.svg (800-unit box).
struct KedvioMark: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 800
            let box = CGRect(x: 0, y: 0, width: 800 * scale, height: 800 * scale)
            context.fill(
                Path(roundedRect: box, cornerRadius: 180 * scale, style: .continuous),
                with: .color(Color(.sRGB, red: 9 / 255, green: 9 / 255, blue: 11 / 255)))
            var strokes = Path()
            strokes.move(to: CGPoint(x: 280 * scale, y: 220 * scale))
            strokes.addLine(to: CGPoint(x: 280 * scale, y: 580 * scale))
            strokes.move(to: CGPoint(x: 324 * scale, y: 388 * scale))
            strokes.addLine(to: CGPoint(x: 520 * scale, y: 220 * scale))
            strokes.move(to: CGPoint(x: 324 * scale, y: 412 * scale))
            strokes.addLine(to: CGPoint(x: 520 * scale, y: 580 * scale))
            context.stroke(strokes, with: .color(.white), style: StrokeStyle(lineWidth: 48 * scale, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

extension NSImage {
    /// The menu bar mark: the bare K from the brand set, as a template image so it follows the
    /// menu bar's colour. Drawn from the same strokes if the bundled file is missing.
    static var kedvioTemplate: NSImage {
        let size = NSSize(width: 18, height: 18)
        let image =
            Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(size: size, flipped: true) { _ in
                let scale: CGFloat = 18 / 800
                let path = NSBezierPath()
                path.lineWidth = 72 * scale
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: NSPoint(x: 245 * scale, y: 170 * scale))
                path.line(to: NSPoint(x: 245 * scale, y: 630 * scale))
                path.move(to: NSPoint(x: 555 * scale, y: 170 * scale))
                path.line(to: NSPoint(x: 335 * scale, y: 400 * scale))
                path.line(to: NSPoint(x: 555 * scale, y: 630 * scale))
                NSColor.black.setStroke()
                path.stroke()
                return true
            }
        image.size = size
        image.isTemplate = true
        image.accessibilityDescription = "Kedvio"
        return image
    }
}
