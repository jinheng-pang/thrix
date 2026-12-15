import Foundation
@testable import Thrix

/// Stands in for Thrix's own backend, behind API Gateway's sign-in check. Its item routes
/// answer as backend/src/items does, with photos going to `s3`.
@MainActor
final class FakeBackend {
    /// Access tokens API Gateway still accepts. Cognito hands out "access" at sign-in and
    /// "newer-access" when it's refreshed.
    var acceptedTokens: Set<String> = ["access", "newer-access"]

    var offline = false
    /// Whether GET /items/{id} has been deployed.
    var hasItemRoute = true

    /// Runs once, while the app waits for its next answer.
    var beforeAnswering: (() -> Void)?

    /// Every request that got past the sign-in check.
    private(set) var answered: [URLRequest] = []

    /// The most items an account can log in a day, and how many it has today.
    var dailyCap = 100
    var loggedToday = 0

    /// Saved batches, by ID, each with its items in order. Each item has its haul's ID.
    private(set) var batches: [UUID: [[String: Any]]] = [:]
    /// Each haul's name or place, and date, by ID as the app sends it. A haul is only
    /// listed while it has items.
    private var haulDetails: [String: [String: Any]] = [:]
    /// Each place's details, by ID as the app sends it. A place is only listed while a
    /// haul with items is at it.
    private var placeDetails: [String: [String: Any]] = [:]
    /// The haul sent with each batch saved, in order.
    private(set) var sentHauls: [[String: Any]] = []
    /// When each batch was first saved.
    private var logged: [UUID: Date] = [:]
    /// How many items come in each page of the collection.
    var pageSize = 100
    /// When the next batch is saved.
    var now = Date(timeIntervalSince1970: 1_797_000_000)

    private let s3: FakeS3

    init(s3: FakeS3) {
        self.s3 = s3
    }

    /// Where a copy of a photo is kept in S3, as backend/src/items/photos.ts names it.
    static func key(_ photo: UUID, _ copy: String) -> String {
        key(photo.uuidString, copy)
    }

    private static func key(_ photo: String, _ copy: String) -> String {
        "items/account-123/\(photo.lowercased())\(copy == "small" ? "-small" : "")"
    }

    func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        beforeAnswering?()
        beforeAnswering = nil
        if offline { throw URLError(.notConnectedToInternet) }
        let token = request.value(forHTTPHeaderField: "Authorization")?
            .replacingOccurrences(of: "Bearer ", with: "")
        guard let token, acceptedTokens.contains(token) else {
            return respond(to: request, 401, ["message": "Unauthorized"])
        }
        answered.append(request)
        let path = request.url!.path.split(separator: "/").map(String.init)
        let method = request.httpMethod ?? "GET"
        let batch = path.count >= 3 && path[0] == "items" && path[1] == "batches"
            ? UUID(uuidString: path[2]) : nil
        if method == "GET", path == ["me"] {
            return respond(to: request, 200, ["account": "account-123"])
        }
        if method == "GET", path == ["items"] {
            return respond(to: request, list(after: request.url!.query()))
        }
        if method == "GET", path.count == 2, path[0] == "items", hasItemRoute {
            return respond(to: request, item(path[1]))
        }
        if method == "POST", path.count == 3, path[0] == "items", path[2] == "uploads", path[1] != "batches" {
            return respond(to: request, editUploads(path[1], edit(in: request)))
        }
        if method == "PUT", path.count == 2, path[0] == "items" {
            return respond(to: request, saveEdit(path[1], edit(in: request)))
        }
        if method == "DELETE", path.count == 2, path[0] == "items" {
            deleteItem(path[1])
            return respond(to: request, 204, [:])
        }
        if method == "PUT", path.count == 2, path[0] == "hauls" {
            return respond(to: request, editHaul(path[1], edit(in: request)))
        }
        if method == "DELETE", path.count == 2, path[0] == "hauls" {
            for item in batches.values.joined() where item["haul"] as? String == path[1] {
                deleteItem(item["id"] as? String ?? "")
            }
            return respond(to: request, 204, [:])
        }
        if method == "POST", let batch, path.count == 4, path[3] == "uploads" {
            return respond(to: request, uploads(batch, items(in: request)))
        }
        if method == "PUT", let batch, path.count == 3 {
            return respond(to: request, save(batch, items(in: request), haul: haul(in: request)))
        }
        return respond(to: request, 404, ["message": "Not Found"])
    }

    // MARK: Items

    private func uploads(_ batch: UUID, _ items: [[String: Any]]) -> (Int, [String: Any]) {
        if !fits(batch, items) { return (429, ["error": "Daily cap reached", "cap": dailyCap]) }
        let links = missing(items).map { photo, copy in
            [
                "photo": photo, "copy": copy, "url": FakeS3.url.absoluteString,
                "fields": [
                    "key": Self.key(photo, copy), "Content-Type": "image/jpeg",
                    "tagging": "<Tagging>unsaved</Tagging>", "Policy": "allowed",
                ],
            ]
        }
        return (200, ["uploads": links])
    }

    private func save(_ batch: UUID, _ items: [[String: Any]], haul chosen: [String: Any]?) -> (Int, [String: Any]) {
        let missing = missing(items)
        if !missing.isEmpty {
            return (409, ["error": "Some photos haven't arrived",
                          "missing": missing.map { ["photo": $0, "copy": $1] }])
        }
        if !fits(batch, items) { return (429, ["error": "Daily cap reached", "cap": dailyCap]) }
        guard let chosen, let id = chosen["id"] as? String else {
            return (400, ["error": "A batch needs a haul with an ID"])
        }
        sentHauls.append(chosen)
        // Saving again keeps the haul it was first saved in, while that's there.
        let earlier = (batches[batch]?.first?["haul"] as? String).flatMap { haulCount($0) > 0 ? $0 : nil }
        let haul = earlier ?? id
        if earlier == nil, let refused = makeIfNew(id, chosen) { return refused }
        let isNew = batches[batch] == nil
        loggedToday += items.count - (batches[batch]?.count ?? 0)
        // One that's been moved since an earlier try stays where it is now.
        let hauls = Dictionary(
            uniqueKeysWithValues: (batches[batch] ?? []).map { ($0["id"] as? String ?? "", $0["haul"] ?? haul) })
        batches[batch] = items.map { $0.merging(["haul": hauls[$0["id"] as? String ?? ""] ?? haul]) { $1 } }
        if isNew { logged[batch] = now }
        let loggedAt = Self.javaScriptTime.string(from: logged[batch]!)
        var reply: [String: Any] = [
            "items": batches[batch]!.map { $0.merging(["loggedAt": loggedAt]) { $1 } },
            "haul": listedHaul(haul),
        ]
        if let place = haulDetails[haul]?["place"] as? String { reply["place"] = listedPlace(place) }
        return (isNew ? 201 : 200, reply)
    }

    /// Makes a haul that items are sent to if it isn't there, or says why it can't.
    private func makeIfNew(_ id: String, _ chosen: [String: Any]) -> (Int, [String: Any])? {
        guard haulCount(id) == 0 else { return nil }
        guard let date = chosen["date"] as? String else {
            return (409, ["error": "The haul was removed", "removedHaul": id])
        }
        if let place = chosen["place"] as? [String: Any], let placeID = place["id"] as? String {
            // A place keeps its details while it's used, and is brought back if it went.
            if placeHaulCount(placeID) == 0 { placeDetails[placeID] = place }
            haulDetails[id] = ["id": id, "place": placeID, "date": date]
        } else if let name = chosen["name"] as? String {
            haulDetails[id] = ["id": id, "name": name, "date": date]
        } else {
            return (400, ["error": "A new haul needs a name or a place"])
        }
        return nil
    }

    private nonisolated(unsafe) static let javaScriptTime = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    /// One page of the collection, in no particular order: here, the newest last.
    private func list(after query: String?) -> (Int, [String: Any]) {
        let all = batches.sorted { logged[$0.key]! < logged[$1.key]! }.flatMap { batch, items in
            items.indices.map { listed(batch, $0) }
        }
        let marker = query.flatMap { URLComponents(string: "?\($0)")?.queryItems?.first { $0.name == "after" } }
        let start = marker?.value.flatMap(Int.init) ?? 0
        let page = Array(all.dropFirst(start).prefix(pageSize))
        var reply: [String: Any] = ["items": page]
        if start + page.count < all.count {
            reply["next"] = String(start + page.count)
        } else {
            // Every haul comes with the last page.
            reply["hauls"] = haulDetails.keys.filter { haulCount($0) > 0 }.sorted().map(listedHaul)
            reply["places"] = placeDetails.keys.filter { placeHaulCount($0) > 0 }.sorted().map(listedPlace)
        }
        return (200, reply)
    }

    /// How many items a haul has.
    private func haulCount(_ id: String) -> Int {
        batches.values.joined().count { $0["haul"] as? String == id }
    }

    /// How many hauls with items are at a place.
    private func placeHaulCount(_ id: String) -> Int {
        haulDetails.values.count { $0["place"] as? String == id && haulCount($0["id"] as? String ?? "") > 0 }
    }

    private func listedPlace(_ id: String) -> [String: Any] {
        (placeDetails[id] ?? [:]).merging(["haulCount": placeHaulCount(id)]) { $1 }
    }

    private func listedHaul(_ id: String) -> [String: Any] {
        (haulDetails[id] ?? [:]).merging(["itemCount": haulCount(id)]) { $1 }
    }

    /// One item as the collection lists it.
    private func listed(_ batch: UUID, _ position: Int) -> [String: Any] {
        let item = batches[batch]![position]
        let main = item["mainPhoto"] as? String ?? ""
        return [
            "id": item["id"] ?? "", "batch": batch.uuidString.lowercased(), "haul": item["haul"] ?? "",
            // As JavaScript writes it, such as "2026-12-13T10:00:00.000Z".
            "loggedAt": Self.javaScriptTime.string(from: logged[batch]!),
            "position": position, "extraPhotos": item["extraPhotos"] ?? [],
            "notes": item["notes"] ?? "",
            "mainPhoto": ["id": main, "small": Self.link(main, "small")],
        ]
    }

    /// One item, as listed, with a link to each of its photos full size.
    private func item(_ id: String) -> (Int, [String: Any]) {
        for (batch, items) in batches {
            guard let position = items.firstIndex(where: { $0["id"] as? String == id.lowercased() })
            else { continue }
            let item = items[position]
            let photos = [item["mainPhoto"] as? String ?? ""] + (item["extraPhotos"] as? [String] ?? [])
            let fullSize = Dictionary(uniqueKeysWithValues: photos.map { ($0, Self.link($0, "full")) })
            return (200, listed(batch, position).merging(["fullSize": fullSize]) { $1 })
        }
        return (404, ["error": "Not found"])
    }

    /// Where an item is, by its ID as the app sends it.
    private func find(_ id: String) -> (batch: UUID, position: Int)? {
        for (batch, items) in batches {
            if let position = items.firstIndex(where: { $0["id"] as? String == id.lowercased() }) {
                return (batch, position)
            }
        }
        return nil
    }

    private func editUploads(_ id: String, _ edit: [String: Any]) -> (Int, [String: Any]) {
        guard let (batch, position) = find(id) else { return (404, ["error": "Not found"]) }
        let had = batches[batch]![position]["extraPhotos"] as? [String] ?? []
        let links = (edit["extraPhotos"] as? [String] ?? [])
            .filter { !had.contains($0) && !s3.files.keys.contains(Self.key($0, "full")) }
            .map { photo in
                [
                    "photo": photo, "copy": "full", "url": FakeS3.url.absoluteString,
                    "fields": [
                        "key": Self.key(photo, "full"), "Content-Type": "image/jpeg",
                        "tagging": "<Tagging>unsaved</Tagging>", "Policy": "allowed",
                    ],
                ]
            }
        return (200, ["uploads": links])
    }

    /// What each edit of an item sent, in order.
    private(set) var sentEdits: [[String: Any]] = []

    private func saveEdit(_ id: String, _ edit: [String: Any]) -> (Int, [String: Any]) {
        sentEdits.append(edit)
        guard let (batch, position) = find(id) else { return (404, ["error": "Not found"]) }
        let extras = edit["extraPhotos"] as? [String] ?? []
        let missing = extras.filter { !s3.files.keys.contains(Self.key($0, "full")) }
        if !missing.isEmpty {
            return (409, ["error": "Some photos haven't arrived",
                          "missing": missing.map { ["photo": $0, "copy": "full"] }])
        }
        if let chosen = edit["haul"] as? [String: Any], let haul = chosen["id"] as? String {
            if let refused = makeIfNew(haul, chosen) { return refused }
            batches[batch]![position]["haul"] = haul
        }
        let had = batches[batch]![position]["extraPhotos"] as? [String] ?? []
        for removed in had where !extras.contains(removed) { s3.remove(Self.key(removed, "full")) }
        batches[batch]![position]["extraPhotos"] = extras
        batches[batch]![position]["notes"] = edit["notes"] ?? ""
        let haul = batches[batch]![position]["haul"] as? String ?? ""
        let places = [haulDetails[haul]?["place"] as? String].compactMap(\.self).map(listedPlace)
        return (200, item(id).1.merging(["hauls": [listedHaul(haul)], "places": places]) { $1 })
    }

    /// The details sent with each edit of a haul, in order.
    private(set) var sentHaulEdits: [[String: Any]] = []

    private func editHaul(_ id: String, _ edit: [String: Any]) -> (Int, [String: Any]) {
        sentHaulEdits.append(edit)
        guard haulCount(id) > 0 else { return (404, ["error": "Not found"]) }
        let left = haulDetails[id]?["place"] as? String
        var details: [String: Any] = ["id": id, "date": edit["date"] ?? ""]
        let place = edit["place"] as? [String: Any]
        if let place, let placeID = place["id"] as? String {
            if placeHaulCount(placeID) == 0 { placeDetails[placeID] = place }
            details["place"] = placeID
        } else {
            details["name"] = edit["name"]
        }
        haulDetails[id] = details
        let places = Set([left, details["place"] as? String].compactMap(\.self))
        return (200, ["haul": listedHaul(id), "places": places.map(listedPlace)])
    }

    /// Deletes an item and its photos. One that isn't there counts as done.
    func deleteItem(_ id: String) {
        guard let (batch, position) = find(id) else { return }
        let item = batches[batch]!.remove(at: position)
        let main = item["mainPhoto"] as? String ?? ""
        for key in [Self.key(main, "full"), Self.key(main, "small")]
            + (item["extraPhotos"] as? [String] ?? []).map({ Self.key($0, "full") })
        {
            s3.remove(key)
        }
    }

    private func edit(in request: URLRequest) -> [String: Any] {
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return body as? [String: Any] ?? [:]
    }

    private static func link(_ photo: String, _ copy: String) -> String {
        FakeS3.url.appending(path: key(photo, copy)).absoluteString
    }

    private func fits(_ batch: UUID, _ items: [[String: Any]]) -> Bool {
        loggedToday + items.count - (batches[batch]?.count ?? 0) <= dailyCap
    }

    /// The copies a batch needs that S3 doesn't have yet, in the order they were picked.
    private func missing(_ items: [[String: Any]]) -> [(String, String)] {
        items.flatMap { item -> [(String, String)] in
            let main = item["mainPhoto"] as? String ?? ""
            let extras = item["extraPhotos"] as? [String] ?? []
            return [(main, "full"), (main, "small")] + extras.map { ($0, "full") }
        }
        .filter { photo, copy in !s3.files.keys.contains(Self.key(photo, copy)) }
    }

    private func haul(in request: URLRequest) -> [String: Any]? {
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return (body as? [String: Any])?["haul"] as? [String: Any]
    }

    private func items(in request: URLRequest) -> [[String: Any]] {
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return (body as? [String: Any])?["items"] as? [[String: Any]] ?? []
    }

    private func respond(to request: URLRequest, _ reply: (Int, [String: Any])) -> (Data, URLResponse) {
        respond(to: request, reply.0, reply.1)
    }

    private func respond(to request: URLRequest, _ status: Int, _ body: [String: Any]) -> (Data, URLResponse) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (try! JSONSerialization.data(withJSONObject: body), response)
    }
}
