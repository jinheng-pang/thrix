import Foundation
@testable import Thrix

/// Stands in for Thrix's own backend, behind API Gateway's sign-in check.
@MainActor
final class FakeBackend {
    /// Access tokens API Gateway still accepts. Cognito hands out "access" at sign-in and
    /// "newer-access" when it's refreshed.
    var acceptedTokens: Set<String> = ["access", "newer-access"]

    var offline = false

    /// Runs once, while the app waits for its next answer.
    var beforeAnswering: (() -> Void)?

    /// Every request that got past the sign-in check.
    private(set) var answered: [URLRequest] = []

    func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        beforeAnswering?()
        beforeAnswering = nil
        if offline { throw URLError(.notConnectedToInternet) }
        let token = request.value(forHTTPHeaderField: "Authorization")?
            .replacingOccurrences(of: "Bearer ", with: "")
        guard let token, acceptedTokens.contains(token) else {
            return respond(to: request, 401, #"{"message":"Unauthorized"}"#)
        }
        answered.append(request)
        switch (request.httpMethod, request.url!.path) {
        case ("GET", "/me"): return respond(to: request, 200, #"{"account":"account-123"}"#)
        default: return respond(to: request, 404, #"{"message":"Not Found"}"#)
        }
    }

    private func respond(to request: URLRequest, _ status: Int, _ body: String) -> (Data, URLResponse) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}
