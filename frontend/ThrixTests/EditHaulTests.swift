import Foundation
import Testing
@testable import Thrix

/// Editing a haul's place, name and date, and deleting it.
@MainActor
struct EditHaulTests {
    private let store = FakeHaulStore()
    private static let date = HaulDate(year: 2026, month: 12, day: 12)
    private static let today = HaulDate(year: 2026, month: 12, day: 14)
    private let named = Haul(id: UUID(), name: "Vinted", date: date, itemCount: 3)
    private let placed = Haul(id: UUID(), place: .savers, date: date, itemCount: 1)

    private func edit(_ haul: Haul) -> HaulEdit {
        HaulEdit(haul: haul, save: store.save, delete: store.delete)
    }

    // MARK: The Save button

    @Test func startsAsTheHaulIsWithNothingToSave() {
        let edit = edit(named), atPlace = self.edit(placed)

        #expect(edit.place == nil)
        #expect(edit.name == "Vinted")
        #expect(edit.date == Self.date)
        #expect(atPlace.place == .savers)
        #expect(atPlace.name == "")
        for edit in [edit, atPlace] {
            #expect(!edit.hasChanges)
            #expect(edit.nextStep == .unchanged)
            #expect(edit.nextStep.label == "Save changes")
            #expect(!edit.nextStep.isEnabled)
        }
    }

    @Test func aNewNameDateOrPlaceIsAChangeUntilItsAsItWas() {
        let edit = edit(named)

        edit.name = "Depop"
        #expect(edit.nextStep == .save)
        #expect(edit.nextStep.isEnabled)
        edit.name = "Vinted"
        #expect(edit.nextStep == .unchanged)

        edit.date = Self.today
        #expect(edit.nextStep == .save)
        edit.date = Self.date
        #expect(edit.nextStep == .unchanged)

        edit.place = .pin
        #expect(edit.nextStep == .save)
        edit.place = nil
        #expect(edit.nextStep == .unchanged)
    }

    @Test func theSameNameAfterTrimmingIsNoChange() {
        let edit = edit(named)

        edit.name = "  Vinted "

        #expect(!edit.hasChanges)
        #expect(edit.nextStep == .unchanged)
    }

    @Test func theSamePlacePickedAgainIsNoChange() {
        let edit = edit(placed)

        edit.place = nil
        edit.place = Place(
            id: Place.savers.id, name: "SAVERS", latitude: 0, longitude: 0, area: "", source: .apple, appleId: nil)

        #expect(!edit.hasChanges)
        #expect(edit.nextStep == .unchanged)
    }

    @Test func needsAPlaceOrAName() {
        let edit = edit(named)

        edit.name = "   "

        #expect(edit.nextStep == .addWhere)
        #expect(edit.nextStep.label == "Save changes")
        #expect(!edit.nextStep.isEnabled)
        #expect(edit.hasChanges)
        // It's said under the name field, not above the button.
        #expect(edit.nextStep.problem == nil)

        edit.place = .savers
        #expect(edit.nextStep == .save)
    }

    // MARK: Taking the place off

    @Test func takingOffThePlaceOfAHaulThatHadOneLeavesNoName() {
        let edit = edit(placed)

        edit.place = nil

        #expect(edit.name == "")
        #expect(edit.nextStep == .addWhere)
    }

    @Test func theNameComesBackWhenAPickedPlaceIsTakenOff() {
        let edit = edit(named)
        edit.name = "Depop"

        edit.place = .savers
        edit.place = nil

        #expect(edit.name == "Depop")
    }

    // MARK: Saving

    @Test func savesTheTrimmedNameAndTheDate() async {
        let edit = edit(named)
        edit.name = " Depop  "
        edit.date = Self.today

        #expect(await edit.save() == .saved)

        #expect(store.saved == [HaulDetails(origin: .named("Depop"), date: Self.today)])
    }

    @Test func savesThePlaceAndIgnoresTheName() async {
        let edit = edit(named)
        edit.name = "Depop"
        edit.place = .savers

        #expect(await edit.save() == .saved)

        #expect(store.saved == [HaulDetails(origin: .place(.savers), date: Self.date)])
    }

    @Test func savesNothingWithNoChangesOrNowhereItsFrom() async {
        let edit = edit(named)
        #expect(await edit.save() == .failed)
        edit.name = ""
        #expect(await edit.save() == .failed)

        #expect(store.saved.isEmpty)
    }

    @Test func isLockedWhileSaving() async {
        let edit = edit(named)
        edit.name = "Depop"
        store.holdsAnswers = true

        let saving = Task { await edit.save() }
        await store.waitForCall()
        #expect(edit.nextStep == .saving)
        #expect(!edit.nextStep.isEnabled)

        store.answer(with: .success(.saved))
        #expect(await saving.value == .saved)
    }

    @Test func aFailedSaveKeepsTheEditToTryAgain() async {
        let edit = edit(named)
        edit.name = "Depop"
        store.failure = URLError(.notConnectedToInternet)

        #expect(await edit.save() == .failed)
        #expect(edit.nextStep == .saveAgain(.offline))
        #expect(edit.nextStep.label == "Try again")
        #expect(edit.nextStep.isEnabled)
        #expect(edit.nextStep.problem == "You're offline. Connect and try again.")
        #expect(edit.name == "Depop")

        store.failure = ItemStorage.Refusal.status(502)
        #expect(await edit.save() == .failed)
        #expect(edit.nextStep.problem == "Couldn't save your changes.")

        // The rows above it in the table still win.
        edit.name = ""
        #expect(edit.nextStep == .addWhere)
        edit.name = "Vinted"
        #expect(edit.nextStep == .unchanged)

        edit.name = "Depop"
        store.failure = nil
        #expect(await edit.save() == .saved)
    }

    @Test func saysWhenTheHaulWasDeletedOnAnotherPhone() async {
        let edit = edit(named)
        edit.name = "Depop"
        store.result = .deleted

        #expect(await edit.save() == .deleted)
    }

    // MARK: Deleting

    @Test func theSheetSaysWhichHaulAndHowManyItems() {
        #expect(named.deleteCaption(today: Self.today) == "Vinted · Sat 12 Dec")
        #expect(named.deleteQuestion == "Delete this haul and its 3 items?")
        #expect(placed.deleteCaption(today: Self.date) == "Savers Brunswick · Today")
        #expect(placed.deleteQuestion == "Delete this haul and its 1 item?")
    }

    @Test func deletesTheHaulWithAnyUnsavedChanges() async {
        let edit = edit(named)
        edit.name = "Unsaved, and goes with it"
        #expect(edit.deletion.label == "Delete haul")

        #expect(await edit.deletion.delete())

        #expect(store.deletes == 1)
        #expect(store.saved.isEmpty)
    }

    @Test func aFailedDeleteSaysSoAndCanBeTriedAgain() async {
        let edit = edit(named)
        store.failure = URLError(.notConnectedToInternet)

        #expect(await edit.deletion.delete() == false)
        #expect(edit.deletion.label == "Try again")
        #expect(edit.deletion.problem == "You're offline. Connect and try again.")

        store.failure = ItemStorage.Refusal.status(502)
        #expect(await edit.deletion.delete() == false)
        #expect(edit.deletion.problem == "Couldn't delete this haul.")

        store.failure = nil
        #expect(await edit.deletion.delete())
    }
}

/// Where hauls' edits are saved and hauls deleted.
@MainActor
private final class FakeHaulStore {
    private(set) var saved: [HaulDetails] = []
    private(set) var deletes = 0
    var result = ItemCollection.Edited.saved
    var failure: Error?
    /// Saves wait until `answer(with:)`.
    var holdsAnswers = false
    private var held: CheckedContinuation<ItemCollection.Edited, Error>?

    func save(_ details: HaulDetails) async throws -> ItemCollection.Edited {
        if holdsAnswers { return try await withCheckedThrowingContinuation { held = $0 } }
        if let failure { throw failure }
        saved.append(details)
        return result
    }

    func delete() async throws {
        if let failure { throw failure }
        deletes += 1
    }

    func waitForCall() async {
        for _ in 0..<1000 where held == nil { await Task.yield() }
    }

    func answer(with result: Result<ItemCollection.Edited, Error>) {
        held?.resume(with: result)
        held = nil
    }
}
