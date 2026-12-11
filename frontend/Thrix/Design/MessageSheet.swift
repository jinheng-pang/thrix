import SwiftUI

/// A short message that slides up from the bottom, with buttons under it.
struct MessageSheet<Buttons: View>: View {
    let title: String
    let text: String
    @ViewBuilder let buttons: Buttons

    @State private var height: CGFloat = 300

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(title)
                    .font(.title20)
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .font(.body15)
                    .lineSpacing(3)
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: 310)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                VStack(spacing: 10) { buttons }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 38)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(.white)
    }
}
