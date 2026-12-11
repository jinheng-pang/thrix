import PhotosUI
import SwiftUI
import Testing
@testable import Thrix

/// The phone's photo library. Photos load when the test says so.
@MainActor
final class FakeLibrary {
    private struct NotDownloaded: Error {}

    private var ended = 0
    private var loading: [PhotosPickerItem: [CheckedContinuation<LoadedPhoto, Error>]] = [:]

    func load(_ pick: PhotosPickerItem) async throws -> LoadedPhoto {
        defer { ended += 1 }
        return try await withCheckedThrowingContinuation { loading[pick, default: []].append($0) }
    }

    /// Ends the oldest try at loading a photo.
    func finishLoading(_ pick: PhotosPickerItem) async {
        await end(pick, with: .success(.sample))
    }

    /// Ends it with the contents of a real file.
    func finishLoading(_ pick: PhotosPickerItem, file: Data) async {
        await end(pick, with: Result { try LoadedPhoto(file) })
    }

    func failLoading(_ pick: PhotosPickerItem) async {
        await end(pick, with: .failure(NotDownloaded()))
    }

    private func end(_ pick: PhotosPickerItem, with result: Result<LoadedPhoto, Error>) async {
        await wait { loading[pick]?.isEmpty == false }
        guard loading[pick]?.isEmpty == false else {
            Issue.record("That photo isn't loading")
            return
        }
        let before = ended
        loading[pick]?.removeFirst().resume(with: result)
        await wait { ended > before }
        // Lets the batch hear about it.
        for _ in 0..<10 { await Task.yield() }
    }

    private func wait(for condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
    }
}

extension PhotosPickerItem {
    static let jacket = PhotosPickerItem(itemIdentifier: "jacket")
    static let shoes = PhotosPickerItem(itemIdentifier: "shoes")
    static let hat = PhotosPickerItem(itemIdentifier: "hat")
    static let scarf = PhotosPickerItem(itemIdentifier: "scarf")
}

extension LoadedPhoto {
    static let sample = LoadedPhoto(original: try! PhotoFile(Data()), preview: UIImage())
}
