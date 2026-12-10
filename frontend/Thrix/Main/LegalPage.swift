import SwiftUI

enum LegalPage: String, Identifiable, CaseIterable {
    case terms, privacy

    var id: Self { self }

    var title: String {
        switch self {
        case .terms: "Terms"
        case .privacy: "Privacy Policy"
        }
    }
}

/// Stands in until the real pages are hosted, which is planned for launch.
struct LegalPageView: View {
    let page: LegalPage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(page.title)
                .font(.display)
                .accessibilityAddTraits(.isHeader)
            Text("This page is on its way. It'll be here before Thrix launches.")
                .font(.body15)
                .foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20)
        .padding(.top, 40)
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
