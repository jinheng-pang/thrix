import Foundation

/// How long an item's notes can be. The backend checks this too, and counts characters
/// the same way, so an emoji such as 👍🏽 is one.
enum NotesLimit {
    static let characters = 1000

    /// If the notes are now over the limit, cuts short what was just typed or pasted.
    static func cut(_ notes: String, was old: String) -> String {
        guard notes.count > characters else { return notes }
        let new = Array(notes), old = Array(old)
        let start = zip(new, old).prefix(while: ==).count
        let sameEnd = zip(new.reversed(), old.reversed()).prefix(while: ==).count
        let end = min(sameEnd, old.count - start)
        let added = new[start..<(new.count - end)]
        let room = characters - start - end
        return String(new.prefix(start) + added.prefix(max(0, room)) + new.suffix(end))
    }

    /// Shows how many characters the notes have, near the limit.
    static func count(_ notes: String) -> String? {
        guard notes.count > characters - 100 else { return nil }
        return "\(notes.count.formatted()) / \(characters.formatted())"
    }
}
