import Foundation

/// Talks to Thrix's own backend, as the signed-in account.
@MainActor
struct Backend {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias Reply = (data: Data, response: HTTPURLResponse)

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
    func call(_ method: String, _ path: String, query: [URLQueryItem] = []) async throws -> Reply {
        try await call(method, path, query: query, body: nil)
    }

    /// The same, sending `json` as the request's body.
    func call(_ method: String, _ path: String, json: some Encodable) async throws -> Reply {
        try await call(method, path, query: [], body: try JSONEncoder().encode(json))
    }

    private func call(
        _ method: String, _ path: String, query: [URLQueryItem], body: Data?
    ) async throws -> Reply {
        guard let account = session.account, let token = session.accessToken else {
            throw Failure.signedOut
        }
        let address = url.appending(path: path).appending(queryItems: query)
        var request = URLRequest(url: address, timeoutInterval: 20)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let reply = try await send(request, as: account, with: token)
        // API Gateway's sign-in check says 401 once an access token is over an hour old.
        guard reply.response.statusCode == 401 else { return reply }
        guard let fresh = try await session.freshAccessToken(for: account, replacing: token) else {
            throw Failure.signedOut
        }
        return try await send(request, as: account, with: fresh)
    }

    private func send(
        _ request: URLRequest, as account: Account, with token: String
    ) async throws -> Reply {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        // They signed out while it was on its way, so it's no longer theirs to see.
        guard session.account == account else { throw Failure.signedOut }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}
