/// One person's identity in Thrix, tied to the sign-in method that created it.
struct Account: Codable, Equatable {
    let method: SignInMethod
    let email: String
}

enum SignInMethod: String, Codable {
    case google, email
}
