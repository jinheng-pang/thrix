import Foundation

/// What's wrong with a photo that failed the photo check.
enum PhotoProblem: CaseIterable {
    case severalGarments, noGarment, folded, cutOff, blurry, dark

    var message: String {
        switch self {
        case .severalGarments: "This photo shows more than one item"
        case .noGarment: "We can't see an item in this photo"
        case .folded: "This item is folded. Lay it flat or hang it up"
        case .cutOff: "Part of this item is cut off"
        case .blurry: "This photo is too blurry"
        case .dark: "This photo is too dark"
        }
    }
}

/// Why something that needs our server didn't happen.
enum ServerProblem {
    case offline, down

    init(_ error: Error) {
        self = error is URLError ? .offline : .down
    }
}

extension LoadedPhoto {
    /// Stands in until the real photo check is built. Outside development builds it never
    /// passes, so nothing unchecked gets saved.
    @MainActor
    static func check(
        _ photo: LoadedPhoto, for problems: [PhotoProblem]
    ) async throws -> PhotoProblem? {
        #if DEBUG
        try await StandIns.shared.checkPhoto(for: problems)
        #else
        throw NotBuiltYet()
        #endif
    }
}
