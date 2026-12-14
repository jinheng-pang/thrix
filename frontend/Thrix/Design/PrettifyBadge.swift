import SwiftUI

/// A spinning badge on a photo being prettified.
struct PrettifyBadge: View {
    /// Its width and height.
    let size: CGFloat

    var body: some View {
        ProgressView()
            .tint(.white)
            // The system's spinner is 20 points wide, and fills half the badge.
            .scaleEffect(size / 40)
            .frame(width: size, height: size)
            .background(Color.ink, in: .circle)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
    }
}
