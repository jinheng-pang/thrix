import Observation
import PhotosUI
import SwiftUI

/// An edit of an item's extra photos, its notes and the haul it's in. It's a draft: nothing
/// is uploaded, moved or deleted until it's saved, and then all of it is saved, or none.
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
    /// The haul it's moving to. Nil while it stays in its own.
    private(set) var move: ChosenHaul?
    /// Whether the haul it was moving to turned out to be removed when it was saved.
    private var haulWasRemoved = false
    /// Whether saving a move failed. It may have worked with only its answer lost.
    private var mayHaveMoved = false
    /// The hauls as they were when saving began. Once it's saved the collection has moved
    /// the item, while the page is still closing.
    private var haulsAtSave: Hauls?

    /// The item's haul and the one it would be in, as the collection has them.
    private struct Hauls {
        let own: Haul?
        let shown: ChosenHaul?
    }

    private var isSaving = false
    private var saveProblem: SaveFailure?
    let deletion: Deletion

    private let findHaul: @MainActor (UUID) -> Haul?
    private let steps: PhotoSteps
    private let saveEdit: @MainActor (EditToSave) async throws -> ItemCollection.Edited

    init(
        item: Item,
        findHaul: @escaping @MainActor (UUID) -> Haul?,
        loadPick: @escaping (PhotosPickerItem) async throws -> LoadedPhoto,
        checkPhoto: @escaping (LoadedPhoto, _ problems: [PhotoProblem]) async throws -> PhotoProblem?,
        save: @escaping @MainActor (EditToSave) async throws -> ItemCollection.Edited,
        delete: @escaping @MainActor () async throws -> Void
    ) {
        self.item = item
        extraPhotos = item.extraPhotos.map { .kept($0) }
        notes = item.notes
        self.findHaul = findHaul
        steps = PhotoSteps(load: loadPick, check: checkPhoto)
        saveEdit = save
        deletion = Deletion(of: .item, run: delete)
    }

    /// Whether anything is different from the item as it's saved.
    var hasChanges: Bool {
        notes != item.notes || extraPhotos.map(\.id) != item.extraPhotos || move != nil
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

    // MARK: Its haul

    /// The haul that's ticked: the one it's moving to, or its own.
    var chosenHaul: UUID { move?.haul.id ?? item.haul }

    /// The new haul made for it, while that's the one chosen.
    var newHaul: Haul? { move?.newHaul }

    private var hauls: Hauls {
        if let haulsAtSave { return haulsAtSave }
        let own = findHaul(item.haul)
        guard let move else { return Hauls(own: own, shown: own.map { ChosenHaul(haul: $0, isNew: false) }) }
        return Hauls(own: own, shown: ChosenHaul(haul: findHaul(move.haul.id) ?? move.haul, isNew: move.isNew))
    }

    /// The haul it would be in once saved, with its count as saved, without the move. Nil if
    /// it stays in its own and the phone doesn't have that.
    var shownHaul: ChosenHaul? { hauls.shown }

    /// Moves it to a haul that's already saved, or with its own haul, leaves it there. A new
    /// haul made before is dropped, unless that's the one picked again.
    func choose(_ haul: Haul) {
        guard haul.id != newHaul?.id else { return }
        move = haul.id == item.haul ? nil : ChosenHaul(haul: haul, isNew: false)
        haulWasRemoved = false
    }

    /// Makes a new haul, at a place or with a name, and moves it to that. The haul, and its
    /// place if that's new, are only saved with the edit.
    func makeHaul(_ origin: Haul.Origin, on date: HaulDate) {
        move = .made(origin, on: date)
        haulWasRemoved = false
    }

    /// What to say under the haul, if anything.
    func haulNote(today: HaulDate) -> HaulNote? {
        if haulWasRemoved { return .removed }
        guard move != nil, let own = hauls.own else { return nil }
        return own.itemCount <= 1 ? .removes(own.name) : .movingFrom("\(own.name) · \(own.date.label(today: today))")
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

    /// Saves all the changes, or none.
    func save() async -> EditSaved {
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
            notes: notes, haul: move ?? (mayHaveMoved ? shownHaul : nil))
        haulsAtSave = hauls
        isSaving = true
        do {
            // Stays locked after this, as the page is about to close.
            switch try await saveEdit(edit) {
            case .saved: return .saved
            case .deleted: return .deleted
            }
        } catch ItemStorage.Refusal.haulRemoved {
            move = nil
            haulWasRemoved = true
            mayHaveMoved = false
            saveProblem = nil
            haulsAtSave = nil
            isSaving = false
            return .failed
        } catch {
            if move != nil { mayHaveMoved = true }
            saveProblem = SaveFailure(error)
            haulsAtSave = nil
            isSaving = false
            return .failed
        }
    }
}

/// What Edit item says under the item's haul.
enum HaulNote: Hashable {
    /// It's moving out of this haul, such as "Vinted · Sat 12 Dec".
    case movingFrom(String)
    /// It's the last item in the haul with this name, which goes when it moves.
    case removes(String)
    /// The haul it was moving to had been removed, so nothing was saved.
    case removed

    var text: String {
        switch self {
        case .movingFrom(let haul): "Moving from \(haul)"
        case .removes(let name): name + Self.willBeRemoved
        case .removed: ChosenHaul.removedMessage
        }
    }

    /// What follows the haul's name, which is bold, when it's the last item's.
    static let willBeRemoved = " has no other items, so it will be removed when you save."
}

/// What saving an edit did.
enum EditSaved: Equatable {
    case saved
    /// What's being edited was deleted on another phone meanwhile.
    case deleted
    /// Nothing was saved, and the edit stays to try again.
    case failed
}

/// What the button at the bottom of Edit item does.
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
