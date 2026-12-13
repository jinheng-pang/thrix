import Foundation

/// A batch as it's saved to AWS.
struct BatchToSave: Sendable {
    struct Photo: Sendable {
        let id: UUID
        let file: PhotoFile
    }

    struct Item: Sendable {
        let id: UUID
        let mainPhoto: Photo
        let extraPhotos: [Photo]
        let notes: String
    }

    /// Stays the same each time it's tried, so trying again never makes duplicates.
    let id: UUID
    /// In the order they were picked.
    let items: [Item]
}

/// Why a batch wasn't saved, when it's not that the backend couldn't be reached.
enum SaveProblem: Error, Equatable {
    /// It would take the account past this many items today.
    case dailyCap(Int)
    /// The backend said no for some other reason. Trying again may work.
    case refused(status: Int)
}

/// Keeps items on AWS: their details with the backend, their photos in S3.
@MainActor
struct ItemStorage {
    let backend: Backend
    /// Sends photos straight to S3, which mustn't be given the sign-in token.
    let sendToS3: Backend.Send

    /// How many photos upload at once.
    private static let uploadsAtOnce = 4

    /// Saves all the items or none. Only photos that haven't arrived yet are sent, so
    /// trying again after a failure carries on. `progress` hears how many of the batch's
    /// photos are in, out of how many. Throws `URLError` offline.
    func save(_ batch: BatchToSave, progress: (_ done: Int, _ total: Int) -> Void) async throws {
        let path = "/items/batches/\(batch.id.text)"
        let body = SaveBody(batch)
        let links = try await uploadLinks(path, body)

        let photos = batch.items.flatMap { [$0.mainPhoto] + $0.extraPhotos }
        let needed = Dictionary(grouping: links) { $0.photo.lowercased() }
        let sending = photos.filter { needed[$0.id.text] != nil }
        var done = photos.count - sending.count
        progress(done, photos.count)

        // Waits for every upload to finish or stop before going on, even when one fails,
        // so none can land after this try is over.
        try await withThrowingTaskGroup(of: Void.self) { group in
            var waiting = sending[...]
            func sendNext(_ group: inout ThrowingTaskGroup<Void, Error>) {
                guard let photo = waiting.popFirst() else { return }
                let copies = needed[photo.id.text] ?? []
                group.addTask { [sendToS3] in
                    try await Self.upload(photo.file, copies, send: sendToS3)
                }
            }
            for _ in 0..<Self.uploadsAtOnce { sendNext(&group) }
            while try await group.next() != nil {
                done += 1
                progress(done, photos.count)
                sendNext(&group)
            }
        }

        let reply = try await backend.call("PUT", path, json: body)
        try check(reply, expecting: [200, 201])
    }

    // MARK: Steps

    private func uploadLinks(_ path: String, _ body: SaveBody) async throws -> [UploadLink] {
        let reply = try await backend.call("POST", "\(path)/uploads", json: body)
        try check(reply, expecting: [200])
        return try JSONDecoder().decode(UploadLinks.self, from: reply.data).uploads
    }

    private func check(_ reply: Backend.Reply, expecting statuses: Set<Int>) throws {
        let status = reply.response.statusCode
        if statuses.contains(status) { return }
        if status == 429, let cap = try? JSONDecoder().decode(CapReached.self, from: reply.data) {
            throw SaveProblem.dailyCap(cap.cap)
        }
        throw SaveProblem.refused(status: status)
    }

    /// Makes each copy the backend asked for, and sends it to S3 as a form post.
    private nonisolated static func upload(
        _ file: PhotoFile, _ copies: [UploadLink], send: Backend.Send
    ) async throws {
        for link in copies {
            guard let copy = PhotoCopy(rawValue: link.copy) else { continue }
            let jpeg = try copy.jpeg(of: file)
            try Task.checkCancellation()
            let (_, response) = try await send(link.request(sending: jpeg))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw SaveProblem.refused(status: status) }
        }
    }
}

// MARK: What's sent and received

/// The batch as the backend reads it.
private struct SaveBody: Encodable {
    struct Item: Encodable {
        let id: String
        let mainPhoto: String
        let extraPhotos: [String]
        let notes: String
    }

    let items: [Item]

    init(_ batch: BatchToSave) {
        items = batch.items.map { item in
            Item(
                id: item.id.text, mainPhoto: item.mainPhoto.id.text,
                extraPhotos: item.extraPhotos.map(\.id.text), notes: item.notes)
        }
    }
}

private struct UploadLinks: Decodable {
    let uploads: [UploadLink]
}

/// Lets one copy of one photo go straight to S3, for the next 15 minutes.
private struct UploadLink: Decodable, Sendable {
    let photo: String
    let copy: String
    let url: URL
    /// Form fields S3 checks against the backend's signature.
    let fields: [String: String]

    func request(sending jpeg: Data) -> URLRequest {
        let boundary = "thrix-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        // S3 wants the file last.
        body.append(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\n"
                + "Content-Type: image/jpeg\r\n\r\n")
        body.append(jpeg)
        body.append("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }
}

private struct CapReached: Decodable {
    let cap: Int
}

extension UUID {
    /// As the backend writes IDs.
    fileprivate var text: String { uuidString.lowercased() }
}

extension Data {
    fileprivate mutating func append(_ text: String) {
        append(Data(text.utf8))
    }
}
