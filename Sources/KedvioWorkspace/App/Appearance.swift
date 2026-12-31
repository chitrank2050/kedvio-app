import AppKit
import SwiftUI

enum AppearanceChoice: String, CaseIterable {
    case system, light, dark

    var title: String { rawValue.capitalized }

    /// The `appearance` defaults key.
    static let key = "appearance"

    /// The choice a stored value names. Older builds stored the title ("System", "Dark"), so the
    /// match ignores case; anything else, or nothing, is System.
    static func stored(_ raw: String?) -> AppearanceChoice {
        guard let raw else { return .system }
        return AppearanceChoice(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased()) ?? .system
    }

    /// The choice in `defaults`. Rewrites a stored value that isn't already the lowercase raw
    /// value, so the Settings control, which matches raw values exactly, shows a selection.
    static func current(in defaults: UserDefaults = .standard) -> AppearanceChoice {
        let raw = defaults.string(forKey: key)
        let choice = stored(raw)
        if let raw, raw != choice.rawValue { defaults.set(choice.rawValue, forKey: key) }
        return choice
    }

    @MainActor func apply() {
        NSApp.appearance =
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
    }
}
