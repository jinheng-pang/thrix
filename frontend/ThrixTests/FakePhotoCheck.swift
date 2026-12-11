import Testing
@testable import Thrix

/// The photo check. Checks end when the test says so.
@MainActor
final class FakePhotoCheck {
    /// What each check so far was asked to look for.
    private(set) var lookedFor: [[PhotoProblem]] = []
    var count: Int { lookedFor.count }

    private var ended = 0
    private var checking: [CheckedContinuation<PhotoProblem?, Error>] = []

    func check(
        _ photo: LoadedPhoto, for problems: [PhotoProblem]
    ) async throws -> PhotoProblem? {
        lookedFor.append(problems)
        defer { ended += 1 }
        return try await withCheckedThrowingContinuation { checking.append($0) }
    }

    /// Ends the oldest check.
    func pass() async { await end(with: .success(nil)) }
    func fail(_ problem: PhotoProblem) async { await end(with: .success(problem)) }
    func breakDown(_ error: Error) async { await end(with: .failure(error)) }

    private func end(with result: Result<PhotoProblem?, Error>) async {
        await wait { !checking.isEmpty }
        guard !checking.isEmpty else {
            Issue.record("No photo is being checked")
            return
        }
        let before = ended
        checking.removeFirst().resume(with: result)
        await wait { ended > before }
        // Lets the batch hear about it.
        for _ in 0..<10 { await Task.yield() }
    }

    private func wait(for condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
    }
}
