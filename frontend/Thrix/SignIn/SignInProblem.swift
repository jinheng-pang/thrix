/// A reason sign-in didn't work that the person needs to hear about.
enum SignInProblem: Error {
    case offline, googleFailed, wrongCode, codeExpired, somethingElse

    var message: String {
        switch self {
        case .offline: "You're offline. Connect and try again."
        case .googleFailed: "Couldn't sign in with Google. Try again."
        case .wrongCode: "That code isn't right. Check it and try again."
        case .codeExpired: "That code has expired."
        case .somethingElse: "Something went wrong. Try again."
        }
    }
}
