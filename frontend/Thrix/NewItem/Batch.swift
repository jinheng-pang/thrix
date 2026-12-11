import Observation
import PhotosUI
import SwiftUI

/// The items being logged together, each starting from one photo.
@MainActor @Observable
final class Batch {
    static let limit = 10

    /// In the order their photos were chosen.
    private(set) var items: [NewItem] = []

    private var lastTapped: NewPhoto.ID?
    private var removed: (item: NewItem, index: Int)?
    private var isSaving = false
    private var saveProblem: ServerProblem?

    private let steps: PhotoSteps
    private let saveItems: ([Item]) async throws -> Void

    init(
        loadPick: @escaping (PhotosPickerItem) async throws -> LoadedPhoto,
        checkPhoto: @escaping (LoadedPhoto) async throws -> PhotoProblem?,
        saveItems: @escaping ([Item]) async throws -> Void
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
    var previewed: NewPhoto? { photos.first { $0.id == lastTapped } ?? photos.last }

    /// The main photos that came from the library. Apple's picker reads and sets these.
    var picks: [PhotosPickerItem] {
        get { photos.compactMap(\.pick) }
        set {
            items.removeAll { item in
                item.mainPhoto.pick.map { !newValue.containsPhoto($0) } ?? false
            }
            for pick in newValue where !picks.containsPhoto(pick) && !isFull {
                add(NewPhoto(pick: pick, steps: steps))
            }
        }
    }

    /// How many photos can come from the library, given the camera shots.
    var mostPicks: Int { Self.limit - photos.count(where: \.isShot) }

    func addShot(_ shot: LoadedPhoto) {
        guard !isFull else { return }
        add(NewPhoto(shot: shot, steps: steps))
    }

    /// Takes out the item that has this main photo.
    func remove(_ id: NewPhoto.ID) {
        items.removeAll { $0.mainPhoto.id == id }
    }

    /// Previews a photo, and loads it again if it failed to.
    func tap(_ id: NewPhoto.ID) {
        guard let photo = photos.first(where: { $0.id == id }) else { return }
        lastTapped = id
        photo.loadAgain()
    }

    private func add(_ photo: NewPhoto) {
        items.append(NewItem(mainPhoto: photo, steps: steps))
        lastTapped = photo.id
    }

    // MARK: The upload page

    private var allPhotos: [NewPhoto] { items.flatMap(\.photos) }

    var nextStep: NextStep {
        if isSaving { return .saving }

        let badCount = allPhotos.count(where: \.hasProblem)
        if badCount > 0 { return .fix(photoCount: badCount) }

        let checkProblems = allPhotos.compactMap(\.checkProblem)
        if checkProblems.contains(.offline) { return .checkAgain(.offline) }
        if !checkProblems.isEmpty { return .checkAgain(.down) }

        if allPhotos.contains(where: \.isPending) { return .checking }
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

    /// Swaps an item's main photo. Returns false if the new one is already in the batch.
    @discardableResult
    func replacePhoto(of item: NewItem, with pick: PhotosPickerItem) -> Bool {
        guard !allPhotos.compactMap(\.pick).containsPhoto(pick) else { return false }
        item.replaceMainPhoto(with: pick)
        return true
    }

    func replacePhoto(of item: NewItem, withShot shot: LoadedPhoto) {
        item.replaceMainPhoto(withShot: shot)
    }

    /// The item that was just removed, while that can be undone.
    var removedItem: NewItem? { removed?.item }

    func remove(_ item: NewItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        removed = (item, index)
    }

    func undoRemove() {
        guard let removed else { return }
        items.insert(removed.item, at: min(removed.index, items.count))
        self.removed = nil
    }

    /// The removed item can't be brought back after this.
    func forgetRemovedItem() {
        removed = nil
    }

    /// Saves every item, or none of them. Returns whether it worked.
    func save() async -> Bool {
        switch nextStep {
        case .save, .saveAgain: break
        case .saving, .fix, .checkAgain, .checking: return false
        }
        isSaving = true
        removed = nil
        let now = Date.now
        do {
            // Stays locked after this, as the page is about to close.
            try await saveItems(items.compactMap { $0.finished(loggedAt: now) })
            return true
        } catch {
            saveProblem = ServerProblem(error)
            isSaving = false
            return false
        }
    }
}
