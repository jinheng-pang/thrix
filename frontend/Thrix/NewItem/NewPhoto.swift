import Observation
import PhotosUI
import SwiftUI

/// A photo being logged, as a main photo or an extra one.
@MainActor @Observable
final class NewPhoto: Identifiable {
    enum Kind {
        case main, extra

        /// What the photo check looks for. A close-up of a label is meant to look cut off.
        fileprivate var problems: [PhotoProblem] {
            switch self {
            case .main: PhotoProblem.allCases
            case .extra: [.blurry, .dark]
            }
        }
    }

    enum State: Equatable {
        case loading
        case ready(LoadedPhoto)
        case failed
    }

    enum Check: Equatable {
        case notStarted, checking, passed
        case failed(PhotoProblem)
        /// It couldn't be checked, which isn't the photo's fault.
        case unavailable(ServerProblem)
    }

    let id = UUID()
    /// Its place in the photo library. Nothing for a camera shot, which isn't in there.
    let pick: PhotosPickerItem?
    private(set) var state: State
    private(set) var check = Check.notStarted

    private let kind: Kind
    private let steps: PhotoSteps

    /// Starts loading a photo from the library.
    init(_ kind: Kind, pick: PhotosPickerItem, steps: PhotoSteps) {
        self.kind = kind
        self.pick = pick
        self.steps = steps
        state = .loading
        load(pick)
    }

    /// A photo that's ready. It's a camera shot unless it has a `pick`.
    init(_ kind: Kind, loaded: LoadedPhoto, pick: PhotosPickerItem? = nil, steps: PhotoSteps) {
        self.kind = kind
        self.pick = pick
        self.steps = steps
        state = .loading
        finishLoading(loaded)
    }

    var isShot: Bool { pick == nil }

    /// The photo itself, once it's ready.
    var loaded: LoadedPhoto? {
        if case .ready(let photo) = state { photo } else { nil }
    }

    /// Whether these picks include it. Camera shots are never picked, so they always stay.
    func isKept(in picks: [PhotosPickerItem]) -> Bool {
        pick.map(picks.containsPhoto) ?? true
    }

    /// Whether they need to do something about it.
    var hasProblem: Bool {
        if case .failed = check { return true }
        return state == .failed
    }

    /// Whether it still has to load or be checked.
    var isPending: Bool {
        state == .loading || check == .notStarted || check == .checking
    }

    /// Set if the photo check couldn't be done.
    var checkProblem: ServerProblem? {
        if case .unavailable(let problem) = check { problem } else { nil }
    }

    func loadAgain() {
        guard state == .failed, let pick else { return }
        state = .loading
        load(pick)
    }

    /// Checks the photo, unless that's been done already.
    func startCheck() {
        if check == .notStarted { runCheck() }
    }

    /// Checks the photo if it couldn't be checked before.
    func checkAgain() {
        if checkProblem != nil { runCheck() }
    }

    private func load(_ pick: PhotosPickerItem) {
        Task {
            if let loaded = try? await steps.load(pick) {
                finishLoading(loaded)
            } else {
                state = .failed
            }
        }
    }

    private func finishLoading(_ loaded: LoadedPhoto) {
        switch kind {
        case .main:
            state = .ready(loaded)
        case .extra:
            state = .ready(loaded.withSmallPreview())
            startCheck()
        }
    }

    private func runCheck() {
        guard let photo = loaded else { return }
        check = .checking
        Task {
            do {
                check = try await steps.check(photo, kind.problems).map { .failed($0) } ?? .passed
            } catch {
                check = .unavailable(ServerProblem(error))
            }
        }
    }
}

/// How a batch gets its photos and has them checked.
struct PhotoSteps {
    let load: (PhotosPickerItem) async throws -> LoadedPhoto
    /// Returns the first of these problems that the photo has, if any. Throws if it can't be checked.
    let check: (LoadedPhoto, _ problems: [PhotoProblem]) async throws -> PhotoProblem?
}

extension PhotosPickerItem {
    /// Two of Apple's pickers may describe the same photo differently.
    func isSamePhoto(as other: PhotosPickerItem) -> Bool {
        guard let itemIdentifier, let others = other.itemIdentifier else { return self == other }
        return itemIdentifier == others
    }
}

extension [PhotosPickerItem] {
    func containsPhoto(_ pick: PhotosPickerItem) -> Bool {
        contains { $0.isSamePhoto(as: pick) }
    }
}
