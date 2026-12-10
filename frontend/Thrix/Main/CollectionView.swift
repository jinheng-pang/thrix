import SwiftUI

/// A placeholder until logging is built.
struct CollectionView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("My collection")
                .font(.display)
                .kerning(-0.6)
                .accessibilityAddTraits(.isHeader)
            Text("No items yet")
                .font(.small)
                .foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }
}
