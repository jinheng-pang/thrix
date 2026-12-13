import Foundation

/// Talks to Thrix's own backend, as the signed-in account.
@MainActor
struct Backend {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum Failure: Error {
        /// No one is signed in, or the account the call was for has signed out.
        case signedOut
    }

    /// Where API Gateway is.
    let url: URL
    let session: Session
    let send: Send

    /// Sends one request, and gives back whatever the backend answers. If the access
    /// token has run out, it gets a new one and tries once more. Throws `URLError` offline.
    func call(
        _ method: String, _ path: String, body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard let account = session.account, let token = session.accessToken else {
            throw Failure.signedOut
        }
        var request = URLRequest(url: url.appending(path: path), timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }

        let reply = try await send(request, with: token)
        // API Gateway's sign-in check says 401 once an access token is over an hour old.
        guard reply.1.statusCode == 401 else { return reply }
        guard let fresh = try await session.freshAccessToken(for: account, replacing: token) else {
            throw Failure.signedOut
        }
        return try await send(request, with: fresh)
    }

    private func send(
        _ request: URLRequest, with token: String
    ) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}
