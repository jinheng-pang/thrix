import Observation
import PhotosUI
import SwiftUI

/// An edit of an item's extra photos and notes. It's a draft: nothing is uploaded or
/// deleted until it's saved, and then all of it is saved, or none.
@MainActor @Observable
final class ItemEdit {
    /// An extra photo as the edit has it.
    enum ExtraPhoto: Identifiable {
        /// One the item has already.
        case kept(UUID)
        /// One added in this edit.
        case new(NewPhoto)

        var id: UUID {
            switch self {
            case .kept(let id): id
            case .new(let photo): photo.id
            }
        }

        /// A photo added in this edit, which is checked.
        var newPhoto: NewPhoto? {
            if case .new(let photo) = self { photo } else { nil }
        }
    }

    /// The item as it was when the edit started.
    let item: Item
    /// In the order they're shown.
    private(set) var extraPhotos: [ExtraPhoto]
    var notes: String

    private var isSaving = false
    private var saveProblem: SaveFailure?
    private(set) var deleteStep = DeleteStep.ready

    private let steps: PhotoSteps
    private let saveEdit: @MainActor (EditToSave) async throws -> ItemCollection.Edited
    private let deleteItem: @MainActor () async throws -> Void

    init(
        item: Item,
        loadPick: @escaping (PhotosPickerItem) async throws -> LoadedPhoto,
        checkPhoto: @escaping (LoadedPhoto, _ problems: [PhotoProblem]) async throws -> PhotoProblem?,
        save: @escaping @MainActor (EditToSave) async throws -> ItemCollection.Edited,
        delete: @escaping @MainActor () async throws -> Void
    ) {
        self.item = item
        extraPhotos = item.extraPhotos.map { .kept($0) }
        notes = item.notes
        steps = PhotoSteps(load: loadPick, check: checkPhoto)
        saveEdit = save
        deleteItem = delete
    }

    /// Whether anything is different from the item as it's saved.
    var hasChanges: Bool {
        notes != item.notes || extraPhotos.map(\.id) != item.extraPhotos
    }

    private var newPhotos: [NewPhoto] { extraPhotos.compactMap(\.newPhoto) }

    // MARK: Extra photos

    var isFull: Bool { extraPhotos.count >= NewItem.extraPhotoLimit }

    /// The new photos that came from the library. Apple's picker reads and sets these.
    var extraPicks: [PhotosPickerItem] {
        get { newPhotos.compactMap(\.pick) }
        set {
            extraPhotos.removeAll { $0.newPhoto.map { !$0.isKept(in: newValue) } ?? false }
            for pick in newValue where !extraPicks.containsPhoto(pick) && !isFull {
                extraPhotos.append(.new(NewPhoto(.extra, pick: pick, steps: steps)))
            }
        }
    }

    /// How many photos can come from the library, given the ones it has that didn't.
    var mostExtraPicks: Int {
        NewItem.extraPhotoLimit - extraPhotos.count { $0.newPhoto?.pick == nil }
    }

    func addExtraShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        extraPhotos.append(.new(NewPhoto(.extra, loaded: shot, steps: steps)))
    }

    /// Takes it out straight away. Discarding the edit brings it back.
    func removeExtraPhoto(_ id: UUID) {
        extraPhotos.removeAll { $0.id == id }
    }

    /// The first new photo they need to do something about.
    var firstPhotoWithProblem: NewPhoto? { newPhotos.first(where: \.hasProblem) }

    /// Checks the photos that couldn't be checked.
    func checkAgain() {
        for photo in newPhotos { photo.checkAgain() }
    }

    // MARK: Notes

    var notesCount: String? { NotesLimit.count(notes) }

    /// If the notes are now over the limit, cuts short what was just typed or pasted.
    func limitNotes(was old: String) {
        let cut = NotesLimit.cut(notes, was: old)
        if cut != notes { notes = cut }
    }

    // MARK: Saving

    /// What the button at the bottom does. The first that applies wins.
    var nextStep: EditStep {
        if !hasChanges { return .unchanged }
        if isSaving { return .saving }

        let badCount = newPhotos.count(where: \.hasProblem)
        if badCount > 0 { return .fix(photoCount: badCount) }

        let checkProblems = newPhotos.compactMap(\.checkProblem)
        if checkProblems.contains(.offline) { return .checkAgain(.offline) }
        if !checkProblems.isEmpty { return .checkAgain(.down) }

        if newPhotos.contains(where: \.isPending) { return .checking }
        if let saveProblem { return .saveAgain(saveProblem) }
        return .save
    }

    enum Saved: Equatable {
        case saved
        /// It was deleted on another phone meanwhile.
        case deleted
        /// Nothing was saved, and the edit stays to try again.
        case failed
    }

    /// Saves all the changes, or none.
    func save() async -> Saved {
        switch nextStep {
        case .save, .saveAgain: break
        case .unchanged, .saving, .fix, .checkAgain, .checking: return .failed
        }
        let edit = EditToSave(
            extraPhotos: extraPhotos.compactMap { photo in
                switch photo {
                case .kept(let id): .kept(id)
                case .new(let new): new.loaded.map { .new(BatchToSave.Photo(id: new.id, file: $0.original)) }
                }
            },
            notes: notes)
        isSaving = true
        do {
            // Stays locked after this, as the page is about to close.
            switch try await saveEdit(edit) {
            case .saved: return .saved
            case .deleted: return .deleted
            }
        } catch {
            saveProblem = SaveFailure(error)
            isSaving = false
            return .failed
        }
    }

    // MARK: Deleting

    /// Deletes the item for good, with any unsaved changes. Says whether it worked.
    func delete() async -> Bool {
        guard deleteStep != .deleting else { return false }
        deleteStep = .deleting
        do {
            try await deleteItem()
            deleteStep = .ready
            return true
        } catch {
            deleteStep = .failed(SaveFailure(error))
            return false
        }
    }
}

/// What the button at the bottom of the edit page does.
enum EditStep: Equatable {
    case unchanged
    case saving
    case fix(photoCount: Int)
    case checkAgain(ServerProblem)
    case checking
    case saveAgain(SaveFailure)
    case save

    var isEnabled: Bool {
        switch self {
        case .unchanged, .saving, .checking: false
        case .fix, .checkAgain, .saveAgain, .save: true
        }
    }

    var label: String {
        switch self {
        case .unchanged, .save: "Save changes"
        case .saving: "Saving…"
        case .fix(1): "Fix 1 photo"
        case .fix(let count): "Fix \(count) photos"
        case .checkAgain, .saveAgain: "Try again"
        case .checking: "Checking photos…"
        }
    }

    /// The line above the button.
    var problem: String? {
        switch self {
        case .checkAgain(.offline), .saveAgain(.offline): "You're offline. Connect and try again."
        case .checkAgain(.down): "Couldn't check your photos."
        case .saveAgain: "Couldn't save your changes."
        case .unchanged, .saving, .fix, .checking, .save: nil
        }
    }
}

/// Where deleting the item has got to.
enum DeleteStep: Equatable {
    case ready, deleting
    case failed(SaveFailure)

    var label: String {
        switch self {
        case .ready: "Delete item"
        case .deleting: "Deleting…"
        case .failed: "Try again"
        }
    }

    /// The line above the buttons.
    var problem: String? {
        switch self {
        case .failed(.offline): "You're offline. Connect and try again."
        case .failed: "Couldn't delete this item."
        case .ready, .deleting: nil
        }
    }
}
