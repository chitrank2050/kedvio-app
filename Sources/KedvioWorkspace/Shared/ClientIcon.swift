import AppKit
import SwiftUI

/// A coding client's own app icon, read at run time from the app installed on this Mac. Kedvio
/// never draws or bundles vendor marks: when the app is not installed, a neutral monogram stands in.
struct ClientIcon: View {
    let name: String
    var size: CGFloat = 22

    var body: some View {
        if let image = ClientIconCache.image(for: name) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Text(Self.monogram(name))
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(KedvioTheme.inkSecondary)
                .frame(width: size, height: size)
                .background(KedvioTheme.control, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    static func monogram(_ name: String) -> String {
        let words = name.split(separator: " ")
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first) : Array(name.prefix(1))
        return String(letters).uppercased()
    }
}

@MainActor
enum ClientIconCache {
    /// Apps that host each client; the first one installed provides the icon.
    private static let bundles: [String: [String]] = [
        "claude": ["com.anthropic.claudefordesktop"],
        "codex": ["com.openai.codex"],
        "opencode": ["ai.opencode.desktop"],
    ]
    /// Icons kept in a bundle inside the host app: the Codex app ships its own icon this way, while
    /// the app around it carries ChatGPT's.
    private static let nested: [String: String] = ["codex": "Contents/Resources/icon-codex.bundle"]
    private static var cache: [String: NSImage?] = [:]

    static func image(for name: String) -> NSImage? {
        let key = name.lowercased().replacingOccurrences(of: " cli", with: "")
            .replacingOccurrences(of: " code", with: "").replacingOccurrences(of: " ", with: "")
        if let hit = cache[key] { return hit }
        let image = bundles[key]?.lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .first
            .map { colourIcon($0, nested: nested[key]) ?? NSWorkspace.shared.icon(forFile: $0.path) }
        cache[key] = image
        return image
    }

    /// The app's own icon, in colour. The system's icon follows the person's icon style, which in a
    /// dark or tinted style turns every client into the same grey tile.
    private static func colourIcon(_ app: URL, nested path: String?) -> NSImage? {
        if let path, let bundle = Bundle(url: app.appendingPathComponent(path)),
            let name = bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String,
            let image = bundle.image(forResource: name)
        {
            return image
        }
        guard let name = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleIconFile") as? String else { return nil }
        let file = name.hasSuffix(".icns") ? name : name + ".icns"
        return NSImage(contentsOf: app.appendingPathComponent("Contents/Resources").appendingPathComponent(file))
    }
}
