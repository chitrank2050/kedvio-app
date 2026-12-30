import SwiftUI

/// The workspace's card ground; an alias of `SurfaceCard` for list surfaces.
struct WorkspaceSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(SurfaceCard())
    }
}
