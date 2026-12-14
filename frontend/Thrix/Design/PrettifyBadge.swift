import SwiftUI

/// A spinning badge on a photo being prettified.
struct PrettifyBadge: View {
    let size: CGFloat

    var body: some View {
        ProgressView()
            .tint(.white)
            .scaleEffect(size / 40)
            .frame(width: size, height: size)
            .background(Color.ink, in: .circle)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
    }
}
