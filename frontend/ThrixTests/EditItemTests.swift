import Foundation
import PhotosUI
import SwiftUI
import Testing
@testable import Thrix

/// Editing an item's extra photos, notes and haul, and deleting it.
@MainActor
struct EditItemTests {
    private let library = FakeLibrary()
    private let check = FakePhotoCheck()
    private let back = UUID(), cuff = UUID()
    private let item: Item
    private let edit: ItemEdit
    /// What saving was asked to save, in order.
    private let store = FakeEditStore()

    init() {
        item = Item(
            id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), extraPhotos: [back, cuff], notes: "Wool",
            loggedAt: .now)
        edit = ItemEdit(
            item: item, findHaul: { [store] in store.hauls[$0] }, loadPick: library.load,
            checkPhoto: check.check,
            save: store.save, delete: store.delete)
    }

    /// Adds a photo from the library and lets it load.
    private func add(_ pick: PhotosPickerItem) async {
        edit.extraPicks += [pick]
        await library.finishLoading(pick)
    }

    // MARK: What can change

    @Test func startsAsTheItemIsWithNothingToSave() {
        #expect(edit.extraPhotos.map(\.id) == [back, cuff])
        #expect(edit.notes == "Wool")
        #expect(!edit.hasChanges)
        #expect(edit.nextStep == .unchanged)
        #expect(edit.nextStep.label == "Save changes")
        #expect(!edit.nextStep.isEnabled)
    }

    @Test func changingTheNotesIsAChangeUntilTheyreAsTheyWere() {
        edit.notes = "Wool, $8"
        #expect(edit.hasChanges)
        #expect(edit.nextStep == .save)
        #expect(edit.nextStep.isEnabled)

        edit.notes = "Wool"
        #expect(!edit.hasChanges)
    }

    @Test func removingAnExtraPhotoIsAChange() {
        edit.removeExtraPhoto(back)

        #expect(edit.extraPhotos.map(\.id) == [cuff])
        #expect(edit.hasChanges)
    }

    @Test func holdsFiveExtraPhotosAtMost() async {
        #expect(edit.mostExtraPicks == 3)
        edit.addExtraShot(.sample)
        await add(.hat)
        #expect(!edit.isFull)
        edit.extraPicks += [.scarf, .shoes]

        #expect(edit.isFull)
        #expect(edit.extraPhotos.count == 5)
    }

    // MARK: New photos are checked

    @Test func newPhotosAreCheckedForBlurAndDarkOnly() async {
        await add(.hat)

        #expect(edit.nextStep == .checking)
        #expect(edit.nextStep.label == "Checking photos…")
        #expect(!edit.nextStep.isEnabled)
        #expect(check.lookedFor == [[.blurry, .dark]])

        await check.pass()
        #expect(edit.nextStep == .save)
    }

    @Test func aPhotoThatFailsTheCheckMustBeFixed() async {
        await add(.hat)
        await check.fail(.blurry)

        #expect(edit.nextStep == .fix(photoCount: 1))
        #expect(edit.nextStep.label == "Fix 1 photo")
        #expect(edit.firstPhotoWithProblem != nil)

        edit.removeExtraPhoto(edit.extraPhotos[2].id)
        #expect(edit.nextStep == .unchanged)
    }

    @Test func aPhotoThatCouldntLoadMustBeFixedToo() async {
        edit.extraPicks += [.hat]
        await library.failLoading(.hat)

        #expect(edit.nextStep == .fix(photoCount: 1))
    }

    @Test func photosThatCouldntBeCheckedAreCheckedAgain() async {
        await add(.hat)
        await check.breakDown(URLError(.notConnectedToInternet))

        #expect(edit.nextStep == .checkAgain(.offline))
        #expect(edit.nextStep.label == "Try again")
        #expect(edit.nextStep.problem == "You're offline. Connect and try again.")

        edit.checkAgain()
        #expect(edit.nextStep == .checking)
        await check.breakDown(CocoaError(.featureUnsupported))
        #expect(edit.nextStep.problem == "Couldn't check your photos.")
    }

    // MARK: Saving

    @Test func savesTheExtraPhotosInOrderAndTheNotes() async {
        edit.removeExtraPhoto(back)
        edit.addExtraShot(.sample)
        await check.pass()
        edit.notes = "Wool, $8"

        #expect(await edit.save() == .saved)

        let saved = store.saved.first
        #expect(saved?.notes == "Wool, $8")
        #expect(saved?.extraPhotos.map(\.id) == [cuff, edit.extraPhotos[1].id])
        #expect(saved?.newPhotos.map(\.id) == [edit.extraPhotos[1].id])
    }

    @Test func isLockedWhileSaving() async {
        edit.notes = "Wool, $8"
        store.holdsAnswers = true

        let saving = Task { await edit.save() }
        await store.waitForCall()
        #expect(edit.nextStep == .saving)
        #expect(!edit.nextStep.isEnabled)

        store.answer(with: .success(.saved))
        #expect(await saving.value == .saved)
    }

    @Test func aFailedSaveKeepsTheEditToTryAgain() async {
        edit.notes = "Wool, $8"
        store.failure = URLError(.notConnectedToInternet)

        #expect(await edit.save() == .failed)

        #expect(edit.nextStep == .saveAgain(.offline))
        #expect(edit.nextStep.label == "Try again")
        #expect(edit.nextStep.problem == "You're offline. Connect and try again.")
        #expect(edit.notes == "Wool, $8")

        store.failure = ItemStorage.Refusal.status(502)
        #expect(await edit.save() == .failed)
        #expect(edit.nextStep.problem == "Couldn't save your changes.")

        store.failure = nil
        #expect(await edit.save() == .saved)
    }

    @Test func nothingIsSavedWhileAPhotoIsBeingChecked() async {
        await add(.hat)

        #expect(await edit.save() == .failed)
        #expect(store.saved.isEmpty)
    }

    @Test func saysWhenTheItemWasDeletedOnAnotherPhone() async {
        edit.notes = "Wool, $8"
        store.result = .deleted

        #expect(await edit.save() == .deleted)
    }

    // MARK: Its haul

    private let today = HaulDate(year: 2026, month: 12, day: 14)
    /// The haul the item is in, with another item too.
    private var market: Haul {
        Haul(id: item.haul, place: .savers, date: HaulDate(year: 2026, month: 12, day: 13), itemCount: 2)
    }
    private let vinted = Haul(
        id: UUID(), name: "Vinted", date: HaulDate(year: 2026, month: 12, day: 10), itemCount: 1)

    /// What it says under the haul when the collection has the item's own haul like this.
    private func note(from own: Haul?) -> HaulNote? {
        store.hauls[item.haul] = own
        return edit.haulNote(today: today)
    }

    @Test func showsTheHaulItWouldBeInAsTheCollectionHasItNow() {
        #expect(edit.shownHaul == nil)
        store.hauls[item.haul] = market
        #expect(edit.shownHaul == .saved(market))

        // Its count is as saved, without the move.
        store.hauls[vinted.id] = vinted.with(itemCount: 4)
        edit.choose(vinted)
        #expect(edit.shownHaul == .saved(vinted.with(itemCount: 4)))

        edit.makeHaul(.named("Depop"), on: today)
        #expect(edit.shownHaul == edit.move)
    }

    @Test func whatItSaysAboutTheHaulStaysPutOnceItsSaved() async {
        store.hauls = [item.haul: market, vinted.id: vinted]
        edit.choose(vinted)

        #expect(await edit.save() == .saved)
        // The collection has moved it by now, while the page is still closing.
        store.hauls = [item.haul: market.with(itemCount: 1), vinted.id: vinted.with(itemCount: 2)]

        #expect(edit.haulNote(today: today) == .movingFrom("Savers Brunswick · Yesterday"))
        #expect(edit.shownHaul == .saved(vinted))
    }

    @Test func pickingItsOwnHaulAfterAFailedMoveAsksForItBack() async {
        // The move may have been saved, with only its answer lost.
        store.hauls[item.haul] = market
        edit.choose(vinted)
        store.failure = URLError(.networkConnectionLost)
        #expect(await edit.save() == .failed)
        store.failure = nil

        edit.choose(market)
        #expect(!edit.hasChanges)
        edit.notes = "Wool, $8"
        #expect(await edit.save() == .saved)

        #expect(store.saved.first?.haul == .saved(market))
    }

    @Test func staysInItsHaulWithNothingToSay() async {
        #expect(edit.chosenHaul == item.haul)
        #expect(edit.move == nil)
        #expect(note(from: market) == nil)

        edit.notes = "Wool, $8"
        #expect(await edit.save() == .saved)
        #expect(store.saved.first?.haul == nil)
    }

    @Test func pickingAnotherHaulMovesItOnceSaved() async {
        edit.choose(vinted)

        // Ticked in the sheet.
        #expect(edit.chosenHaul == vinted.id)
        #expect(edit.hasChanges)
        #expect(edit.nextStep == .save)
        #expect(note(from: market) == .movingFrom("Savers Brunswick · Yesterday"))
        #expect(HaulNote.movingFrom("Savers Brunswick · Yesterday").text == "Moving from Savers Brunswick · Yesterday")
        #expect(store.saved.isEmpty)

        #expect(await edit.save() == .saved)
        #expect(store.saved.first?.haul == .saved(vinted))
        #expect(store.saved.first?.notes == "Wool")
        #expect(store.saved.first?.extraPhotos.map(\.id) == [back, cuff])
    }

    @Test func pickingItsOwnHaulAgainUndoesTheMove() {
        edit.choose(vinted)
        edit.choose(market)

        #expect(edit.chosenHaul == item.haul)
        #expect(note(from: market) == nil)
        #expect(!edit.hasChanges)
        #expect(edit.nextStep == .unchanged)

        edit.choose(vinted)
        edit.notes = "Wool, $8"
        edit.choose(market)
        #expect(edit.nextStep == .save)
    }

    @Test func movingTheLastItemOutWarnsThatItsHaulGoes() {
        edit.choose(vinted)

        let note = note(from: market.with(itemCount: 1))

        #expect(note == .removes("Savers Brunswick"))
        #expect(note?.text == "Savers Brunswick has no other items, so it will be removed when you save.")
    }

    @Test func aNewHaulIsMadeWithTheSaveAndDroppedIfAnotherIsPicked() async throws {
        edit.makeHaul(.named(" Gift from Mum "), on: today)

        let new = try #require(edit.newHaul)
        #expect(new.name == "Gift from Mum")
        #expect(new.date == today)
        #expect(edit.chosenHaul == new.id)
        #expect(edit.move?.summary(today: today) == "Today · New")
        // Picking it again in the sheet keeps it.
        edit.choose(new)
        #expect(edit.newHaul == new)

        edit.choose(vinted)
        #expect(edit.newHaul == nil)

        edit.makeHaul(.place(.pin), on: today)
        #expect(edit.newHaul?.id != new.id)
        #expect(await edit.save() == .saved)
        #expect(store.saved.first?.haul?.isNew == true)
        #expect(store.saved.first?.haul?.haul.place == .pin)
    }

    @Test func withItsHaulMissingFromThePhonePickingOneStillMovesIt() {
        #expect(note(from: nil) == nil)

        edit.choose(vinted)

        #expect(note(from: nil) == nil)
        #expect(edit.nextStep == .save)
    }

    @Test func aHaulRemovedMeanwhileGoesBackToItsOwnAndKeepsTheRest() async {
        edit.notes = "Wool, $8"
        edit.choose(vinted)
        store.failure = ItemStorage.Refusal.haulRemoved

        #expect(await edit.save() == .failed)

        #expect(edit.chosenHaul == item.haul)
        #expect(note(from: market) == .removed)
        #expect(HaulNote.removed.text == "This haul was removed. Choose another one.")
        #expect(edit.notes == "Wool, $8")
        #expect(edit.nextStep == .save)

        store.failure = nil
        edit.choose(Haul(id: UUID(), name: "Depop", date: today, itemCount: 3))
        #expect(note(from: market) == .movingFrom("Savers Brunswick · Yesterday"))
    }

    @Test func aHaulRemovedMeanwhileWithNoOtherChangesLeavesNothingToSave() async {
        edit.choose(vinted)
        store.failure = ItemStorage.Refusal.haulRemoved

        #expect(await edit.save() == .failed)

        #expect(edit.nextStep == .unchanged)
        #expect(note(from: market) == .removed)
        // Picking its own haul settles it too.
        edit.choose(market)
        #expect(note(from: market) == nil)
    }

    @Test func aMoveThatFailsOfflineIsKeptToTryAgain() async {
        edit.choose(vinted)
        store.failure = URLError(.notConnectedToInternet)

        #expect(await edit.save() == .failed)

        #expect(edit.nextStep.problem == "You're offline. Connect and try again.")
        #expect(edit.chosenHaul == vinted.id)
    }

    // MARK: Deleting

    @Test func deletesTheItem() async {
        edit.notes = "Unsaved, and goes with it"

        #expect(await edit.deletion.delete())

        #expect(store.deletes == 1)
        #expect(store.saved.isEmpty)
    }

    @Test func aFailedDeleteSaysSoAndCanBeTriedAgain() async {
        store.failure = URLError(.notConnectedToInternet)

        #expect(await edit.deletion.delete() == false)
        #expect(edit.deletion.step == .failed(.offline))
        #expect(edit.deletion.label == "Try again")
        #expect(edit.deletion.problem == "You're offline. Connect and try again.")

        store.failure = ItemStorage.Refusal.status(502)
        #expect(await edit.deletion.delete() == false)
        #expect(edit.deletion.problem == "Couldn't delete this item.")

        store.failure = nil
        #expect(await edit.deletion.delete())
    }

    @Test func aFailedDeleteIsForgottenOnceTheSheetCloses() async {
        store.failure = URLError(.notConnectedToInternet)
        _ = await edit.deletion.delete()

        edit.deletion.forgetProblem()

        #expect(edit.deletion.step == .ready)
        #expect(edit.deletion.problem == nil)
    }

    @Test func isBusyWhileDeleting() async {
        store.holdsAnswers = true
        #expect(edit.deletion.step == .ready)
        #expect(edit.deletion.label == "Delete item")

        let deleting = Task { await edit.deletion.delete() }
        await store.waitForCall()
        #expect(edit.deletion.step == .deleting)

        store.answer(with: .success(.saved))
        #expect(await deleting.value)
    }
}

/// Where edits are saved and items deleted.
@MainActor
private final class FakeEditStore {
    private(set) var saved: [EditToSave] = []
    private(set) var deletes = 0
    /// The collection's hauls, by ID.
    var hauls: [UUID: Haul] = [:]
    var result = ItemCollection.Edited.saved
    var failure: Error?
    /// Saves and deletes wait until `answer(with:)`; a delete takes any success.
    var holdsAnswers = false
    private var held: CheckedContinuation<ItemCollection.Edited, Error>?

    func save(_ edit: EditToSave) async throws -> ItemCollection.Edited {
        let result = try await answer()
        saved.append(edit)
        return result
    }

    func delete() async throws {
        _ = try await answer()
        deletes += 1
    }

    private func answer() async throws -> ItemCollection.Edited {
        if holdsAnswers { return try await withCheckedThrowingContinuation { held = $0 } }
        if let failure { throw failure }
        return result
    }

    func waitForCall() async {
        for _ in 0..<1000 where held == nil { await Task.yield() }
    }

    func answer(with result: Result<ItemCollection.Edited, Error>) {
        held?.resume(with: result)
        held = nil
    }
}
