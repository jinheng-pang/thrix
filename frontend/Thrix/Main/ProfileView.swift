import SwiftUI

struct ProfileView: View {
    let account: Account

    @Environment(Session.self) private var session
    @State private var legalPage: LegalPage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Profile")
                    .font(.display)
                    .kerning(-0.6)
                    .accessibilityAddTraits(.isHeader)
                who
                legal
                Button("Sign out") { session.signOut() }
                    .buttonStyle(PlainPillButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheet(item: $legalPage) { LegalPageView(page: $0) }
    }

    private var who: some View {
        HStack(spacing: 14) {
            Group {
                switch account.method {
                case .google: Image("Google").resizable().frame(width: 20, height: 20)
                case .email: Image(systemName: "envelope").font(.system(size: 18, weight: .medium))
                }
            }
            .frame(width: 46, height: 46)
            .background(Color.paper, in: .circle)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(account.method == .google ? "Signed in with Google" : "Signed in with email")
                    .font(.label)
                Text(account.email)
                    .font(.small)
                    .foregroundStyle(Color.muted)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .card()
    }

    private var legal: some View {
        VStack(spacing: 0) {
            ForEach(LegalPage.allCases) { page in
                if page != LegalPage.allCases.first { Color.hairline.frame(height: 1) }
                Button { legalPage = page } label: {
                    HStack {
                        Text(page.title).font(.manrope(15, .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 56)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 2)
        .card()
    }
}
