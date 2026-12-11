/// What the button at the bottom of the upload page does.
enum NextStep: Equatable {
    case saving
    case fix(photoCount: Int)
    case checkAgain(ServerProblem)
    case checking
    case saveAgain(ServerProblem)
    case save(itemCount: Int)

    var label: String {
        switch self {
        case .saving: "Saving"
        case .fix(1): "Fix 1 photo"
        case .fix(let count): "Fix \(count) photos"
        case .checkAgain, .saveAgain: "Try again"
        case .checking: "Checking photos…"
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
        case .saving, .fix, .checking, .save: nil
        }
    }
}
