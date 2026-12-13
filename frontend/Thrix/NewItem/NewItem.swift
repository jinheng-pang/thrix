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

    /// Whether a new main photo is loading, to take the place of one that failed the check.
    private(set) var isReplacingPhoto = false
    /// Why the main photo wasn't replaced.
    private(set) var replaceProblem: ReplaceProblem?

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
            extraPhotos.removeAll { !$0.isKept(in: newValue) }
            for pick in newValue where !extraPicks.containsPhoto(pick) && !isFull {
                extraPhotos.append(NewPhoto(.extra, pick: pick, steps: steps))
            }
        }
    }

    /// How many extra photos can come from the library, given the camera shots.
    var mostExtraPicks: Int { Self.extraPhotoLimit - extraPhotos.count(where: \.isShot) }

    func addExtraShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        extraPhotos.append(NewPhoto(.extra, loaded: shot, steps: steps))
    }

    /// Loads a new main photo, then swaps it in. `isTaken` says if another item has it already.
    func replaceMainPhoto(with pick: PhotosPickerItem, isTaken: @escaping () -> Bool) {
        guard !isReplacingPhoto else { return }
        replaceProblem = isTaken() ? .alreadyInBatch : nil
        guard replaceProblem == nil else { return }
        isReplacingPhoto = true
        Task {
            let loaded = try? await steps.load(pick)
            isReplacingPhoto = false
            // It may have been picked for another item meanwhile.
            if isTaken() {
                replaceProblem = .alreadyInBatch
            } else if let loaded {
                replaceMainPhoto(with: NewPhoto(.main, loaded: loaded, pick: pick, steps: steps))
            } else {
                replaceProblem = .couldntLoad
            }
        }
    }

    func replaceMainPhoto(withShot shot: LoadedPhoto) {
        replaceMainPhoto(with: NewPhoto(.main, loaded: shot, steps: steps))
    }

    private func replaceMainPhoto(with photo: NewPhoto) {
        replaceProblem = nil
        mainPhoto = photo
        photo.startCheck()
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

    /// The item as it's saved to AWS, once all its photos are ready.
    func toSave() -> BatchToSave.Item? {
        guard let main = mainPhoto.loaded else { return nil }
        return BatchToSave.Item(
            id: id, mainPhoto: BatchToSave.Photo(id: mainPhoto.id, file: main.original),
            extraPhotos: extraPhotos.compactMap { photo in
                photo.loaded.map { BatchToSave.Photo(id: photo.id, file: $0.original) }
            },
            notes: notes)
    }

    /// Shows how many characters the notes have, near the limit.
    var notesCount: String? {
        guard notes.count > Self.notesLimit - 100 else { return nil }
        return "\(notes.count.formatted()) / \(Self.notesLimit.formatted())"
    }

    /// If the notes are now over the limit, cuts short what was just typed or pasted.
    func limitNotes(was old: String) {
        guard notes.count > Self.notesLimit else { return }
        let new = Array(notes), old = Array(old)
        let start = zip(new, old).prefix(while: ==).count
        let sameEnd = zip(new.reversed(), old.reversed()).prefix(while: ==).count
        let end = min(sameEnd, old.count - start)
        let added = new[start..<(new.count - end)]
        let room = Self.notesLimit - start - end
        notes = String(new.prefix(start) + added.prefix(max(0, room)) + new.suffix(end))
    }
}

/// Why a main photo wasn't replaced.
enum ReplaceProblem {
    case alreadyInBatch, couldntLoad

    var message: String {
        switch self {
        case .alreadyInBatch: "That photo is already in this batch."
        case .couldntLoad: "That photo couldn't load."
        }
    }
}
