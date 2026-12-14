import SwiftUI

/// Hides a view without unloading it, so it keeps its place.
struct Shown: ViewModifier {
    let isShown: Bool

    init(_ isShown: Bool) { self.isShown = isShown }

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}
