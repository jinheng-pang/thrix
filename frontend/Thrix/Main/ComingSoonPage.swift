import SwiftUI

/// Stands in for a screen that isn't built yet.
struct ComingSoonPage: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.display)
                .kerning(-0.6)
                .accessibilityAddTraits(.isHeader)
            Text("Coming soon.")
                .font(.body15)
                .foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .background(Color.paper)
        .foregroundStyle(Color.ink)
    }
}
