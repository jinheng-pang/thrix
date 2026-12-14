import Foundation
import Testing
import UIKit
@testable import Thrix

struct ItemPageTests {
    private let main = UUID(), back = UUID(), label = UUID()

    private func item(extraPhotos: [UUID] = []) -> Item {
        Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: main, extraPhotos: extraPhotos, loggedAt: .now)
    }

    @Test func showsTheMainPhotoFirstThenExtraPhotosInOrder() {
        let photos = ItemPagePhotos(item(extraPhotos: [back, label]))

        #expect(photos.all.map(\.photoID) == [main, back, label])
        #expect(photos.all.map(\.spokenName) == ["Main photo", "Extra photo 1 of 2", "Extra photo 2 of 2"])
        #expect(photos.hasDots)
    }

    @Test func hasNoDotsWithOnePhoto() {
        let photos = ItemPagePhotos(item())

        #expect(photos.all.map(\.spokenName) == ["Main photo"])
        #expect(!photos.hasDots)
    }

    @Test func showsEachPhotoOnceItsLoaded() {
        let image = UIImage()

        let photos = ItemPagePhotos(item(extraPhotos: [back, label]), loaded: [back: image])

        #expect(photos.all.map(\.showing) == [.loading, .photo(image), .loading])
    }

    @Test func theMainPhotoStaysOnItsSmallCopyWhenTheFullSizeCantLoad() {
        let small = UIImage()

        let photos = ItemPagePhotos(
            item(extraPhotos: [back, label]), loaded: [main: small], failed: [main, back])

        #expect(photos.all.map(\.showing) == [.photo(small), .failed, .loading])
    }

    @Test func aMainPhotoWithNothingToShowSaysItCouldntLoad() {
        let photos = ItemPagePhotos(item(), failed: [main])

        #expect(photos.all.map(\.showing) == [.failed])
    }

    @Test func saysWhenTheItemWasLoggedInThePhonesOwnFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        calendar.locale = Locale(identifier: "en_AU")
        let sydney = { (day: Int, hour: Int) in
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 30))!
        }
        let now = sydney(13, 9)

        let logged = { LoggedLine.text(for: $0, now: now, calendar: calendar) }

        #expect(logged(sydney(13, 0)) == "Logged today")
        #expect(logged(sydney(12, 23)) == "Logged yesterday")
        #expect(logged(sydney(12, 0)) == "Logged yesterday")
        #expect(logged(sydney(11, 23)) == "Logged 11 Dec 2026")
        #expect(logged(sydney(6, 12)) == "Logged 6 Dec 2026")
    }

    @Test func writesTheDateTheWayThePhoneDoes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        let logged = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12))!

        let text = LoggedLine.text(for: logged, now: logged.addingTimeInterval(9 * 86400), calendar: calendar)

        #expect(text == "Logged Dec 6, 2026")
    }
}
