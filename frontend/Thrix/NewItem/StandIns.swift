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
        /// Saves to AWS for real.
        case real
        case works, fails, isOffline, overDailyCap
    }

    static let shared = StandIns()

    var check = Check.passes
    var save = Save.real

    func checkPhoto(for problems: [PhotoProblem]) async throws -> PhotoProblem? {
        try await Task.sleep(for: .seconds(1.5))
        switch check {
        case .passes: return nil
        case .fails(let problem): return problems.contains(problem) ? problem : nil
        case .isDown: throw NotBuiltYet()
        case .isOffline: throw URLError(.notConnectedToInternet)
        }
    }

    /// Counts the photos up slowly, as if they were being sent.
    fileprivate func pretendToSave(_ batch: BatchToSave, progress: (Int, Int) -> Void) async throws {
        if save == .overDailyCap { throw ItemStorage.Refusal.dailyCap(100) }
        let total = batch.photos.count
        for done in 0...total {
            progress(done, total)
            try await Task.sleep(for: .milliseconds(400))
            if save != .works, done == total / 2 { break }
        }
        switch save {
        case .real, .works: return
        case .fails: throw NotBuiltYet()
        case .isOffline: throw URLError(.notConnectedToInternet)
        case .overDailyCap: throw ItemStorage.Refusal.dailyCap(100)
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
            Text("To AWS").tag(StandIns.Save.real)
            Text("Pretend it works").tag(StandIns.Save.works)
            Text("Fails").tag(StandIns.Save.fails)
            Text("No internet").tag(StandIns.Save.isOffline)
            Text("Over the daily cap").tag(StandIns.Save.overDailyCap)
        }
        .pickerStyle(.menu)
    }
}

/// Items saved since the app opened, on top of the samples. Saves to AWS unless the
/// test settings say to pretend.
@MainActor
final class StandInItems {
    private var saved: [Item] = []
    private let storage: ItemStorage

    init(storage: ItemStorage) {
        self.storage = storage
    }

    func fetch() async throws -> [Item] { saved + SampleItems.all }

    func save(_ batch: BatchToSave, _ items: [Item], progress: (Int, Int) -> Void) async throws {
        if StandIns.shared.save == .real {
            try await storage.save(batch, progress: progress)
        } else {
            try await StandIns.shared.pretendToSave(batch, progress: progress)
        }
        saved = items + saved
    }
}
#endif
