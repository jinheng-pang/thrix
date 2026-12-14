/// What a haul's name can be: one line of up to 60 characters, not blank. Two hauls can
/// have the same name.
enum HaulName {
    static let characters = 60

    /// Keeps a name being typed to one line and the limit, cutting short what was just
    /// typed or pasted.
    static func cut(_ name: String, was old: String) -> String {
        let oneLine = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return NotesLimit.cut(oneLine, was: old, to: characters)
    }

    /// The name as it's saved, trimmed, or nil if there's nothing to save.
    static func toSave(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
