import Observation

/// An edit of where a haul is from and its date. It's a draft: nothing is stored until it's
/// saved, and then all of it is saved, or none.
@MainActor @Observable
final class HaulEdit {
    /// The haul as it was when the edit started.
    let haul: Haul
    /// The place picked. The haul takes its name, and anything typed is ignored.
    var place: Place?
    /// Kept while a place is picked, so it comes back if the place is taken off. Empty for
    /// a haul that had a place.
    var name: String
    var date: HaulDate
    let deletion: Deletion

    private var isSaving = false
    private var saveProblem: SaveFailure?
    private let saveEdit: @MainActor (HaulDetails) async throws -> ItemCollection.Edited

    init(
        haul: Haul,
        save: @escaping @MainActor (HaulDetails) async throws -> ItemCollection.Edited,
        delete: @escaping @MainActor () async throws -> Void
    ) {
        self.haul = haul
        place = haul.place
        name = haul.place == nil ? haul.name : ""
        date = haul.date
        saveEdit = save
        deletion = Deletion(of: .haul, run: delete)
    }

    /// Where the haul is from: the place if one's picked, else the name typed, else nothing.
    private var origin: Haul.Origin? { Haul.Origin(place: place, name: name) }

    /// Whether anything is different from the haul as it's saved.
    var hasChanges: Bool { date != haul.date || !isFromSameOrigin }

    /// The same place picked again counts, whatever its details are now.
    private var isFromSameOrigin: Bool {
        if let place { return place.id == haul.place?.id }
        return origin == haul.origin
    }

    // MARK: Saving

    /// What the button at the bottom does. The first that applies wins.
    var nextStep: HaulEditStep {
        if !hasChanges { return .unchanged }
        if origin == nil { return .addWhere }
        if isSaving { return .saving }
        if let saveProblem { return .saveAgain(saveProblem) }
        return .save
    }

    /// Saves all the changes, or none.
    func save() async -> EditSaved {
        guard nextStep.isEnabled, let origin else { return .failed }
        isSaving = true
        do {
            // Stays locked after this, as the page is about to close.
            switch try await saveEdit(HaulDetails(origin: origin, date: date)) {
            case .saved: return .saved
            case .deleted: return .deleted
            }
        } catch {
            saveProblem = SaveFailure(error)
            isSaving = false
            return .failed
        }
    }
}

/// What the button at the bottom of Edit haul does.
enum HaulEditStep: Equatable {
    case unchanged
    /// It has no place and no name.
    case addWhere
    case saving
    case saveAgain(SaveFailure)
    case save

    var isEnabled: Bool {
        switch self {
        case .unchanged, .addWhere, .saving: false
        case .saveAgain, .save: true
        }
    }

    var label: String {
        switch self {
        case .unchanged, .addWhere, .save: "Save changes"
        case .saving: "Saving…"
        case .saveAgain: "Try again"
        }
    }

    /// The line above the button.
    var problem: String? {
        switch self {
        case .saveAgain(.offline): "You're offline. Connect and try again."
        case .saveAgain: "Couldn't save your changes."
        case .unchanged, .addWhere, .saving, .save: nil
        }
    }
}

extension Haul {
    /// Which haul the delete sheet is about, such as "Savers Brunswick · Sat 12 Dec".
    func deleteCaption(today: HaulDate) -> String { "\(name) · \(date.label(today: today))" }

    /// Such as "Delete this haul and its 4 items?"
    var deleteQuestion: String { "Delete this haul and its \(counted(itemCount, "item"))?" }
}
