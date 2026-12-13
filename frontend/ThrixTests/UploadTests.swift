import PhotosUI
import SwiftUI
import Testing
@testable import Thrix

/// What each item in a batch can have besides its main photo.
@MainActor
struct NewItemTests {
    private let library = FakeLibrary()
    private let batch: Batch

    init() {
        batch = Batch(
            loadPick: library.load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
        batch.picks = [.jacket, .shoes]
    }

    private var jacket: NewItem { batch.items[0] }

    @Test func extraPhotosBelongToOneItem() {
        jacket.extraPicks = [.hat]
        jacket.addExtraShot(.sample)
        jacket.extraPicks = [.hat, .scarf]

        #expect(jacket.extraPhotos.map(\.pick) == [.hat, nil, .scarf])
        #expect(batch.items[1].extraPhotos.isEmpty)
        #expect(batch.photos.map(\.pick) == [.jacket, .shoes])
    }

    @Test func anExtraPhotoCanBeTakenOut() {
        jacket.extraPicks = [.hat, .scarf]
        jacket.removeExtraPhoto(jacket.extraPhotos[0].id)

        #expect(jacket.extraPicks == [.scarf])
    }

    @Test func anItemHoldsFiveExtraPhotosAtMost() {
        jacket.extraPicks = [.hat]
        for _ in 0..<3 { jacket.addExtraShot(.sample) }
        #expect(!jacket.isFull)
        #expect(jacket.mostExtraPicks == 2)

        jacket.extraPicks = [.hat, .scarf, .shoes]
        jacket.addExtraShot(.sample)
        #expect(jacket.isFull)
        #expect(jacket.extraPhotos.map(\.pick) == [.hat, nil, nil, nil, .scarf])
    }

    @Test func anExtraPhotoThatFailsToLoadCanBeTriedAgain() async {
        jacket.extraPicks = [.hat]
        await library.failLoading(.hat)
        #expect(jacket.extraPhotos[0].state == .failed)

        jacket.extraPhotos[0].loadAgain()
        await library.finishLoading(.hat)
        #expect(jacket.extraPhotos[0].state == .ready(.sample))
    }

    /// Changes the notes as the box on the page would.
    private func type(_ notes: String) {
        let old = jacket.notes
        jacket.notes = notes
        jacket.limitNotes(was: old)
    }

    @Test func notesStopAtAThousandCharacters() {
        type(String(repeating: "a", count: 990))
        type(jacket.notes + "Small hole on the left cuff")
        #expect(jacket.notes.count == 1000)
        #expect(jacket.notes.hasSuffix("aaSmall hole"))

        type("Small hole on the left cuff")
        #expect(jacket.notes == "Small hole on the left cuff")
    }

    @Test func addingToTheMiddleOfFullNotesKeepsTheEnd() {
        let start = String(repeating: "a", count: 500), end = String(repeating: "b", count: 495)
        type(start + end)

        type(start + "Small hole" + end)

        #expect(jacket.notes == start + "Small" + end)
    }

    @Test func countsTheLastHundredCharacters() {
        type(String(repeating: "a", count: 899))
        #expect(jacket.notesCount == nil)

        type(String(repeating: "a", count: 950))
        #expect(jacket.notesCount == "950 / 1,000")

        type(String(repeating: "a", count: 1001))
        #expect(jacket.notesCount == "1,000 / 1,000")
    }

    @Test func takingOutAPhotoTakesOutItsWholeItem() {
        jacket.notes = "Jacket"
        batch.items[1].notes = "Shoes"
        batch.picks = [.shoes]

        #expect(batch.items.map(\.notes) == ["Shoes"])
    }

    @Test func notesAndExtraPhotosWouldBeLostForGood() {
        #expect(!batch.hasAdditions)

        jacket.notes = "Jacket"
        #expect(batch.hasAdditions)

        jacket.notes = ""
        jacket.extraPicks = [.hat]
        #expect(batch.hasAdditions)

        jacket.extraPicks = []
        #expect(!batch.hasAdditions)
    }
}

@MainActor
struct PhotoCheckTests {
    private struct Down: Error {}

    private let library = FakeLibrary()
    private let check = FakePhotoCheck()
    private let batch: Batch

    /// Two items, on the upload page.
    init() async {
        batch = Batch(loadPick: library.load, checkPhoto: check.check, saveItems: { _, _, _ in })
        batch.picks = [.jacket, .shoes]
        await library.finishLoading(.jacket)
        await library.finishLoading(.shoes)
        batch.checkPhotos()
    }

    private var jacket: NewItem { batch.items[0] }
    private var shoes: NewItem { batch.items[1] }

    @Test func photosArentCheckedInThePicker() async {
        let other = FakePhotoCheck()
        let picker = Batch(loadPick: library.load, checkPhoto: other.check, saveItems: { _, _, _ in })
        picker.picks = [.jacket]
        await library.finishLoading(.jacket)
        picker.addShot(.sample)
        for _ in 0..<10 { await Task.yield() }

        #expect(other.count == 0)
        #expect(picker.photos.map(\.check) == [.notStarted, .notStarted])
    }

    @Test func eachPhotoPassesOrFails() async {
        #expect(batch.photos.map(\.check) == [.checking, .checking])

        await check.pass()
        await check.fail(.severalGarments)

        #expect(batch.photos.map(\.check) == [.passed, .failed(.severalGarments)])
        #expect(batch.items.map(\.hasProblem) == [false, true])
    }

    @Test func comingBackOnlyChecksNewPhotos() async {
        await check.pass()
        await check.fail(.blurry)

        // Back to the picker for another photo, then on again.
        batch.addShot(.sample)
        batch.checkPhotos()
        await check.pass()

        #expect(check.count == 3)
        #expect(batch.photos.map(\.check) == [.passed, .failed(.blurry), .passed])
    }

    @Test func comingBackDoesntStartACheckTwice() async {
        batch.checkPhotos()
        await check.pass()
        await check.pass()

        #expect(check.count == 2)
    }

    @Test func extraPhotosAreCheckedOnceTheyLoad() async {
        await check.pass()
        await check.pass()

        jacket.extraPicks = [.hat]
        #expect(jacket.extraPhotos[0].check == .notStarted)
        await library.finishLoading(.hat)
        #expect(jacket.extraPhotos[0].check == .checking)

        await check.pass()
        #expect(jacket.extraPhotos[0].check == .passed)
    }

    @Test func extraShotsAreCheckedStraightAway() {
        jacket.addExtraShot(.sample)

        #expect(jacket.extraPhotos[0].check == .checking)
    }

    @Test func extraPhotosOnlyHaveToBeClear() async {
        await check.pass()
        await check.pass()
        jacket.addExtraShot(.sample)
        await check.pass()

        #expect(
            check.lookedFor == [
                [.severalGarments, .noGarment, .folded, .cutOff, .blurry, .dark],
                [.severalGarments, .noGarment, .folded, .cutOff, .blurry, .dark],
                [.blurry, .dark],
            ])
    }

    @Test func anExtraPhotoThatLoadsOnTheSecondTryIsChecked() async {
        jacket.extraPicks = [.hat]
        await library.failLoading(.hat)
        #expect(jacket.hasProblem)

        jacket.extraPhotos[0].loadAgain()
        await library.finishLoading(.hat)

        #expect(jacket.extraPhotos[0].check == .checking)
        #expect(!jacket.hasProblem)
    }

    @Test func removingABadExtraPhotoFixesItsItem() async {
        await check.pass()
        await check.pass()
        jacket.addExtraShot(.sample)
        await check.fail(.dark)
        #expect(jacket.hasProblem)
        #expect(jacket.mainPhoto.check == .passed)

        jacket.removeExtraPhoto(jacket.extraPhotos[0].id)

        #expect(!jacket.hasProblem)
    }

    @Test func notBeingCheckedIsntThePhotosFault() async {
        await check.breakDown(URLError(.notConnectedToInternet))
        await check.breakDown(Down())

        #expect(batch.photos.map(\.check) == [.unavailable(.offline), .unavailable(.down)])
        #expect(batch.items.map(\.hasProblem) == [false, false])

        // It stays that way until they try again.
        batch.checkPhotos()
        #expect(batch.photos.map(\.check) == [.unavailable(.offline), .unavailable(.down)])
    }

    @Test func onlyUncheckedPhotosAreTriedAgain() async {
        await check.pass()
        await check.breakDown(Down())

        batch.checkAgain()
        #expect(batch.photos.map(\.check) == [.passed, .checking])

        await check.fail(.folded)
        #expect(batch.photos.map(\.check) == [.passed, .failed(.folded)])
        #expect(check.count == 3)
    }

    @Test func extraPhotosAreTriedAgainToo() async {
        await check.pass()
        await check.pass()
        shoes.addExtraShot(.sample)
        await check.breakDown(Down())

        batch.checkAgain()
        await check.pass()

        #expect(shoes.extraPhotos[0].check == .passed)
    }

    // MARK: Replacing a main photo

    @Test func replacingAPhotoKeepsTheRestOfItsItem() async {
        await check.fail(.cutOff)
        jacket.notes = "Jacket"
        jacket.addExtraShot(.sample)
        let id = jacket.id

        batch.replacePhoto(of: jacket, with: .hat)
        await library.finishLoading(.hat)

        #expect(batch.picks == [.hat, .shoes])
        #expect(jacket.id == id)
        #expect(jacket.notes == "Jacket")
        #expect(jacket.extraPhotos.count == 1)
        #expect(jacket.mainPhoto.check == .checking)
        #expect(!jacket.hasProblem)
    }

    @Test func theFailedPhotoStaysUntilItsReplacementLoads() async {
        await check.fail(.cutOff)

        batch.replacePhoto(of: jacket, with: .hat)
        #expect(jacket.isReplacingPhoto)
        #expect(batch.picks == [.jacket, .shoes])
        #expect(jacket.mainPhoto.check == .failed(.cutOff))

        await library.finishLoading(.hat)
        #expect(!jacket.isReplacingPhoto)
        #expect(batch.picks == [.hat, .shoes])
    }

    @Test func aReplacementThatCantLoadChangesNothing() async {
        await check.fail(.cutOff)
        batch.replacePhoto(of: jacket, with: .hat)
        await library.failLoading(.hat)

        #expect(jacket.replaceProblem?.message == "That photo couldn't load.")
        #expect(batch.picks == [.jacket, .shoes])
        #expect(jacket.mainPhoto.check == .failed(.cutOff))

        // Trying another clears the message.
        batch.replacePhoto(of: jacket, with: .scarf)
        #expect(jacket.replaceProblem == nil)
        await library.finishLoading(.scarf)
        #expect(batch.picks == [.scarf, .shoes])
    }

    @Test func aReplacementStaysPreviewedInThePicker() async {
        await check.fail(.cutOff)
        batch.tap(jacket.mainPhoto.id)
        batch.replacePhoto(of: jacket, with: .hat)
        await library.finishLoading(.hat)

        #expect(batch.previewed?.pick == .hat)
    }

    @Test func aShotCanReplaceAPhoto() async {
        await check.fail(.cutOff)
        batch.replacePhoto(of: jacket, withShot: .sample)

        #expect(batch.picks == [.shoes])
        #expect(batch.items.count == 2)
        #expect(jacket.mainPhoto.check == .checking)
    }

    @Test func cantReplaceWithAnotherItemsMainPhoto() async {
        await check.fail(.cutOff)
        batch.replacePhoto(of: jacket, with: .shoes)

        #expect(jacket.replaceProblem?.message == "That photo is already in this batch.")
        #expect(batch.picks == [.jacket, .shoes])
        #expect(jacket.mainPhoto.check == .failed(.cutOff))
    }

    @Test func anExtraPhotoCanReplaceAMainPhoto() async {
        await check.fail(.cutOff)
        jacket.extraPicks = [.hat]
        await library.finishLoading(.hat)

        batch.replacePhoto(of: jacket, with: .hat)
        await library.finishLoading(.hat)

        #expect(batch.picks == [.hat, .shoes])
    }

    @Test func aPhotoPickedWhileItLoadsAsAReplacementIsntInTheBatchTwice() async {
        await check.fail(.cutOff)
        batch.replacePhoto(of: jacket, with: .hat)
        batch.picks = [.jacket, .shoes, .hat]

        await library.finishLoading(.hat)

        #expect(batch.picks == [.jacket, .shoes, .hat])
        #expect(jacket.replaceProblem == .alreadyInBatch)
    }

    @Test(arguments: [
        (PhotoProblem.severalGarments, "This photo shows more than one item"),
        (.noGarment, "We can't see an item in this photo"),
        (.folded, "This item is folded. Lay it flat or hang it up"),
        (.cutOff, "Part of this item is cut off"),
        (.blurry, "This photo is too blurry"),
        (.dark, "This photo is too dark"),
    ])
    func eachProblemIsExplained(_ problem: PhotoProblem, _ message: String) {
        #expect(problem.message == message)
    }
}

@MainActor
struct RemovingItemsTests {
    private let batch: Batch

    init() {
        batch = Batch(
            loadPick: FakeLibrary().load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
        batch.picks = [.jacket, .shoes, .hat]
        for (item, notes) in zip(batch.items, ["Jacket", "Shoes", "Hat"]) { item.notes = notes }
    }

    @Test func removingAnItemDeselectsItsPhoto() {
        batch.removeItem(batch.items[1])

        #expect(batch.picks == [.jacket, .hat])
    }

    @Test func undoPutsTheItemBackInItsPlace() {
        batch.removeItem(batch.items[1])
        #expect(batch.removedItem?.notes == "Shoes")

        batch.undoRemove()

        #expect(batch.items.map(\.notes) == ["Jacket", "Shoes", "Hat"])
        #expect(batch.removedItem == nil)
        #expect(batch.selectedItem?.notes == "Shoes")
    }

    @Test func undoPutsTheLastItemBack() {
        batch.removeItem(batch.items[2])
        batch.undoRemove()

        #expect(batch.items.map(\.notes) == ["Jacket", "Shoes", "Hat"])
    }

    @Test func onlyTheLatestRemovalCanBeUndone() {
        batch.removeItem(batch.items[0])
        batch.removeItem(batch.items[0])
        batch.undoRemove()
        batch.undoRemove()

        #expect(batch.items.map(\.notes) == ["Shoes", "Hat"])
    }

    @Test func afterAWhileItCantBeUndone() {
        batch.removeItem(batch.items[0])
        batch.forgetRemovedItem()
        batch.undoRemove()

        #expect(batch.items.map(\.notes) == ["Shoes", "Hat"])
    }
}

@MainActor
struct SelectingItemsTests {
    private let batch: Batch

    init() {
        batch = Batch(
            loadPick: FakeLibrary().load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
        batch.picks = [.jacket, .shoes, .hat]
        for (item, notes) in zip(batch.items, ["Jacket", "Shoes", "Hat"]) { item.notes = notes }
    }

    @Test func startsWithTheFirstItem() {
        #expect(batch.selectedItem?.notes == "Jacket")
    }

    @Test func removingAnItemSelectsTheNextOne() {
        batch.select(batch.items[1])
        batch.removeItem(batch.items[1])
        #expect(batch.selectedItem?.notes == "Hat")

        // There's none after this, so it's the one before.
        batch.removeItem(batch.items[1])
        #expect(batch.selectedItem?.notes == "Jacket")
    }

    @Test func staysSelectedWhileInThePicker() {
        batch.select(batch.items[1])
        batch.picks = [.shoes, .hat, .scarf]
        #expect(batch.selectedItem?.notes == "Shoes")

        batch.picks = [.hat, .scarf]
        #expect(batch.selectedItem?.notes == "Hat")
    }
}

/// The button at the bottom of the upload page.
@MainActor
struct NextStepTests {
    private struct Down: Error {}

    private let check = FakePhotoCheck()
    private let saving = FakeSaving()
    private let batch: Batch

    init() {
        batch = Batch(loadPick: FakeLibrary().load, checkPhoto: check.check, saveItems: saving.save)
        for _ in 0..<3 { batch.addShot(.sample) }
        batch.checkPhotos()
    }

    private func passAll() async {
        for _ in 0..<3 { await check.pass() }
    }

    @Test func waitsForEveryPhotoToBeChecked() async {
        await check.pass()
        await check.pass()
        #expect(batch.nextStep == .checking)
        #expect(batch.nextStep.label == "Checking photos…")

        await check.pass()
        #expect(batch.nextStep == .save(itemCount: 3))
        #expect(batch.nextStep.label == "Save 3 items")
    }

    @Test func namesASingleItem() async {
        await passAll()
        batch.removeItem(batch.items[0])
        batch.removeItem(batch.items[0])

        #expect(batch.nextStep.label == "Save 1 item")
    }

    @Test func anExtraPhotoMustBeCheckedToo() async {
        await passAll()
        batch.items[1].addExtraShot(.sample)
        #expect(batch.nextStep == .checking)

        await check.pass()
        #expect(batch.nextStep == .save(itemCount: 3))
    }

    @Test func badPhotosComeBeforeEverythingElse() async {
        await check.pass()
        await check.breakDown(Down())
        await check.fail(.blurry)
        #expect(batch.nextStep == .fix(photoCount: 1))
        #expect(batch.nextStep.label == "Fix 1 photo")
        #expect(batch.nextStep.problem == nil)
        #expect(batch.firstItemWithProblem === batch.items[2])

        batch.items[0].addExtraShot(.sample)
        await check.fail(.dark)
        #expect(batch.nextStep.label == "Fix 2 photos")
        #expect(batch.firstItemWithProblem === batch.items[0])
    }

    @Test func uncheckedPhotosComeBeforeOnesStillBeingChecked() async {
        await check.breakDown(Down())
        #expect(batch.nextStep == .checkAgain(.down))
        #expect(batch.nextStep.label == "Try again")
        #expect(batch.nextStep.problem == "Couldn't check your photos.")

        batch.checkAgain()
        #expect(batch.nextStep == .checking)
    }

    @Test func saysWhenPhotosCantBeCheckedOffline() async {
        await check.breakDown(Down())
        await check.breakDown(URLError(.notConnectedToInternet))

        #expect(batch.nextStep.problem == "You're offline. Connect and try again.")
    }

    @Test func savesEveryItemInOrder() async throws {
        await passAll()
        batch.items[0].notes = "First"
        batch.items[0].addExtraShot(.sample)
        await check.pass()
        batch.items[2].notes = "Last"

        #expect(await batch.save())

        #expect(saving.saved.map(\.notes) == ["First", "", "Last"])
        #expect(saving.saved.map(\.extraPhotos.count) == [1, 0, 0])
        let sent = try #require(saving.tries.last)
        #expect(sent.items.map(\.id) == batch.items.map(\.id))
        #expect(sent.items.map(\.notes) == ["First", "", "Last"])
        #expect(sent.items.map(\.extraPhotos.count) == [1, 0, 0])
    }

    @Test func cantSaveUntilEveryPhotoPasses() async {
        await check.pass()
        await check.pass()
        #expect(await !batch.save())

        await check.fail(.folded)
        #expect(await !batch.save())
        #expect(saving.saved.isEmpty)
    }

    @Test func showsItsSaving() async {
        await passAll()
        saving.onSave = { [batch] in #expect(batch.nextStep.isSaving) }

        #expect(await batch.save())
        #expect(saving.saved.count == 3)
    }

    @Test func countsThePhotosAsTheyArrive() async {
        await passAll()
        batch.items[0].addExtraShot(.sample)
        await check.pass()
        var labels: [String] = []
        saving.reports = [(0, 4), (2, 4)]
        saving.onProgress = { [batch] in labels.append(batch.nextStep.label) }

        _ = await batch.save()

        #expect(labels == ["Saving… 0 of 4 photos", "Saving… 2 of 4 photos"])
    }

    @Test func startsCountingBeforeThePhotosAreSent() async {
        await passAll()
        saving.onSave = { [batch] in #expect(batch.nextStep.label == "Saving… 0 of 3 photos") }

        #expect(await batch.save())
    }

    @Test func triesAgainAsTheSameBatchOfPhotos() async {
        await passAll()
        saving.error = Down()
        _ = await batch.save()
        saving.error = nil

        #expect(await batch.save())

        let (first, second) = (saving.tries[0], saving.tries[1])
        #expect(first.id == second.id)
        #expect(first.items.map(\.mainPhoto.id) == second.items.map(\.mainPhoto.id))
        #expect(first.items.map(\.mainPhoto.id) == batch.items.map(\.mainPhoto.id))
    }

    @Test func saysWhenTheDailyCapIsReached() async {
        await passAll()
        saving.error = ItemStorage.Refusal.dailyCap(100)

        #expect(await !batch.save())

        #expect(batch.nextStep.label == "Try again")
        #expect(batch.nextStep.problem == "You can log 100 items a day. Try again tomorrow.")
    }

    @Test func keepsEverythingWhenSavingFails() async {
        await passAll()
        batch.items[0].notes = "First"
        let items = batch.items.map(\.id)
        saving.error = Down()

        #expect(await !batch.save())

        #expect(batch.items.map(\.id) == items)
        #expect(batch.items[0].notes == "First")
        #expect(batch.nextStep == .saveAgain(.down))
        #expect(batch.nextStep.label == "Try again")
        #expect(batch.nextStep.problem == "Couldn't save your items.")

        saving.error = nil
        #expect(await batch.save())
        // The same items, so they're never saved twice.
        #expect(saving.saved.map(\.id) == items)
    }

    @Test(arguments: [URLError(.cancelled) as Error, CancellationError()])
    func runningOutOfTimeIsntBeingOffline(_ stopped: Error) async {
        await passAll()
        saving.error = stopped

        _ = await batch.save()

        #expect(batch.nextStep.problem == "Couldn't save your items.")
    }

    @Test func saysWhenItCantSaveOffline() async {
        await passAll()
        saving.error = URLError(.notConnectedToInternet)
        _ = await batch.save()

        #expect(batch.nextStep.problem == "You're offline. Connect and try again.")
    }

    @Test func checkingComesBeforeAFailedSave() async {
        await passAll()
        saving.error = Down()
        _ = await batch.save()

        batch.items[0].addExtraShot(.sample)
        #expect(batch.nextStep == .checking)
    }

    @Test func aRemovedItemCantComeBackOnceSaving() async {
        await passAll()
        batch.removeItem(batch.items[0])
        _ = await batch.save()

        #expect(batch.removedItem == nil)
        #expect(saving.saved.count == 2)
    }
}

/// Where items are saved.
@MainActor
final class FakeSaving {
    var error: Error?
    var onSave: () -> Void = {}
    /// Photo counts to report while saving, each followed by `onProgress`.
    var reports: [(done: Int, total: Int)] = []
    var onProgress: () -> Void = {}
    private(set) var saved: [Item] = []
    /// Each batch it was asked to save, in order.
    private(set) var tries: [BatchToSave] = []

    func save(_ batch: BatchToSave, _ items: [Item], progress: (Int, Int) -> Void) async throws {
        tries.append(batch)
        onSave()
        for (done, total) in reports {
            progress(done, total)
            onProgress()
        }
        if let error { throw error }
        saved += items
    }
}
