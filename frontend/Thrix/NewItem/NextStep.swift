import Foundation

/// What the button at the bottom of the upload page does.
enum NextStep: Equatable {
    case saving(photosDone: Int, of: Int)
    case fix(photoCount: Int)
    case checkAgain(ServerProblem)
    case checking
    /// No haul is chosen yet, or the one chosen was removed when it was saved.
    case chooseHaul(removed: Bool)
    case saveAgain(SaveFailure)
    case save(itemCount: Int)

    var isSaving: Bool {
        if case .saving = self { true } else { false }
    }

    var label: String {
        switch self {
        case .saving(let done, let total): "Saving… \(done) of \(total) photos"
        case .fix(1): "Fix 1 photo"
        case .fix(let count): "Fix \(count) photos"
        case .checkAgain, .saveAgain: "Try again"
        case .checking: "Checking photos…"
        case .chooseHaul: "Choose a haul"
        case .save(1): "Save 1 item"
        case .save(let count): "Save \(count) items"
        }
    }

    /// The line above the button.
    var problem: String? {
        switch self {
        case .checkAgain(.offline), .saveAgain(.offline): "You're offline. Connect and try again."
        case .checkAgain(.down): "Couldn't check your photos."
        case .saveAgain(.down): "Couldn't save your items."
        case .saveAgain(.dailyCap(let cap)): "You can log \(cap) items a day. Try again tomorrow."
        case .chooseHaul(removed: true): "This haul was removed. Choose another one."
        case .saving, .fix, .checking, .save, .chooseHaul(removed: false): nil
        }
    }
}

/// Why a batch or an edit wasn't saved, or an item wasn't deleted.
enum SaveFailure: Equatable {
    case offline, down
    /// It would have gone over the most items an account can log in a day. Only a batch
    /// can.
    case dailyCap(Int)

    init(_ error: Error) {
        switch error {
        case ItemStorage.Refusal.dailyCap(let cap): self = .dailyCap(cap)
        // Stopped because iOS gave no more time after they left the app.
        case let error as URLError where error.code == .cancelled: self = .down
        case is URLError: self = .offline
        default: self = .down
        }
    }
}
