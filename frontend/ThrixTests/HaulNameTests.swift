import Testing
@testable import Thrix

/// What a new haul's name can be.
struct HaulNameTests {
    @Test func stopsAtSixtyCharactersCountingAnEmojiAsOne() {
        let long = String(repeating: "a", count: 58)
        #expect(HaulName.cut(long + "👍🏽👍🏽👍🏽", was: long) == long + "👍🏽👍🏽")
    }

    @Test func isOneLine() {
        #expect(HaulName.cut("Gift\nfrom Mum", was: "") == "Gift from Mum")
    }

    @Test func isTrimmedAndCantBeBlank() {
        #expect(HaulName.toSave("  Vinted ") == "Vinted")
        #expect(HaulName.toSave("   ") == nil)
        #expect(HaulName.toSave("") == nil)
    }
}
