import Observation
import PhotosUI
import SwiftUI

/// An item that's being logged.
@MainActor @Observable
final class NewItem: Identifiable {
    static let extraPhotoLimit = 5
    static let notesLimit = 1000

    let id = UUID()
    private(set) var mainPhoto: NewPhoto
    /// In the order they were added.
    private(set) var extraPhotos: [NewPhoto] = []
    var notes = ""

    private let steps: PhotoSteps

    init(mainPhoto: NewPhoto, steps: PhotoSteps) {
        self.mainPhoto = mainPhoto
        self.steps = steps
    }

    var photos: [NewPhoto] { [mainPhoto] + extraPhotos }
    var hasProblem: Bool { photos.contains(where: \.hasProblem) }

    /// Whether it has all the extra photos it can.
    var isFull: Bool { extraPhotos.count >= Self.extraPhotoLimit }

    /// Whether there's anything here besides the main photo.
    var hasAdditions: Bool { !notes.isEmpty || !extraPhotos.isEmpty }

    /// The extra photos that came from the library. Apple's picker reads and sets these.
    var extraPicks: [PhotosPickerItem] {
        get { extraPhotos.compactMap(\.pick) }
        set {
            extraPhotos.removeAll { photo in photo.pick.map { !newValue.containsPhoto($0) } ?? false }
            for pick in newValue where !extraPicks.containsPhoto(pick) && !isFull {
                extraPhotos.append(NewPhoto(pick: pick, steps: steps, checksOnceLoaded: true))
            }
        }
    }

    /// How many extra photos can come from the library, given the camera shots.
    var mostExtraPicks: Int { Self.extraPhotoLimit - extraPhotos.count(where: \.isShot) }

    func addExtraShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        extraPhotos.append(NewPhoto(shot: shot, steps: steps, checksOnceLoaded: true))
    }

    func replaceMainPhoto(with pick: PhotosPickerItem) {
        mainPhoto = NewPhoto(pick: pick, steps: steps, checksOnceLoaded: true)
    }

    func replaceMainPhoto(withShot shot: LoadedPhoto) {
        mainPhoto = NewPhoto(shot: shot, steps: steps, checksOnceLoaded: true)
    }

    func removeExtraPhoto(_ id: NewPhoto.ID) {
        extraPhotos.removeAll { $0.id == id }
    }

    /// The item to save, once all its photos are ready.
    func finished(loggedAt date: Date) -> Item? {
        guard let main = mainPhoto.loaded else { return nil }
        return Item(
            id: id, mainPhoto: main.preview, extraPhotos: extraPhotos.compactMap(\.loaded?.preview),
            notes: notes, loggedAt: date)
    }

    /// Cuts the notes down to the limit.
    func trimNotes() {
        if notes.count > Self.notesLimit { notes = String(notes.prefix(Self.notesLimit)) }
    }
}
