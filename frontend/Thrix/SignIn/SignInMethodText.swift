import SwiftUI

// How each sign-in method is shown to people.

extension SignInMethod {
    var lastUsedText: String {
        switch self {
        case .google: "Last used: Google"
        case .email: "Last used: Email"
        }
    }

    var signedInText: String {
        switch self {
        case .google: "Signed in with Google"
        case .email: "Signed in with email"
        }
    }
}

struct SignInMethodIcon: View {
    let method: SignInMethod

    var body: some View {
        switch method {
        case .google: Image("Google").resizable().frame(width: 20, height: 20)
        case .email: Image(systemName: "envelope").font(.system(size: 18, weight: .medium))
        }
    }
}
