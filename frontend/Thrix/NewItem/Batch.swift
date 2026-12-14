import Observation
import PhotosUI
import SwiftUI

/// The items being logged together, each starting from one photo.
@MainActor @Observable
final class Batch {
    static let limit = 10

    /// Stays the same each time it's saved, so trying again never makes duplicates.
    let id = UUID()

    /// In the order their photos were chosen.
    private(set) var items: [NewItem] = []

    /// The item whose photo was last added or tapped in the picker.
    private var lastTapped: NewItem.ID?
    private var selectedID: NewItem.ID?
    private var removed: (item: NewItem, index: Int)?
    /// How many of its photos have been saved, out of how many, while it's saving.
    private var saving: (done: Int, total: Int)?
    private var saveProblem: SaveFailure?

    /// The haul its items go into, once it's chosen.
    private(set) var haul: ChosenHaul?
    /// Whether it has started on a haul, which only happens once.
    private var hasStartedHaul = false
    /// Whether the chosen haul turned out to be removed when it was saved.
    private var haulWasRemoved = false

    private let steps: PhotoSteps
    private let saveItems: SaveBatch

    init(
        loadPick: @escaping (PhotosPickerItem) async throws -> LoadedPhoto,
        checkPhoto: @escaping (LoadedPhoto, _ problems: [PhotoProblem]) async throws -> PhotoProblem?,
        saveItems: @escaping SaveBatch
    ) {
        self.saveItems = saveItems
        steps = PhotoSteps(load: loadPick, check: checkPhoto)
    }

    /// Each item's main photo.
    var photos: [NewPhoto] { items.map(\.mainPhoto) }

    var isFull: Bool { items.count >= Self.limit }
    var hasShots: Bool { photos.contains(where: \.isShot) }
    var hasFailed: Bool { photos.contains { $0.state == .failed } }

    /// Whether anything's been added to the items besides their main photos.
    var hasAdditions: Bool { items.contains(where: \.hasAdditions) }

    /// Whether there are photos, all of them ready.
    var canContinue: Bool {
        !photos.isEmpty && photos.allSatisfy { $0.loaded != nil }
    }

    /// The photo to show big: the last one added or tapped.
    var previewed: NewPhoto? {
        (items.first { $0.id == lastTapped } ?? items.last)?.mainPhoto
    }

    /// The main photos that came from the library. Apple's picker reads and sets these.
    var picks: [PhotosPickerItem] {
        get { photos.compactMap(\.pick) }
        set {
            items.removeAll { !$0.mainPhoto.isKept(in: newValue) }
            for pick in newValue where !picks.containsPhoto(pick) && !isFull {
                add(NewPhoto(.main, pick: pick, steps: steps))
            }
        }
    }

    /// How many photos can come from the library, given the camera shots.
    var mostPicks: Int { Self.limit - photos.count(where: \.isShot) }

    func addShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        add(NewPhoto(.main, loaded: shot, steps: steps))
    }

    /// Takes out the item that has this main photo.
    func remove(_ id: NewPhoto.ID) {
        items.removeAll { $0.mainPhoto.id == id }
    }

    /// Previews a photo, and loads it again if it failed to.
    func tap(_ id: NewPhoto.ID) {
        guard let item = items.first(where: { $0.mainPhoto.id == id }) else { return }
        lastTapped = item.id
        item.mainPhoto.loadAgain()
    }

    private func add(_ photo: NewPhoto) {
        let item = NewItem(mainPhoto: photo, steps: steps)
        items.append(item)
        lastTapped = item.id
    }

    // MARK: The upload page

    private var allPhotos: [NewPhoto] { items.flatMap(\.photos) }

    /// The item being filled in: the last one selected, or the first if that one's gone.
    var selectedItem: NewItem? { items.first { $0.id == selectedID } ?? items.first }

    func select(_ item: NewItem) {
        selectedID = item.id
    }

    var nextStep: NextStep {
        if let saving { return .saving(photosDone: saving.done, of: saving.total) }

        let badCount = allPhotos.count(where: \.hasProblem)
        if badCount > 0 { return .fix(photoCount: badCount) }

        let checkProblems = allPhotos.compactMap(\.checkProblem)
        if checkProblems.contains(.offline) { return .checkAgain(.offline) }
        if !checkProblems.isEmpty { return .checkAgain(.down) }

        if allPhotos.contains(where: \.isPending) { return .checking }
        if haul == nil { return .chooseHaul(removed: haulWasRemoved) }
        if let saveProblem { return .saveAgain(saveProblem) }
        return .save(itemCount: items.count)
    }

    var firstItemWithProblem: NewItem? { items.first(where: \.hasProblem) }

    /// Checks any main photos that are new since last time.
    func checkPhotos() {
        for photo in photos { photo.startCheck() }
    }

    /// Checks the photos that couldn't be checked.
    func checkAgain() {
        for photo in allPhotos { photo.checkAgain() }
    }

    /// Swaps an item's main photo once the new one has loaded.
    func replacePhoto(of item: NewItem, with pick: PhotosPickerItem) {
        item.replaceMainPhoto(with: pick) { [weak self] in
            guard let self else { return false }
            let others = items.filter { $0 !== item }
            return others.compactMap(\.mainPhoto.pick).containsPhoto(pick)
        }
    }

    func replacePhoto(of item: NewItem, withShot shot: LoadedPhoto) {
        item.replaceMainPhoto(withShot: shot)
    }

    /// The item that was just removed, while that can be undone.
    var removedItem: NewItem? { removed?.item }

    /// Takes out an item and selects the next one, or the one before if it was last.
    func removeItem(_ item: NewItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        removed = (item, index)
        selectedID = (items.dropFirst(index).first ?? items.last)?.id
    }

    func undoRemove() {
        guard let removed else { return }
        items.insert(removed.item, at: min(removed.index, items.count))
        selectedID = removed.item.id
        self.removed = nil
    }

    /// The removed item can't be brought back after this.
    func forgetRemovedItem() {
        removed = nil
    }

    // MARK: Its haul

    /// The haul it starts on, the first time the upload page opens. Nil starts with none.
    func start(on haul: Haul?) {
        guard !hasStartedHaul else { return }
        hasStartedHaul = true
        if let haul { self.haul = ChosenHaul(haul: haul, isNew: false) }
    }

    /// Puts it in a haul that's already saved. A new haul made before is dropped.
    func choose(_ haul: Haul) {
        hasStartedHaul = true
        self.haul = ChosenHaul(haul: haul, isNew: false)
        haulWasRemoved = false
    }

    /// Makes a new haul and puts it in that. It's only saved with the batch.
    func makeHaul(named name: String, on date: HaulDate) {
        hasStartedHaul = true
        let name = HaulName.toSave(name) ?? name
        haul = ChosenHaul(haul: Haul(id: UUID(), name: name, date: date, itemCount: 0), isNew: true)
        haulWasRemoved = false
    }

    /// Makes a new haul at a place, which it takes its name from, and puts it in that. The
    /// haul, and the place if it's new, are only saved with the batch.
    func makeHaul(at place: Place, on date: HaulDate) {
        hasStartedHaul = true
        haul = ChosenHaul(haul: Haul(id: UUID(), place: place, date: date, itemCount: 0), isNew: true)
        haulWasRemoved = false
    }

    /// The new haul made for it, while that's the one chosen.
    var newHaul: Haul? { haul?.isNew == true ? haul?.haul : nil }

    /// Saves every item, or none of them. Returns whether it worked.
    func save() async -> Bool {
        switch nextStep {
        case .save, .saveAgain: break
        case .saving, .fix, .checkAgain, .checking, .chooseHaul: return false
        }
        guard let haul else { return false }
        let toSave = BatchToSave(id: id, haul: haul, items: items.compactMap { $0.toSave() })
        saving = (0, allPhotos.count)
        removed = nil
        do {
            // Stays locked after this, as the page is about to close.
            try await saveItems(toSave) { done, total in
                saving = (done, total)
            }
            return true
        } catch ItemStorage.Refusal.haulRemoved {
            self.haul = nil
            haulWasRemoved = true
            saveProblem = nil
            saving = nil
            return false
        } catch {
            saveProblem = SaveFailure(error)
            saving = nil
            return false
        }
    }
}
