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
    /// Where it goes. If it was saved before, it stays in the haul it was saved in.
    let haul: ChosenHaul
    /// In the order they were picked.
    let items: [Item]

    /// Every photo of every item, main photo first.
    var photos: [Photo] { items.flatMap { [$0.mainPhoto] + $0.extraPhotos } }
}

/// Keeps items on AWS: their details with the backend, their photos in S3.
@MainActor
struct ItemStorage {
    let backend: Backend
    /// Sends photos straight to S3, which mustn't be given the sign-in token.
    let sendToS3: Backend.Send

    /// Why the backend or S3 turned a batch down.
    enum Refusal: Error, Equatable {
        /// It would take the account past this many items today.
        case dailyCap(Int)
        /// The haul it was going into isn't there any more: its last item was deleted or
        /// moved out, maybe on another phone.
        case haulRemoved
        /// Turned down for some other reason. Trying again may work.
        case status(Int)
    }

    /// How many photos upload at once.
    private static let uploadsAtOnce = 4

    /// Saves all the items or none. Only photos that haven't arrived yet are sent, so
    /// trying again after a failure carries on. `progress` hears how many of the batch's
    /// photos are in, out of how many. Throws `URLError` offline.
    /// Says when the batch was first saved, which stays the same on every try, and the
    /// haul it's in as it is now.
    @discardableResult
    func save(_ batch: BatchToSave, progress: (_ done: Int, _ total: Int) -> Void) async throws -> BatchSaved {
        let path = "/items/batches/\(batch.id.text)"
        let body = SaveBody(batch)
        let links = try await uploadLinks(path, body)
        try await send(batch.photos, links, progress: progress)

        let reply = try await backend.call("PUT", path, json: body)
        try check(reply, expecting: [200, 201])
        struct Saved: Decodable {
            struct Item: Decodable {
                let id: UUID
                let haul: UUID
                let loggedAt: Date
            }
            let items: [Item]
            /// Not there if every item it saved has been deleted since.
            let haul: HaulRecord?
            /// The haul's place, if it has one, as AWS keeps it.
            let place: Place?
        }
        let saved = try SavedItem.decoder.decode(Saved.self, from: reply.data)
        let chosen = batch.haul.haul
        let places = [saved.place, chosen.place].compactMap { $0 }
        return BatchSaved(
            loggedAt: saved.items.first?.loggedAt ?? .now,
            haul: saved.haul?.haul(places: places) ?? chosen.with(itemCount: 0),
            itemHauls: Dictionary(saved.items.map { ($0.id, $0.haul) }) { $1 })
    }

    /// Every item in the account's collection, in no particular order, and every haul, each
    /// with its place if it has one.
    func collection() async throws -> CollectionOnAWS {
        var items: [SavedItem] = []
        var hauls: [HaulRecord] = []
        var places: [Place] = []
        var after: String?
        repeat {
            let query = after.map { [URLQueryItem(name: "after", value: $0)] } ?? []
            let reply = try await backend.call("GET", "/items", query: query)
            try check(reply, expecting: [200])
            let page = try SavedItem.decoder.decode(CollectionPage.self, from: reply.data)
            items += page.items.map(\.saved)
            hauls += page.hauls ?? []
            places += page.places ?? []
            after = page.next
        } while after != nil
        return CollectionOnAWS(items: items, hauls: hauls.compactMap { $0.haul(places: places) })
    }

    /// Downloads an item's small main photo, by the link it was fetched with. Throws
    /// `Refusal.status(403)` once the link has run out.
    func smallPhoto(of item: SavedItem) async throws -> Data {
        guard let link = item.smallPhoto else { throw Refusal.status(404) }
        return try await download(link, timeout: 30)
    }

    /// One item, with links to its photos full size. Nil if it isn't in the account's
    /// collection, as when it was deleted on another phone.
    func item(_ id: UUID) async throws -> FetchedItem? {
        let reply = try await backend.call("GET", "/items/\(id.text)")
        if isGone(reply) { return nil }
        try check(reply, expecting: [200])
        return try FetchedItem(reply.data)
    }

    /// Saves an edit of an item, sending only its new photos, and gives the item with the
    /// haul it's in now. All of it is saved, or none. The last edit saved wins. Nil if the
    /// item isn't in the account's collection, as when it was deleted on another phone.
    /// Throws `Refusal.haulRemoved` if the haul it's moving to is gone, and `URLError` offline.
    func edit(_ id: UUID, to edit: EditToSave) async throws -> FetchedItem? {
        let path = "/items/\(id.text)"
        let body = EditBody(edit)
        let links = try await uploadLinks(path, body)
        try await send(edit.newPhotos, links) { _, _ in }

        let reply = try await backend.call("PUT", path, json: body)
        if isGone(reply) { return nil }
        try check(reply, expecting: [200])
        var edited = try FetchedItem(reply.data)
        struct Saved: Decodable {
            /// The haul it's in now, and that haul's place if it has one.
            let hauls: [HaulRecord]
            let places: [Place]
        }
        // Missing from a backend that can't move items yet, and the edit is saved either way.
        if let saved = try? JSONDecoder().decode(Saved.self, from: reply.data) {
            edited.haul = saved.hauls.first?.haul(places: saved.places)
        }
        return edited
    }

    /// Deletes an item and all its photos, for good. One that's already gone counts as
    /// deleted. Throws `URLError` offline.
    func delete(_ id: UUID) async throws {
        let reply = try await backend.call("DELETE", "/items/\(id.text)")
        try check(reply, expecting: [204])
    }

    /// Saves an edit of a haul, all of it or none, and gives the haul as it is now. The last
    /// edit saved wins. Nil if the haul isn't in the account's collection, as when it was
    /// deleted on another phone. Throws `URLError` offline.
    func editHaul(_ id: UUID, to details: HaulDetails) async throws -> Haul? {
        let reply = try await backend.call("PUT", "/hauls/\(id.text)", json: HaulEditBody(details))
        if isGone(reply) { return nil }
        try check(reply, expecting: [200])
        struct Edited: Decodable {
            let haul: HaulRecord
            /// The places it left and went to, as AWS keeps them.
            let places: [Place]
        }
        let edited = try JSONDecoder().decode(Edited.self, from: reply.data)
        return edited.haul.haul(places: edited.places)
            ?? Haul(id: id, origin: details.origin, date: details.date, itemCount: edited.haul.itemCount)
    }

    /// Deletes a haul, all its items and all their photos, for good. One that's already gone
    /// counts as deleted. If this fails, some of its items may be gone, and trying again
    /// carries on. Throws `URLError` offline.
    func deleteHaul(_ id: UUID) async throws {
        let reply = try await backend.call("DELETE", "/hauls/\(id.text)")
        try check(reply, expecting: [204])
    }

    /// Downloads a photo full size, by a link `item(_:)` gave. Throws
    /// `Refusal.status(403)` once the link has run out.
    func fullPhoto(at link: URL) async throws -> Data {
        try await download(link, timeout: 60)
    }

    private func download(_ link: URL, timeout: TimeInterval) async throws -> Data {
        let (data, response) = try await sendToS3(URLRequest(url: link, timeoutInterval: timeout))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Refusal.status(status) }
        return data
    }

    // MARK: Steps

    private func uploadLinks(_ path: String, _ body: some Encodable) async throws -> [UploadLink] {
        let reply = try await backend.call("POST", "\(path)/uploads", json: body)
        // Gone, which saving it will say too.
        if isGone(reply) { return [] }
        try check(reply, expecting: [200])
        return try JSONDecoder().decode(UploadLinks.self, from: reply.data).uploads
    }

    /// Sends each photo the backend gave links for. `progress` hears how many of these
    /// photos are in, out of how many.
    private func send(
        _ photos: [BatchToSave.Photo], _ links: [UploadLink], progress: (_ done: Int, _ total: Int) -> Void
    ) async throws {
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
    }

    /// Whether the backend says the account has no such item. Only its own answer means
    /// that: API Gateway says 404 too, for a route it doesn't have yet.
    private func isGone(_ reply: Backend.Reply) -> Bool {
        reply.response.statusCode == 404
            && (try? JSONDecoder().decode(NotFound.self, from: reply.data))?.error == "Not found"
    }

    private func check(_ reply: Backend.Reply, expecting statuses: Set<Int>) throws {
        let status = reply.response.statusCode
        if statuses.contains(status) { return }
        if status == 429, let cap = try? JSONDecoder().decode(CapReached.self, from: reply.data) {
            throw Refusal.dailyCap(cap.cap)
        }
        if status == 409, (try? JSONDecoder().decode(HaulRemoved.self, from: reply.data)) != nil {
            throw Refusal.haulRemoved
        }
        throw Refusal.status(status)
    }

    /// Makes each copy the backend asked for, and sends it to S3 as a form post.
    private nonisolated static func upload(
        _ file: PhotoFile, _ copies: [UploadLink], send: Backend.Send
    ) async throws {
        for link in copies {
            // Frees the whole photo's pixels as soon as the copy is made.
            let jpeg = try autoreleasepool { try link.copy.jpeg(of: file) }
            try Task.checkCancellation()
            let (_, response) = try await send(link.request(sending: jpeg))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw Refusal.status(status) }
        }
    }
}

// MARK: What's sent and received

/// What saving a batch did.
struct BatchSaved: Equatable, Sendable {
    /// When it was first saved, the same on every try.
    let loggedAt: Date
    /// The haul it went in, as it is now.
    let haul: Haul
    /// The haul each item is in, by item. Saved again, some may have been moved since.
    var itemHauls: [UUID: UUID] = [:]
}

/// The whole collection as AWS has it.
struct CollectionOnAWS: Equatable, Sendable {
    /// In no particular order.
    let items: [SavedItem]
    let hauls: [Haul]
}

/// An item as it's kept on AWS.
struct SavedItem: Codable, Equatable, Sendable {
    let id: UUID
    let batch: UUID
    let haul: UUID
    /// When its batch was first saved, the same for every item in it.
    let loggedAt: Date
    /// Where it was in its batch, from 0.
    let position: Int
    let mainPhoto: UUID
    /// Where to download the main photo's small copy, for an hour after it's fetched.
    /// Nothing for an item that was just saved from this phone.
    let smallPhoto: URL?
    let extraPhotos: [UUID]
    let notes: String

    /// Reads dates as JavaScript writes them, such as "2026-12-13T10:00:00.000Z".
    fileprivate static let decoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            guard let date = (try? withFraction.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
            else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
            }
            return date
        }
        return decoder
    }()
}

/// One item as AWS has it now, with where to download each of its photos full size, by
/// photo ID, for an hour after it's fetched.
struct FetchedItem: Equatable, Sendable {
    let item: SavedItem
    let fullSize: [UUID: URL]
    /// The haul it's in, as it is now. Only comes with a saved edit.
    var haul: Haul?
}

extension FetchedItem {
    /// From the backend's reply about one item.
    fileprivate init(_ data: Data) throws {
        let listed = try SavedItem.decoder.decode(CollectionPage.Listed.self, from: data)
        let links = try JSONDecoder().decode(FullSizeLinks.self, from: data).fullSize
        self.init(
            item: listed.saved,
            fullSize: Dictionary(uniqueKeysWithValues: links.compactMap { photo, link in
                UUID(uuidString: photo).map { ($0, link) }
            }))
    }
}

/// An edit of an item as it's saved to AWS: its extra photos and notes as they should be
/// now, and the haul to move it to, if any.
struct EditToSave: Sendable {
    enum ExtraPhoto: Sendable {
        /// One it has already.
        case kept(UUID)
        /// One added in this edit, still to be sent.
        case new(BatchToSave.Photo)

        var id: UUID {
            switch self {
            case .kept(let id): id
            case .new(let photo): photo.id
            }
        }
    }

    /// In the order they should be shown.
    let extraPhotos: [ExtraPhoto]
    let notes: String
    /// Nil leaves it in the haul it's in.
    var haul: ChosenHaul?

    var newPhotos: [BatchToSave.Photo] {
        extraPhotos.compactMap { if case .new(let photo) = $0 { photo } else { nil } }
    }
}

/// An edit as the backend reads it.
private struct EditBody: Encodable {
    let extraPhotos: [String]
    let notes: String
    let haul: SaveBody.HaulBody?

    init(_ edit: EditToSave) {
        extraPhotos = edit.extraPhotos.map(\.id.text)
        notes = edit.notes
        haul = edit.haul.map(SaveBody.HaulBody.init)
    }
}

private struct FullSizeLinks: Decodable {
    let fullSize: [String: URL]
}

private struct NotFound: Decodable {
    let error: String
}

private struct HaulRemoved: Decodable {
    let removedHaul: String
}

private struct CollectionPage: Decodable {
    struct Listed: Decodable {
        struct MainPhoto: Decodable {
            let id: UUID
            let small: URL
        }

        let id: UUID
        let batch: UUID
        let haul: UUID
        let loggedAt: Date
        let position: Int
        let mainPhoto: MainPhoto
        let extraPhotos: [UUID]
        let notes: String

        var saved: SavedItem {
            SavedItem(
                id: id, batch: batch, haul: haul, loggedAt: loggedAt, position: position,
                mainPhoto: mainPhoto.id, smallPhoto: mainPhoto.small, extraPhotos: extraPhotos,
                notes: notes)
        }
    }

    let items: [Listed]
    /// Marks where the next page starts, if there may be one.
    let next: String?
    /// Every haul, with the last page.
    let hauls: [HaulRecord]?
    /// Every place, with the last page.
    let places: [Place]?
}

/// The batch as the backend reads it.
private struct SaveBody: Encodable {
    struct Item: Encodable {
        let id: String
        let mainPhoto: String
        let extraPhotos: [String]
        let notes: String
    }

    /// A new haul's date, and its name or its place, go with it, so it's made with the
    /// items. Its place is sent in full even if it's saved already, so one that's been
    /// removed meanwhile is brought back.
    struct HaulBody: Encodable {
        let id: String
        let name: String?
        let place: PlaceBody?
        let date: HaulDate?

        init(_ chosen: ChosenHaul) {
            let new = chosen.isNew ? chosen.haul : nil
            id = chosen.haul.id.text
            name = new.flatMap { $0.place == nil ? $0.name : nil }
            place = new?.place.map(PlaceBody.init)
            date = new?.date
        }
    }

    struct PlaceBody: Encodable {
        let id: String
        let name: String
        let latitude: Double
        let longitude: Double
        let area: String
        let source: Place.Source
        let appleId: String?

        init(_ place: Place) {
            id = place.id.text
            name = place.name
            latitude = place.latitude
            longitude = place.longitude
            area = place.area
            source = place.source
            appleId = place.appleId
        }
    }

    let items: [Item]
    let haul: HaulBody

    init(_ batch: BatchToSave) {
        haul = HaulBody(batch.haul)
        items = batch.items.map { item in
            Item(
                id: item.id.text, mainPhoto: item.mainPhoto.id.text,
                extraPhotos: item.extraPhotos.map(\.id.text), notes: item.notes)
        }
    }
}

/// An edit of a haul as the backend reads it: all its details, with its place in full, so one
/// that's been removed meanwhile is brought back.
private struct HaulEditBody: Encodable {
    let name: String?
    let place: SaveBody.PlaceBody?
    let date: HaulDate

    init(_ details: HaulDetails) {
        switch details.origin {
        case .named(let name): (self.name, place) = (name, nil)
        case .place(let place): (name, self.place) = (nil, SaveBody.PlaceBody(place))
        }
        date = details.date
    }
}

private struct UploadLinks: Decodable {
    let uploads: [UploadLink]
}

/// Lets one copy of one photo go straight to S3, for the next 15 minutes.
private struct UploadLink: Decodable, Sendable {
    let photo: String
    let copy: PhotoCopy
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
