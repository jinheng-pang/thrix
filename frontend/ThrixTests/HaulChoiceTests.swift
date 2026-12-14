import Foundation
import Testing
@testable import Thrix

/// Choosing the haul a batch goes into, on the upload page.
@MainActor
struct HaulChoiceTests {
    private let check = FakePhotoCheck()
    private let saving = FakeSaving()
    private let batch: Batch
    private let market = Haul(
        id: UUID(), name: "Camberwell Sunday Market", date: HaulDate(year: 2026, month: 12, day: 14),
        itemCount: 2)
    private let vinted = Haul(
        id: UUID(), name: "Vinted", date: HaulDate(year: 2026, month: 12, day: 10), itemCount: 1)

    init() {
        batch = Batch(loadPick: FakeLibrary().load, checkPhoto: check.check, saveItems: saving.save)
        for _ in 0..<2 { batch.addShot(.sample) }
        batch.checkPhotos()
    }

    private func passAll() async {
        for _ in 0..<2 { await check.pass() }
    }

    @Test func savingWaitsForAHaulOnceThePhotosAreFine() async {
        await passAll()

        #expect(batch.nextStep == .chooseHaul(removed: false))
        #expect(batch.nextStep.label == "Choose a haul")
        #expect(batch.nextStep.problem == nil)
        #expect(await !batch.save())

        batch.choose(market)
        #expect(batch.nextStep == .save(itemCount: 2))
    }

    @Test func addBuysStartsOnItsHaulWhichCanStillBeChanged() {
        let batch = Batch(
            loadPick: FakeLibrary().load, checkPhoto: check.check, saveItems: saving.save,
            startingOn: vinted)
        #expect(batch.haul == .saved(vinted))

        // The upload page's usual start, today's latest haul, doesn't replace it.
        batch.start(on: market)
        #expect(batch.haul == .saved(vinted))

        batch.choose(market)
        #expect(batch.haul == .saved(market))
    }

    @Test func photoProblemsComeFirst() async {
        #expect(batch.nextStep == .checking)
        await check.pass()
        await check.fail(.folded)
        #expect(batch.nextStep == .fix(photoCount: 1))
    }

    @Test func startsOnTheHaulItsGivenOnlyTheFirstTime() {
        batch.start(on: market)
        #expect(batch.haul == ChosenHaul(haul: market, isNew: false))

        // Back to the picker and on again keeps what they chose.
        batch.choose(vinted)
        batch.start(on: market)
        #expect(batch.haul?.haul == vinted)
    }

    @Test func startsWithNoHaulIfNoneIsGiven() {
        batch.start(on: nil)
        #expect(batch.haul == nil)
    }

    @Test func aNewHaulIsChosenUntilAnotherIs() throws {
        let today = HaulDate(year: 2026, month: 12, day: 14)
        batch.makeHaul(.named("  Gift from Mum "), on: today)

        let new = try #require(batch.newHaul)
        #expect(new.name == "Gift from Mum")
        #expect(new.date == today)
        #expect(new.itemCount == 0)
        #expect(batch.haul == ChosenHaul(haul: new, isNew: true))

        batch.makeHaul(.named("Vinted"), on: today)
        #expect(batch.newHaul?.name == "Vinted")
        #expect(batch.newHaul?.id != new.id)

        batch.choose(market)
        #expect(batch.newHaul == nil)
        #expect(batch.haul?.isNew == false)
    }

    @Test func aNewHaulAtAPlaceTakesItsName() throws {
        let today = HaulDate(year: 2026, month: 12, day: 14)

        batch.makeHaul(.place(.savers), on: today)

        let new = try #require(batch.newHaul)
        #expect(new.place == .savers)
        #expect(new.name == "Savers Brunswick")
        #expect(new.date == today)
        #expect(batch.haul == ChosenHaul(haul: new, isNew: true))
    }

    @Test func savesIntoTheChosenHaul() async {
        await passAll()
        batch.makeHaul(.named("Vinted"), on: HaulDate(year: 2026, month: 12, day: 14))

        #expect(await batch.save())

        #expect(saving.tries.map(\.haul) == [batch.haul])
        #expect(saving.tries.first?.haul.isNew == true)
    }

    @Test func aRemovedHaulMustBeChosenAgain() async {
        await passAll()
        batch.choose(market)
        saving.error = ItemStorage.Refusal.haulRemoved

        #expect(await !batch.save())

        #expect(batch.haul == nil)
        #expect(batch.nextStep == .chooseHaul(removed: true))
        #expect(batch.nextStep.problem == "This haul was removed. Choose another one.")

        saving.error = nil
        batch.choose(vinted)
        #expect(batch.nextStep == .save(itemCount: 2))
        #expect(await batch.save())
        #expect(saving.tries.last?.haul.haul == vinted)
    }
}
