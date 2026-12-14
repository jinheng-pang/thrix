import Foundation

/// How long an item's notes can be. The backend checks this too, and counts characters
/// the same way, so an emoji such as 👍🏽 is one.
enum NotesLimit {
    static let characters = 1000

    /// If the notes are now over the limit, cuts short what was just typed or pasted.
    static func cut(_ notes: String, was old: String) -> String {
        cut(notes, was: old, to: characters)
    }

    /// If the text is now over `limit` characters, cuts short what was just typed or
    /// pasted. Counts the way people do, so an emoji such as 👍🏽 is one.
    static func cut(_ text: String, was old: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let new = Array(text), old = Array(old)
        let start = zip(new, old).prefix(while: ==).count
        let sameEnd = zip(new.reversed(), old.reversed()).prefix(while: ==).count
        let end = min(sameEnd, old.count - start)
        let added = new[start..<(new.count - end)]
        let room = limit - start - end
        return String(new.prefix(start) + added.prefix(max(0, room)) + new.suffix(end))
    }

    /// Shows how many characters the notes have, near the limit.
    static func count(_ notes: String) -> String? {
        guard notes.count > characters - 100 else { return nil }
        return "\(notes.count.formatted()) / \(characters.formatted())"
    }
}
