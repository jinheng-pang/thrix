import Observation
import PhotosUI
import SwiftUI

/// The items being logged together, each starting from one photo.
@MainActor @Observable
final class Batch {
    struct Photo: Identifiable {
        enum State: Equatable {
            case loading
            case ready(LoadedPhoto)
            case failed
        }

        let id = UUID()
        /// Its place in the photo library. Nothing for a camera shot, which isn't in there.
        let pick: PhotosPickerItem?
        fileprivate(set) var state: State

        var isShot: Bool { pick == nil }
    }

    static let limit = 10

    /// In the order they were chosen.
    private(set) var photos: [Photo] = []

    private var lastTapped: Photo.ID?
    private let loadPick: (PhotosPickerItem) async throws -> LoadedPhoto

    init(loadPick: @escaping (PhotosPickerItem) async throws -> LoadedPhoto) {
        self.loadPick = loadPick
    }

    var isFull: Bool { photos.count >= Self.limit }
    var hasShots: Bool { photos.contains(where: \.isShot) }
    var hasFailed: Bool { photos.contains { $0.state == .failed } }

    /// Whether there are photos, all of them ready.
    var canContinue: Bool {
        !photos.isEmpty && photos.allSatisfy {
            if case .ready = $0.state { true } else { false }
        }
    }

    /// The photo to show big: the last one added or tapped.
    var previewed: Photo? { photos.first { $0.id == lastTapped } ?? photos.last }

    /// The photos that came from the library. Apple's picker reads and sets these.
    var picks: [PhotosPickerItem] {
        get { photos.compactMap(\.pick) }
        set {
            photos.removeAll { photo in photo.pick.map { !newValue.contains($0) } ?? false }
            for pick in newValue where !picks.contains(pick) && !isFull {
                let photo = Photo(pick: pick, state: .loading)
                add(photo)
                load(pick, for: photo.id)
            }
        }
    }

    /// How many photos can come from the library, given the camera shots.
    var mostPicks: Int { Self.limit - photos.count(where: \.isShot) }

    func addShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        add(Photo(pick: nil, state: .ready(shot)))
    }

    func remove(_ id: Photo.ID) {
        photos.removeAll { $0.id == id }
    }

    /// Previews a photo, and loads it again if it failed to.
    func tap(_ id: Photo.ID) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        lastTapped = id
        if photos[index].state == .failed, let pick = photos[index].pick {
            photos[index].state = .loading
            load(pick, for: id)
        }
    }

    private func add(_ photo: Photo) {
        photos.append(photo)
        lastTapped = photo.id
    }

    private func load(_ pick: PhotosPickerItem, for id: Photo.ID) {
        Task {
            let loaded = try? await loadPick(pick)
            // It may have been taken out while loading.
            guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
            photos[index].state = loaded.map { .ready($0) } ?? .failed
        }
    }
}
