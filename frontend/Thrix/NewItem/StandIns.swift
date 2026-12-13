#if DEBUG
import Observation
import SwiftUI

/// Chooses how the pretend photo check and Save turn out, to see every state while developing.
/// Left out of the App Store version.
@MainActor @Observable
final class StandIns {
    enum Check: Hashable {
        case passes, isDown, isOffline
        case fails(PhotoProblem)
    }

    enum Save: Hashable {
        case works, fails, isOffline
    }

    static let shared = StandIns()

    var check = Check.passes
    var save = Save.works

    func checkPhoto(for problems: [PhotoProblem]) async throws -> PhotoProblem? {
        try await Task.sleep(for: .seconds(1.5))
        switch check {
        case .passes: return nil
        case .fails(let problem): return problems.contains(problem) ? problem : nil
        case .isDown: throw NotBuiltYet()
        case .isOffline: throw URLError(.notConnectedToInternet)
        }
    }

    fileprivate func pretendToSave() async throws {
        try await Task.sleep(for: .seconds(1.5))
        switch save {
        case .works: return
        case .fails: throw NotBuiltYet()
        case .isOffline: throw URLError(.notConnectedToInternet)
        }
    }
}

/// Opens from the bug button at the top right of the upload page.
struct StandInsMenu: View {
    @Bindable private var standIns = StandIns.shared

    var body: some View {
        Picker("Photo check", selection: $standIns.check) {
            Text("Passes").tag(StandIns.Check.passes)
            ForEach(PhotoProblem.allCases, id: \.self) { problem in
                Text("Fails: \(problem.message)").tag(StandIns.Check.fails(problem))
            }
            Text("Can't check").tag(StandIns.Check.isDown)
            Text("No internet").tag(StandIns.Check.isOffline)
        }
        .pickerStyle(.menu)
        Picker("Save", selection: $standIns.save) {
            Text("Works").tag(StandIns.Save.works)
            Text("Fails").tag(StandIns.Save.fails)
            Text("No internet").tag(StandIns.Save.isOffline)
        }
        .pickerStyle(.menu)
    }
}

/// Items saved since the app opened, on top of the samples.
@MainActor
final class StandInItems {
    private var saved: [Item] = []

    func fetch() async throws -> [Item] { saved + SampleItems.all }

    func save(_ items: [Item]) async throws {
        try await StandIns.shared.pretendToSave()
        saved = items + saved
    }
}
#endif
