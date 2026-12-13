import Foundation
@testable import Thrix

/// Stands in for the S3 bucket that photos are uploaded to, by form posts the backend allows.
@MainActor
final class FakeS3 {
    static let url = URL(string: "https://s3.example.com/thrix-photos")!

    /// Files that arrived, by key.
    private(set) var files: [String: Data] = [:]
    /// The keys of files as they arrived, in order.
    private(set) var arrivals: [String] = []
    /// Every form that arrived, whether or not it was kept.
    private(set) var posts: [URLRequest] = []

    var offline = false
    /// How long each upload takes to arrive.
    var uploadTime = Duration.zero
    /// Uploads to these keys fail, as when the connection drops partway.
    var failingKeys: Set<String> = []

    /// Uploads that have started but not finished.
    private(set) var inFlight = 0

    func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        if request.httpMethod == "GET" { return download(request) }
        posts.append(request)
        let form = Self.form(request)
        if let key = form.fields["key"], failingKeys.contains(key) {
            throw URLError(.networkConnectionLost)
        }
        inFlight += 1
        defer { inFlight -= 1 }
        if uploadTime > .zero { try await Task.sleep(for: uploadTime) }

        guard request.url == Self.url, request.httpMethod == "POST",
            request.value(forHTTPHeaderField: "Authorization") == nil,
            // S3 turns down a form missing any field the backend signed.
            let key = form.fields["key"], form.fields["Policy"] == "allowed",
            form.fields["Content-Type"] == "image/jpeg",
            form.fields["tagging"] == "<Tagging>unsaved</Tagging>", let file = form.file
        else { return respond(to: request, 403) }
        files[key] = file
        arrivals.append(key)
        return respond(to: request, 204)
    }

    /// A file, by a link the backend made: the bucket's address and the file's key.
    private func download(_ request: URLRequest) -> (Data, URLResponse) {
        let bucket = FakeS3.url.path()
        let key = String(request.url!.path().dropFirst(bucket.count + 1))
        guard request.url!.host() == FakeS3.url.host(), let file = files[key] else {
            return respond(to: request, 403)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (file, response)
    }

    /// Deletes a file for good, as the backend does with a deleted item's photos.
    func remove(_ key: String) {
        files[key] = nil
    }

    /// Whether a copy of a photo has arrived, as the backend would look for it.
    func has(_ photo: UUID, _ copy: String) -> Bool {
        files[FakeBackend.key(photo, copy)] != nil
    }

    private func respond(to request: URLRequest, _ status: Int) -> (Data, URLResponse) {
        (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    /// Reads a multipart form: its text fields, and the file, which must come last.
    private static func form(_ request: URLRequest) -> (fields: [String: String], file: Data?) {
        guard let type = request.value(forHTTPHeaderField: "Content-Type"),
            let boundary = type.components(separatedBy: "boundary=").last,
            let body = request.httpBody
        else { return ([:], nil) }
        let separator = Data("--\(boundary)".utf8)
        var fields: [String: String] = [:]
        var file: Data?
        for part in body.split(separator: separator) {
            guard let headerEnd = part.range(of: Data("\r\n\r\n".utf8)) else { continue }
            let headers = String(decoding: part[..<headerEnd.lowerBound], as: UTF8.self)
            var content = part[headerEnd.upperBound...]
            if content.suffix(2) == Data("\r\n".utf8) { content = content.dropLast(2) }
            guard let name = headers.components(separatedBy: "name=\"").dropFirst().first?
                .components(separatedBy: "\"").first
            else { continue }
            if name == "file" {
                file = Data(content)
            } else if file == nil {
                fields[name] = String(decoding: content, as: UTF8.self)
            }
        }
        return (fields, file)
    }
}

extension Data {
    fileprivate func split(separator: Data) -> [Data] {
        var parts: [Data] = []
        var rest = self[...]
        while let found = rest.range(of: separator) {
            parts.append(Data(rest[..<found.lowerBound]))
            rest = rest[found.upperBound...]
        }
        parts.append(Data(rest))
        return parts
    }
}
