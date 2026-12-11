import SwiftUI

/// The screens for signing in with an emailed code.
enum EmailStep: Hashable {
    case enterEmail
    case enterCode(email: String)
}

struct EnterEmailView: View {
    /// Called with the email once a code is on its way.
    let onCodeSent: (String) -> Void

    @Environment(Session.self) private var session
    @State private var email = ""
    @State private var problem: SignInProblem?
    @State private var isBusy = false
    @FocusState private var isFocused: Bool

    var body: some View {
        EmailStepLayout(title: "What's your email?") {
            Text("We'll send you a code to sign in. No password needed.")
        } field: {
            FieldLabel("Email")
            TextField("", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit(sendCode)
                .modifier(FieldStyle(font: .manrope(17, .medium), isBad: problem != nil))
                .focused($isFocused)
                .accessibilityLabel("Email")
            if let problem { ProblemLine(text: problem.message).padding(.top, 10) }
        } buttons: {
            Button(action: sendCode) { BusyLabel("Send code", isBusy: isBusy) }
                .buttonStyle(MainButtonStyle())
                .disabled(!looksLikeEmail)
        }
        // Back included, so the code can't turn up after they've left.
        .disabled(isBusy)
        .onAppear { isFocused = true }
        .onChange(of: email) { problem = nil }
    }

    private var looksLikeEmail: Bool {
        email.contains(/\S+@\S+\.\S+/)
    }

    private func sendCode() {
        guard looksLikeEmail, !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            do throws(SignInProblem) {
                try await session.sendCode(to: email)
                onCodeSent(email)
            } catch {
                problem = error
                isFocused = true
            }
            isBusy = false
        }
    }
}

struct EnterCodeView: View {
    let email: String

    @Environment(Session.self) private var session
    @State private var code = ""
    @State private var problem: SignInProblem?
    @State private var isBusy = false
    @FocusState private var isFocused: Bool

    var body: some View {
        EmailStepLayout(title: "Check your email") {
            Text("We sent a code to \(Text(email).font(.label).foregroundStyle(Color.ink)). It may take a minute.")
        } field: {
            FieldLabel("Code")
            TextField("", text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .kerning(4)
                .modifier(FieldStyle(font: .manrope(22, .bold), isBad: problem != nil))
                .focused($isFocused)
                .accessibilityLabel("Code")
            if let problem { ProblemLine(text: problem.message).padding(.top, 10) }
        } buttons: {
            if problem == .codeExpired {
                Button(action: sendNewCode) { BusyLabel("Send a new code", isBusy: isBusy) }
                    .buttonStyle(MainButtonStyle())
            } else {
                Button(action: signIn) { BusyLabel("Continue", isBusy: isBusy) }
                    .buttonStyle(MainButtonStyle())
                    .disabled(code.isEmpty)
                Button("Send a new code", action: sendNewCode)
                    .buttonStyle(PlainPillButtonStyle())
            }
        }
        .disabled(isBusy)
        .onAppear { isFocused = true }
        .onChange(of: code) {
            // An expired code stays expired, however it's edited.
            if problem != .codeExpired { problem = nil }
        }
    }

    private func signIn() {
        attempt { () throws(SignInProblem) in
            try await session.signIn(code: code.trimmingCharacters(in: .whitespaces))
        }
    }

    private func sendNewCode() {
        attempt { () throws(SignInProblem) in
            try await session.sendCode(to: email)
            code = ""
        }
    }

    private func attempt(_ step: @escaping () async throws(SignInProblem) -> Void) {
        isBusy = true
        Task {
            do throws(SignInProblem) {
                try await step()
                problem = nil
            } catch {
                problem = error
            }
            isBusy = false
            isFocused = true
        }
    }
}

// MARK: Shared pieces

/// Back button, heading, field and buttons, as on both email screens.
private struct EmailStepLayout<Subtitle: View, Field: View, Buttons: View>: View {
    let title: String
    @ViewBuilder let subtitle: Subtitle
    @ViewBuilder let field: Field
    @ViewBuilder let buttons: Buttons

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button("Back", systemImage: "chevron.left") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle())
                DisplayHeading(title)
                    .padding(.top, 22)
                subtitle
                    .font(.body15)
                    .foregroundStyle(Color.muted)
                    .padding(.top, 8)
                field
                VStack(spacing: 10) { buttons }
                    .padding(.top, 20)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .toolbar(.hidden)
    }
}

private struct FieldLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.label)
            .padding(.top, 24)
            .padding(.bottom, 10)
            // The field itself carries the label for VoiceOver.
            .accessibilityHidden(true)
    }
}

private struct FieldStyle: ViewModifier {
    let font: Font
    let isBad: Bool

    func body(content: Content) -> some View {
        content
            .font(font)
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(.white, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(isBad ? Color.danger : .ink, lineWidth: 1.5)
            }
    }
}

/// A button's words, or a spinner while it works.
private struct BusyLabel: View {
    let text: String
    let isBusy: Bool

    init(_ text: String, isBusy: Bool) {
        self.text = text
        self.isBusy = isBusy
    }

    var body: some View {
        if isBusy {
            ProgressView().accessibilityLabel(text)
        } else {
            Text(text)
        }
    }
}
