import Observation

/// Deleting an item or a haul for good, from the sheet that asks first.
@MainActor @Observable
final class Deletion {
    /// What's being deleted.
    enum Thing: String {
        case item, haul

        /// Such as "Item deleted".
        var deletedMessage: String { "\(rawValue.capitalized) deleted" }
    }

    /// Where it has got to.
    enum Step: Equatable {
        case ready, deleting
        case failed(SaveFailure)
    }

    let thing: Thing
    private(set) var step = Step.ready
    private let run: @MainActor () async throws -> Void

    init(of thing: Thing, run: @escaping @MainActor () async throws -> Void) {
        self.thing = thing
        self.run = run
    }

    /// What its button says.
    var label: String {
        switch step {
        case .ready: "Delete \(thing.rawValue)"
        case .deleting: "Deleting…"
        case .failed: "Try again"
        }
    }

    /// The line above the buttons.
    var problem: String? {
        switch step {
        case .failed(.offline): "You're offline. Connect and try again."
        case .failed: "Couldn't delete this \(thing.rawValue)."
        case .ready, .deleting: nil
        }
    }

    /// Deletes it, with any unsaved changes. Says whether it worked.
    func delete() async -> Bool {
        guard step != .deleting else { return false }
        step = .deleting
        do {
            try await run()
            step = .ready
            return true
        } catch {
            step = .failed(SaveFailure(error))
            return false
        }
    }

    /// Once the sheet closes, so it starts afresh next time.
    func forgetProblem() {
        if case .failed = step { step = .ready }
    }
}
