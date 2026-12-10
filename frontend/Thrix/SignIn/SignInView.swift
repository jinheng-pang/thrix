import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.webAuthenticationSession) private var browser

    @State private var path: [EmailStep] = []
    @State private var problem: SignInProblem?
    @State private var isBusy = false
    @State private var legalPage: LegalPage?

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { screen in
                ScrollView {
                    VStack(spacing: 56) {
                        logo
                        VStack(spacing: 14) {
                            status
                            buttons
                            finePrint
                        }
                    }
                    .padding(.horizontal, 20)
                    // Centred, or scrolling if the text is too big to fit.
                    .frame(minHeight: screen.size.height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.paper)
            .toolbar(.hidden)
            .navigationDestination(for: EmailStep.self) { step in
                switch step {
                case .enterEmail: EnterEmailView { path.append(.enterCode(email: $0)) }
                case .enterCode(let email): EnterCodeView(email: email)
                }
            }
        }
        .sheet(item: $legalPage) { LegalPageView(page: $0) }
    }

    private var logo: some View {
        VStack(spacing: 0) {
            Image("Logo")
                .resizable()
                .frame(width: 68, height: 68)
                .frame(width: 88, height: 88)
                .background(Color.ink, in: .rect(cornerRadius: 20))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 12)
                .accessibilityHidden(true)
                .padding(.bottom, 18)
            Text("Thrix")
                .font(.manrope(44, .semibold))
                .kerning(-1.1)
                .accessibilityAddTraits(.isHeader)
            Text("Every find, logged.")
                .font(.body15)
                .foregroundStyle(Color.muted)
                .padding(.top, 10)
        }
        .foregroundStyle(Color.ink)
    }

    @ViewBuilder private var status: some View {
        if let problem {
            ProblemLine(text: problem.message, font: .manrope(13, .semibold))
        } else {
            VStack(spacing: 4) {
                if session.hasEnded { Text("Please sign in again.").foregroundStyle(Color.ink) }
                if let method = session.lastUsed { Text("Last used: \(method.name)") }
            }
            .font(.manrope(13, .semibold))
            .foregroundStyle(Color.muted)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button(action: signInWithGoogle) {
                if isBusy {
                    ProgressView().accessibilityLabel("Signing in with Google")
                } else {
                    HStack(spacing: 10) {
                        Image("Google").resizable().frame(width: 20, height: 20)
                        Text("Continue with Google")
                    }
                }
            }
            Button {
                problem = nil
                path.append(.enterEmail)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "envelope")
                    Text("Continue with email")
                }
            }
        }
        .buttonStyle(PlainPillButtonStyle(font: .button, height: 56))
        .disabled(isBusy)
    }

    private var finePrint: some View {
        Text(Self.agreement)
            .font(.small)
            .foregroundStyle(Color.muted)
            .multilineTextAlignment(.center)
            .environment(\.openURL, OpenURLAction { url in
                legalPage = LegalPage(rawValue: url.absoluteString)
                return .handled
            })
    }

    private static let agreement: AttributedString = {
        var text = AttributedString(
            localized: "By continuing you agree to our [Terms](terms) and [Privacy Policy](privacy).")
        for run in text.runs where run.link != nil {
            text[run.range].underlineStyle = .single
        }
        return text
    }()

    private func signInWithGoogle() {
        isBusy = true
        problem = nil
        Task {
            do throws(SignInProblem) {
                try await session.signInWithGoogle { url in
                    try await browser.authenticate(
                        using: url,
                        callbackURLScheme: Cognito.callbackScheme,
                        // Forgets Google's sign-in afterwards, so signing out is complete.
                        preferredBrowserSession: .ephemeral)
                }
            } catch {
                problem = error
            }
            isBusy = false
        }
    }
}

extension SignInMethod {
    /// As shown to people, at the start of a label.
    var name: String {
        switch self {
        case .google: "Google"
        case .email: "Email"
        }
    }
}
