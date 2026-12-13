import SwiftUI

/// A short message that slides up from the bottom, with buttons under it.
struct MessageSheet<Buttons: View>: View {
    let title: String
    /// Under the title, if it needs saying.
    var text: String?
    @ViewBuilder let buttons: Buttons

    @State private var height: CGFloat = 300

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(title)
                    .font(.title20)
                    .accessibilityAddTraits(.isHeader)
                if let text {
                    Text(text)
                        .font(.body15)
                        .lineSpacing(3)
                        .foregroundStyle(Color.muted)
                        .frame(maxWidth: 310)
                        .padding(.top, 8)
                }
                VStack(spacing: 10) { buttons }
                    .padding(.top, 24)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 38)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .sheetStyle(height: height)
    }
}

extension ScrollView {
    /// A white sheet as tall as what's in it, sliding up from the bottom.
    func sheetStyle(height: CGFloat) -> some View {
        scrollBounceBehavior(.basedOnSize)
            .foregroundStyle(Color.ink)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
            .presentationBackground(.white)
    }
}

/// A photo filling its space, or a blank one until there is a photo.
struct PhotoOrBlank: View {
    let image: UIImage?

    var body: some View {
        Color.blank
            // Filling a plain colour stops a wide photo stretching the space.
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
    }
}
